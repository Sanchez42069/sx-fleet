-- Køb og salg (F7, ADR-0014): katalog, afdelinger, købsordrer, levering, salg og flytning mellem stationer.
--
-- Køb: afdeling → køretøj → kompatibelt udstyr → modtagende station (indkøbsstedet bestemmer politikredsen).
-- Beløbet reserveres på kontoen fra F6 sammen med ordren. Når ordren er klar, betales reservationen, og
-- køretøjet registreres (vognnummer, plade, Radio ID og udstyr), får en ledig, kompatibel plads og en krog i
-- nøgleskabet i én transaktion. Er der ingen ledig plads eller krog, venter ordren. Vognnummeret i portalen er
-- vejledende: det endelige nummer tildeles ved registreringen.
--
-- Alt kører i køen "economy" (én ad gangen), fordi betalingen går gennem økonomien.

local Result = require("packages.bridge.core.server.result")
local Equipment = require("server.modules.equipment.service")
local Registry = require("server.modules.registry.service")
local EconomyService = require("server.modules.economy.service")

local Purchase = {}

local function fail(code, reason, extra)
    local details = { reason = reason }
    for k, v in pairs(extra or {}) do details[k] = v end
    return Result.fail(code, { details = details })
end

local function sortedKeys(t)
    local out = {}
    for k in pairs(t or {}) do out[#out + 1] = k end
    table.sort(out)
    return out
end

---opts: cfg, g (Garage.current), repo, clock, newId, economy() (F6-tjenesten eller nil), log(level, key, params)
function Purchase.new(opts)
    local cfg, g, repo, clock, newId = opts.cfg, opts.g, opts.repo, opts.clock, opts.newId
    local log = opts.log or function(_, _, _) end
    local p = { orders = {}, nextNo = 1, problem = nil }

    local function eco()
        local e = opts.economy and opts.economy()
        if e and e.settings and e.settings.enabled then return e end
        return nil
    end

    -- Opslag --------------------------------------------------------------------------------------------------

    local function modelOf(cat, model)
        for _, m in ipairs(cat.models or {}) do
            if type(model) == "string" and m:lower() == model:lower() and Equipment.inCatalog(cfg, m) then
                return m
            end
        end
        return nil
    end

    ---Stationens politikreds: nøglen, navnet eller nummeret i Districts matcher stationens district.
    function p.districtOf(stationId)
        local st = g.stations.get(stationId)
        if not st or not st.district or st.district == "" then return nil end
        local want = EconomyService.slug(st.district)
        for _, key in ipairs(sortedKeys(cfg.Districts)) do
            local d = cfg.Districts[key]
            if key == want or EconomyService.slug(d.label) == want or d.number == st.district then
                return { key = key, number = d.number, label = d.label, active = d.active ~= false }
            end
        end
        return nil
    end

    ---Udstyret ved køb: kategoriens regel og modellens kompatibilitet. state: fixed, standard eller option.
    function p.equipmentFor(catId, model)
        local cat = cfg.Categories[catId]
        local fits = Equipment.profile(cfg, model).equipment or {}
        local out = {}
        for _, id in ipairs(sortedKeys(cfg.Equipment)) do
            local fit = fits[id]
            local rule = cat and (cat.equipment or {})[id]
            local state
            if fit and fit.mode == "fixed" then
                state = "fixed"
            elseif fit and fit.mode == "retrofit" and (rule == "standard" or rule == "option") then
                state = rule
            end
            if state and (rule or fit.mode == "fixed") then
                out[#out + 1] = { id = id, label = cfg.Equipment[id].label, price = cfg.Equipment[id].price or 0,
                    state = state }
            end
        end
        return out
    end

    local function priceOf(catId, model, options)
        local base = Equipment.profile(cfg, model).price or 0
        local total = base
        for _, e in ipairs(p.equipmentFor(catId, model)) do
            if e.state == "option" and options[e.id] then total = total + e.price end
        end
        return base, total
    end

    ---Ledig plads til kategorien. Helikoptere og både kræver en plads, der udtrykkeligt er til kategorien.
    function p.freeSpace(stationId, catId)
        local st = g.stations.get(stationId)
        local cat = cfg.Categories[catId] or {}
        local strict = cat.type == "heli" or cat.type == "boat"
        for _, sp in ipairs(st and st.spaces or {}) do
            local ok = g.stations.spaceAllows(sp, catId)
            if ok and strict and not (sp.categories and #sp.categories > 0) then ok = false end
            if ok and not g.issue.spaceTaken(stationId, sp.id) then return sp.id end
        end
        return nil
    end

    ---Første krog i nøgleskabet, som ingen af stationens køretøjer bruger (også udleverede, så de kan afleveres).
    function p.freeHook(stationId)
        local c = g.stations.cabinet(stationId)
        if not c then return nil end
        local used = {}
        for _, rt in pairs(g.engine.vehicles) do
            local r = rt.row
            if r.archived_at == nil and (r.cab_station or r.station) == stationId and r.cab_hook then
                used[math.tointeger(tonumber(r.cab_hook)) or -1] = true
            end
        end
        for h = 1, c.hooks or 0 do
            if not used[h] then return h end
        end
        return nil
    end

    -- Indlæsning ----------------------------------------------------------------------------------------------

    function p.load()
        p.problem = Registry.numberingProblem(cfg)
        if p.problem then log("error", "purchase.numbering_invalid", { reason = p.problem }) end
        -- Opsætning, der ikke kan bruges: advarsel i konsollen ved start.
        for _, dk in ipairs(sortedKeys(cfg.Departments)) do
            for _, cid in ipairs(cfg.Departments[dk].categories) do
                if not cfg.Categories[cid] then
                    log("warn", "purchase.unknown_category", { department = dk, category = cid })
                end
            end
        end
        local noPrice = {}
        for _, cid in ipairs(sortedKeys(cfg.Categories)) do
            for _, m in ipairs(cfg.Categories[cid].models) do
                if Equipment.inCatalog(cfg, m) and (Equipment.profile(cfg, m).price or 0) <= 0 then
                    noPrice[#noPrice + 1] = m
                end
            end
        end
        if #noPrice > 0 then log("warn", "purchase.no_price", { models = table.concat(noPrice, ", ") }) end
        local n = repo.orderMaxNo()
        if not n.ok then return n end
        p.nextNo = n.data + 1
        local q = repo.orders(math.max(0, n.data - 50))
        if not q.ok then return q end
        p.orders = {}
        for _, r in ipairs(q.data) do p.orders[r.order_id] = r end
        -- Radio ID til køretøjer fra før F7 (én gang). Vognnummer og plade ændres ikke.
        local missing = repo.withoutRadio()
        if missing.ok and #missing.data > 0 then
            local now, statements = clock(), {}
            local pc = cfg.Purchase
            for _, r in ipairs(missing.data) do
                local s = repo.seriesNext("radio", now)
                if not s.ok then return s end
                local value = pc.RadioFirst + s.data - 1
                if value > pc.RadioLast then break end
                local t = repo.transaction({ repo.seriesBumpStatement("radio", s.data, now),
                    repo.setRadioStatement(r.vehicle_uid, tostring(value), now) })
                if not t.ok then return t end
                statements[#statements + 1] = r.vehicle_uid
                local rt = g.engine.vehicles[r.vehicle_uid]
                if rt then rt.row.radio_id = tostring(value) end
            end
            log("info", "purchase.radio_assigned", { count = #statements })
        end
        return Result.ok(true)
    end

    -- Køb -----------------------------------------------------------------------------------------------------

    ---a: { department, category, model, station, options = { id, ... } }
    function p.buy(actor, a)
        if p.problem then return fail("conflict", "numbering_invalid", { problem = p.problem }) end
        local dep = cfg.Departments[a.department or ""]
        if not dep then return fail("invalid_argument", "unknown_department") end
        local inDep = false
        for _, c in ipairs(dep.categories) do
            if c == a.category then inDep = true end
        end
        local cat = cfg.Categories[a.category or ""]
        if not inDep or not cat then return fail("invalid_argument", "category_not_in_department") end
        local model = modelOf(cat, a.model)
        if not model then return fail("invalid_argument", "model_not_allowed") end
        local st = g.stations.get(a.station or "")
        if not st then return fail("invalid_argument", "unknown_station") end
        local district = p.districtOf(a.station)
        if not district then return fail("conflict", "station_without_district", { station = st.label }) end
        if not district.active then return fail("conflict", "district_inactive", { district = district.label }) end
        local options, optionList = {}, {}
        local allowed = {}
        for _, e in ipairs(p.equipmentFor(a.category, model)) do allowed[e.id] = e.state end
        for _, id in ipairs(a.options or {}) do
            if allowed[id] ~= "option" then return fail("invalid_argument", "equipment_not_allowed", { item = id }) end
            if not options[id] then
                options[id] = true
                optionList[#optionList + 1] = id
            end
        end
        table.sort(optionList)
        local _, total = priceOf(a.category, model, options)
        local now = clock()
        local order = { id = newId(), no = p.nextNo, department = a.department, category = a.category,
            model = model, station = a.station, district = district.number, equipment = optionList, price = total,
            by = actor.charId, name = actor.name, at = now,
            readyAt = now + (cfg.Purchase.DeliveryMinutes or 0) * 60000 }
        local e = eco()
        local r
        -- En model uden pris kan ikke købes, når økonomien er slået til (fund i F7: køb til 0 kr).
        if e and total <= 0 then return fail("conflict", "model_without_price") end
        if e and total > 0 then
            local payer = e.payerFor(a.station)
            if not payer then return fail("conflict", "no_account") end
            order.account = payer
            order.payment = true
        end
        -- Reservationen og ordren skrives i samme transaktion. Betalingen har ordrens id.
        if order.payment then
            ---@cast e -nil
            r = e.reserve(actor, { account = order.account, amount = total, kind = "purchase",
                text = Equipment.label(cfg, model), refType = "order", refId = order.id, paymentId = order.id,
                extra = { repo.orderInsertStatement({ id = order.id, no = order.no, department = order.department,
                    category = order.category, model = model, station = order.station, district = order.district,
                    equipment = optionList, price = total, account = order.account, payment = order.id,
                    by = order.by, name = order.name, readyAt = order.readyAt, at = now }) } })
            if not r.ok then return r end
        else
            r = repo.transaction({ repo.orderInsertStatement({ id = order.id, no = order.no,
                department = order.department, category = order.category, model = model, station = order.station,
                district = order.district, equipment = optionList, price = total, by = order.by, name = order.name,
                readyAt = order.readyAt, at = now }) })
            if not r.ok then return r end
        end
        p.nextNo = p.nextNo + 1
        p.orders[order.id] = { order_id = order.id, order_no = order.no, state = "preparing",
            department = order.department, category = order.category, model = model, station = order.station,
            district = order.district, equipment = optionList, price = total, account_id = order.account,
            payment_id = order.payment and order.id or nil, ordered_by = order.by, ordered_name = order.name,
            ready_at = order.readyAt, created_at = now, updated_at = now }
        log("info", "purchase.ordered", { no = order.no, model = Equipment.label(cfg, model), station = st.label,
            name = actor.name or "?", price = total })
        return Result.ok({ order = order.id })
    end

    local function setState(o, to, extra)
        local now = clock()
        local t = repo.transaction({ repo.orderStateStatement(o.order_id, o.state, to, now, extra) })
        if t.ok then
            o.state, o.wait_reason, o.updated_at = to, extra and extra.reason, now
        end
        return t
    end

    ---Annullerer en ordre, der ikke er leveret. Reservationen frigives i samme transaktion.
    function p.cancel(actor, orderId)
        local o = p.orders[orderId]
        if not o or (o.state ~= "preparing" and o.state ~= "waiting") then return fail("conflict", "order_state") end
        local economy = o.payment_id and eco() or nil
        if o.payment_id and not economy then return fail("unavailable", "economy_off") end
        local now = clock()
        local st = repo.orderStateStatement(o.order_id, o.state, "cancelled", now, { reason = "cancelled" })
        local r
        local state = economy and economy.paymentState(o.payment_id)
        if state == "reserved" then
            ---@cast economy -nil
            r = economy.release(actor, o.payment_id, "cancelled", { st })
        elseif state == "pending" or state == "unknown" then
            return fail("conflict", "awaiting_reconciliation")
        else
            r = repo.transaction({ st })
        end
        if not r.ok then return r end
        o.state, o.wait_reason, o.updated_at = "cancelled", "cancelled", now
        return Result.ok(true)
    end

    -- Levering ------------------------------------------------------------------------------------------------

    local function deliverOne(o, now)
        local economy = eco()
        local paid = false
        if o.payment_id then
            local state = economy and economy.paymentState(o.payment_id) or nil
            if state == nil and not economy then
                -- Økonomien er slået fra eller utilgængelig: vent.
                return
            end
            if state == "pending" or state == "unknown" then return end
            if state == "failed" or state == "released" then
                setState(o, "failed", { reason = "payment" })
                return
            end
            paid = state == "done"
        end
        local space = p.freeSpace(o.station, o.category)
        local hook = space and p.freeHook(o.station)
        if not space or not hook then
            local reason = not space and "no_space" or "no_hook"
            if o.state ~= "waiting" or o.wait_reason ~= reason then setState(o, "waiting", { reason = reason }) end
            return
        end
        local actor = { type = "system", name = o.ordered_name }
        local installs = {}
        for _, e2 in ipairs(p.equipmentFor(o.category, o.model)) do
            if e2.state == "standard" then installs[e2.id] = true end
        end
        for _, id in ipairs(o.equipment or {}) do installs[id] = true end
        local prep = g.registry.prepare({ category = o.category, model = o.model, station = o.station, space = space,
            district = o.district, installs = installs, funding = o.account_id,
            actor = { type = "system", charId = o.ordered_by, name = o.ordered_name },
            history = { order = o.order_no, price = o.price } })
        if not prep.ok then
            log("warn", "purchase.register_failed", { no = o.order_no, reason = prep.err.details and
                prep.err.details.reason or prep.err.code })
            return
        end
        local v = prep.data.v
        local statements = prep.data.statements
        statements[#statements + 1] = repo.setKeyStatement(v.vehicleUid, o.station, hook, now)
        statements[#statements + 1] = repo.orderStateStatement(o.order_id, o.state, "delivered", now,
            { vehicleUid = v.vehicleUid, unit = v.unit })
        local r
        if o.payment_id and not paid then
            ---@cast economy -nil
            r = economy.capture(actor, o.payment_id, { amount = o.price, type = "purchase", text = v.unit,
                extra = statements })
            if not r.ok then
                local why = r.err.details and r.err.details.reason
                if why == "insufficient_funds" then
                    economy.release(actor, o.payment_id, "insufficient_funds",
                        { repo.orderStateStatement(o.order_id, o.state, "failed", now, { reason = "funds" }) })
                    o.state, o.wait_reason = "failed", "funds"
                end
                log("warn", "purchase.payment_failed", { no = o.order_no, reason = why or r.err.code })
                return
            end
        else
            r = repo.transaction(statements)
            if not r.ok then
                log("warn", "purchase.register_failed", { no = o.order_no, reason = r.err.code })
                return
            end
        end
        o.state, o.wait_reason, o.vehicle_uid, o.unit, o.updated_at = "delivered", nil, v.vehicleUid, v.unit, now
        local row = g.registry.get(v.vehicleUid)
        if row.ok and row.data then g.engine.add(row.data) end
        log("info", "purchase.delivered", { no = o.order_no, unit = v.unit, station = o.station, hook = hook })
    end

    ---Leverer de ordrer, der er klar (ældste først).
    function p.deliverDue()
        local now, list = clock(), {}
        for _, x in pairs(p.orders) do
            if (x.state == "preparing" or x.state == "waiting") and (tonumber(x.ready_at) or 0) <= now then
                list[#list + 1] = x
            end
        end
        table.sort(list, function(a, b) return a.order_no < b.order_no end)
        for _, x in ipairs(list) do deliverOne(x, now) end
    end

    -- Salg og flytning ----------------------------------------------------------------------------------------

    local function movable(uid)
        local rt = g.engine.vehicles[uid or ""]
        if not rt or rt.row.archived_at ~= nil then return nil, fail("not_found", "unknown_vehicle") end
        if rt.row.issue_state ~= "parked" or g.issue.issueOf(rt) then return nil, fail("conflict", "vehicle_issued") end
        if g.engine.isOccupied(rt) then return nil, fail("conflict", "vehicle_occupied") end
        return rt
    end

    local function history(type, rt, actor, data, now)
        return repo.historyStatement({ id = newId(), operationId = newId(), at = now, type = type,
            subjectType = "vehicle", subjectId = rt.row.vehicle_uid, actorType = actor.type or "player",
            charId = actor.charId, name = actor.name, data = data })
    end

    ---Sælger et køretøj fra stamkortet: det forlader flåden, nøglen fjernes, salget bogføres på kontoen, der
    ---finansierede det (ellers stationens betaler), og historikken bevares. Vognnummeret genbruges aldrig.
    function p.sell(actor, uid, price)
        local rt, err = movable(uid)
        if not rt then return err --[[@as table]] end
        price = math.tointeger(price) or -1
        if price < 0 or price > EconomyService.MAX_AMOUNT then return fail("invalid_argument", "amount") end
        local e = eco()
        local account = rt.row.funding_account or (e and e.payerFor(rt.row.station)) or nil
        if e and account and not e.account(account) then account = e.payerFor(rt.row.station) end
        -- Enheden fjernes først (standen gemmes). Køretøjet bliver i motoren, indtil salget er skrevet.
        if not g.engine.release(rt, "sold") then return fail("conflict", "vehicle_occupied") end
        local now = clock()
        local statements = { repo.archiveStatement(uid, now),
            history("vehicle.sold", rt, actor, { unit = rt.row.unit, price = price, account = account }, now) }
        local unknown = false
        if e and price > 0 and account then
            local r = e.income(actor, { account = account, amount = price, type = "sale", text = rt.row.unit,
                refType = "vehicle", refId = uid, extra = statements })
            if not r.ok then
                if (r.err.details or {}).reason ~= "economy_unknown" then return r end
                -- Udfaldet i serverens økonomi afstemmes. Køretøjet er solgt uanset.
                unknown = true
                local t = repo.transaction(statements)
                if not t.ok then return t end
            end
        else
            local t = repo.transaction(statements)
            if not t.ok then return t end
        end
        rt.row.archived_at, rt.row.cab_station, rt.row.cab_hook = now, nil, nil
        g.engine.forget(rt)
        log("info", "purchase.sold", { unit = rt.row.unit, price = price, name = actor.name or "?" })
        return Result.ok({ unit = rt.row.unit, unknown = unknown })
    end

    ---Flytter et køretøj til en anden station: ledig, kompatibel plads og krog dér. Vognnummer og kreds ændres
    ---ikke (ADR-0014). Køretøjet forsvinder fra den gamle plads og står på den nye, når stationen indlæses.
    function p.move(actor, uid, stationId)
        local rt, err = movable(uid)
        if not rt then return err --[[@as table]] end
        local st = g.stations.get(stationId or "")
        if not st then return fail("invalid_argument", "unknown_station") end
        if stationId == rt.row.station then return fail("invalid_argument", "same_station") end
        local space = p.freeSpace(stationId, rt.row.category)
        if not space then return fail("conflict", "no_space", { station = st.label }) end
        local hook = p.freeHook(stationId)
        if not hook then return fail("conflict", "no_hook", { station = st.label }) end
        if not g.engine.release(rt, "moved") then return fail("conflict", "vehicle_occupied") end
        local now = clock()
        local from = rt.row.station
        local t = repo.transaction({ repo.setPlaceStatement(uid, "space", stationId, space, nil, now),
            repo.setKeyStatement(uid, stationId, hook, now),
            history("vehicle.moved", rt, actor, { unit = rt.row.unit, from = from, to = stationId, space = space },
                now) })
        if not t.ok then return t end
        local r = rt.row
        r.station, r.space, r.car_state, r.last_position, r.cab_station, r.cab_hook =
            stationId, space, "space", nil, stationId, hook
        log("info", "purchase.moved", { unit = r.unit, station = st.label, name = actor.name or "?" })
        return Result.ok({ unit = r.unit, station = stationId, space = space })
    end

    return p
end

return Purchase
