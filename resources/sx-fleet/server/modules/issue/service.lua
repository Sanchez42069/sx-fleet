-- Udlevering, aflevering, overdragelse og adgang (M4 og M5-grundlag, F2).
--
--   * Udlevering: én aktiv udlevering pr. køretøj og pr. betjent (databasens unikke nøgler er den varige
--     beskyttelse). Registrerer betjent, køretøj, tidspunkt, kilometertal og brændstof.
--   * Aflevering: afslutter udleveringen, tilbagekalder dens nøgle og gemmer kilometertal, stand og historik.
--   * Ingen overdragelse af udleveringen (projektejerens beslutning 14. december 2026). Adgang for en anden
--     spiller kommer senere som en særskilt funktion ("Giv nøgler til spiller"), ikke som overdragelse.
--   * Virtuelle nøgler er knyttet til vehicleUid (aldrig plade eller NetID).
--   * Adgang: udleveringens fører, patruljens øvrige medlemmer (Keys.PatrolAccess), midlertidig mekaniker- og
--     bjærgningsadgang (særskilt og logget) og administrator (ACE). Andre har ingen Fleet-adgang, men en fører
--     uden adgang registreres ikke som tyv.
-- Alle ændringer skrives i én transaktion med historikken.

local Result = require("packages.bridge.core.server.result")
local Patrols = require("server.modules.issue.patrols")

local Issue = {}

local function fail(reason, details)
    details = details or {}
    details.reason = reason
    local conflicts = { vehicle_issued = true, holder_has_issue = true, target_has_issue = true, not_holder = true }
    return Result.fail(conflicts[reason] and "conflict" or "invalid_argument", { details = details })
end

