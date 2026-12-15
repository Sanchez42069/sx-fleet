-- Værksted og bjærgning (M7, F4). Praktisk og enkelt:
--   * Indlevering: et parkeret køretøj på stationen får en arbejdsordre og står "på værksted" (kan ikke
--     udleveres).
--     Ordren gemmer profil, overslag, kilometertal og standen før reparation.
--   * Reparation er altid en aktiv handling (aldrig automatisk): motor, karrosseri, tank, dæk, døre og ruder
--     sættes hele. Brændstof og snavs ændres ikke. Over reparationsgrænsen kræves godkendelse (workshop.approve),
--     undtagen i Simpel.
--   * Frigivelse: køretøjet vender tilbage til flåden ("klar"), åbne fejl lukkes. I Realistisk (ordrens profil) kun
--     flådeansvarlig og administrator (vehicle.release.strict), ellers også mekaniker.
--   * Simpel profil: "Reparér" på et parkeret køretøj udfører indlevering, reparation og frigivelse i ét.
--   * Bjærgning: et udleveret eller tabt køretøj bringes til værkstedet. Udleveringen afsluttes kontrolleret
--     (km, brændstof, stand, nøgler, historik), og der oprettes en arbejdsordre "via bjærgning". Køretøjer med
--     personer i bjærges aldrig.
-- Identitet, kilometertal, brændstof og historik bevares hele vejen. Beløb registreres, men bogføres først i F6.

local Result = require("packages.bridge.core.server.result")

local Workshop = {}

local FULL = { engine = 1000, body = 1000, tank = 1000 }

local function fail(reason, details)
    details = details or {}
    details.reason = reason
    return Result.fail(reason == "conflict_db" and "conflict" or "invalid_argument", { details = details })
end

---Overslag i hele kroner ud fra standen.
function Workshop.estimate(c, w)
    if type(c) ~= "table" then return 0 end
    local points = math.max(0, 1000 - (c.engine or 1000)) + math.max(0, 1000 - (c.body or 1000))
        + math.max(0, 1000 - (c.tank or 1000)) / 2
    local parts = #(c.tyres or {}) * w.Tyre + #(c.windows or {}) * w.Window + #(c.doors or {}) * w.Door
    if points <= 0 and parts == 0 then return 0 end
    return math.floor(w.Base + points * w.PerPoint + parts)
end

---Den reparerede stand: skader væk, brændstof og snavs uændret.
function Workshop.repaired(c)
    c = type(c) == "table" and c or {}
    return { engine = FULL.engine, body = FULL.body, tank = FULL.tank, fuel = c.fuel or 100, dirt = c.dirt or 0,
        tyres = {}, doors = {}, windows = {} }
end

