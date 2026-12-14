-- Idempotens pr. anmodning (konventioner §5, ADR-0017, ADR-0048). Nøglen er (karakter, reqId).
--
--   * Mens en anmodning behandles, er den "pending". En dublet (samme reqId) behandles ikke igen og får
--     svaret conflict (retryable), så klienten prøver igen og får det endelige svar.
--   * Når den er færdig, huskes svaret i hukommelsen i TTL (standard 10 min). En dublet får samme svar uden
--     at handlingen udføres igen. Det gælder alle anmodninger (idempotent = "state" og "store").
--   * For idempotent = "store" gemmes svaret desuden i databasen i samme transaktion som ændringen, så det
--     også gælder efter en genstart.
--   * Kun endelige svar huskes: ok og fejl, der ikke kan prøves igen. Ved en midlertidig fejl (database nede,
--     timeout, travlt) glemmes anmodningen, så et nyt forsøg med samme reqId behandles igen.

local Result = require("packages.bridge.core.server.result")

local Idem = {}

-- opts: clock: fun(): integer, store: table?, ttlMs: integer?, max: integer?
---@param opts table
function Idem.new(opts)
    local ttl = opts.ttlMs or 600000
    local max = opts.max or 5000
    local pending = {} -- key → action
    local done = {} -- key → { action, reply, expires }
    local order, head = {}, 1
    local count = 0
    local idem = { ttlMs = ttl }

    local function key(charId, reqId) return tostring(charId) .. "\0" .. tostring(reqId) end

    local function purge(now)
        while head <= #order do
            local k = order[head]
            local e = done[k]
            if e and e.expires > now and count <= max then break end
            if e and (e.expires <= now or count > max) then
                done[k] = nil
                count = count - 1
            end
            order[head] = false
            head = head + 1
        end
        if head > 1024 and head > #order / 2 then
            local rest = {}
            for i = head, #order do rest[#rest + 1] = order[i] end
            order, head = rest, 1
        end
    end

    ---Første trin for en anmodning.
    ---@return SxResult result data = { state = "new"|"done", reply? }
    function idem.begin(charId, reqId, action, mode)
        local now = opts.clock()
        purge(now)
        local k = key(charId, reqId)
        if pending[k] then
            return Result.fail("conflict", { message = "duplicate in progress", details = { kind = "in_progress" } })
        end
        local e = done[k]
        if e and e.expires > now then
            if e.action ~= action then
                return Result.fail("conflict", { message = "reqId reused", details = { kind = "reused" } })
            end
            return Result.ok({ state = "done", reply = e.reply })
        end
        pending[k] = action -- før databaseopslaget, så en dublet imens ikke også slår op
        if mode == "store" and opts.store then
            local r = opts.store.idemGet(charId, reqId, now)
            if not r.ok or r.data then pending[k] = nil end
            if not r.ok then return r end
            if r.data then
                if r.data.action ~= action then
                    return Result.fail("conflict", { message = "reqId reused", details = { kind = "reused" } })
                end
                return Result.ok({ state = "done", reply = r.data.response })
            end
        end
        return Result.ok({ state = "new" })
    end

    ---Sætningen, der gemmer svaret i databasen (idempotent = "store"). Lægges i handlingens transaktion.
    function idem.statement(charId, reqId, action, reply)
        return opts.store.idemInsert(charId, reqId, action, reply, opts.clock(), ttl)
    end

    ---Afslutter anmodningen med svaret. Midlertidige fejl huskes ikke.
    ---@param reply table { ok, data?, err? }
    function idem.finish(charId, reqId, reply)
        local k = key(charId, reqId)
        local action = pending[k]
        pending[k] = nil
        if action == nil then return end
        if not reply.ok and reply.err and reply.err.retryable then return end
        if not done[k] then
            count = count + 1
            order[#order + 1] = k
        end
        done[k] = { action = action, reply = reply, expires = opts.clock() + ttl }
    end

    function idem.stats()
        local p = 0
        for _ in pairs(pending) do p = p + 1 end
        return { pending = p, remembered = count }
    end

    return idem
end

return Idem
