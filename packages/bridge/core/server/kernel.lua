-- Serverkernen (fase 1.5, ADR-0048): ur, ID'er, persistens, idempotens, revisionsspor, outbox, inbox,
-- kø pr. nøgle, genopretning efter genstart og oprydning. Startes efter migrationerne og adgangstjenesterne.

local Ulid = require("packages.bridge.core.server.ulid")
local Queue = require("packages.bridge.core.server.queue")
local CoreStore = require("packages.bridge.core.server.corestore")
local Idem = require("packages.bridge.core.server.idempotency")
local Outbox = require("packages.bridge.core.server.outbox")
local Inbox = require("packages.bridge.core.server.inbox")
local Result = require("packages.bridge.core.server.result")

local Kernel = {}

local AUDIT_KEYS, AUDIT_TEXT = 16, 64

---Revisionssporets data: kun flade, korte værdier. Aldrig registeroplysninger (kalderen vælger felterne).
---@return table?
function Kernel.auditData(data)
    if type(data) ~= "table" then return nil end
    local out, n = {}, 0
    for k, v in pairs(data) do
        if type(k) == "string" and #k <= 32 and n < AUDIT_KEYS then
            local t = type(v)
            if t == "string" then
                out[k] = #v > AUDIT_TEXT and v:sub(1, AUDIT_TEXT) or v
                n = n + 1
            elseif t == "number" or t == "boolean" then
                out[k] = v
                n = n + 1
            end
        end
    end
    return out
end

