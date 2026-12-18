-- Udlevering, aflevering, nøgleskab, automatisk parkering og adgang (M4 og M5-grundlag, F2 og F5b).
--
--   * Udlevering = en nøgle tages i nøgleskabet. Én aktiv udlevering pr. køretøj og pr. betjent (databasens
--     unikke nøgler er den varige beskyttelse). Registrerer betjent, køretøj, tidspunkt, kilometertal og brændstof.
--   * Automatisk parkering: en udleveret bil, der står stille og forladt på en ledig Fleet-plads, er parkeret.
--     Pladsen bliver bilens plads. I et værkstedsområde er den indleveret til værkstedet.
--   * Aflevering = nøglen hænges i skabet (separat fra parkeringen). Afslutter udleveringen, tilbagekalder dens
--     nøgle og gemmer kilometertal, stand og historik. Bilen bliver stående, hvor den er.
--   * Ingen overdragelse af udleveringen (projektejerens beslutning 14. december 2026). Adgang for en anden
--     spiller kommer senere som en særskilt funktion ("Giv nøgler til spiller"), ikke som overdragelse.
--   * Virtuelle nøgler er knyttet til vehicleUid (aldrig plade eller NetID).
--   * Adgang: udleveringens fører, patruljens øvrige medlemmer (Keys.PatrolAccess) og administrator (ACE).
--     Andre har ingen Fleet-adgang, men en fører uden adgang registreres ikke som tyv.
-- Alle ændringer skrives i én transaktion med historikken.

local Result = require("packages.bridge.core.server.result")
local Patrols = require("server.modules.issue.patrols")
local Parking = require("shared.parking")

-- Grundflade kun til nødstilfælde: når ingen bil af modellen endnu er målt af en spiller (meter). Normalt
-- sender ejeren modellens faktiske mål ved første måling, så motorcykler, varevogne og store biler vurderes
-- efter deres egen størrelse.
local DEFAULT_SIZE = { w = 2.0, l = 5.0 }

local Issue = {}

