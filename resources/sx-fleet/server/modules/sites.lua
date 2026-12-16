-- Stationer, kapacitet, garage, nøgleskab og historik i portalen (F11). Kun visning. Data kommer fra Garage
-- Creators stationer og pladser, garagemotoren, udleveringerne og indkøbets ordrer. Alt filtreres efter brugerens
-- område (server/modules/org.lua).

local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Events = require("shared.events")
local Garage = require("server.modules.garage.init")
local Equipment = require("server.modules.equipment.service")

local Sites = {}

-- Typer, hvor en plads skal nævne kategorien udtrykkeligt (samme regel som levering, F7).
local STRICT = { heli = true, boat = true, plane = true }
local BLOCKED_MS = 15000

local function sorted(map)
    local out = {}
    for k in pairs(map) do out[#out + 1] = k end
    table.sort(out)
    return out
end

---Pladsens køretøjstype ud fra dens kategorier (uden kategorier: bil).
function Sites.spaceType(cfg, sp)
    local kind
    for _, c in ipairs(sp.categories or {}) do
        local t = (cfg.Categories[c] or {}).type or "automobile"
        if STRICT[t] then return t end
        kind = kind or t
    end
    return kind or "automobile"
end

---Passer pladsen til en køretøjstype?
function Sites.spaceFits(cfg, sp, kind)
    if not sp.categories or #sp.categories == 0 then return not STRICT[kind] end
    for _, c in ipairs(sp.categories) do
        if ((cfg.Categories[c] or {}).type or "automobile") == kind then return true end
    end
    return false
end

---Stationens kapacitet. o: { cfg, station, vehicles = { rt }, orders = { open orders }, hooks, blocked = set,
---occupied = map spaceId -> rt }. Pladser til køretøjer på patrulje regnes som reserverede: de skal kunne komme
---hjem. "Plads til flere" er det laveste af kompatible pladser og ledige nøglekroge.
function Sites.capacity(o)
    local cfg, st = o.cfg, o.station
    local kinds, out = {}, { types = {} }
    local function kindOf(cat) return (cfg.Categories[cat or ""] or {}).type or "automobile" end
    for _, rt in ipairs(o.vehicles) do kinds[kindOf(rt.row.category)] = true end
    for _, ord in ipairs(o.orders) do kinds[kindOf(ord.category)] = true end
    for _, sp in ipairs(st.spaces or {}) do kinds[Sites.spaceType(cfg, sp)] = true end
    local spaces, occupied, blocked = #(st.spaces or {}), 0, 0
    for _, sp in ipairs(st.spaces or {}) do
        if o.blocked[sp.id] then blocked = blocked + 1 elseif o.occupied[sp.id] then occupied = occupied + 1 end
    end
    local parked, patrol, away = 0, 0, 0
    for _, rt in ipairs(o.vehicles) do
        local state = rt.row.car_state or "space"
        if o.issued[rt.row.vehicle_uid] then patrol = patrol + 1
        elseif state == "space" then parked = parked + 1
        else away = away + 1 end
    end
    local pending = #o.orders
    local hooksUsed = #o.vehicles + pending
    out.spaces, out.occupied, out.blocked = spaces, occupied, blocked
    out.reserved = math.min(patrol + away, math.max(0, spaces - occupied - blocked))
    out.free = math.max(0, spaces - occupied - blocked - out.reserved)
    out.vehicles, out.parked, out.patrol, out.away, out.pending = #o.vehicles, parked, patrol, away, pending
    out.hooks = o.hooks
    out.hooksFree = math.max(0, o.hooks - hooksUsed)
    local roomAll = 0
    for _, kind in ipairs(sorted(kinds)) do
        local n, b, a, p = 0, 0, 0, 0
        for _, sp in ipairs(st.spaces or {}) do
            if Sites.spaceFits(cfg, sp, kind) then
                n = n + 1
                if o.blocked[sp.id] then b = b + 1 end
            end
        end
        for _, rt in ipairs(o.vehicles) do if kindOf(rt.row.category) == kind then a = a + 1 end end
        for _, ord in ipairs(o.orders) do if kindOf(ord.category) == kind then p = p + 1 end end
        local room = math.max(0, math.min(n - b - a - p, out.hooksFree))
        out.types[#out.types + 1] = { kind = kind, spaces = n, blocked = b, assigned = a, pending = p, room = room }
        roomAll = math.max(roomAll, room)
    end
    out.room = roomAll
    return out
end

---@param app table
function Sites.start(app)
    local n, core, cfg = app.natives, app.core, app.config
    local log = function(level, key, params) app.log:write(level, app:t(key, params)) end
    local repo = require("server.modules.registry.repo").new({ db = app.db, encode = n.json.encode,
        decode = n.json.decode })

    local function garage()
        local g = Garage.current
        if not g or g.disabled or not g.issue then return nil end
        return g
    end
    local function org() return require("server.modules.org").current end
    local function purchase() return require("server.modules.purchase.net").current end
    local function economy() return require("server.modules.economy.net").current end

    local function openOrders(stationId)
        local p, out = purchase(), {}
        for _, ord in pairs(p and p.orders or {}) do
            if ord.station == stationId and (ord.state == "preparing" or ord.state == "waiting") then
                out[#out + 1] = ord
            end
        end
        table.sort(out, function(a, b) return a.order_no < b.order_no end)
        return out
    end

    local function snapshot(g, id)
        local st = g.stations.get(id)
        local vehicles, occupied, blocked, issued = {}, {}, {}, {}
        local now = core.clock()
        for _, rt in pairs(g.engine.vehicles) do
            local r = rt.row
            if r.archived_at == nil and r.station == id then
                vehicles[#vehicles + 1] = rt
                if g.issue.active[r.vehicle_uid] then issued[r.vehicle_uid] = true end
                if (r.car_state or "space") == "space" and r.space and not issued[r.vehicle_uid] then
                    occupied[r.space] = rt
                    -- Blokeret: bilen kan ikke indlæses, fordi noget andet står på pladsen, eller den er uafklaret.
                    if (rt.blockedAt and now - rt.blockedAt < BLOCKED_MS) or rt.state == "clarify" then
                        blocked[r.space] = true
                    end
                end
            end
        end
        table.sort(vehicles, function(a, b) return a.row.unit < b.row.unit end)
        local cab = g.stations.cabinet(id)
        local orders = openOrders(id)
        local cap = Sites.capacity({ cfg = cfg, station = st, vehicles = vehicles, orders = orders,
            hooks = cab and cab.hooks or 0, blocked = blocked, occupied = occupied, issued = issued })
        return { st = st, vehicles = vehicles, occupied = occupied, blocked = blocked, issued = issued, cab = cab,
            orders = orders, cap = cap }
    end

    local function accountFor(id)
        local e = economy()
        if not e or not e.settings or not e.settings.enabled then return nil end
        local payer = e.payerFor and e.payerFor(id)
        local a = payer and e.account(payer)
        if not a then return nil end
        return { id = a.id, label = a.label, balance = a.balance, reserved = a.reserved,
            disposable = e.disposable(a) }
    end

    local function summary(g, id)
        local s = snapshot(g, id)
        local d = org().districtOf(id)
        local def = cfg.Districts[d or ""]
        return { id = id, label = s.st.label or id, district = def and def.label or s.st.district,
            districtId = d, cap = s.cap, account = accountFor(id) }
    end

    local function kindLabel(kind) return app:t("nui.st.kind." .. kind) end

    local function detail(g, id)
        local s = snapshot(g, id)
        local st = s.st
        local spaces = {}
        for _, sp in ipairs(st.spaces or {}) do
            local rt = s.occupied[sp.id]
            local size = sp.size or { w = cfg.Parking.SpaceWidth, l = cfg.Parking.SpaceLength }
            spaces[#spaces + 1] = { id = sp.id, x = sp.coords.x, y = sp.coords.y, z = sp.coords.z,
                h = sp.coords.h or 0, w = size.w, l = size.l, floor = sp.floor or 0,
                kind = Sites.spaceType(cfg, sp),
                state = s.blocked[sp.id] and "blocked" or rt and "occupied" or "free",
                unit = rt and rt.row.unit or nil, uid = rt and rt.row.vehicle_uid or nil }
        end
        local floors = {}
        for _, f in ipairs(st.floors or {}) do floors[#floors + 1] = { id = f.id, label = f.label } end
        local used = {}
        for _, sp in ipairs(spaces) do used[sp.floor] = true end
        for fl in pairs(used) do
            local known = false
            for _, f in ipairs(floors) do if f.id == fl then known = true end end
            if not known then floors[#floors + 1] = { id = fl, label = app:t("nui.st.floor_n", { n = fl }) } end
        end
        table.sort(floors, function(a, b) return a.id > b.id end)
        local area
        if st.area and st.area.points then
            area = {}
            for _, p in ipairs(st.area.points) do area[#area + 1] = { x = p.x, y = p.y } end
        end
        local keys, vehicles = {}, {}
        for _, rt in ipairs(s.vehicles) do
            local r = rt.row
            local issue = g.issue.active[r.vehicle_uid]
            if r.cab_station == id and r.cab_hook then
                keys[#keys + 1] = { hook = tonumber(r.cab_hook), unit = r.unit, uid = r.vehicle_uid,
                    out = issue ~= nil, holder = issue and issue.holder_name, since = issue and issue.issued_at }
            end
            vehicles[#vehicles + 1] = { uid = r.vehicle_uid, unit = r.unit, plate = r.plate,
                model = Equipment.label(cfg, r.model), category = (cfg.Categories[r.category or ""] or {}).label,
                where = issue and "patrol" or (r.car_state or "space") == "space" and "parked" or r.car_state,
                space = r.space, holder = issue and issue.holder_name, since = issue and issue.issued_at }
        end
        table.sort(keys, function(a, b) return a.hook < b.hook end)
        local orders = {}
        for _, o in ipairs(s.orders) do
            orders[#orders + 1] = { no = tonumber(o.batch_no) or tonumber(o.order_no), model = Equipment.label(cfg,
                o.model), state = o.state, reason = o.wait_reason, readyAt = o.ready_at }
        end
        local types = {}
        for _, t in ipairs(s.cap.types) do
            local x = {}
            for k, v in pairs(t) do x[k] = v end
            x.label = kindLabel(t.kind)
            types[#types + 1] = x
        end
        local cap = {}
        for k, v in pairs(s.cap) do cap[k] = v end
        cap.types = types
        local sum = summary(g, id)
        return { id = id, label = st.label or id, district = sum.district, cap = cap, account = sum.account,
            floors = floors, area = area, spaces = spaces, keys = keys, hooks = s.cab and s.cab.hooks or 0,
            vehicles = vehicles, orders = orders }
    end

    local rpc = Rpc.new({
        resource = app.resource, product = app.product, specs = Events, access = app.access,
        framework = app.framework, idem = core.idem, queue = core.queue, store = core.store,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        TriggerClientEvent = n.TriggerClientEvent, source = function() return app.env.source end,
        clock = n.GetGameTimer, log = log,
    })

    rpc.handle(app.resource .. ":sv:portal:stations", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function(req)
            local g = garage()
            if not g then return Result.fail("unavailable") end
            local scope = org().scope(req.src)
            local out = {}
            for _, id in ipairs(sorted(g.stations.all())) do
                if org().station(scope, id) then out[#out + 1] = summary(g, id) end
            end
            table.sort(out, function(a, b) return a.label < b.label end)
            return Result.ok({ stations = out })
        end,
    })

    rpc.handle(app.resource .. ":sv:portal:station", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function(req)
            local g = garage()
            if not g then return Result.fail("unavailable") end
            local id = req.data.id
            if not g.stations.get(id or "") or not org().station(org().scope(req.src), id) then
                return Result.fail("not_found", { details = { reason = "unknown_station" } })
            end
            return Result.ok({ station = detail(g, id) })
        end,
    })

    -- Historik: de seneste hændelser, som brugeren må se (køretøjer på egne stationer, egne konti).
    rpc.handle(app.resource .. ":sv:portal:history", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function(req)
            local g = garage()
            local scope = org().scope(req.src)
            local q = repo.historyRecent(req.data.before)
            if not q.ok then return q end
            local stationOf = {}
            if g then
                for _, rt in pairs(g.engine.vehicles) do
                    stationOf[rt.row.vehicle_uid] = { station = rt.row.station, unit = rt.row.unit }
                end
            end
            local e = economy()
            local out = {}
            for _, h in ipairs(q.data) do
                local data = type(h.data) == "string" and (pcall(n.json.decode, h.data) and n.json.decode(h.data))
                    or (type(h.data) == "table" and h.data) or {}
                local station, unit, ok = nil, data.unit, scope.all
                if h.subject_type == "vehicle" then
                    local v = stationOf[h.subject_id]
                    station = (v and v.station) or data.station or data.to
                    unit = unit or (v and v.unit)
                    ok = ok or org().station(scope, station)
                elseif h.subject_type == "station" then
                    station = h.subject_id
                    ok = ok or org().station(scope, station)
                elseif h.subject_type == "account" then
                    ok = ok or (e and org().account(scope, e.account(h.subject_id)))
                end
                if ok then
                    local st = station and g and g.stations.get(station)
                    local key = "nui.hist." .. h.event_type
                    local params = { unit = unit or "", holder = data.holder or data.holder_name or "",
                        station = st and st.label or station or "", amount = data.amount or "" }
                    local text = app:t(key, params)
                    if text == key then text = app:t("nui.hist.generic", { type = h.event_type, unit = unit or "" }) end
                    out[#out + 1] = { id = h.id, at = tonumber(h.at), type = h.event_type,
                        group = (h.event_type:match("^([a-z]+)%.") or "other"), unit = unit,
                        station = st and st.label or station, stationId = station, who = h.actor_name, text = text }
                end
                if #out >= 150 then break end
            end
            local last = q.data[#q.data]
            return Result.ok({ history = out, before = last and tonumber(last.at) or nil,
                more = #q.data >= 300 })
        end,
    })
end

return Sites
