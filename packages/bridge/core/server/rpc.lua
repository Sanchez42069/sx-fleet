-- Net-anmodninger fra klienten efter event-kontrakten (konventioner §3-7, ADR-0031, ADR-0048).
--
-- Rækkefølge. Første fejl stopper behandlingen, og klienten får præcis ét svar (<resource>:cl:sys:reply):
--   1. Størrelse og dybde.  2. Konvolut (v, reqId, data).  3. Skema (ukendte felter afvises).
--   4. Rate limit pr. spiller og event (burst og perSecond fra kontrakten).  5. Spilleren er indlæst.
--   Herefter lægges anmodningen i køen for sin nøgle (fx enheden), så anmodninger til samme enhed behandles
--   én ad gangen i ankomstrækkefølge:
--   6. Kontekst (fx enhedens fakta, læst på serveren).  7. Adgang (Permissions, også enhed og strøm).
--   8. Idempotens: en dublet (samme reqId) får samme svar uden ny effekt.
--   9. Handlingen. Ved idempotent = "store" gemmes svaret i samme transaktion som ændringen (ADR-0017).
-- Identiteten kommer altid fra `source`, aldrig fra payloaden.

local Result = require("packages.bridge.core.server.result")
local Payload = require("packages.bridge.core.server.payload")

local Rpc = {}

local ACCESS_CODES = { installed = "not_installed", seat = "wrong_seat", power = "power_off" }