local function fail(reason, details)
    details = details or {}
    details.reason = reason
    local conflicts = { vehicle_issued = true, holder_has_issue = true, target_has_issue = true, not_holder = true,
        hook_empty = true, hook_taken = true, no_key = true, park_first = true }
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

    ---Hvorfor kan køretøjet ikke udleveres ud over status (stand, service)? nil = det kan.
    function svc.blockOf(rt)
        -- Udstyr blokerer aldrig (beslutning 14. december 2026).
        return g.condition and g.condition.issueBlock(rt) or nil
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
        -- En bil, der står ude med nøglen i skabet (fx efter en tilbagekaldt nøgle), kan tages ud igen og parkeres.
        local block = svc.blockOf(rt)
        if block then return fail(block) end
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
        local odometer, position = engine.flushTrip(rt)
        position = position or r.last_position
        local onSpace = (r.car_state or "space") == "space"
        local keepAt = position
        if onSpace and r.last_position == nil then keepAt = nil end
        local fuel = fuelOf(rt)
        local driven = math.floor(odometer - (tonumber(issue.odometer_start_m) or 0))
        local statements = {
            repo.issueEndStatement({ issueId = issue.issue_id, state = how, at = now, by = actor.charId,
                reason = reason, odometer = odometer, fuel = fuel }),
            repo.grantRevokeSourceStatement(issue.issue_id, now, actor.charId, how),
            repo.setIssueStateStatement(r.vehicle_uid, "parked", now),
            -- Bilen bliver stående, hvor den er, og positionen gemmes. Står den på pladsen uden at være flyttet,
            -- er positionen NULL (pladsens egen).
            repo.saveTripStatement(r.vehicle_uid, odometer, keepAt, now),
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
            r.last_position = keepAt
            rt.trip = nil
            r.odometer_m = math.floor(odometer)
        end
        return statements, after, { issue = issue, driven = driven }
    end

    local function finish(rt, actor, how, reason, fault, extra, afterExtra)
        local statements, after, info = svc.finishStatements(rt, actor, how, reason)
        if not statements or not info then return after end
        for _, st in ipairs(extra or {}) do statements[#statements + 1] = st end
        local afterFault
        if fault then
            local more
            more, afterFault = g.condition.faultStatements(rt, info.issue.issue_id, actor, fault)
            for _, st in ipairs(more) do statements[#statements + 1] = st end
        end
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        if afterFault then afterFault() end
        after()
        if afterExtra then afterExtra() end
        if rt.entity then engine.setLocked(rt, true) end -- bilen bliver stående, hvor den er
        return Result.ok({ unit = rt.row.unit, driven_m = info.driven })
    end

    function svc.endIssue(actor, rt, reason)
        if rt.entity and engine.isOccupied(rt) then return fail("occupied") end
        return finish(rt, actor, "ended", reason or "admin")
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

    -- Nøgleskabet (F5b) -----------------------------------------------------------------------------------

    local function carState(rt) return rt.row.car_state or "space" end
    local function keyStation(rt) return rt.row.cab_station or rt.row.station end

    ---Hænger nøglen synligt i skabet? Kun når bilen er til rådighed: nøglen er afleveret, og bilen er driftsklar.
    ---En bil, der står ude med nøglen i skabet (tilbagekaldt nøgle), vises også, så den kan hentes.
    function svc.keyVisible(rt)
        local r = rt.row
        return r.archived_at == nil and r.issue_state == "parked" and not svc.active[r.vehicle_uid]
            and r.availability == "ready" and rt.state ~= "clarify" and not svc.blockOf(rt)
    end

    ---Det nøgleskab, spilleren står ved (stationens id og skab).
    function svc.cabinetAt(src)
        for id in pairs(g.stations.all()) do
            local c = g.stations.cabinet(id)
            if c and playerDist(src, c.x, c.y, c.z) <= cfg.Issue.TerminalDistance then return id, c end
        end
        return nil
    end

    ---Krogene i skabet: antal og krog → køretøj for de synlige nøgler. En nøgle beholder sin krog. Er krogen
    ---optaget eller ukendt, hænger den på første tomme krog.
    local function layout(stationId)
        local c = g.stations.cabinet(stationId)
        local keys = {}
        for _, rt in pairs(engine.vehicles) do
            if keyStation(rt) == stationId and svc.keyVisible(rt) then keys[#keys + 1] = rt end
        end
        table.sort(keys, function(a, b) return a.row.unit < b.row.unit end)
        local hooks = math.max(c and c.hooks or 0, #keys)
        local at, rest = {}, {}
        for _, rt in ipairs(keys) do
            local h = math.tointeger(tonumber(rt.row.cab_hook))
            if h and h >= 1 and h <= hooks and not at[h] then at[h] = rt else rest[#rest + 1] = rt end
        end
        local changed = {}
        for _, rt in ipairs(rest) do
            for h = 1, hooks do
                if not at[h] then
                    at[h] = rt
                    changed[#changed + 1] = { rt = rt, hook = h }
                    break
                end
            end
        end
        -- En nøgle, der har fået en ny krog, beholder den (ellers flytter nøglerne sig, når andre tages).
        if #changed > 0 then
            local now, statements = core.clock(), {}
            for _, ch in ipairs(changed) do
                statements[#statements + 1] = repo.setKeyStatement(ch.rt.row.vehicle_uid, stationId, ch.hook, now)
            end
            if repo.transaction(statements).ok then
                for _, ch in ipairs(changed) do ch.rt.row.cab_station, ch.rt.row.cab_hook = stationId, ch.hook end
            end
        end
        return hooks, at
    end

    local function unitOf(uid)
        local rt = engine.vehicles[uid]
        return rt and rt.row.unit or nil
    end

    ---Skabets indhold til NUI: krogene og nøglerne (vognnummer, model, nummerplade, hvor bilen står).
    function svc.cabinetView(src, stationId)
        local st = g.stations.get(stationId)
        local hooks, at = layout(stationId)
        local keys = {}
        for h = 1, hooks do
            local rt = at[h]
            if rt then
                local r = rt.row
                local home = g.stations.get(r.station)
                keys[#keys + 1] = { hook = h, unit = r.unit, model = r.model, plate = r.plate,
                    place = carState(rt), space = r.space,
                    station = r.station ~= stationId and (home and home.label or r.station) or nil }
            end
        end
        local mine = svc.byHolder[charOf(src) or ""]
        return { station = { id = stationId, label = st and st.label or stationId }, hooks = hooks, keys = keys,
            holding = mine and unitOf(mine.vehicle_uid) or nil, log = svc.keyLog(stationId) }
    end

    ---Nøgleloggen på skabets låge: dagens udleveringer af køretøjer, hvis nøgle hører til skabet (højst 15, de
    ---nyeste). Ingen nye data: udleveringerne findes allerede i sx_fleet_issues. En nøgle, der blev taget før i dag,
    ---står uden "Ud" (–). En nøgle, der blev taget og afleveret inden for 5 minutter, skrives ikke (ingen spam).
    local QUICK_MS = 5 * 60 * 1000
    function svc.keyLog(stationId)
        local os_ = n.os or os
        local d = os_.date("*t") --[[@as osdate]]
        local midnight = os_.time({ year = d.year, month = d.month, day = d.day, hour = 0 }) * 1000
        local q = repo.issuesSince(midnight)
        if not q.ok then return {} end
        local out = {}
        for _, i in ipairs(q.data or {}) do
            local rt = engine.vehicles[i.vehicle_uid]
            local r = rt and rt.row
            local issued = tonumber(i.issued_at) or 0
            local back = i.state ~= "active" and tonumber(i.ended_at) or nil
            local quick = back ~= nil and back - issued < QUICK_MS
            if r and (r.cab_station or r.station) == stationId and not quick then
                out[#out + 1] = { unit = r.unit, name = i.holder_name, back = back,
                    out = issued >= midnight and issued or nil }
            end
        end
        while #out > 15 do table.remove(out, 1) end
        return out
    end

    ---Tag nøglen på krogen = udlevering.
    function svc.takeKey(src, stationId, hook)
        local _, at = layout(stationId)
        local rt = at[hook]
        if not rt then return fail("hook_empty") end
        return svc.issue(src, rt)
    end

    ---Hæng nøglen på en tom krog = aflevering. Bilen bliver stående, hvor den er.
    function svc.returnKey(src, stationId, hook)
        local actor = svc.actor(src)
        local issue = svc.byHolder[actor.charId or ""]
        if not issue then return fail("no_key") end
        local rt = engine.vehicles[issue.vehicle_uid]
        if not rt then return fail("no_key") end
        local hooks, at = layout(stationId)
        if hook < 1 or hook > hooks then return fail("hook_empty") end
        if at[hook] then return fail("hook_taken") end
        -- Nøglen afleveres først, når bilen er parkeret på en plads (eller står i et værkstedsområde).
        if carState(rt) == "away" then return fail("park_first") end
        local now = core.clock()
        return finish(rt, actor, "returned", nil, nil,
            { repo.setKeyStatement(rt.row.vehicle_uid, stationId, hook, now) },
            function() rt.row.cab_station, rt.row.cab_hook = stationId, hook end)
    end

    ---Flyt en nøgle til en anden krog (bytter plads med en nøgle, der hænger der).
    function svc.moveKey(_, stationId, from, to)
        local hooks, at = layout(stationId)
        local rt = at[from]
        if not rt then return fail("hook_empty") end
        if to < 1 or to > hooks or to == from then return fail("hook_taken") end
        local other, now = at[to], core.clock()
        local statements = { repo.setKeyStatement(rt.row.vehicle_uid, stationId, to, now) }
        if other then statements[2] = repo.setKeyStatement(other.row.vehicle_uid, stationId, from, now) end
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db", { code = t.err.code }) end
        rt.row.cab_station, rt.row.cab_hook = stationId, to
        if other then other.row.cab_station, other.row.cab_hook = stationId, from end
        return Result.ok({ unit = rt.row.unit })
    end

    ---Tilbagekald en glemt nøgle (flådeansvarlig, administrator): udleveringen afsluttes, og nøglen hænger igen i
    ---skabet. Bilen bliver stående, hvor den er.
    function svc.revokeKey(actor, rt)
        if not svc.active[rt.row.vehicle_uid] then return fail("not_issued") end
        if rt.entity and engine.isOccupied(rt) then return fail("occupied") end
        return finish(rt, actor, "ended", "revoked", nil,
            { repo.setKeyStatement(rt.row.vehicle_uid, keyStation(rt), nil, core.clock()) },
            function() rt.row.cab_hook = nil end)
    end

    -- Automatisk parkering (F5b) ---------------------------------------------------------------------------

    local still = {} -- vehicleUid → { at, x, y, z, done }

    local function velocity(entity)
        local v = n.GetEntityVelocity and n.GetEntityVelocity(entity)
        if not v then return 0 end
        return math.sqrt((tonumber(v.x) or 0) ^ 2 + (tonumber(v.y) or 0) ^ 2 + (tonumber(v.z) or 0) ^ 2)
    end

    local function heading(entity)
        return n.GetEntityHeading and tonumber(n.GetEntityHeading(entity)) or 0
    end

    ---Den bil, hvis aktuelle plads er denne (en anden end rt).
    local function holderOf(rt, stationId, spaceId)
        for _, other in pairs(engine.vehicles) do
            if other ~= rt and other.row.archived_at == nil and other.row.station == stationId
                and other.row.space == spaceId and (other.row.car_state or "space") == "space" then
                return other
            end
        end
        return nil
    end

    ---Står der en bil på pladsen (F7)?
    function svc.spaceTaken(stationId, spaceId) return holderOf(nil, stationId, spaceId) ~= nil end

    ---En ledig plads på stationen, som køretøjet må stå på (ingen bil er parkeret der), ellers nil.
    function svc.freeSpace(stationId, category)
        local st = g.stations.get(stationId)
        for _, sp in ipairs(st and st.spaces or {}) do
            if g.stations.spaceAllows(sp, category) and not holderOf(nil, stationId, sp.id) then return sp.id end
        end
        return nil
    end

    ---Det felt, bilen er parkeret korrekt i (ADR-0011). Returnerer (station, plads, værkstedsbil) eller
    ---(nil, årsag), hvor årsagen er sat, når bilen står i et felt uden at være parkeret korrekt.
    local function fieldAt(rt, x, y, z)
        local size = rt.size or engine.sizes[rt.row.model] or DEFAULT_SIZE
        local car = { x = x, y = y, z = z, h = heading(rt.entity), w = size.w, l = size.l }
        local reason
        for id, st in pairs(g.stations.all()) do
            for _, sp in ipairs(st.spaces or {}) do
                local ok, why, touched = Parking.check(car, Parking.field(sp, cfg.Parking), cfg.Parking)
                if ok and not g.stations.spaceAllows(sp, rt.row.category) then ok, why = false, "category" end
                local holder = ok and holderOf(rt, id, sp.id) or nil
                -- Optaget, når en anden bil er parkeret på pladsen. Pladsen tilhører stationen, og biler bytter
                -- aldrig plads. En bil på værksted reserverer ingen plads: den mister pladsen (ADR-0011).
                if holder and holder.row.availability ~= "workshop" then ok, why = false, "taken" end
                if ok then return id, sp.id, holder end
                if touched then reason = reason or why end
            end
        end
        return nil, reason
    end

    ---Bilen står i et felt, men er ikke parkeret korrekt: en enkel besked til spilleren ved bilen.
    local function hint(rt, x, y, z)
        local owner = n.NetworkGetEntityOwner and n.NetworkGetEntityOwner(rt.entity)
        if type(owner) ~= "number" or owner <= 0 or playerDist(owner, x, y, z) > 30 then return end
        n.TriggerClientEvent(app.resource .. ":cl:issue:hint", owner, { key = "park_fix" })
    end

    local function holderActor(rt)
        local issue = svc.active[rt.row.vehicle_uid]
        return { type = "player", charId = issue and issue.char_id, name = issue and issue.holder_name }
    end

    ---Bilen står stille og forladt på en ledig plads: den er parkeret der. En bil på værksted, der stadig stod
    ---registreret på pladsen, mister den (ingen bytte).
    local function park(rt, stationId, spaceId, workshopCar, position)
        local r, now = rt.row, core.clock()
        local odometer = engine.flushTrip(rt)
        local statements = {}
        if workshopCar then
            statements[#statements + 1] = repo.setPlaceStatement(workshopCar.row.vehicle_uid, "workshop",
                workshopCar.row.station, nil, workshopCar.row.last_position, now)
        end
        -- Bilen bliver stående: den faktiske position og retning gemmes (ingen teleport, ingen opretning).
        statements[#statements + 1] = repo.setPlaceStatement(r.vehicle_uid, "space", stationId, spaceId, position,
            now)
        statements[#statements + 1] = repo.saveTripStatement(r.vehicle_uid, odometer, position, now)
        if rt.sample then
            statements[#statements + 1] = repo.saveConditionStatement(r.vehicle_uid, engine.bestCondition(rt), now)
        end
        local issue = svc.active[r.vehicle_uid]
        -- Hver parkering er sin egen hændelse: en udlevering kan parkere flere gange (fund ved F11-testen, hvor
        -- anden parkering ramte uq_history_operation, så nøglen ikke kunne afleveres).
        statements[#statements + 1] = history(r.vehicle_uid, core.newId(), "vehicle.parked", holderActor(rt),
            { unit = r.unit, station = stationId, space = spaceId, issue = issue and issue.issue_id,
                odometer_m = math.floor(odometer), fuel = fuelOf(rt) })
        local t = repo.transaction(statements)
        if not t.ok then return false end
        engine.markSaved(rt)
        r.car_state, r.station, r.space, r.last_position = "space", stationId, spaceId, position
        r.odometer_m = math.floor(odometer)
        if rt.trip then rt.trip.position = position end
        if workshopCar then workshopCar.row.car_state, workshopCar.row.space = "workshop", nil end
        return true
    end

    ---Bilen er ude eller i et værkstedsområde: den har ingen aktuel plads (pladsen er fri igen).
    local function setPlace(rt, state, position)
        local r = rt.row
        local space = state == "space" and r.space or nil
        local t = repo.transaction({ repo.setPlaceStatement(r.vehicle_uid, state, r.station, space, position,
            core.clock()) })
        if t.ok then r.car_state, r.space, r.last_position = state, space, position end
        return t.ok
    end

    local function here(rt, x, y, z)
        return { x = x, y = y, z = z, h = n.GetEntityHeading and n.GetEntityHeading(rt.entity) or 0 }
    end

    ---Kaldes hvert sekund. Kun udleverede biler kan flytte sig.
    function svc.parkingTick()
        local now = core.clock()
        local wait = cfg.Parking.Seconds * 1000
        for uid, rt in pairs(engine.vehicles) do
            local r = rt.row
            if r.issue_state == "issued" and rt.entity and r.archived_at == nil then
                local x, y, z = pos(rt.entity)
                local where = carState(rt)
                if where == "space" then
                    -- Den gamle plads frigives, når bilen forlader feltet.
                    local sp = g.stations.space(r.station, r.space)
                    local f = sp and Parking.field(sp, cfg.Parking)
                    if not f or math.abs(z - f.z) > f.ht + 1.0
                        or not Parking.inside(f, x, y, cfg.Parking.LeaveMargin) then
                        setPlace(rt, "away", here(rt, x, y, z))
                        still[uid] = nil
                    end
                else
                    if where == "workshop" and not g.stations.workshopAt(x, y, z) then
                        setPlace(rt, "away", here(rt, x, y, z))
                    end
                    local s = still[uid]
                    if velocity(rt.entity) < 0.3 and not engine.isOccupied(rt) then
                        if not s or dist(x, y, z, s.x, s.y, s.z) > 0.5 then
                            still[uid] = { at = now, x = x, y = y, z = z }
                        elseif not s.done and now - s.at >= wait then
                            s.done = true
                            -- Uden station er spaceId årsagen, når bilen står skævt i et felt.
                            local stationId, spaceId, workshopCar = fieldAt(rt, x, y, z)
                            if stationId then
                                park(rt, stationId, spaceId, workshopCar, here(rt, x, y, z))
                            elseif spaceId then
                                hint(rt, x, y, z)
                            elseif carState(rt) == "away" and g.stations.workshopAt(x, y, z) and g.workshop then
                                local p = here(rt, x, y, z)
                                if setPlace(rt, "workshop", p) then
                                    g.workshop.checkIn(holderActor(rt), rt, "parked", true)
                                end
                            end
                        end
                    else
                        still[uid] = nil
                    end
                end
            end
        end
    end

    ---Køretøjets status til visning: mine, issued, clarify, workshop, not_ready, destroyed, service_due,
    ---eller available.
    function svc.statusOf(rt, charId)
        local r = rt.row
        local issue = svc.active[r.vehicle_uid]
        if issue then return issue.char_id == charId and "mine" or "issued" end
        if rt.state == "clarify" then return "clarify" end
        if r.availability == "workshop" then return "workshop" end
        if r.availability ~= "ready" then return "not_ready" end
        return svc.blockOf(rt) or "available"
    end

    return svc
end

return Issue