---@param app table
-- spec.core: { prefix, lookupSessions?, outboxEveryMs?, cleanupEveryMs?, attentionEveryMs?, outboxCommand? }
---@param spec table
---@return table? core
---@return SxResult? failure
function Kernel.start(app, spec)
    local n, cfg = app.natives, app.config
    local opt = spec.core
    local started = n.GetGameTimer()
    local base = (n.os and n.os.time() or 0) * 1000 - started
    local function clock() return base + n.GetGameTimer() end
    local log = function(level, key, params) app.log:write(level, app:t(key, params)) end

    local store = CoreStore.new({ db = app.db, prefix = opt.prefix, encode = n.json.encode, decode = n.json.decode })
    local core = {
        clock = clock,
        newId = Ulid.generator({ now = clock, random = math.random }),
        store = store,
    }
    core.idem = Idem.new({ clock = clock, store = store })
    core.outbox = Outbox.new({ store = store, clock = clock, newId = core.newId, log = log })
    core.inbox = Inbox.new({ store = store, clock = clock })
    core.queue = Queue.new({ spawn = n.CreateThread, clock = n.GetGameTimer, onError = function(key, err)
        app.log:error(app:t("core.task_failed", { key = tostring(key), error = tostring(err) }))
    end })

    ---Skriver én række i revisionssporet. Bruges for handlinger med audit = true.
    ---@param e { actorType: string?, charId: string?, resource: string?, action: string, objectType: string?,
    ---  objectId: string?, vehicleUid: string?, data: table? }
    function core.audit(e)
        return store.auditWrite({ at = clock(), actorType = e.actorType or "player", charId = e.charId,
            resource = e.resource, action = e.action, objectType = e.objectType, objectId = e.objectId,
            vehicleUid = e.vehicleUid, data = Kernel.auditData(e.data) })
    end

    -- Genopretning efter genstart (før produktet melder klar).
    local recovered = core.outbox.recover()
    if not recovered.ok then return nil, recovered end
    local ended = Result.ok(0)
    if opt.lookupSessions then
        ended = store.endSessionsOnRestart(clock())
        if not ended.ok then return nil, ended end
    end
    core.recovery = { outbox = recovered.data or 0, sessions = ended.data or 0 }
    if (recovered.data or 0) > 0 or (ended.data or 0) > 0 then
        app.log:info(app:t("core.recovered", { outbox = recovered.data or 0, sessions = ended.data or 0 }))
    end

    -- Vedligeholdelse: outbox-levering og oprydning i små batches.
    local retention = cfg.Retention
    local function cleanupAll()
        local day = 24 * 3600 * 1000
        local now = clock()
        local jobs = { { "idempotency", now } }
        if retention and retention.enabled then
            for _, what in ipairs({ "audit", "inbox", "outbox" }) do
                local days = retention.days[what]
                if days then jobs[#jobs + 1] = { what, now - days * day } end
            end
        end
        for _, job in ipairs(jobs) do
            for _ = 1, 20 do -- højst 20 batches pr. tabel pr. runde
                local r = store.cleanup(job[1], job[2])
                if not r.ok or (r.data or 0) == 0 then break end
                n.Wait(0)
            end
        end
    end
    core.cleanup = cleanupAll

    -- Fase 1.9b: beskeder, der kræver håndtering (adapter ikke længere konfigureret, dead, expired), meldes ved
    -- start (efter 60 s) og derefter hver time. Én forespørgsel pr. gang. Intet slettes.
    function core.outboxAttention()
        local r = core.outbox.attention()
        if not r.ok then return r end
        for _, row in ipairs(r.data) do
            local minutes = row.oldest and math.floor((clock() - row.oldest) / 60000) or 0
            log("warn", row.unconfigured and "outbox.unconfigured" or "outbox.attention", { adapter = row.adapter,
                status = row.status, n = row.n, minutes = minutes, command = opt.outboxCommand or "-" })
        end
        return r
    end

    -- Konsolkommando (fase 1.9b): list, retry og discard. Kun serverkonsollen. Ændringer skrives i revisionssporet.
    local function outboxCommand(args)
        local sub, a, b = args[1] or "list", args[2], args[3]
        if sub == "list" then
            local s = store.outboxSummary()
            if not s.ok then return log("error", "outbox.command_failed", { code = s.err.code }) end
            if #s.data == 0 then return log("info", "outbox.empty", {}) end
            for _, row in ipairs(s.data) do
                log("info", "outbox.summary_line", { adapter = row.adapter, status = row.status, n = row.n,
                    minutes = row.oldest and math.floor((clock() - row.oldest) / 60000) or 0,
                    configured = app:t(core.outbox.configured(row.adapter) and "outbox.configured_yes"
                        or "outbox.configured_no") })
            end
            local l = store.outboxList(20)
            for _, row in ipairs(l.ok and l.data or {}) do
                log("info", "outbox.list_line", { id = row.id, adapter = row.adapter, type = row.msg_type,
                    status = row.status, attempts = row.attempts, error = row.last_error or "-",
                    minutes = math.floor((clock() - (tonumber(row.created_at) or clock())) / 60000) })
            end
        elseif sub == "retry" or sub == "discard" then
            local byAdapter = a == "adapter"
            local target = byAdapter and b or a
            if type(target) ~= "string" or target == "" then return log("info", "outbox.usage", {}) end
            local r = sub == "retry" and core.outbox.retry(target, byAdapter, "console")
                or core.outbox.discard(target, byAdapter, "console")
            if not r.ok then return log("error", "outbox.command_failed", { code = r.err.code }) end
            local count = r.data or 0
            if count > 0 then
                core.audit({ actorType = "system", resource = "console", action = "outbox." .. sub,
                    objectType = "outbox", objectId = (not byAdapter) and target or nil,
                    data = { adapter = byAdapter and target or nil, count = count } })
            end
            log("info", sub == "retry" and "outbox.retried" or "outbox.discarded", { n = count, target = target })
            if sub == "retry" and count == 0 then log("info", "outbox.retry_none", {}) end
        else
            log("info", "outbox.usage", {})
        end
    end
    if opt.outboxCommand then
        n.RegisterCommand(opt.outboxCommand, function(source, args)
            if source ~= 0 then return end
            n.CreateThread(function() outboxCommand(args or {}) end)
        end, true)
    end

    n.CreateThread(function()
        local outboxEvery, cleanupEvery = opt.outboxEveryMs or 5000, opt.cleanupEveryMs or 15 * 60 * 1000
        local attentionEvery = opt.attentionEveryMs or 60 * 60 * 1000
        local nextCleanup = n.GetGameTimer() + 60000
        local nextAttention = nextCleanup
        while true do
            n.Wait(outboxEvery)
            local failure = core.outbox.tick()
            if failure then
                app.log:debug(app:t("core.outbox_failed", { code = failure.err and failure.err.code or "-" }))
            end
            if n.GetGameTimer() >= nextCleanup then
                nextCleanup = n.GetGameTimer() + cleanupEvery
                cleanupAll()
            end
            if n.GetGameTimer() >= nextAttention then
                nextAttention = n.GetGameTimer() + attentionEvery
                core.outboxAttention()
            end
        end
    end)

    function core.stats()
        return { queue = core.queue.stats(), idem = core.idem.stats(), outbox = core.outbox.stats() }
    end

    return core
end

return Kernel
