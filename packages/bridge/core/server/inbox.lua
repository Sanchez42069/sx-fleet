-- Inbox (ADR-0017, ADR-0048): indgående beskeder fra eksterne systemer behandles højst én gang med effekt.
--
--   1. Beskeden registreres som received (INSERT … WHERE NOT EXISTS). En dublet giver ingen fejl.
--   2. Ny besked: process() giver ændringens sætninger og svaret. De køres i én transaktion sammen med
--      markeringen processed (eller ignored). Går transaktionen galt, markeres beskeden failed, og et nyt
--      forsøg med samme msgId behandles igen.
--   3. Dublet af en behandlet besked: det gemte svar gives igen uden ny effekt.
--   4. Dublet, mens beskeden behandles: conflict (retryable). Efter en genstart midt i behandlingen
--      (received uden aktiv behandling) behandles den igen, fordi ændringen ikke blev gemt.

local Result = require("packages.bridge.core.server.result")

local Inbox = {}

-- opts: store: table, clock: fun(): integer
---@param opts table
function Inbox.new(opts)
    local active = {}
    local inbox = {}

    -- m: adapter: string, msgId: string, msgType: string, extRef: string?, seq: integer?
    ---@param m table
    ---@param process fun(m: table): SxResult  data = { statements: SxSqlStatement[]?, result: any?,
    ---  ignored: boolean? }. Må vente (yield). Ingen effekt uden for transaktionen.
    ---@return SxResult result data = { result, duplicate: boolean, status }
    function inbox.receive(m, process)
        local k = m.adapter .. "\0" .. m.msgId
        if active[k] then
            return Result.fail("conflict", { message = "message in progress", details = { kind = "in_progress" } })
        end
        active[k] = true
        local ok, r = pcall(function()
            local claim = opts.store.inboxClaim(m, opts.clock())
            if not claim.ok then return claim end
            if not claim.data then
                local existing = opts.store.inboxGet(m.adapter, m.msgId)
                if not existing.ok then return existing end
                local row = existing.data
                if row and (row.status == "processed" or row.status == "ignored") then
                    return Result.ok({ result = row.result, duplicate = true, status = row.status })
                end
                if row and row.status == "failed" then
                    local again = opts.store.inboxRetry(m.adapter, m.msgId, opts.clock())
                    if not again.ok then return again end
                    if not again.data then
                        return Result.fail("conflict", { message = "message changed", details = { kind = "race" } })
                    end
                end
                -- received uden aktiv behandling (genstart midt i): behandles igen.
            end
            local p = process(m)
            if not p.ok then
                local f = opts.store.inboxFailed(m.adapter, m.msgId, tostring(p.err.code):sub(1, 40), opts.clock())
                if not f.ok then return f end
                return p
            end
            local d = p.data or {}
            local status = d.ignored and "ignored" or "processed"
            local statements = {}
            for _, st in ipairs(d.statements or {}) do statements[#statements + 1] = st end
            statements[#statements + 1] = opts.store.inboxDone(m.adapter, m.msgId, status, d.result, opts.clock())
            local t = opts.store.transaction(statements)
            if not t.ok then
                opts.store.inboxFailed(m.adapter, m.msgId, tostring(t.err.code):sub(1, 40), opts.clock())
                return t
            end
            return Result.ok({ result = d.result, duplicate = false, status = status })
        end)
        active[k] = nil
        if not ok then return Result.fail("internal", { message = tostring(r) }) end
        return r
    end

    return inbox
end

return Inbox
