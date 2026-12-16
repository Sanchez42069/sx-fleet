-- Portalen på serveren (F0): adgangskontrol, før brugerfladen åbnes. Klienten får kun afgørelser til visning.
-- Serveren kontrollerer igen ved hver handling i de senere faser.
local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Events = require("shared.events")
local Garage = require("server.modules.garage.init")
local Equipment = require("server.modules.equipment.service")
local EconomyNet = require("server.modules.economy.net")
local PurchaseNet = require("server.modules.purchase.net")

local Portal = {}

-- Handlinger, hvis afgørelse sendes til portalen (kun visning af menupunkter).
Portal.VISIBLE = { "portal.open", "admin.status", "admin.settings", "fleet.view", "issue.revoke", "economy.view",
    "purchase.view", "vehicle.sell", "vehicle.move" }

---@param app table
function Portal.start(app)
    local n, core, access = app.natives, app.core, app.access
    local rpc = Rpc.new({
        resource = app.resource, product = app.product, specs = Events, access = access,
        framework = app.framework, idem = core.idem, queue = core.queue, store = core.store,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        TriggerClientEvent = n.TriggerClientEvent, source = function() return app.env.source end,
        clock = n.GetGameTimer,
        log = function(level, key, params) app.log:write(level, app:t(key, params)) end,
    })
    Portal.rpc = rpc

    rpc.handle(app.resource .. ":sv:portal:open", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function(req)
            local s = access.Summary(req.src, Portal.VISIBLE, {})
            return Result.ok({ actions = s.ok and s.data or {}, equipment = app.config.Modules.Equipment == true })
        end,
    })

    -- Køretøjer og katalog (F5, kun visning) ------------------------------------------------------------------
    local function garage()
        local g = Garage.current
        if not g or g.disabled or not g.issue then return nil end
        return g
    end

    local repo = require("server.modules.registry.repo").new({ db = app.db, encode = n.json.encode,
        decode = n.json.decode })

    -- Område (F11): kun køretøjer, hvis station ligger i brugerens område.
    local function scopeOf(src)
        local org = require("server.modules.org").current
        if not org then return { all = true, stations = {} } end
        return org.scope(src)
    end

    local function vehicleList(g, src)
        local cfg, list = app.config, {}
        local scope = scopeOf(src)
        -- Monteret udstyr og købspris (F7) til stamkortet.
        local installed, prices = {}, {}
        local eq = repo.equipmentAll()
        for _, x in ipairs(eq.ok and eq.data or {}) do
            if (x.installed == true or tonumber(x.installed) == 1) and cfg.Equipment[x.item] then
                installed[x.vehicle_uid] = installed[x.vehicle_uid] or {}
                table.insert(installed[x.vehicle_uid], cfg.Equipment[x.item].label)
            end
        end
        for _, l in pairs(installed) do table.sort(l) end
        local pr = repo.deliveredPrices()
        for _, x in ipairs(pr.ok and pr.data or {}) do prices[x.vehicle_uid] = tonumber(x.price) end
        for _, rt in pairs(g.engine.vehicles) do
            local r = rt.row
            if r.archived_at == nil and (scope.all or scope.stations[r.station or ""]) then
                local st = r.station and g.stations.get(r.station)
                local issue = g.issue.active[r.vehicle_uid]
                local cat = cfg.Categories[r.category or ""]
                local item = { uid = r.vehicle_uid, unit = r.unit, vin = r.vin, plate = r.plate,
                    model = Equipment.label(cfg, r.model), stationId = r.station, radio = r.radio_id,
                    category = cat and cat.label or r.category, station = st and st.label or r.station,
                    space = r.space, place = r.car_state or "space", status = g.issue.statusOf(rt, nil),
                    holder = issue and issue.holder_name, physical = r.physical,
                    fuel = (g.engine.bestCondition(rt) or {}).fuel,
                    odometerKm = math.floor((r.odometer_m or 0) / 100) / 10 }
                if g.equipment then
                    for k, v in pairs(g.equipment.view(rt)) do item[k] = v end
                end
                local pur = PurchaseNet.current
                local d = pur and r.station and pur.districtOf(r.station)
                item.district = d and d.label or nil
                local acc = EconomyNet.current and r.funding_account and EconomyNet.current.account(r.funding_account)
                item.funding = acc and acc.label or nil
                item.installed = installed[r.vehicle_uid]
                item.price = prices[r.vehicle_uid]
                list[#list + 1] = item
            end
        end
        table.sort(list, function(a, b) return a.unit < b.unit end)
        return list
    end

    rpc.handle(app.resource .. ":sv:portal:vehicles", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function(req)
            local g = garage()
            if not g then return Result.fail("unavailable") end
            return Result.ok({ vehicles = vehicleList(g, req.src) })
        end,
    })

    rpc.handle(app.resource .. ":sv:portal:revoke", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function(req)
            local g = garage()
            if not g then return Result.fail("unavailable") end
            local rt
            for _, x in pairs(g.engine.vehicles) do
                if x.row.unit == req.data.unit then rt = x end
            end
            if not rt then return Result.fail("not_found", { details = { reason = "unknown_vehicle" } }) end
            local scope = scopeOf(req.src)
            if not (scope.all or scope.stations[rt.row.station or ""]) then
                return Result.fail("forbidden", { details = { reason = "out_of_scope" } })
            end
            local r = g.issue.revokeKey(g.issue.actor(req.src), rt)
            if not r.ok then return r end
            return Result.ok({ vehicles = vehicleList(g, req.src) })
        end,
    })

    rpc.handle(app.resource .. ":sv:portal:catalog", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function()
            local cfg = app.config
            if not cfg.Modules.Equipment then return Result.fail("unavailable") end
            local function labelled(map)
                local out = {}
                for id, e in pairs(map or {}) do out[#out + 1] = { id = id, label = e.label } end
                table.sort(out, function(a, b) return a.label < b.label end)
                return out
            end
            local counts, g = {}, garage()
            if g then
                for _, rt in pairs(g.engine.vehicles) do
                    if rt.row.archived_at == nil then
                        local m = (rt.row.model or ""):lower()
                        counts[m] = (counts[m] or 0) + 1
                    end
                end
            end
            local models, seen = {}, {}
            local function add(name, category)
                local key = name:lower()
                if not seen[key] then
                    local own = false
                    for k in pairs(Equipment.models(cfg)) do
                        if k:lower() == key then own = true end
                    end
                    seen[key] = { model = name, categories = {}, vehicles = counts[key] or 0,
                        profile = own and name or "default" }
                    models[#models + 1] = seen[key]
                end
                if category then table.insert(seen[key].categories, category) end
            end
            for _, c in pairs(cfg.Categories) do
                for _, m in ipairs(c.models) do add(m, c.label) end
            end
            for name in pairs(Equipment.models(cfg)) do
                if name ~= "default" then add(name) end
            end
            table.sort(models, function(a, b) return a.model:lower() < b.model:lower() end)
            for _, m in ipairs(models) do table.sort(m.categories) end
            local profiles = {}
            for _, name in ipairs({ "default" }) do profiles[#profiles + 1] = name end
            for name in pairs(Equipment.models(cfg)) do
                if name ~= "default" then profiles[#profiles + 1] = name end
            end
            local out = {}
            for _, name in ipairs(profiles) do
                local p = Equipment.profile(cfg, name)
                local eq, kit = {}, {}
                for id, fit in pairs(p.equipment or {}) do
                    if fit.mode ~= "none" and (cfg.Equipment or {})[id] then
                        eq[#eq + 1] = { id = id, mode = fit.mode, required = fit.required }
                    end
                end
                for id, qty in pairs(p.kit or {}) do
                    if qty > 0 and (cfg.Kit or {})[id] then kit[#kit + 1] = { id = id, quantity = qty } end
                end
                out[name] = { equipment = eq, kit = kit }
            end
            return Result.ok({ catalog = { equipment = labelled(cfg.Equipment), kit = labelled(cfg.Kit),
                models = models, profiles = out } })
        end,
    })
end

return Portal