---@param app table
---@param g table { registry, engine, condition, issue }
function Workshop.new(app, g)
    local core, cfg = app.core, app.config
    local repo, engine = g.registry.repo, g.engine
    local w = { open = {} }

    function w.load()
        local r = repo.workordersOpen()
        if not r.ok then return r end
        for _, o in ipairs(r.data) do w.open[o.vehicle_uid] = o end
        return Result.ok(true)
    end

    local function allowed(src, action)
        if src == 0 then return true end
        local d = app.access.Can(src, action, {})
        return d.ok and d.data.allowed == true
    end

    local function history(rt, id, eventType, actor, data)
        return repo.historyStatement({ id = core.newId(), operationId = id, at = core.clock(), type = eventType,
            subjectType = "vehicle", subjectId = rt.row.vehicle_uid, actorType = actor.type, charId = actor.charId,
            name = actor.name, data = data })
    end

    function w.orderOf(rt) return w.open[rt.row.vehicle_uid] end

    -- Indlevering -----------------------------------------------------------------------------------

    local function newOrder(rt, actor, towId, reason)
        local condition = engine.bestCondition(rt)
        local order = { workorder_id = core.newId(), vehicle_uid = rt.row.vehicle_uid, state = "open",
            profile = cfg.Profile, tow_id = towId, reason = reason, opened_name = actor.name,
            estimate = Workshop.estimate(condition, cfg.Workshop) }
        local statements = {
            repo.workorderInsertStatement({ id = order.workorder_id, vehicleUid = rt.row.vehicle_uid, state = "open",
                profile = order.profile, towId = towId, reason = reason, estimate = order.estimate,
                odometer = rt.row.odometer_m, condition = condition, by = actor.charId, name = actor.name,
                at = core.clock() }),
            repo.setAvailabilityStatement(rt.row.vehicle_uid, "workshop", core.clock()),
            history(rt, order.workorder_id, "workshop.checked_in", actor, { unit = rt.row.unit,
                estimate = order.estimate, tow = towId ~= nil, reason = reason }),
        }
        return order, statements
    end

    ---Indlevering. parked = true: bilen er parkeret og forladt i værkstedsområdet (F5b). Nøglen kan stadig
    ---være ude.
    function w.checkIn(actor, rt, reason, parked)
        local r = rt.row
        if w.open[r.vehicle_uid] then return fail("in_workshop") end
        if r.issue_state ~= "parked" and not parked then return fail("vehicle_issued") end
        if r.archived_at ~= nil then return fail("archived") end
        local order, statements = newOrder(rt, actor, nil, reason)
        -- En bil på værksted reserverer ingen plads: står den på en plads, kommer den på værkstedet.
        local fromSpace = (r.car_state or "space") == "space"
        if fromSpace then
            statements[#statements + 1] = repo.setPlaceStatement(r.vehicle_uid, "workshop", r.station, nil, nil,
                core.clock())
        end
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        w.open[r.vehicle_uid] = order
        r.availability = "workshop"
        if fromSpace then r.car_state, r.space, r.last_position = "workshop", nil, nil end
        return Result.ok({ unit = r.unit, estimate = order.estimate })
    end

    -- Reparation og frigivelse ----------------------------------------------------------------------

    local function repairStatements(rt, order, actor, now)
        local fixed = Workshop.repaired(engine.bestCondition(rt))
        return fixed, {
            repo.workorderRepairedStatement(order.workorder_id, actor.charId, actor.name, now),
            repo.saveConditionStatement(rt.row.vehicle_uid, fixed, now),
            repo.setPhysicalStatement(rt.row.vehicle_uid, "intact", now),
            history(rt, order.workorder_id, "workshop.repaired", actor, { unit = rt.row.unit,
                estimate = order.estimate }),
        }
    end

    local function releaseStatements(rt, order, actor, now)
        local statements = {
            repo.workorderReleasedStatement(order.workorder_id, actor.charId, actor.name, now),
            repo.setAvailabilityStatement(rt.row.vehicle_uid, "ready", now),
            history(rt, order.workorder_id, "workshop.released", actor, { unit = rt.row.unit }),
        }
        local faults = g.condition and g.condition.faults[rt.row.vehicle_uid]
        if faults and #faults > 0 then
            statements[#statements + 1] = repo.faultsClearStatement(rt.row.vehicle_uid, now, actor.charId)
        end
        return statements
    end

    local function applyRepair(rt, fixed)
        engine.applyRepair(rt, fixed)
        rt.row.physical = "intact"
    end

    local function applyRelease(rt)
        w.open[rt.row.vehicle_uid] = nil
        rt.row.availability = "ready"
        if g.condition then g.condition.faults[rt.row.vehicle_uid] = nil end
    end

    function w.repair(src, actor, rt)
        local order = w.open[rt.row.vehicle_uid]
        local now = core.clock()
        if not order then
            -- Simpel: gratis øjeblikkelig reparation som aktiv handling (indlevering, reparation og frigivelse).
            if cfg.Profile ~= "simple" then return fail("not_in_workshop") end
            if rt.row.issue_state ~= "parked" then return fail("vehicle_issued") end
            local o, statements = newOrder(rt, actor, nil, "simple")
            local fixed, rep = repairStatements(rt, o, actor, now)
            for _, st in ipairs(rep) do statements[#statements + 1] = st end
            for _, st in ipairs(releaseStatements(rt, o, actor, now)) do statements[#statements + 1] = st end
            local t = repo.transaction(statements)
            if not t.ok then return fail("conflict_db", { code = t.err.code }) end
            applyRepair(rt, fixed)
            applyRelease(rt)
            return Result.ok({ unit = rt.row.unit, released = true })
        end
        if order.state ~= "open" then return fail("already_repaired") end
        if order.profile ~= "simple" and order.estimate > cfg.Workshop.RepairLimit
            and not allowed(src, "workshop.approve") then
            return fail("over_limit", { estimate = order.estimate, limit = cfg.Workshop.RepairLimit })
        end
        local fixed, statements = repairStatements(rt, order, actor, now)
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        order.state = "repaired"
        order.repaired_name = actor.name
        applyRepair(rt, fixed)
        return Result.ok({ unit = rt.row.unit })
    end

    function w.release(src, actor, rt)
        local order = w.open[rt.row.vehicle_uid]
        if not order then return fail("not_in_workshop") end
        if order.state ~= "repaired" then return fail("not_repaired") end
        -- Ordrens profil gælder (forpligtelsen følger reglerne, den blev indgået under).
        if order.profile == "realistic" and not allowed(src, "vehicle.release.strict") then
            return fail("release_strict")
        end
        local statements = releaseStatements(rt, order, actor, core.clock())
        -- En bil uden plads og uden position (fx bjærget til en station uden punkter) får en ledig plads.
        local r = rt.row
        local free = (r.car_state or "space") ~= "space" and r.last_position == nil and g.issue
            and g.issue.freeSpace(r.station, r.category) or nil
        if free then
            statements[#statements + 1] = repo.setPlaceStatement(r.vehicle_uid, "space", r.station, free, nil,
                core.clock())
        end
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        applyRelease(rt)
        if free then r.car_state, r.space = "space", free end
        return Result.ok({ unit = rt.row.unit })
    end

    -- Bjærgning -------------------------------------------------------------------------------------

    ---Hvor en bjærget bil sættes: (car_state, plads, position).
    local function towTarget(rt)
        local r = rt.row
        local st = g.stations.get(r.station) or {}
        local p = (st.tows or {})[1] or (st.workshops or {})[1]
        if p then return "workshop", nil, { x = p.x, y = p.y, z = p.z, h = p.h or 0.0 } end
        local free = g.issue and g.issue.freeSpace(r.station, r.category)
        if free then return "space", free, nil end
        local c = st.center or { x = 0.0, y = 0.0, z = 0.0 }
        return "workshop", nil, { x = c.x, y = c.y, z = c.z, h = 0.0 }
    end

    function w.tow(actor, rt, reason)
        local r = rt.row
        if w.open[r.vehicle_uid] then return fail("in_workshop") end
        local issued = r.issue_state == "issued"
        local lost = rt.state == "clarify"
        local away = (r.car_state or "space") == "away"
        if not issued and not lost and not away then return fail("nothing_to_tow") end
        if rt.entity and engine.isOccupied(rt) then return fail("occupied") end
        local now = core.clock()
        local towId = core.newId()
        local why = reason or (lost and "lost" or issued and "issued" or "away")
        local position
        if rt.entity then
            local _, p = engine.flushTrip(rt)
            position = p or r.last_position
        else
            position = r.last_position
        end
        local statements = {
            repo.towInsertStatement({ id = towId, vehicleUid = r.vehicle_uid,
                issueId = issued and g.issue and g.issue.issueOf(rt) and g.issue.issueOf(rt).issue_id or nil,
                reason = why, position = position, fee = cfg.Workshop.TowFee,
                by = actor.charId, name = actor.name, at = now }),
            history(rt, towId, "workshop.towed", actor, { unit = r.unit, fee = cfg.Workshop.TowFee, reason = why }),
        }
        -- Udleveringen afsluttes kontrolleret (km, brændstof, stand, nøgler, historik) i samme transaktion.
        local finishIssue
        if issued and g.issue then
            local extra, after = g.issue.finishStatements(rt, actor, "ended", "towed")
            if not extra then return after end
            for _, st in ipairs(extra) do statements[#statements + 1] = st end
            finishIssue = after
        end
        local order, orderStatements = newOrder(rt, actor, towId, "tow")
        for _, st in ipairs(orderStatements) do statements[#statements + 1] = st end
        -- Bilen bjærges til stationens bjærgningspunkt eller værkstedsområde. Har stationen ingen af dem,
        -- kommer den på en ledig plads. Den beholder ingen plads, mens den er på værksted (ADR-0011).
        local carState, space, place = towTarget(rt)
        statements[#statements + 1] = repo.setPlaceStatement(r.vehicle_uid, carState, r.station, space, place, now)
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        if finishIssue then finishIssue() end
        w.open[r.vehicle_uid] = order
        r.availability = "workshop"
        r.car_state, r.space, r.last_position = carState, space, place
        engine.towHome(rt)
        return Result.ok({ unit = r.unit, fee = cfg.Workshop.TowFee })
    end

    function w.view(rt)
        local o = w.open[rt.row.vehicle_uid]
        if not o then return {} end
        return { workorder = { state = o.state, estimate = tonumber(o.estimate) or 0, tow = o.tow_id ~= nil,
            profile = o.profile } }
    end

    return w
end

return Workshop
