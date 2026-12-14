-- Net-events fra klienter (fase 1.4, ADR-0012). Hvert event, en klient kan sende, går gennem vagten:
--   * spilleren er `source` fra FiveM, aldrig et felt i payloaden,
--   * payloaden skal være en lille tabel (eller nil) og kontrolleres af eventets egen validate,
--   * konteksten (ctx) bygges kun af serveren. Felter som job, grade, allowed, device eller src i payloaden
--     har ingen betydning,
--   * Permissions afgør handlingen før handleren. Afslag sendes tilbage som <resource>:access:denied,
--   * hvert event har en grænse pr. spiller pr. sekund. Over grænsen ignoreres kaldet.
-- Afslag og overskredne grænser logges højst én gang pr. spiller pr. event pr. 10 sekunder.

local Guard = {}

local MAX_KEYS = 32
local MAX_DEPTH = 4

local function shapeOk(value, depth)
    if depth > MAX_DEPTH then return false end
    local t = type(value)
    if t == "table" then
        local n = 0
        for k, v in pairs(value) do
            n = n + 1
            if n > MAX_KEYS then return false end
            if type(k) ~= "string" and math.type(k) ~= "integer" then return false end
            if not shapeOk(v, depth + 1) then return false end
        end
        return true
    end
    return t == "string" and #value <= 1024 or t == "number" or t == "boolean" or t == "nil"
end

---@class SxGuardOptions
---@field resource string
---@field access table                  Permissions-adapteren
---@field RegisterNetEvent function
---@field AddEventHandler function
---@field TriggerClientEvent function
---@field source fun(): any             `source` i event-handleren
---@field clock fun(): integer          GetGameTimer
---@field log fun(level: string, key: string, params: table)

---@param opts SxGuardOptions
function Guard.new(opts)
    local guard = { events = {} }
    local counters, logged = {}, {}

    local function logOnce(src, event, key, params)
        local id = ("%s|%s|%s"):format(src, event, key)
        local now = opts.clock()
        if logged[id] and now - logged[id] < 10000 then return end
        logged[id] = now
        opts.log("info", key, params)
    end

    local function limited(src, event, perSecond)
        local id = src .. "|" .. event
        local now = opts.clock()
        local c = counters[id]
        if not c or now - c.start >= 1000 then
            counters[id] = { start = now, n = 1 }
            return false
        end
        c.n = c.n + 1
        return c.n > perSecond
    end

    local function deny(src, event, action, reason, missing)
        opts.TriggerClientEvent(opts.resource .. ":access:denied", src,
            { event = event, action = action, reason = reason, missing = missing })
    end

    ---Registrerer et net-event fra klienter.
    ---@param event string fuldt navn, fx "sx-bifrost:admin:status"
    ---@param def { action: string?, perSecond: integer?, validate: (fun(payload: any): boolean)?,
    ---  context: (fun(src: integer, payload: any): table?)? }
    ---@param handler fun(src: integer, payload: any, decision: table?)
    function guard.on(event, def, handler)
        guard.events[event] = def
        opts.RegisterNetEvent(event)
        opts.AddEventHandler(event, function(payload)
            local src = tonumber(opts.source())
            if not src or src <= 0 then return end
            if limited(src, event, def.perSecond or 5) then
                logOnce(src, event, "access.rate_limited", { src = src, event = event })
                return
            end
            if not shapeOk(payload, 1) or (def.validate and not def.validate(payload)) then
                logOnce(src, event, "access.invalid_payload", { src = src, event = event })
                deny(src, event, def.action, "access.invalid_payload")
                return
            end
            local decision
            if def.action then
                local ctx = def.context and def.context(src, payload) or nil
                local d = opts.access.Can(src, def.action, ctx)
                if not d.ok or not d.data.allowed then
                    local reason = d.ok and d.data.reason or "access.undecided"
                    local missing = d.ok and d.data.missing or (d.err.details and d.err.details.missing)
                    logOnce(src, event, "access.denied", { src = src, event = event, action = def.action,
                        reason = reason })
                    deny(src, event, def.action, reason, missing)
                    return
                end
                decision = d.data
            end
            handler(src, payload, decision)
        end)
    end

    ---Glemmer tællere for en spiller (ved disconnect).
    function guard.forget(src)
        local prefix = tostring(src) .. "|"
        for id in pairs(counters) do if id:sub(1, #prefix) == prefix then counters[id] = nil end end
        for id in pairs(logged) do if id:sub(1, #prefix) == prefix then logged[id] = nil end end
    end

    return guard
end

return Guard
