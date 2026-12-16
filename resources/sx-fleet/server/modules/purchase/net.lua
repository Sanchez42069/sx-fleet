-- Køb og salg på serveren (F7): portalens indkøbsside, købsordrer, levering, salg og flytning fra stamkortet.
-- Alle ændringer kører i køen "economy" sammen med økonomien. Rettighederne er handlinger i actions.lua.

local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Events = require("shared.events")
local Garage = require("server.modules.garage.init")
local RepoModule = require("server.modules.registry.repo")
local Registry = require("server.modules.registry.service")
local Equipment = require("server.modules.equipment.service")
local EconomyNet = require("server.modules.economy.net")
local Purchase = require("server.modules.purchase.service")

local Net = {}

Net.TICK_MS = 5000
Net.RIGHTS = { "purchase.view", "purchase.buy", "vehicle.sell", "vehicle.move", "admin.settings" }

---@param app table
function Net.start(app)
    local n, res, core, cfg = app.natives, app.resource, app.core, app.config
    local g = Garage.current
    if not g or g.disabled or not g.issue then return end
    local repo = RepoModule.new({ db = app.db, encode = n.json.encode, decode = n.json.decode })
    local log = function(level, key, params) app.log:write(level, app:t(key, params)) end
    local p = Purchase.new({ cfg = cfg, g = g, repo = repo, clock = core.clock, newId = core.newId, log = log,
        economy = function() return EconomyNet.current end })
    local loaded = p.load()
    if not loaded.ok then
        app.log:error(app:t("purchase.load_failed", { code = loaded.err and loaded.err.code or "?" }))
        return
    end
    Net.current = p

    local rpc = Rpc.new({
        resource = res, product = app.product, specs = Events, access = app.access, framework = app.framework,
        idem = core.idem, queue = core.queue, store = core.store,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        TriggerClientEvent = n.TriggerClientEvent, source = function() return app.env.source end,
        clock = n.GetGameTimer, log = log,
    })

    local function rights(src)
        local s = app.access.Summary(src, Net.RIGHTS, {})
        return s.ok and s.data or {}
    end

    -- Område (F11): brugeren ser og køber kun til stationer i sit område.
    local function scopeOf(src)
        local org = require("server.modules.org").current
        if not org then return { all = true, stations = {}, districts = {} }, nil end
        return org.scope(src), org
    end
    local function inScope(scope, stationId) return scope.all or scope.stations[stationId or ""] == true end
    local function outOfScope() return Result.fail("forbidden", { details = { reason = "out_of_scope" } }) end

    local function label(map, id)
        local x = map[id or ""]
        return x and x.label or id
    end

    -- Visning ---------------------------------------------------------------------------------------------------

    local function catalog()
        local deps = {}
        for id, d in pairs(cfg.Departments) do
            local cats = {}
            for _, cid in ipairs(d.categories) do
                local c = cfg.Categories[cid]
                if c then
                    local models = {}
                    for _, m in ipairs(c.models) do
                        if not Equipment.inCatalog(cfg, m) then goto skip end
                        local prof = Equipment.profile(cfg, m)
                        models[#models + 1] = { id = m, label = Equipment.label(cfg, m), price = prof.price or 0,
                            image = prof.image or "", equipment = p.equipmentFor(cid, m) }
                        ::skip::
                    end
                    cats[#cats + 1] = { id = cid, label = c.label, series = c.series, type = c.type,
                        models = models }
                end
            end
            deps[#deps + 1] = { id = id, label = d.label, order = d.order, categories = cats }
        end
        table.sort(deps, function(a, b)
            if a.order ~= b.order then return a.order < b.order end
            return a.id < b.id
        end)
        return deps
    end

    local function stations(scope)
        local e = EconomyNet.current
        local counters = repo.unitSeries()
        counters = counters.ok and counters.data or {}
        local list = {}
        for id, st in pairs(g.stations.all()) do
            if not inScope(scope, id) then goto next end
            local d = p.districtOf(id)
            local item = { id = id, label = st.label, district = d and { number = d.number, label = d.label,
                active = d.active } or nil }
            if e and e.settings.enabled then
                local acc = e.account(e.payerFor(id))
                if acc then item.account = { id = acc.id, label = acc.label, disposable = e.disposable(acc) } end
            end
            if d and not p.problem then
                item.next, item.slots = {}, {}
                for cid, c in pairs(cfg.Categories) do
                    local key = "unit:" .. (c.series == "" and ("#" .. cid) or c.series)
                    if cfg.Numbering.PerDistrict then key = key .. ":" .. d.number end
                    item.next[cid] = Registry.formatUnit(cfg.Numbering.Format, c.series, d.number,
                        counters[key] or 1, c.digits)
                    -- Til vejledende vognnumre for flere køretøjer i en samlet bestilling (F7b).
                    item.slots[cid] = { key = key, n = counters[key] or 1, series = c.series, digits = c.digits or 2,
                        district = d.number }
                end
            end
            list[#list + 1] = item
            ::next::
        end
        table.sort(list, function(a, b) return a.label < b.label end)
        return list
    end

    local function orders(scope)
        local out = {}
        for _, o in pairs(p.orders) do
            if not inScope(scope, o.station) then goto next end
            local cat = cfg.Categories[o.category] or {}
            local eq = {}
            for _, id in ipairs(o.equipment or {}) do eq[#eq + 1] = label(cfg.Equipment, id) end
            out[#out + 1] = { id = o.order_id, no = tonumber(o.order_no), state = o.state, reason = o.wait_reason,
                batch = tonumber(o.batch_no) or tonumber(o.order_no), account = o.account_id,
                model = Equipment.label(cfg, o.model), category = cat.label or o.category,
                station = label(g.stations.all(), o.station), equipment = eq, price = tonumber(o.price),
                unit = o.unit, readyAt = tonumber(o.ready_at), at = tonumber(o.created_at), name = o.ordered_name }
            ::next::
        end
        table.sort(out, function(a, b) return a.no > b.no end)
        while #out > 200 do out[#out] = nil end
        return out
    end

    local function districts()
        local list = {}
        for _, d in pairs(cfg.Districts) do
            list[#list + 1] = { number = d.number, label = d.label, active = d.active ~= false }
        end
        table.sort(list, function(a, b) return a.number < b.number end)
        return list
    end

    local function view(src)
        local e = EconomyNet.current
        local scope = scopeOf(src)
        return { departments = catalog(), stations = stations(scope), orders = orders(scope), problem = p.problem,
            economy = e ~= nil and e.settings.enabled == true, delivery = cfg.Purchase.DeliveryMinutes,
            format = cfg.Numbering.Format, maxPerOrder = cfg.Purchase.MaxPerOrder,
            perDistrict = cfg.Numbering.PerDistrict, rights = rights(src),
            districts = districts(), saleShare = cfg.Purchase.SaleShare, now = core.clock() }
    end

    local function handle(name, run)
        rpc.handle(res .. ":sv:" .. name, {
            context = function() return Result.ok({}) end,
            key = function() return "economy" end,
            run = run,
        })
    end

    handle("purchase:view", function(req) return Result.ok({ purchase = view(req.src) }) end)

    handle("purchase:buy", function(req)
        local d = req.data
        local lines = d.lines
        if lines then
            for _, l in ipairs(lines) do
                local list = {}
                for id in tostring(l.options or ""):gmatch("[^,%s]+") do list[#list + 1] = id end
                l.options = list
            end
        else
            lines = { { department = d.department, category = d.category, model = d.model, station = d.station,
                options = d.options, qty = 1 } }
        end
        local scope = scopeOf(req.src)
        for _, l in ipairs(lines) do
            if not inScope(scope, l.station) then return outOfScope() end
        end
        local r = p.order(g.issue.actor(req.src), lines)
        if not r.ok then return r end
        p.deliverDue()
        return Result.ok({ purchase = view(req.src), order = r.data.order, batch = r.data.batch,
            count = r.data.count })
    end)

    handle("purchase:cancel", function(req)
        local actor = g.issue.actor(req.src)
        local scope = scopeOf(req.src)
        for _, o in pairs(p.orders) do
            if (req.data.batch and (tonumber(o.batch_no) or tonumber(o.order_no)) == req.data.batch)
                or (req.data.order and o.order_id == req.data.order) then
                if not inScope(scope, o.station) then return outOfScope() end
            end
        end
        local r
        if req.data.batch then
            r = p.cancelBatch(actor, req.data.batch)
        else
            r = p.cancel(actor, req.data.order)
        end
        if not r.ok then return r end
        local d = type(r.data) == "table" and r.data or { cancelled = 1, skipped = 0 }
        return Result.ok({ purchase = view(req.src), cancelled = d.cancelled, skipped = d.skipped })
    end)

    local function vehicleInScope(src, uid, target)
        local scope = scopeOf(src)
        local rt = g.engine.vehicles[uid or ""]
        if rt and not inScope(scope, rt.row.station) then return false end
        if target and not inScope(scope, target) then return false end
        return true
    end

    handle("vehicle:sell", function(req)
        if not vehicleInScope(req.src, req.data.uid) then return outOfScope() end
        local r = p.sell(g.issue.actor(req.src), req.data.uid, math.tointeger(req.data.price))
        if not r then return Result.fail("internal") end
        if not r.ok then return r end
        local d = r.data or {}
        return Result.ok({ unit = d.unit, unknown = d.unknown })
    end)

    handle("vehicle:move", function(req)
        if not vehicleInScope(req.src, req.data.uid, req.data.station) then return outOfScope() end
        local r = p.move(g.issue.actor(req.src), req.data.uid, req.data.station)
        if not r then return Result.fail("internal") end
        if not r.ok then return r end
        return Result.ok({ unit = (r.data or {}).unit })
    end)

    -- Levering: klar ordrer leveres, når der er en ledig plads og krog.
    n.CreateThread(function()
        while true do
            n.Wait(Net.TICK_MS)
            core.queue.push("economy", function() p.deliverDue() end)
        end
    end)
end

return Net