-- opts: resource: string, product: string?, specs: SxEventSpec[], store: table, access: table, framework: table, idem:
--   table, queue: table, RegisterNetEvent: function, AddEventHandler: function, TriggerClientEvent: function, source:
--   fun(): any, clock: fun(): integer, log: fun(level: string, key: string, params: table)?, logEveryMs: integer?
---@param opts table
function Rpc.new(opts)
    -- Kontraktens navne begynder med produktets navn (fx sx-bifrost:sv:…). Er resourcen omdøbt, bruges
    -- resourcens navn, ligesom klienten gør.
    local byName = {}
    for _, spec in ipairs(opts.specs) do
        local rest = opts.product and spec.name:sub(1, #opts.product + 1) == opts.product .. ":"
            and spec.name:sub(#opts.product + 1) or nil
        byName[rest and (opts.resource .. rest) or spec.name] = spec
    end
    local replyEvent = opts.resource .. ":cl:sys:reply"
    local log = opts.log or function(_, _, _) end
    local logEvery = opts.logEveryMs or 10000
    local buckets, logged = {}, {}
    local stats = { requests = 0, ok = 0, denied = 0, invalid = 0, duplicates = 0, limited = 0 }
    local rpc = {}

    local function logOnce(src, name, key, params)
        local k = tostring(src) .. "\0" .. name .. "\0" .. key
        local now = opts.clock()
        if logged[k] and now - logged[k] < logEvery then return end
        logged[k] = now
        log("info", key, params)
    end

    ---@param reply table { ok, data?, err? }
    local function send(src, reqId, reply)
        local out = { v = 1, reqId = reqId, ok = reply.ok == true }
        if out.ok then
            out.data = reply.data
        else
            local e = reply.err or {}
            out.err = { code = e.code or "internal", category = e.category or "internal",
                retryable = e.retryable == true, details = e.details }
        end
        opts.TriggerClientEvent(replyEvent, src, out)
    end
    rpc.send = send

    local function plain(result)
        if result.ok then return { ok = true, data = result.data } end
        local e = result.err
        -- message og source er kun til log og sendes ikke til klienten.
        return { ok = false, err = { code = e.code, category = e.category, retryable = e.retryable,
            details = e.details } }
    end

    local function allow(src, spec)
        local rate = spec.rate or { burst = 1, perSecond = 1 }
        local key = tostring(src) .. "\0" .. spec.name
        local now = opts.clock()
        local b = buckets[key]
        if not b then
            b = { tokens = rate.burst, at = now }
            buckets[key] = b
        end
        b.tokens = math.min(rate.burst, b.tokens + (now - b.at) * rate.perSecond / 1000)
        b.at = now
        if b.tokens < 1 then return false end
        b.tokens = b.tokens - 1
        return true
    end

    ---Registrerer en net-anmodning fra kontrakten.
    ---@param name string
    -- handler: context: fun(src: integer, data: table): SxResult, key: fun(ctx: table): any, permission: fun(data:
    --   table, ctx: table): string?, run: fun(req: table): SxResult
    ---@param handler table
    function rpc.handle(name, handler)
        local spec = assert(byName[name], "ukendt event " .. name)
        assert(spec.from == "client" and spec.channel == "net", "kun net-anmodninger fra klienten")
        opts.RegisterNetEvent(name)
        opts.AddEventHandler(name, function(payload)
            local src = tonumber(opts.source())
            if not src or src <= 0 then return end
            stats.requests = stats.requests + 1
            -- 1-2: form og konvolut. Uden et gyldigt reqId kan der ikke svares.
            local okShape, why = Payload.shape(payload)
            if type(payload) ~= "table" or not okShape or not Payload.reqId(payload.reqId) then
                stats.invalid = stats.invalid + 1
                logOnce(src, name, "rpc.invalid", { player = src, event = name, reason = why or "envelope" })
                if type(payload) == "table" and Payload.reqId(payload.reqId) then
                    send(src, payload.reqId, plain(Result.fail("invalid_payload", { details = { field = why } })))
                end
                return
            end
            local reqId = payload.reqId
            for k in pairs(payload) do
                if k ~= "v" and k ~= "reqId" and k ~= "data" then
                    stats.invalid = stats.invalid + 1
                    return send(src, reqId, plain(Result.fail("invalid_payload", { details = { field = k } })))
                end
            end
            if math.type(payload.v) ~= "integer" or payload.v ~= spec.v then
                stats.invalid = stats.invalid + 1
                return send(src, reqId, plain(Result.fail("unknown_version")))
            end
            -- 3: skema.
            local bad = Payload.data(spec, payload.data)
            if bad then
                stats.invalid = stats.invalid + 1
                logOnce(src, name, "rpc.invalid", { player = src, event = name, reason = bad })
                return send(src, reqId, plain(Result.fail("invalid_payload", { details = { field = bad } })))
            end
            -- 4: rate limit.
            if not allow(src, spec) then
                stats.limited = stats.limited + 1
                logOnce(src, name, "rpc.rate_limited", { player = src, event = name })
                return send(src, reqId, plain(Result.fail("rate_limited")))
            end
            -- 5: indlæst.
            local char = opts.framework.GetCharacterId(src)
            if not char.ok then
                return send(src, reqId, plain(Result.fail("forbidden", { details = { missing = { "loaded" } } })))
            end
            local data = payload.data
            local first = handler.context(src, data)
            if not first.ok then return send(src, reqId, plain(first)) end
            local key = handler.key(first.data)
            local accepted = opts.queue.push(key, function()
                -- 6: konteksten læses igen i køen, så den er aktuel.
                local ctx = handler.context(src, data)
                if not ctx.ok then return send(src, reqId, plain(ctx)) end
                -- 7: adgang.
                local action = handler.permission and handler.permission(data, ctx.data) or spec.permission
                local d = opts.access.Can(src, action, ctx.data)
                if not d.ok then return send(src, reqId, plain(d)) end
                if not d.data.allowed then
                    stats.denied = stats.denied + 1
                    local missing = d.data.missing or {}
                    local code = #missing == 1 and ACCESS_CODES[missing[1]] or nil
                    if not code then
                        for _, m in ipairs(missing) do
                            if ACCESS_CODES[m] then code = ACCESS_CODES[m] break end
                        end
                    end
                    logOnce(src, name, "rpc.denied", { player = src, event = name, action = action,
                        reason = table.concat(missing, ",") })
                    return send(src, reqId, plain(Result.fail(code or "forbidden",
                        { details = { missing = missing, action = action } })))
                end
                -- 8: idempotens.
                local mode = spec.idempotent
                local begin = opts.idem.begin(char.data, reqId, name, mode)
                if not begin.ok then return send(src, reqId, plain(begin)) end
                if begin.data.state == "done" then
                    stats.duplicates = stats.duplicates + 1
                    return send(src, reqId, begin.data.reply)
                end
                -- 9: handlingen.
                local req = { src = src, charId = char.data, reqId = reqId, data = data, ctx = ctx.data,
                    action = action, spec = spec }
                local okRun, r = pcall(handler.run, req)
                if not okRun then
                    log("error", "rpc.failed", { event = name, error = tostring(r) })
                    r = Result.fail("internal")
                end
                if r.ok and (r.statements or mode == "store") then
                    local statements = {}
                    for _, st in ipairs(r.statements or {}) do statements[#statements + 1] = st end
                    if mode == "store" then
                        statements[#statements + 1] = opts.idem.statement(char.data, reqId, name, plain(r))
                    end
                    local t = opts.store.transaction(statements)
                    if not t.ok then r = t end
                end
                local reply = plain(r)
                opts.idem.finish(char.data, reqId, reply)
                if reply.ok then stats.ok = stats.ok + 1 end
                send(src, reqId, reply)
                if r.ok and r.after then pcall(r.after) end
            end)
            if not accepted then
                stats.limited = stats.limited + 1
                send(src, reqId, plain(Result.fail("rate_limited", { details = { kind = "queue" } })))
            end
        end)
    end

    ---Glemmer en spillers rate limits (ved afbrydelse).
    function rpc.forget(src)
        local prefix = tostring(src) .. "\0"
        for k in pairs(buckets) do
            if k:sub(1, #prefix) == prefix then buckets[k] = nil end
        end
        for k in pairs(logged) do
            if k:sub(1, #prefix) == prefix then logged[k] = nil end
        end
    end

    function rpc.stats()
        local out = {}
        for k, v in pairs(stats) do out[k] = v end
        return out
    end

    return rpc
end

return Rpc