---@param app table
---@param g table { engine, registry, stations }
function Issue.new(app, g)
    local n, core, cfg = app.natives, app.core, app.config
    local repo, engine = g.registry.repo, g.engine
    local patrols = Patrols.new(app)
    local svc = { patrols = patrols, active = {}, byHolder = {}, grants = {} }

    -- Hukommelsesbillede (genopbygges fra databasen ved start) ---------------------------------------------

    local function addGrant(gr)
        svc.grants[gr.vehicle_uid] = svc.grants[gr.vehicle_uid] or {}
        svc.grants[gr.vehicle_uid][gr.grant_id] = gr
    end

    function svc.load()
        local i = repo.issuesActive()
        if not i.ok then return i end
        for _, row in ipairs(i.data) do
            svc.active[row.vehicle_uid] = row
            svc.byHolder[row.char_id] = row
        end
        local gr = repo.grantsActive()
        if not gr.ok then return gr end
        for _, row in ipairs(gr.data) do addGrant(row) end
        return Result.ok(true)
    end

    -- Hjælpere ------------------------------------------------------------------------------------------

    local function charOf(src)
        local c = app.framework.GetCharacterId(src)
        return c.ok and c.data or nil
    end

    local function nameOf(src)
        local c = app.framework.GetName(src)
        if c and c.ok and type(c.data) == "table" then
            local full = ((c.data.first or "") .. " " .. (c.data.last or "")):gsub("^%s+", ""):gsub("%s+$", "")
            if full ~= "" then return full end
        end
        return n.GetPlayerName(src)
    end

    local function pos(entity)
        local c = n.GetEntityCoords(entity)
        return tonumber(c.x) or 0, tonumber(c.y) or 0, tonumber(c.z) or 0
    end

    local function dist(ax, ay, az, bx, by, bz)
        local dx, dy, dz = ax - bx, ay - by, az - bz
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end

    local function playerDist(src, x, y, z)
        local ped = n.GetPlayerPed(src)
        if not ped or ped == 0 then return math.huge end
        local px, py, pz = pos(ped)
        return dist(px, py, pz, x, y, z)
    end

    local function fuelOf(rt)
        local c = engine.bestCondition(rt)
        return type(c) == "table" and c.fuel or nil
    end

    local function history(uid, operationId, eventType, actor, data)
        return repo.historyStatement({ id = core.newId(), operationId = operationId, at = core.clock(),
            type = eventType, subjectType = "vehicle", subjectId = uid, actorType = actor.type,
            charId = actor.charId, name = actor.name, data = data })
    end

    function svc.actor(src)
        return { type = "player", charId = charOf(src), name = nameOf(src), src = src }
    end

    function svc.issueOf(rt) return svc.active[rt.row.vehicle_uid] end

    function svc.issueOfChar(charId) return charId and svc.byHolder[charId] or nil end

    -- Adgang (virtuelle nøgler) -------------------------------------------------------------------------

    ---Hvilken Fleet-adgang har spilleren til køretøjet? Returnerer "admin", "issue", "patrol", "mechanic",
    ---"tow" eller nil.
    function svc.accessOf(src, rt)
        if n.IsPlayerAceAllowed(tostring(src), "sx-fleet.admin") == true then
            return "admin"
        end
        local charId = charOf(src)
        if not charId then return nil end
        local now = core.clock()
        local kinds = {}
        for _, gr in pairs(svc.grants[rt.row.vehicle_uid] or {}) do
            if gr.char_id == charId and (gr.expires_at == nil or tonumber(gr.expires_at) > now) then
                kinds[gr.kind] = true
            end
        end
        if kinds.issue then return "issue" end
        local issue = svc.active[rt.row.vehicle_uid]
        if issue and cfg.Keys.PatrolAccess and issue.char_id ~= charId and patrols.sameUnit(src, issue.char_id) then
            return "patrol"
        end
        if kinds.mechanic then return "mechanic" end
        if kinds.tow then return "tow" end
        if kinds.admin then return "admin" end
        return nil
    end

    ---Hvorfor kan køretøjet ikke udleveres ud over status (stand, service, påkrævet udstyr)? nil = det kan.
    function svc.blockOf(rt)
        local block = g.condition and g.condition.issueBlock(rt)
        if block then return block end
        if g.equipment then return g.equipment.issueBlock(rt) end
        return nil
    end

    -- Udlevering ----------------------------------------------------------------------------------------

    ---@return SxResult
    function svc.issue(src, rt)
        local actor = svc.actor(src)
        if not actor.charId then return Result.fail("forbidden", { details = { missing = { "loaded" } } }) end
        local r = rt.row
        if r.archived_at ~= nil then return fail("archived") end
        if r.issue_state ~= "parked" or svc.active[r.vehicle_uid] then return fail("vehicle_issued") end
        if r.availability == "workshop" then return fail("in_workshop") end
        if r.availability ~= "ready" then return fail("not_ready", { availability = r.availability }) end
        if rt.state == "clarify" then return fail("clarify") end
        local block, item = svc.blockOf(rt)
        if block then return fail(block, { item = item }) end
        if svc.byHolder[actor.charId] then return fail("holder_has_issue") end
        if not rt.entity and not engine.loadNow(rt) then return fail("not_loaded") end
        local now = core.clock()
        local issueId = core.newId()
        local odometer = engine.flushTrip(rt)
        local row = { issue_id = issueId, chain_id = issueId, vehicle_uid = r.vehicle_uid, char_id = actor.charId,
            holder_name = actor.name, issued_at = now, odometer_start_m = math.floor(odometer) }
        local grant = { grant_id = core.newId(), vehicle_uid = r.vehicle_uid, char_id = actor.charId, kind = "issue",
            source_id = issueId }
        local t = repo.transaction({
            repo.issueInsertStatement({ issueId = issueId, chainId = issueId, vehicleUid = r.vehicle_uid,
                charId = actor.charId, name = actor.name, issuedBy = actor.charId, at = now, odometer = odometer,
                fuel = fuelOf(rt) }),
            repo.grantInsertStatement({ grantId = grant.grant_id, vehicleUid = r.vehicle_uid, charId = actor.charId,
                kind = "issue", sourceId = issueId, by = actor.charId, at = now }),
            repo.setIssueStateStatement(r.vehicle_uid, "issued", now),
            history(r.vehicle_uid, issueId, "vehicle.issued", actor, { unit = r.unit, odometer_m = math.floor(odometer),
                fuel = fuelOf(rt) }),
        })
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        svc.active[r.vehicle_uid], svc.byHolder[actor.charId] = row, row
        addGrant(grant)
        r.issue_state = "issued"
        local _, position = engine.flushTrip(rt)
        if not r.last_position and position then r.last_position = position end
        engine.setLocked(rt, false) -- betjenten overtager den fysiske bil
        return Result.ok({ unit = r.unit })
    end

    -- Aflevering ----------------------------------------------------------------------------------------

    ---Sætningerne, der afslutter en udlevering, og en funktion, der opdaterer hukommelsen efter commit.
    ---how = "returned" (ved stationen) eller "ended" (administrativt eller ved bjærgning).
    ---Returnerer (statements, after, info) eller (nil, fejl).
    function svc.finishStatements(rt, actor, how, reason)
        local r = rt.row
        local issue = svc.active[r.vehicle_uid]
        if not issue then return nil, fail("not_issued") end
        local now = core.clock()
        local odometer = engine.flushTrip(rt)
        local fuel = fuelOf(rt)
        local driven = math.floor(odometer - (tonumber(issue.odometer_start_m) or 0))
        local statements = {
            repo.issueEndStatement({ issueId = issue.issue_id, state = how, at = now, by = actor.charId,
                reason = reason, odometer = odometer, fuel = fuel }),
            repo.grantRevokeSourceStatement(issue.issue_id, now, actor.charId, how),
            repo.setIssueStateStatement(r.vehicle_uid, "parked", now),
            -- Et parkeret køretøj står på sin plads: senest gyldige position nulstilles (NULL).
            repo.saveTripStatement(r.vehicle_uid, odometer, nil, now),
            history(r.vehicle_uid, issue.issue_id, "vehicle." .. how, actor, { unit = r.unit,
                holder = issue.holder_name, odometer_m = math.floor(odometer), driven_m = driven, fuel = fuel,
                reason = reason }),
        }
        if rt.sample then
            statements[#statements + 1] = repo.saveConditionStatement(r.vehicle_uid, engine.bestCondition(rt), now)
        end
        local function after()
            engine.markSaved(rt)
            svc.active[r.vehicle_uid], svc.byHolder[issue.char_id] = nil, nil
            for id, gr in pairs(svc.grants[r.vehicle_uid] or {}) do
                if gr.source_id == issue.issue_id then svc.grants[r.vehicle_uid][id] = nil end
            end
            r.issue_state = "parked"
            r.last_position = nil -- et parkeret køretøj står på sin plads
            rt.trip = nil
            r.odometer_m = math.floor(odometer)
        end
        return statements, after, { issue = issue, driven = driven }
    end

    local function finish(rt, actor, how, reason, fault)
        local statements, after, info = svc.finishStatements(rt, actor, how, reason)
        if not statements or not info then return after end
        local afterFault
        if fault then
            local extra
            extra, afterFault = g.condition.faultStatements(rt, info.issue.issue_id, actor, fault)
            for _, st in ipairs(extra) do statements[#statements + 1] = st end
        end
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        if afterFault then afterFault() end
        after()
        if rt.entity then
            engine.setLocked(rt, true)
            engine.release(rt, how) -- køretøjet vender tilbage til sin plads (indlæses af garagemotoren)
        end
        return Result.ok({ unit = rt.row.unit, driven_m = info.driven })
    end

    function svc.returnVehicle(src, rt, fault)
        local actor = svc.actor(src)
        local issue = svc.active[rt.row.vehicle_uid]
        if not issue then return fail("not_issued") end
        local access = svc.accessOf(src, rt)
        if issue.char_id ~= actor.charId and access ~= "patrol" and access ~= "admin" then
            return fail("not_holder")
        end
        if not rt.entity then return fail("vehicle_missing") end
        local st = g.stations.get(rt.row.station)
        local x, y, z = pos(rt.entity)
        if not st or not st.center
            or dist(x, y, z, st.center.x, st.center.y, st.center.z) > cfg.Issue.ReturnDistance then
            return fail("not_at_station")
        end
        if engine.isOccupied(rt) then return fail("occupied") end
        return finish(rt, actor, "returned", nil, fault)
    end

    function svc.endIssue(actor, rt, reason)
        if rt.entity and engine.isOccupied(rt) then return fail("occupied") end
        return finish(rt, actor, "ended", reason or "admin")
    end

    -- Mekaniker- og bjærgningsadgang (særskilt, udløber, logget) ----------------------------------------

    function svc.grantTemporary(src, rt, kind, reason)
        local actor = svc.actor(src)
        if not actor.charId then return Result.fail("forbidden", { details = { missing = { "loaded" } } }) end
        local now = core.clock()
        local expires = now + cfg.Keys.TempAccessMinutes * 60000
        local grantId = core.newId()
        local t = repo.transaction({
            repo.grantInsertStatement({ grantId = grantId, vehicleUid = rt.row.vehicle_uid, charId = actor.charId,
                kind = kind, reason = reason, by = actor.charId, at = now, expiresAt = expires }),
            history(rt.row.vehicle_uid, grantId, "access.granted", actor, { unit = rt.row.unit, kind = kind,
                minutes = cfg.Keys.TempAccessMinutes, reason = reason }),
        })
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        addGrant({ grant_id = grantId, vehicle_uid = rt.row.vehicle_uid, char_id = actor.charId, kind = kind,
            expires_at = expires })
        core.audit({ charId = actor.charId, action = "access." .. kind, objectType = "vehicle",
            objectId = rt.row.vehicle_uid, data = { unit = rt.row.unit, minutes = cfg.Keys.TempAccessMinutes } })
        return Result.ok({ unit = rt.row.unit, kind = kind, minutes = cfg.Keys.TempAccessMinutes })
    end

    -- Lås -----------------------------------------------------------------------------------------------

    function svc.toggleLock(src, rt)
        if not rt.entity then return fail("not_loaded") end
        local access = svc.accessOf(src, rt)
        if not access then return fail("no_access") end
        local x, y, z = pos(rt.entity)
        local inside = n.GetVehiclePedIsIn(n.GetPlayerPed(src), false) == rt.entity
        if not inside and playerDist(src, x, y, z) > cfg.Keys.LockDistance then return fail("too_far") end
        local locked = not rt.locked
        engine.setLocked(rt, locked)
        if access == "mechanic" or access == "tow" or access == "admin" then
            -- Særskilt adgang logges ved brug.
            core.audit({ charId = charOf(src), action = "vehicle.lock", objectType = "vehicle",
                objectId = rt.row.vehicle_uid, data = { unit = rt.row.unit, access = access, locked = locked } })
        end
        return Result.ok({ unit = rt.row.unit, locked = locked, access = access })
    end

    -- Terminalen ----------------------------------------------------------------------------------------

    ---Den station, hvis terminal spilleren står ved.
    function svc.terminalAt(src)
        local ped = n.GetPlayerPed(src)
        if not ped or ped == 0 then return nil end
        local px, py, pz = pos(ped)
        for id, st in pairs(g.stations.all()) do
            for _, t in ipairs(st.terminals or {}) do
                if dist(px, py, pz, t.x, t.y, t.z) <= cfg.Issue.TerminalDistance then return id, st end
            end
        end
        return nil
    end

    ---Køretøjets status til visning: mine, issued, clarify, workshop, not_ready, destroyed, service_due,
    ---equipment_required eller available.
    function svc.statusOf(rt, charId)
        local r = rt.row
        local issue = svc.active[r.vehicle_uid]
        if issue then return issue.char_id == charId and "mine" or "issued" end
        if rt.state == "clarify" then return "clarify" end
        if r.availability == "workshop" then return "workshop" end
        if r.availability ~= "ready" then return "not_ready" end
        return svc.blockOf(rt) or "available"
    end

    ---Stationens oversigt til terminalen (kun det, betjenten må se). Køretøjer refereres med vognnummer.
    function svc.view(src, stationId)
        local st = g.stations.get(stationId)
        local charId = charOf(src)
        local mine = svc.byHolder[charId or ""]
        local can = app.access.Summary(src, { "vehicle.issue", "vehicle.return", "access.mechanic", "access.tow",
            "vehicle.fault.clear", "vehicle.service", "vehicle.workshop", "vehicle.repair", "vehicle.release",
            "vehicle.tow" }, {})
        can = can.ok and can.data or {}
        local list = {}
        for _, rt in pairs(engine.vehicles) do
            local r = rt.row
            if r.station == stationId and r.archived_at == nil then
                local issue = svc.active[r.vehicle_uid]
                local status = svc.statusOf(rt, charId)
                local item = { unit = r.unit, model = r.model, plate = r.plate, category = r.category,
                    space = r.space, status = status, holder = issue and issue.holder_name or nil,
                    fuel = (engine.bestCondition(rt) or {}).fuel,
                    odometerKm = math.floor((r.odometer_m or 0) / 100) / 10 }
                if g.condition then
                    for k, v in pairs(g.condition.view(rt)) do item[k] = v end
                end
                if g.workshop then
                    for k, v in pairs(g.workshop.view(rt)) do item[k] = v end
                end
                if g.equipment then
                    -- Terminalen viser kun, om påkrævet udstyr mangler. Udstyr og materiel håndteres ved bilen.
                    local _, blockItem = g.equipment.issueBlock(rt)
                    item.equipmentBlock = blockItem
                end
                list[#list + 1] = item
            end
        end
        table.sort(list, function(a, b) return a.unit < b.unit end)
        return { station = { id = stationId, label = st and st.label or stationId }, vehicles = list,
            profile = cfg.Profile,
            mine = mine and (function()
                for _, rt in pairs(engine.vehicles) do
                    if rt.row.vehicle_uid == mine.vehicle_uid then return rt.row.unit end
                end
            end)() or nil,
            can = can }
    end

    return svc
end

return Issue
