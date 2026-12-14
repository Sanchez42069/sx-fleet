-- Én kø pr. nøgle (fx pr. Bifrost-enhed), ADR-0048. Opgaver med samme nøgle kører én ad gangen i den
-- rækkefølge, de ankom. Forskellige nøgler kører uafhængigt af hinanden. En opgave må vente (Wait, database),
-- uden at andre opgaver for samme nøgle kommer imellem. Tomme køer fjernes med det samme.

local Queue = {}

-- opts: spawn: fun(fn: function), maxPending: integer?, onError: fun(key: any, err: any)?, clock: fun(): integer?
--   (clock bruges kun til at vise, hvor længe den aktuelle opgave har kørt, fase 1.9)
---@param opts table
function Queue.new(opts)
    local maxPending = opts.maxPending or 32
    local queues = {} -- key → { items = { fn… }, head = 1 }
    local stats = { ran = 0, rejected = 0, failed = 0 }
    local q = {}

    local function worker(key)
        opts.spawn(function()
            local entry = queues[key]
            while entry and entry.head <= #entry.items do
                local fn = entry.items[entry.head]
                entry.items[entry.head] = false
                entry.head = entry.head + 1
                entry.startedAt = opts.clock and opts.clock() or nil
                local ok, err = pcall(fn)
                stats.ran = stats.ran + 1
                if not ok then
                    stats.failed = stats.failed + 1
                    if opts.onError then pcall(opts.onError, key, err) end
                end
            end
            queues[key] = nil
        end)
    end

    ---Lægger en opgave i nøglens kø. Returnerer false, hvis køen er fuld (opgaven afvises).
    ---@param key any
    ---@param fn fun()
    ---@return boolean accepted
    function q.push(key, fn)
        local entry = queues[key]
        if entry then
            if #entry.items - entry.head + 1 >= maxPending then
                stats.rejected = stats.rejected + 1
                return false
            end
            entry.items[#entry.items + 1] = fn
            return true
        end
        queues[key] = { items = { fn }, head = 1 }
        worker(key)
        return true
    end

    ---Antal ventende og kørende opgaver for nøglen.
    function q.pending(key)
        local entry = queues[key]
        return entry and (#entry.items - entry.head + 1) or 0
    end

    ---Antal nøgler med opgaver (tomme køer fjernes).
    function q.size()
        local n = 0
        for _ in pairs(queues) do n = n + 1 end
        return n
    end

    ---Nøgler med opgaver (fase 1.9, til målinger): nøgle, ventende opgaver og hvor længe den aktuelle har kørt.
    ---Sorteret efter køretid, længst først.
    ---@param limit integer?
    function q.list(limit)
        local now = opts.clock and opts.clock() or nil
        local out = {}
        for key, entry in pairs(queues) do
            out[#out + 1] = { key = tostring(key), pending = #entry.items - entry.head + 1,
                runningMs = (now and entry.startedAt) and (now - entry.startedAt) or nil }
        end
        table.sort(out, function(a, b)
            if (a.runningMs or 0) ~= (b.runningMs or 0) then return (a.runningMs or 0) > (b.runningMs or 0) end
            return a.key < b.key
        end)
        if limit then
            while #out > limit do out[#out] = nil end
        end
        return out
    end

    function q.stats()
        return { ran = stats.ran, rejected = stats.rejected, failed = stats.failed, keys = q.size() }
    end

    return q
end

return Queue
