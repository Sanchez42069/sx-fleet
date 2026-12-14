-- Net-anmodninger for udlevering, aflevering, overdragelse, adgang og lås (F2). Samme kontrakt som resten af
-- sx-fleet (bridgens Rpc): konvolut, skema, rate limit, indlæst, rettighed (Permissions), idempotens og én kø pr.
-- køretøj. Forretningsreglerne ligger i service.lua.

local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Events = require("shared.events")
local Garage = require("server.modules.garage.init")
local Issue = require("server.modules.issue.service")
local Condition = require("server.modules.condition.service")
local Workshop = require("server.modules.workshop.service")
local Equipment = require("server.modules.equipment.service")

local Net = {}

---@param app table
function Net.start(app)
    local n, res, core = app.natives, app.resource, app.core
    local g = Garage.current
    if not g or g.disabled then return end
    g.condition = Condition.new(app, g)
    local faults = g.condition.load()
    if not faults.ok then
        app.log:error(app:t("issue.load_failed", { code = faults.err.code }))
        return
    end
    local svc = Issue.new(app, g)
    local loaded = svc.load()
    if not loaded.ok then
        app.log:error(app:t("issue.load_failed", { code = loaded.err.code }))
        return
    end
    g.issue = svc
    g.workshop = Workshop.new(app, g)
    local orders = g.workshop.load()
    if not orders.ok then
        app.log:error(app:t("issue.load_failed", { code = orders.err.code }))
        g.workshop = nil
    end
    g.equipment = Equipment.new(app, g)
    local eq = g.equipment.load()
    if not eq.ok then
        app.log:error(app:t("issue.load_failed", { code = eq.err.code }))
        g.equipment = nil
    elseif eq.data > 0 then
        app.log:info(app:t("equipment.initialized", { count = eq.data }))
    end
    local count = 0
    for _ in pairs(svc.active) do count = count + 1 end
    app.log:info(app:t("issue.started", { active = count, patrols = svc.patrols.source() }))

    local rpc = Rpc.new({
        resource = res, product = app.product, specs = Events, access = app.access, framework = app.framework,
        idem = core.idem, queue = core.queue, store = core.store,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        TriggerClientEvent = n.TriggerClientEvent, source = function() return app.env.source end,
        clock = n.GetGameTimer,
        log = function(level, key, params) app.log:write(level, app:t(key, params)) end,
    })

    local function byUnit(unit)
        for _, rt in pairs(g.engine.vehicles) do
            if rt.row.unit == unit then return rt end
        end
    end

    -- Kontekst: spilleren skal stå ved en terminal. Køen er stationen, så handlinger på samme station
    -- behandles én ad gangen.
    local function atTerminal(src)
        local station = svc.terminalAt(src)
        if not station then return Result.fail("forbidden", { details = { reason = "not_at_terminal" } }) end
        return Result.ok({ station = station })
    end
    local function stationKey(ctx) return "station:" .. ctx.station end

    local function view(src, station, extra)
        local out = { view = svc.view(src, station) }
        for k, v in pairs(extra or {}) do out[k] = v end
        return Result.ok(out)
    end

    local function onStation(req, fn)
        local rt = byUnit(req.data.unit)
        if not rt or rt.row.station ~= req.ctx.station then
            return Result.fail("not_found", { details = { reason = "unknown_vehicle" } })
        end
        local r = fn(rt)
        if not r.ok then return r end
        return view(req.src, req.ctx.station, { done = r.data })
    end

    rpc.handle(res .. ":sv:terminal:points", {
        context = function() return Result.ok({}) end,
        key = function() return "points" end,
        run = function()
            local points = {}
            for _, st in pairs(g.stations.all()) do
                for _, t in ipairs(st.terminals or {}) do points[#points + 1] = { x = t.x, y = t.y, z = t.z } end
            end
            return Result.ok({ points = points })
        end,
    })

    rpc.handle(res .. ":sv:terminal:open", {
        context = function(src) return atTerminal(src) end, key = stationKey,
        run = function(req) return view(req.src, req.ctx.station) end,
    })

    rpc.handle(res .. ":sv:vehicle:issue", {
        context = function(src) return atTerminal(src) end, key = stationKey,
        run = function(req) return onStation(req, function(rt) return svc.issue(req.src, rt) end) end,
    })

    rpc.handle(res .. ":sv:vehicle:return", {
        context = function(src) return atTerminal(src) end, key = stationKey,
        run = function(req)
            local fault, why = g.condition.cleanFault(req.data.faultKind, req.data.faultText)
            if why then return Result.fail("invalid_argument", { details = { reason = why } }) end
            return onStation(req, function(rt) return svc.returnVehicle(req.src, rt, fault) end)
        end,
    })

    rpc.handle(res .. ":sv:vehicle:clear", {
        context = function(src) return atTerminal(src) end, key = stationKey,
        run = function(req)
            return onStation(req, function(rt) return g.condition.clearFaults(svc.actor(req.src), rt) end)
        end,
    })

    rpc.handle(res .. ":sv:vehicle:service", {
        context = function(src) return atTerminal(src) end, key = stationKey,
        run = function(req)
            return onStation(req, function(rt) return g.condition.serviceDone(svc.actor(req.src), rt) end)
        end,
    })

    -- Værksted og bjærgning (F4).
    local function workshopAction(name, fn)
        rpc.handle(res .. ":sv:workshop:" .. name, {
            context = function(src) return atTerminal(src) end, key = stationKey,
            run = function(req)
                if not g.workshop then return Result.fail("unavailable") end
                return onStation(req, function(rt) return fn(req, rt) end)
            end,
        })
    end
    workshopAction("checkin", function(req, rt) return g.workshop.checkIn(svc.actor(req.src), rt, req.data.reason) end)
    workshopAction("repair", function(req, rt) return g.workshop.repair(req.src, svc.actor(req.src), rt) end)
    workshopAction("release", function(req, rt) return g.workshop.release(req.src, svc.actor(req.src), rt) end)
    workshopAction("tow", function(req, rt) return g.workshop.tow(svc.actor(req.src), rt) end)

    -- Udstyr og materiel (F5).
    local function equipmentAction(name, fn)
        rpc.handle(res .. ":sv:" .. name, {
            context = function(src) return atTerminal(src) end, key = stationKey,
            run = function(req)
                if not g.equipment then return Result.fail("unavailable") end
                return onStation(req, function(rt) return fn(req, svc.actor(req.src), rt) end)
            end,
        })
    end
    equipmentAction("equipment:install", function(req, a, rt) return g.equipment.install(a, rt, req.data.item) end)
    equipmentAction("equipment:remove", function(req, a, rt) return g.equipment.remove(a, rt, req.data.item) end)
    equipmentAction("equipment:fault", function(req, a, rt)
        return g.equipment.report(a, rt, req.data.item, req.data.text)
    end)
    equipmentAction("equipment:repair", function(req, a, rt) return g.equipment.repair(a, rt, req.data.item) end)
    equipmentAction("kit:count", function(req, a, rt) return g.equipment.count(a, rt, req.data.counts) end)
    equipmentAction("kit:refill", function(_, a, rt) return g.equipment.refill(a, rt) end)

    rpc.handle(res .. ":sv:access:grant", {
        context = function(src) return atTerminal(src) end, key = stationKey,
        permission = function(data) return data.kind == "tow" and "access.tow" or "access.mechanic" end,
        run = function(req)
            return onStation(req, function(rt) return svc.grantTemporary(req.src, rt, req.data.kind) end)
        end,
    })

    rpc.handle(res .. ":sv:vehicle:lock", {
        context = function(_, data)
            local entity = n.NetworkGetEntityFromNetworkId(data.netId)
            local rt = entity and entity ~= 0 and g.engine.byEntity(entity) or nil
            if not rt then return Result.fail("not_found", { details = { reason = "not_fleet" } }) end
            return Result.ok({ rt = rt, uid = rt.row.vehicle_uid })
        end,
        key = function(ctx) return "vehicle:" .. ctx.uid end,
        run = function(req) return svc.toggleLock(req.src, req.ctx.rt) end,
    })
end

return Net
