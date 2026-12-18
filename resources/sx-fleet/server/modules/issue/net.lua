-- Net-anmodninger for nøgleskab, ved bilen, værksted, bjærgning og lås (F2-F5b). Samme kontrakt som resten af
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
    local eq = { ok = true, data = 0 }
    if app.config.Modules.Equipment then
        g.equipment = Equipment.new(app, g)
        eq = g.equipment.load()
    end
    if not eq.ok then
        app.log:error(app:t("issue.load_failed", { code = eq.err.code }))
        g.equipment = nil
    elseif eq.data > 0 then
        app.log:info(app:t("equipment.initialized", { count = eq.data }))
    end
    if app.config.Modules.Equipment and n.GetResourceState("ox_target") ~= "started" then
        app.log:info(app:t("target.missing"))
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

    -- Nøgleskabet (F5b) --------------------------------------------------------------------------------
    -- Kontekst: spilleren står ved stationens skab. Køen er stationen, så handlinger i samme skab behandles én ad
    -- gangen.
    local function atCabinet(src)
        local station = svc.cabinetAt(src)
        if not station then return Result.fail("forbidden", { details = { reason = "not_at_cabinet" } }) end
        return Result.ok({ station = station })
    end
    local function stationKey(ctx) return "station:" .. ctx.station end

    local function cabinet(req, r)
        if r and not r.ok then return r end
        return Result.ok({ cabinet = svc.cabinetView(req.src, req.ctx.station), done = r and r.data or nil })
    end

    rpc.handle(res .. ":sv:cabinet:open", {
        context = atCabinet, key = stationKey,
        run = function(req) return cabinet(req) end,
    })
    rpc.handle(res .. ":sv:cabinet:take", {
        context = atCabinet, key = stationKey,
        run = function(req) return cabinet(req, svc.takeKey(req.src, req.ctx.station, req.data.hook)) end,
    })
    rpc.handle(res .. ":sv:cabinet:return", {
        context = atCabinet, key = stationKey,
        run = function(req) return cabinet(req, svc.returnKey(req.src, req.ctx.station, req.data.hook)) end,
    })
    rpc.handle(res .. ":sv:cabinet:move", {
        context = atCabinet, key = stationKey,
        run = function(req)
            return cabinet(req, svc.moveKey(req.src, req.ctx.station, req.data.from, req.data.to))
        end,
    })

    -- Automatisk parkering: hvert sekund.
    n.CreateThread(function()
        while not g.stopped do
            n.Wait(1000)
            local ok, err = pcall(svc.parkingTick)
            if not ok then app.log:error(app:t("issue.parking_failed", { error = tostring(err) })) end
        end
    end)

    -- Ved bilen og værkstedet via ox_target (F5 og F5b) ---------------------------------------------------
    -- Spilleren skal stå ved bilen. Værkstedshandlingerne kræver desuden, at bilen står i et værkstedsområde.
    local TARGET_CAN = { "vehicle.fault.report", "equipment.report", "equipment.install", "vehicle.repair",
        "vehicle.release", "vehicle.fault.clear", "vehicle.service", "vehicle.tow" }

    local function coordsOf(entity)
        local c = n.GetEntityCoords(entity)
        return tonumber(c.x) or 0, tonumber(c.y) or 0, tonumber(c.z) or 0
    end

    local function atVehicle(src, data)
        local entity = n.NetworkGetEntityFromNetworkId(data.netId)
        local rt = entity and entity ~= 0 and g.engine.byEntity(entity) or nil
        if not rt then return Result.fail("not_found", { details = { reason = "not_fleet" } }) end
        local ped = n.GetPlayerPed(src)
        if not ped or ped == 0 then return Result.fail("forbidden", { details = { reason = "too_far" } }) end
        local vx, vy, vz = coordsOf(entity)
        local px, py, pz = coordsOf(ped)
        local dx, dy, dz = vx - px, vy - py, vz - pz
        local reach = app.config.Target.Distance + 2.0 -- bilens længde: spilleren står ved en ende af den
        if dx * dx + dy * dy + dz * dz > reach * reach then
            return Result.fail("forbidden", { details = { reason = "too_far" } })
        end
        return Result.ok({ rt = rt, uid = rt.row.vehicle_uid, workshop = g.stations.workshopAt(vx, vy, vz) })
    end
    local function vehicleKey(ctx) return "vehicle:" .. ctx.uid end

    local function panel(src, rt, mode, workshop, done)
        local can = app.access.Summary(src, TARGET_CAN, {})
        local r = rt.row
        local p = { unit = r.unit, model = r.model, plate = r.plate, mode = mode, workshop = workshop ~= nil,
            issued = svc.active[r.vehicle_uid] ~= nil, can = can.ok and can.data or {},
            profile = app.config.Profile, availability = r.availability }
        for k, v in pairs(g.condition.view(rt)) do p[k] = v end
        if g.workshop then
            for k, v in pairs(g.workshop.view(rt)) do p[k] = v end
        end
        if g.equipment then
            for k, v in pairs(g.equipment.view(rt)) do p[k] = v end
        end
        return Result.ok({ panel = p, done = done })
    end

    local function needWorkshop(ctx)
        if not ctx.workshop then
            return Result.fail("invalid_argument", { details = { reason = "outside_workshop" } })
        end
    end

    rpc.handle(res .. ":sv:target:info", {
        context = function() return Result.ok({}) end,
        key = function() return "target" end,
        run = function(req)
            local zones, cabinets, computers = {}, {}, {}
            for id, st in pairs(g.stations.all()) do
                for _, c in ipairs(st.computers or {}) do computers[#computers + 1] = { x = c.x, y = c.y, z = c.z } end
                for _, w in ipairs(st.workshops or {}) do
                    zones[#zones + 1] = { x = w.x, y = w.y, z = w.z, radius = w.radius }
                end
                local c = g.stations.cabinet(id)
                if c then
                    cabinets[#cabinets + 1] = { x = c.x, y = c.y, z = c.z, h = c.h or 0,
                        prop = c.mode == "object" and c.prop or nil }
                end
            end
            local can = app.access.Summary(req.src, TARGET_CAN, {})
            return Result.ok({ equipment = g.equipment ~= nil, workshops = zones, cabinets = cabinets,
                computers = computers, can = can.ok and can.data or {} })
        end,
    })

    rpc.handle(res .. ":sv:vehicle:panel", {
        context = atVehicle, key = vehicleKey,
        permission = function(data) return data.mode == "workshop" and "vehicle.repair" or "vehicle.fault.report" end,
        run = function(req)
            if req.data.mode == "workshop" then
                local bad = needWorkshop(req.ctx)
                if bad then return bad end
            end
            return panel(req.src, req.ctx.rt, req.data.mode, req.ctx.workshop)
        end,
    })

    local function vehicleAction(name, mode, fn)
        rpc.handle(res .. ":sv:" .. name, {
            context = atVehicle, key = vehicleKey,
            run = function(req)
                if mode == "workshop" then
                    local bad = needWorkshop(req.ctx)
                    if bad then return bad end
                end
                local r = fn(req, svc.actor(req.src), req.ctx.rt)
                if not r.ok then return r end
                return panel(req.src, req.ctx.rt, mode, req.ctx.workshop, r.data)
            end,
        })
    end
    local function equipment(fn)
        return function(req, a, rt)
            if not g.equipment then return Result.fail("unavailable") end
            return fn(req, a, rt)
        end
    end
    local function workshop(fn)
        return function(req, a, rt)
            if not g.workshop then return Result.fail("unavailable") end
            return fn(req, a, rt)
        end
    end

    -- Ved bilen: fejl på bilen (kan køre / kan ikke køre) og på udstyr.
    vehicleAction("vehicle:fault", "check", function(req, a, rt)
        local kind = req.data.blocking and "blocking" or "normal"
        local fault = { kind = kind, text = (req.data.text and req.data.text ~= "") and req.data.text
            or app:t(kind == "blocking" and "issue.fault_blocking" or "issue.fault_normal") }
        local issue = svc.issueOf(rt)
        local statements, after = g.condition.faultStatements(rt, issue and issue.issue_id or nil, a, fault)
        local t = g.registry.repo.transaction(statements)
        if not t.ok then return Result.fail("conflict", { details = { reason = "conflict_db" } }) end
        after()
        return Result.ok({ unit = rt.row.unit })
    end)
    vehicleAction("equipment:fault", "check", equipment(function(req, a, rt)
        return g.equipment.report(a, rt, req.data.item, req.data.text)
    end))

    -- Værkstedet (bilen står i værkstedsområdet).
    vehicleAction("workshop:repair", "workshop", workshop(function(req, a, rt)
        return g.workshop.repair(req.src, a, rt)
    end))
    vehicleAction("workshop:release", "workshop", workshop(function(req, a, rt)
        return g.workshop.release(req.src, a, rt)
    end))
    vehicleAction("vehicle:clear", "workshop", function(_, a, rt) return g.condition.clearFaults(a, rt) end)
    vehicleAction("vehicle:service", "workshop", function(_, a, rt) return g.condition.serviceDone(a, rt) end)
    vehicleAction("equipment:install", "workshop", equipment(function(req, a, rt)
        return g.equipment.install(a, rt, req.data.item)
    end))
    vehicleAction("equipment:remove", "workshop", equipment(function(req, a, rt)
        return g.equipment.remove(a, rt, req.data.item)
    end))
    vehicleAction("equipment:repair", "workshop", equipment(function(req, a, rt)
        return g.equipment.repair(a, rt, req.data.item)
    end))

    -- Bjærgning: target på bilen hvor som helst.
    rpc.handle(res .. ":sv:vehicle:tow", {
        context = atVehicle, key = vehicleKey,
        run = function(req)
            if not g.workshop then return Result.fail("unavailable") end
            local r = g.workshop.tow(svc.actor(req.src), req.ctx.rt)
            if not r.ok then return r end
            return Result.ok({ done = r.data })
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
