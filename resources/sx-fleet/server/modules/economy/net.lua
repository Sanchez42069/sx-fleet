-- Økonomi på serveren (F6): portalens økonomiside, overførsler, saldojusteringer, afstemning og indstillinger.
-- Alle ændringer går gennem køen "economy" (én ad gangen). Rettighederne er handlinger i actions.lua og kan
-- ændres af kunden (Config.Access).

local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Events = require("shared.events")
local Garage = require("server.modules.garage.init")
local RepoModule = require("server.modules.registry.repo")
local Economy = require("server.modules.economy.service")
local Society = require("server.modules.economy.society")

local Net = {}

Net.SYNC_MS = 60000
Net.RIGHTS = { "economy.view", "economy.transfer", "economy.adjust", "economy.settings", "economy.reconcile" }

---@param app table
function Net.start(app)
    local n, res, core, cfg = app.natives, app.resource, app.core, app.config
    local repo = RepoModule.new({ db = app.db, encode = n.json.encode, decode = n.json.decode })
    local log = function(level, key, params) app.log:write(level, app:t(key, params)) end

    local function stations()
        local g = Garage.current
        local list = {}
        if not g or g.disabled then return list end
        for id, st in pairs(g.stations.all()) do
            list[#list + 1] = { id = id, label = st.label or id, district = st.district or "" }
        end
        table.sort(list, function(a, b) return a.id < b.id end)
        return list
    end
    local defaultDistrict = app:t("economy.district_default")

    local e = Economy.new({
        repo = repo, clock = core.clock, newId = core.newId, society = Society.new(n), log = log,
        history = function(op, now)
            local h = op.history
            local actor = op.actor or {}
            return repo.historyStatement({ id = core.newId(), operationId = op.id, at = now, type = h.type,
                subjectType = "account", subjectId = h.account or h.from or "economy",
                actorType = actor.type or "system", charId = actor.charId, name = actor.name, data = h })
        end,
    })
    local stored = repo.setting("economy")
    local base = { cfg = cfg.Economy, profile = cfg.Profile }
    local loaded = e.load(Economy.settings(cfg.Economy, cfg.Profile, stored.ok and stored.data or nil), stations(),
        defaultDistrict)
    if not loaded.ok then
        app.log:error(app:t("economy.load_failed", { code = loaded.err and loaded.err.code or "?" }))
        return
    end
    e.syncAll()
    Net.current = e
    -- Garage Creator: en ny station eller kreds får sin konto med det samme.
    function Net.rearrange() e.arrange(stations(), defaultDistrict) end

    local rpc = Rpc.new({
        resource = res, product = app.product, specs = Events, access = app.access, framework = app.framework,
        idem = core.idem, queue = core.queue, store = core.store,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        TriggerClientEvent = n.TriggerClientEvent, source = function() return app.env.source end,
        clock = n.GetGameTimer, log = log,
    })

    local function actor(src)
        local g = Garage.current
        if g and g.issue then return g.issue.actor(src) end
        return { type = "player", src = src }
    end

    local function rights(src)
        local s = app.access.Summary(src, Net.RIGHTS, {})
        return s.ok and s.data or {}
    end

    local function label(id)
        local a = e.accounts[id]
        return a and a.label or "?"
    end

    local function txRow(x)
        return { no = tonumber(x.tx_no), account = x.account_id, at = tonumber(x.at), type = x.tx_type,
            amount = tonumber(x.amount), balance = tonumber(x.balance_after), counter = x.counter_id, text = x.text,
            actorType = x.actor_type, name = x.actor_name, refType = x.ref_type, refId = x.ref_id }
    end

    -- Område (F11): brugeren ser kun konti i sit område og flytter kun penge mellem konti, hun dækker helt.
    local function scopeOf(src)
        local org = require("server.modules.org").current
        if not org then return nil end
        return { org = org, scope = org.scope(src) }
    end
    local function seeAccount(s, id, write)
        if not s then return true end
        return s.org.account(s.scope, e.accounts[id or ""], write)
    end

    local function overview(src)
        e.syncAll()
        local v = e.view()
        local s = scopeOf(src)
        local shown = {}
        for _, a in ipairs(v.accounts) do
            if seeAccount(s, a.id) then shown[#shown + 1] = a end
        end
        v.accounts = shown
        local districts = {}
        for _, a in ipairs(v.accounts) do
            if a.level == "district" then
                districts[#districts + 1] = { id = a.id:sub(10), account = a.id, label = a.label, source = a.source,
                    society = a.society }
            end
        end
        local page = repo.txPage({})
        local recent = {}
        if page.ok then
            for _, x in ipairs(page.data.list) do
                if #recent < 8 and seeAccount(s, x.account_id) then recent[#recent + 1] = txRow(x) end
            end
        end
        return { enabled = e.settings.enabled, stationBudgets = e.settings.stationBudgets, accounts = v.accounts,
            open = v.open, recent = recent, districts = districts, rights = rights(src),
            society = n.GetResourceState(Society.RESOURCE) == "started" }
    end

    local function reply(r, src)
        if not r.ok then return r end
        return Result.ok({ economy = overview(src) })
    end

    local function handle(name, run)
        rpc.handle(res .. ":sv:" .. name, {
            context = function() return Result.ok({}) end,
            key = function() return "economy" end,
            run = run,
        })
    end

    handle("economy:view", function(req) return Result.ok({ economy = overview(req.src) }) end)

    handle("economy:tx", function(req)
        local d = req.data
        local s = scopeOf(req.src)
        if d.account and d.account ~= "" and not seeAccount(s, d.account) then
            return Result.fail("forbidden", { details = { reason = "out_of_scope" } })
        end
        local search = e.cleanText(d.search)
        local page = repo.txPage({ account = d.account ~= "" and d.account or nil,
            typePrefix = d.type ~= "" and d.type or nil, beforeNo = math.tointeger(d.before), search = search })
        if not page.ok then return page end
        local list = {}
        for _, x in ipairs(page.data.list) do
            if seeAccount(s, x.account_id) then list[#list + 1] = txRow(x) end
        end
        return Result.ok({ tx = list, more = page.data.more })
    end)

    handle("economy:transfer", function(req)
        local d = req.data
        local s = scopeOf(req.src)
        if not seeAccount(s, d.from, true) or not seeAccount(s, d.to, true) then
            return Result.fail("forbidden", { details = { reason = "out_of_scope" } })
        end
        local a = actor(req.src)
        local r = e.transfer(a, { from = d.from, to = d.to, amount = math.tointeger(d.amount), text = d.text })
        if r.ok then
            app.log:info(app:t("economy.transferred", { name = a.name or "?", amount = d.amount,
                from = label(d.from), to = label(d.to) }))
        end
        return reply(r, req.src)
    end)

    handle("economy:adjust", function(req)
        local d = req.data
        local a = actor(req.src)
        local r = e.adjust(a, { account = d.account, amount = math.tointeger(d.amount), text = d.text })
        if r.ok then
            local amount = math.tointeger(d.amount) or 0
            app.log:info(app:t(amount < 0 and "economy.withdrawn" or "economy.adjusted", { name = a.name or "?",
                amount = math.abs(amount), account = label(d.account) }))
        end
        return reply(r, req.src)
    end)

    handle("economy:reconcile", function(req)
        local d = req.data
        local r = e.reconcile(actor(req.src), d.payment, d.outcome == "done", d.note)
        return reply(r, req.src)
    end)

    handle("economy:settings", function(req)
        local d = req.data
        local districts = {}
        for _, x in ipairs(type(d.districts) == "table" and d.districts or {}) do
            if type(x) == "table" and type(x.id) == "string" then
                districts[x.id] = { source = x.source, society = x.society ~= "" and x.society or nil }
            end
        end
        local r = e.applySettings(actor(req.src), { enabled = d.enabled == true, stationBudgets = d.stationBudgets
            == true, districts = districts }, stations(), defaultDistrict, base)
        return reply(r, req.src)
    end)

    -- Ændringer uden for Fleet (fx chefmenuen) bogføres løbende som eksterne saldoændringer.
    n.CreateThread(function()
        while true do
            n.Wait(Net.SYNC_MS)
            core.queue.push("economy", function() e.syncAll() end)
        end
    end)
end

return Net
