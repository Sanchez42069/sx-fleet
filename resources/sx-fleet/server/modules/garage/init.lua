-- Start af register, stationer og garagemotor på serveren (F1). Forbinder motoren med FXServer:
-- entityRemoved, resource-stop, net-events fra køretøjernes ejere og en tråd med faste omgange.

local Stations = require("server.modules.stations")
local Registry = require("server.modules.registry.service")
local Engine = require("server.modules.garage.engine")
local RepoModule = require("server.modules.registry.repo")
local Equipment = require("server.modules.equipment.service")

local Garage = { current = nil }

---Extras ved indlæsning (F7): Models.<model>.extras knytter udstyr til en extra (fx anpg = 12). Med
---Purchase.ExtrasOff er alle andre extras slået fra. nil = Fleet rører ikke modellens extras.
function Garage.extrasFor(app, rt)
    local cfg = app.config
    local prof = Equipment.profile(cfg, rt.row.model)
    local map, std = prof.extras or {}, prof.standardExtras or {}
    local all = (cfg.Purchase or {}).ExtrasOff == true
    if not all and next(map) == nil and #std == 0 then return nil end
    local repo = RepoModule.new({ db = app.db, encode = app.natives.json.encode, decode = app.natives.json.decode })
    local rows = repo.equipmentOf(rt.row.vehicle_uid)
    local on, ids, seen = {}, {}, {}
    local function add(list, id)
        if not seen[list][id] then
            seen[list][id] = true
            list[#list + 1] = id
        end
    end
    seen[on], seen[ids] = {}, {}
    for _, id in pairs(map) do add(ids, id) end
    for _, id in ipairs(std) do
        add(ids, id)
        add(on, id)
    end
    for _, x in ipairs(rows.ok and rows.data or {}) do
        if (x.installed == true or tonumber(x.installed) == 1) and map[x.item] then add(on, map[x.item]) end
    end
    table.sort(ids)
    table.sort(on)
    return { all = all, on = on, ids = ids }
end

---@param app table
function Garage.start(app)
    local n, res = app.natives, app.resource
    local log = function(level, key, params) app.log:write(level, app:t(key, params or {})) end

    local raw, loadProblem = Stations.load(n, res)
    local garage, problems
    local setups = {}
    if raw then
        -- Stationer fra Garage Creator (F5c). En opsætning, der ikke kan bruges, springes over med en fejl i
        -- konsollen, så resten af stationerne stadig virker.
        local q = RepoModule.new({ db = app.db, encode = n.json.encode, decode = n.json.decode }).stationSetups()
        if q.ok then setups = q.data else log("warn", "creator.load_failed", { code = q.err.code }) end
        garage, problems = Stations.prepare(Stations.merge(raw, setups))
        if not garage and next(setups) then
            for id, one in pairs(setups) do
                local _, own = Stations.prepare(Stations.merge(raw, { [id] = one }))
                if #own > 0 then
                    setups[id] = nil
                    app.log:error(app:t("creator.setup_invalid", { station = id, problem = own[1] }))
                end
            end
            garage, problems = Stations.prepare(Stations.merge(raw, setups))
        end
    else
        problems = { loadProblem }
    end
    if not garage then
        for _, p in ipairs(problems) do app.log:error(app:t("garage.config_problem", { problem = p })) end
        app.log:error(app:t("garage.disabled", {}))
        Garage.current = { disabled = true, problems = problems }
        return
    end
    local stations = Stations.new(garage)
    local registry = Registry.new(app, { stations = stations })
    local engine = Engine.new({
        n = n, clock = app.core.clock, garage = garage, stations = stations, registry = registry, log = log,
        categories = app.config.Categories, newToken = app.core.newId, condition = app.config.Condition,
        send = function(src, name, payload) n.TriggerClientEvent(res .. ":cl:" .. name, src, payload) end,
        extrasFor = function(rt) return Garage.extrasFor(app, rt) end,
        equipmentFor = function(rt, entity)
            local repo = RepoModule.new({ db = app.db, encode = n.json.encode, decode = n.json.decode })
            local rows = repo.equipmentOf(rt.row.vehicle_uid)
            Equipment.publish(n, entity, rows.ok and rows.data or {})
        end,
    })
    Garage.current = { app = app, garage = garage, stations = stations, registry = registry, engine = engine,
        raw = raw, setups = setups }

    local rows = registry.listActive()
    if not rows.ok then
        app.log:error(app:t("garage.load_failed", { code = rows.err.code }))
        Garage.current.disabled = true
        return
    end
    engine.load(rows.data)
    local rebound, unclear = engine.restore()
    local count = 0
    for _ in pairs(stations.all()) do count = count + 1 end
    log("info", "garage.started", { model = garage.Model, stations = count, vehicles = #rows.data,
        rebound = rebound, unclear = unclear })

    n.AddEventHandler("entityRemoved", function(entity) engine.onEntityRemoved(entity) end)
    app:onStop(function() engine.stop() end)

    local function intOk(v) return math.type(v) == "integer" and v > 0 end
    local function tokenOk(v) return type(v) == "string" and #v <= 32 end
    app.guard.on(res .. ":sv:garage:applied", { perSecond = 20,
        validate = function(p) return type(p) == "table" and intOk(p.netId) and tokenOk(p.token) end,
    }, function(src, p) engine.onApplied(src, p.netId, p.token) end)
    app.guard.on(res .. ":sv:garage:sample", { perSecond = 20,
        validate = function(p)
            return type(p) == "table" and intOk(p.netId) and tokenOk(p.token) and type(p.condition) == "table"
        end,
    }, function(src, p) engine.onSample(src, p.netId, p.token, p.condition, p.size) end)

    app.guard.on(res .. ":sv:garage:types", { perSecond = 2,
        validate = function(p) return type(p) == "table" and type(p.types) == "table" end,
    }, function(_, p) engine.onTypes(p.types) end)

    n.CreateThread(function()
        while not Garage.current.stopped do
            n.Wait(garage.TickMs)
            local ok, err = pcall(engine.tick)
            if not ok then app.log:error(app:t("garage.tick_failed", { error = tostring(err) })) end
        end
    end)
    app:onStop(function() Garage.current.stopped = true end)
end

return Garage
