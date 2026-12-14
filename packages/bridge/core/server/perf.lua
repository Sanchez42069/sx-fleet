-- Målinger fra serverkonsollen (fase 1.9, docs/performance/maaleprotokol.md). `<produkt>:perf` viser Lua-hukommelse,
-- køer, databasetider og produktets tællere. `<produkt>:perf reset` nulstiller databasetiderne, så en måleperiode
-- kan startes. Læser kun hukommelsen: ingen databasekald, ingen ændringer. Kun serverkonsollen (source 0).

local Perf = {}

local function round(v, decimals)
    if (decimals or 1) == 0 then return math.floor(v + 0.5) end
    local m = 10 ^ decimals
    return math.floor(v * m + 0.5) / m
end

---Linjerne til konsollen.
---@param app table
---@param now integer GetGameTimer
function Perf.lines(app, now)
    local lines = {}
    local function add(key, params) lines[#lines + 1] = app:t(key, params) end
    local since = app.perfSince or now
    add("perf.header", { product = app.product, kb = round(collectgarbage("count"), 0),
        seconds = round((now - since) / 1000, 0) })
    if app.units and app.units.stats then
        local u = app.units.stats()
        add("perf.units", { units = u.units, active = u.active or 0, suspended = u.suspended or 0,
            members = u.members, linked = u.linked })
    end
    if app.device and app.device.stats then
        local d = app.device.stats()
        local counts = app.device.identity and app.device.identity.counts and app.device.identity.counts()
            or { permanent = 0, temporary = 0 }
        add("perf.devices", { devices = d.devices, attached = d.attached, players = d.players,
            permanent = counts.permanent, temporary = counts.temporary })
        local r = d.rpc or {}
        add("perf.rpc", { requests = r.requests or 0, ok = r.ok or 0, denied = r.denied or 0,
            invalid = r.invalid or 0, duplicates = r.duplicates or 0, limited = r.limited or 0 })
    end
    if app.core then
        local c = app.core.stats()
        add("perf.queue", { keys = c.queue.keys, ran = c.queue.ran, rejected = c.queue.rejected,
            failed = c.queue.failed })
        for _, q in ipairs(app.core.queue.list and app.core.queue.list(5) or {}) do
            add("perf.queue_key", { key = q.key, pending = q.pending, ms = q.runningMs or "-" })
        end
        local o = c.outbox
        add("perf.outbox", { sent = o.sent, retried = o.retried, dead = o.dead, expired = o.expired })
    end
    if app.db and app.db.Stats then
        local s = app.db.Stats()
        if s.timed then
            add("perf.db", { n = s.timed, avg = s.timed > 0 and round(s.totalMs / s.timed, 1) or 0, max = s.maxMs,
                slowMs = s.slowMs, slow = s.slow, failures = s.failures, timeouts = s.timeouts })
            for i = 1, math.min(10, #s.labels) do
                local l = s.labels[i]
                add("perf.db_label", { label = l.label, n = l.n, avg = round(l.totalMs / l.n, 1), max = l.maxMs })
            end
        end
    end
    return lines
end

---Fuld oprydning af Lua-hukommelsen, kun på kommando i serverkonsollen (fase 1.9b, `<produkt>:perf gc`). Viser
---hukommelsen før og efter, så midlertidige allokeringer kan skelnes fra vedvarende vækst. Bruges kun til
---administration og test. Produktet kører aldrig GC af sig selv.
---@return integer before, integer after KB
function Perf.collect()
    local before = round(collectgarbage("count"), 0)
    collectgarbage("collect")
    return before, round(collectgarbage("count"), 0)
end

---Nulstiller databasetiderne og starttidspunktet for målingen.
function Perf.reset(app, now)
    app.perfSince = now
    if app.db and app.db.ResetStats then app.db.ResetStats() end
end

return Perf
