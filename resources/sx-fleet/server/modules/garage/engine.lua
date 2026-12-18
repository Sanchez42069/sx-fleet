-- Garagemotoren (M3, F1). Databasen er sandheden. Entity'en er kun en visning, som kan fjernes og genskabes.
--
-- Bindende regler (godkendelse 14. december 2026):
--   1. Højst ét fysisk køretøj pr. vehicleUid. Et køretøj oprettes kun fra tilstanden "unloaded", og bindingen
--      sættes i samme omgang, som entity'en oprettes. Køen er et sæt pr. vehicleUid (samtidige ankomster samles).
--   2. Ingen gammel entity efterlades: en planlagt fjernelse sletter entity'en, før bindingen frigives.
--   3. Forsinkede entityRemoved rammer ikke et nyt køretøj: sx-fleets egne sletninger tælles pr. entity-nummer
--      (pendingDeletes) og forbruger deres eget event. Hver omgang kontrolleres desuden, at den bundne entity
--      stadig findes og har den rigtige model.
--   4. NetID er aldrig en nøgle. Klienten får et tilfældigt token pr. binding, og serveren slår altid op fra
--      entity'en. Et netId, der peger på en anden entity end bindingen, afvises.
--   5. Uklar status giver afklaring ("clarify"), aldrig et ekstra køretøj: findes der allerede et køretøj med
--      samme model og plade, som sx-fleet ikke har bundet, oprettes intet. En administrator afklarer.
--   6. Udleverede køretøjer (issue_state = "issued") og køretøjer med personer i fjernes aldrig af motoren.
--   7. Intet repareres eller optankes: standen sættes fra databasen ved oprettelse og gemmes før fjernelse ud
--      fra målinger fra køretøjets netværksejer. Mangler en måling, bevares den senest gemte stand.

local Engine = {}

local LOSS_WINDOW_MS, LOSS_LIMIT, LOSS_COOLDOWN_MS = 5 * 60 * 1000, 3, 10000
local APPLY_RETRY_MS, SAMPLE_TIMEOUT_MS, SAVE_EVERY_MS = 3000, 1500, 15000
local SPAWN_RETRY_MS, BLOCKED_RETRY_MS = 5000, 2000
local TRIP_SAVE_MS, MAX_SPEED_MS, MIN_STEP_M = 60000, 90, 0.5
local REJECT_LOG_M, REJECT_LOG_EVERY_MS = 100, 60000
local KVP = "sx-fleet:garage:bindings"
local BOOT_TOLERANCE_MS = 5000

local function xyz(v)
    if type(v) ~= "table" and type(v) ~= "userdata" and type(v) ~= "vector3" then return 0, 0, 0 end
    return tonumber(v.x) or tonumber(v[1]) or 0, tonumber(v.y) or tonumber(v[2]) or 0,
        tonumber(v.z) or tonumber(v[3]) or 0
end

local function dist2(ax, ay, az, bx, by, bz)
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return dx * dx + dy * dy + dz * dz
end

local function trimPlate(p)
    if type(p) ~= "string" then return "" end
    return (p:upper():gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Kontrol af en måling fra klienten. Kun kendte felter i gyldige intervaller. Returnerer en ren kopi.
local function intList(list, max)
    if list == nil then return {} end
    if type(list) ~= "table" or #list > max + 1 then return nil end
    local out, seen = {}, {}
    for _, v in ipairs(list) do
        if math.type(v) ~= "integer" or v < 0 or v > max or seen[v] then return nil end
        seen[v] = true
        out[#out + 1] = v
    end
    table.sort(out)
    return out
end

local RANGES = { engine = { -4000, 1000 }, body = { 0, 1000 }, tank = { -1000, 1000 }, fuel = { 0, 100 },
    dirt = { 0, 15 } }

function Engine.validSample(s)
    if type(s) ~= "table" then return nil end
    local out = {}
    for k, r in pairs(RANGES) do
        local v = s[k]
        if type(v) ~= "number" or v ~= v or v < r[1] or v > r[2] then return nil end
        out[k] = math.floor(v * 10 + 0.5) / 10
    end
    out.tyres = intList(s.tyres, 7)
    out.doors = intList(s.doors, 5)
    out.windows = intList(s.windows, 7)
    if not out.tyres or not out.doors or not out.windows then return nil end
    for k in pairs(s) do
        if RANGES[k] == nil and k ~= "tyres" and k ~= "doors" and k ~= "windows" then return nil end
    end
    return out
end

---Modellens grundflade fra ejeren { w, l } i meter (parkeringskontrollen), ellers nil.
function Engine.validSize(s)
    if type(s) ~= "table" then return nil end
    local w, l = s.w, s.l
    if type(w) ~= "number" or type(l) ~= "number" or w ~= w or l ~= l then return nil end
    if w < 0.3 or w > 6 or l < 0.8 or l > 25 then return nil end
    return { w = w, l = l }
end

---Fysisk tilstand ud fra en måling: "destroyed", "damaged" eller "intact".
function Engine.physicalOf(s, c)
    if s.engine <= c.DestroyedEngine then return "destroyed" end
    if s.body < c.DamagedBody or s.engine < c.DamagedEngine or #s.tyres > 0 or #s.doors > 0 or #s.windows > 0 then
        return "damaged"
    end
    return "intact"
end

local function sameSample(a, b)
    if not a or not b then return false end
    for k in pairs(RANGES) do
        if a[k] ~= b[k] then return false end
    end
    for _, k in ipairs({ "tyres", "doors", "windows" }) do
        if #a[k] ~= #b[k] then return false end
        for i = 1, #a[k] do
            if a[k][i] ~= b[k][i] then return false end
        end
    end
    return true
end

---@param o table { n, clock: fun(): integer, garage, stations, registry, log: fun(level, key, params),
---  send: fun(src, name, payload), resource: string, newToken: fun(): string, categories: table }
function Engine.new(o)
    local n, garage = o.n, o.garage
    -- sizes: modellens grundflade { w, l } i meter, målt af ejeren (parkeringskontrollen, F5b).
    local e = { vehicles = {}, sizes = {} }
    local byEntity, byToken, pendingDeletes, queue = {}, {}, {}, {}
    local stats = { spawned = 0, removed = 0, losses = 0, postponed = 0, failures = 0 }
    local absentSince = {}
    local saveTrip

    local function log(level, key, params) o.log(level, key, params or {}) end

    local function rtLabel(rt) return rt.row.unit end

    -- Køretøjstypen til CreateVehicleServerSetter. En forkert type giver en entity, som serveren kender, men som
    -- ingen klient kan se (fund i F7 med en add-on-model). Typen måles derfor af en klient pr. model (e.types) og
    -- går forud for kategoriens type.
    local VEHICLE_TYPES = { automobile = true, bike = true, boat = true, heli = true, plane = true,
        submarine = true, trailer = true, train = true }
    -- Målte køretøjstyper huskes på tværs af genstart (KVP), så et køretøj skabes rigtigt første gang.
    local TYPES_KVP = "sx-fleet:garage:types"
    e.types = {}
    do
        local text = n.GetResourceKvpString and n.GetResourceKvpString(TYPES_KVP)
        local ok, data = pcall(n.json.decode, text or "")
        if ok and type(data) == "table" then
            for m, t in pairs(data) do
                if type(m) == "string" and VEHICLE_TYPES[t] then e.types[m] = t end
            end
        end
    end
    local typesAskedAt = 0
    local function vehicleType(rt)
        local measured = e.types[tostring(rt.row.model):lower()]
        if measured then return measured end
        local c = o.categories[rt.row.category]
        return c and c.type or "automobile"
    end

    local function present(rt)
        local r = rt.row
        return r.archived_at == nil and r.station ~= nil and r.space ~= nil
            and (r.car_state or "space") == "space" -- bilen står på sin plads (F5b)
            and o.stations.space(r.station, r.space) ~= nil
            and (r.availability == "ready" or r.availability == "not_ready" or r.availability == "blocked"
                or r.availability == "workshop") -- værkstedet er på stationen: køretøjet står på sin plads
    end

    local function unbind(rt)
        if rt.entity and byEntity[rt.entity] == rt then byEntity[rt.entity] = nil end
        if rt.token then byToken[rt.token] = nil end
        rt.entity, rt.netId, rt.token, rt.owner, rt.applied, rt.removing = nil, nil, nil, nil, false, nil
        if rt.trip then rt.trip.last = nil end -- ingen afstand mellem to entities
    end

    local function bind(rt, entity, applied)
        local other = byEntity[entity]
        if other and other ~= rt then unbind(other) end
        rt.gen = (rt.gen or 0) + 1
        rt.entity = entity
        rt.netId = n.NetworkGetNetworkIdFromEntity(entity)
        rt.token = o.newToken()
        rt.applied = applied == true
        rt.appliedSentAt = nil
        rt.owner = nil
        rt.state = "loaded"
        byEntity[entity] = rt
        byToken[rt.token] = rt
        -- Offentlig markering til klienternes target (vognnummeret er synligt i spillet i forvejen).
        if n.Entity then pcall(function() n.Entity(entity).state:set("sxFleet", rt.row.unit, true) end) end
        -- Det monterede udstyr til sx-bifrost og sx-anpg (statebaggen sxFleetEquip, ejeren 18. december 2026).
        if o.equipmentFor then o.equipmentFor(rt, entity) end
    end

    local function setClarify(rt, reason, entity)
        if rt.state == "clarify" then return end
        rt.state = "clarify"
        rt.clarify = { reason = reason, entity = entity, at = o.clock() }
        log("warn", "garage.clarify", { unit = rtLabel(rt), reason = reason })
        o.registry.history(rt.row.vehicle_uid, "garage.clarify", { reason = reason })
    end

    -- Den bedste kendte stand: seneste gyldige måling, ellers databasens.
    local function bestCondition(rt) return rt.sample or rt.row.vehicle_condition end

    local function persist(rt, eventType, data)
        if not rt.sample or (rt.savedSample and sameSample(rt.sample, rt.savedSample) and not eventType) then
            if eventType then return o.registry.history(rt.row.vehicle_uid, eventType, data) end
            return { ok = true }
        end
        local r = o.registry.saveCondition(rt.row.vehicle_uid, rt.sample,
            eventType and { type = eventType, data = data } or nil)
        if r.ok then
            rt.savedSample = rt.sample
            rt.row.vehicle_condition = rt.sample
            rt.lastSaveAt = o.clock()
        end
        return r
    end

    local function occupied(entity)
        for seat = -1, 6 do
            local ped = n.GetPedInVehicleSeat(entity, seat)
            if ped and ped ~= 0 then return true end
        end
        return false
    end

    -- Spillere i standardverdenen (routing bucket 0) med position.
    local function playerPositions()
        local out = {}
        for _, s in ipairs(n.GetPlayers()) do
            local src = tonumber(s)
            local bucket = n.GetPlayerRoutingBucket and n.GetPlayerRoutingBucket(s) or 0
            if src and (tonumber(bucket) or 0) == 0 then
                local ped = n.GetPlayerPed(s)
                if ped and ped ~= 0 then
                    local x, y, z = xyz(n.GetEntityCoords(ped))
                    out[#out + 1] = { src = src, ped = ped, x = x, y = y, z = z }
                end
            end
        end
        return out
    end

    -- Er pladsen fri? Returnerer (fri, blokerende entity med samme model og plade som køretøjet).
    local function spaceFree(rt, sp, players)
        local c = sp.coords
        local r2 = garage.SpaceClearance * garage.SpaceClearance
        for _, p in ipairs(players) do
            if dist2(p.x, p.y, p.z, c.x, c.y, c.z) <= r2 then return false end
        end
        local hash = n.GetHashKey(rt.row.model)
        for _, veh in ipairs(n.GetAllVehicles()) do
            local x, y, z = xyz(n.GetEntityCoords(veh))
            if dist2(x, y, z, c.x, c.y, c.z) <= r2 then
                if not byEntity[veh] and n.GetEntityModel(veh) == hash
                    and trimPlate(n.GetVehicleNumberPlateText(veh)) == trimPlate(rt.row.plate) then
                    return false, veh
                end
                return false
            end
        end
        return true
    end

    local function enqueue(rt)
        if rt.state ~= "unloaded" then return end
        if rt.retryAt and o.clock() < rt.retryAt then return end
        rt.state = "queued"
        queue[#queue + 1] = rt
    end

    local function spawn(rt, players)
        if rt.state ~= "queued" then return false end
        if rt.entity then -- aldrig to entities for samme vehicleUid
            rt.state = "loaded"
            return false
        end
        local sp = e.anchor(rt)
        if not sp then
            rt.state = "unloaded"
            return false
        end
        local free, twin = spaceFree(rt, sp, players)
        if twin then
            setClarify(rt, "existing_entity", twin)
            return false
        end
        if not free then
            stats.postponed = stats.postponed + 1
            rt.state, rt.retryAt = "unloaded", o.clock() + BLOCKED_RETRY_MS
            rt.blockedAt = o.clock() -- portalen viser pladsen som blokeret (F11)
            return false
        end
        local c = sp.coords
        -- Et parkeringsfelt ligger på jorden: bilen skabes lidt over det og lander selv (en gemt position er
        -- bilens egen og bruges uændret).
        local lift = rawget(sp, "id") ~= nil and 0.6 or 0
        local entity = n.CreateVehicleServerSetter(n.GetHashKey(rt.row.model), vehicleType(rt), c.x, c.y, c.z + lift,
            (c.h or 0) + 0.0)
        if not entity or entity == 0 or not n.DoesEntityExist(entity) then
            stats.failures = stats.failures + 1
            rt.state, rt.retryAt = "unloaded", o.clock() + SPAWN_RETRY_MS
            log("warn", "garage.spawn_failed", { unit = rtLabel(rt), model = rt.row.model })
            return false
        end
        n.SetVehicleNumberPlateText(entity, rt.row.plate)
        n.SetVehicleDoorsLocked(entity, 2) -- parkerede og genskabte udleverede køretøjer er låst
        rt.locked = true
        if n.SetEntityOrphanMode then n.SetEntityOrphanMode(entity, 2) end
        bind(rt, entity, false)
        rt.loadedAt = o.clock()
        stats.spawned = stats.spawned + 1
        log("debug", "garage.spawned", { unit = rtLabel(rt), station = rt.row.station, space = rt.row.space })
        return true
    end

    -- Kilometertæller og senest gyldige position for udleverede køretøjer.
    saveTrip = function(rt)
        if not rt.trip or not rt.trip.dirty then return end
        local r = o.registry.saveTrip(rt.row.vehicle_uid, rt.trip.odometer, rt.trip.position)
        if r.ok then
            rt.trip.dirty, rt.trip.savedAt = false, o.clock()
            rt.row.odometer_m, rt.row.last_position = math.floor(rt.trip.odometer), rt.trip.position
        end
    end

    local function measureTrip(rt, now)
        rt.trip = rt.trip or { odometer = tonumber(rt.row.odometer_m) or 0, savedAt = now }
        local x, y, z = xyz(n.GetEntityCoords(rt.entity))
        local h = n.GetEntityHeading and n.GetEntityHeading(rt.entity) or 0.0
        local t = rt.trip
        if t.last then
            local d = math.sqrt(dist2(x, y, z, t.last.x, t.last.y, t.last.z))
            local dt = math.max(1, now - t.last.at) / 1000
            -- Værn: kun skridt med en fører og en mulig hastighed tæller (ikke teleport eller admin-flytning).
            local driver = n.GetPedInVehicleSeat(rt.entity, -1)
            if d >= MIN_STEP_M and d / dt <= MAX_SPEED_MS and driver and driver ~= 0 then
                t.odometer = t.odometer + d
                t.dirty = true
            elseif d >= REJECT_LOG_M and d / dt > MAX_SPEED_MS
                and now - (t.rejectLoggedAt or 0) >= REJECT_LOG_EVERY_MS then
                -- Spring (teleport, admin-flytning) tælles ikke med, men logges, så de kan ses.
                t.rejectLoggedAt = now
                o.registry.history(rt.row.vehicle_uid, "odometer.rejected", { meters = math.floor(d) })
            end
            if d >= MIN_STEP_M then
                t.position = { x = math.floor(x * 10) / 10, y = math.floor(y * 10) / 10, z = math.floor(z * 10) / 10,
                    h = math.floor(h) }
                t.dirty = true
            end
        end
        t.last = { x = x, y = y, z = z, at = now }
        if t.dirty and now - t.savedAt >= TRIP_SAVE_MS then saveTrip(rt) end
    end

    local function deleteEntity(entity)
        pendingDeletes[entity] = (pendingDeletes[entity] or 0) + 1
        n.DeleteEntity(entity)
    end

    -- Fjerner et indlæst køretøj efter plan. Returnerer true, når det er væk.
    local function removeNow(rt, reason)
        local entity = rt.entity
        if not entity then return true end
        if rt.row.issue_state == "issued" or occupied(entity) then
            rt.removing = nil
            return false
        end
        local saved = persist(rt, "garage.unloaded", { reason = reason })
        if not saved.ok then
            rt.removing = nil -- prøv igen senere; fjern aldrig uden gemt stand
            log("warn", "garage.save_failed", { unit = rtLabel(rt) })
            return false
        end
        unbind(rt)
        deleteEntity(entity)
        rt.state = "unloaded"
        stats.removed = stats.removed + 1
        return true
    end

    local function requestRemoval(rt, reason)
        if rt.removing or rt.state ~= "loaded" then return end
        if rt.row.issue_state == "issued" then return end
        local owner = n.NetworkGetEntityOwner(rt.entity)
        rt.removing = { reason = reason, at = o.clock() }
        if owner and owner > 0 and rt.applied then
            o.send(owner, "garage:sample", { netId = rt.netId, token = rt.token })
        else
            removeNow(rt, reason) -- ingen ejer: ingen nyere måling er mulig
        end
    end

    local function technicalLoss(rt, why)
        unbind(rt)
        rt.state = "unloaded"
        stats.losses = stats.losses + 1
        local now = o.clock()
        rt.losses = rt.losses or {}
        local recent = {}
        for _, t in ipairs(rt.losses) do
            if now - t < LOSS_WINDOW_MS then recent[#recent + 1] = t end
        end
        recent[#recent + 1] = now
        rt.losses = recent
        rt.retryAt = now + LOSS_COOLDOWN_MS
        log("warn", "garage.technical_loss", { unit = rtLabel(rt), reason = why })
        persist(rt, "garage.technical_loss", { reason = why })
        if rt.row.issue_state == "issued" then
            -- Et udleveret køretøj genskabes ikke af sig selv efter et tab under brug: kontrolleret afklaring.
            saveTrip(rt)
            setClarify(rt, "issued_loss")
        elseif #recent >= LOSS_LIMIT then
            setClarify(rt, "repeated_loss")
        end
    end

    -- Offentlige funktioner -------------------------------------------------------------------------------

    function e.add(row)
        local rt = e.vehicles[row.vehicle_uid]
        if rt then
            rt.row = row
            return rt
        end
        rt = { row = row, state = "unloaded", gen = 0 }
        e.vehicles[row.vehicle_uid] = rt
        return rt
    end

    function e.load(rows)
        for _, row in ipairs(rows) do e.add(row) end
    end

    function e.byUnit(unit)
        for _, rt in pairs(e.vehicles) do
            if rt.row.unit == unit or rt.row.vehicle_uid == unit or trimPlate(rt.row.plate) == trimPlate(unit) then
                return rt
            end
        end
    end

    ---Én omgang: tilstedeværelse, kontrol af bindinger, ejere, kø og gemning.
    function e.tick()
        local now = o.clock()
        local players = playerPositions()

        -- Modeller uden målt type: én spiller måler dem (højst hvert 30. sekund).
        if players[1] and now - typesAskedAt >= 30000 then
            local want, seen = {}, {}
            for _, rt in pairs(e.vehicles) do
                local m = tostring(rt.row.model):lower()
                if rt.row.archived_at == nil and not e.types[m] and not seen[m] and #want < 64 then
                    seen[m] = true
                    want[#want + 1] = m
                end
            end
            if #want > 0 then
                typesAskedAt = now
                o.send(players[1].src, "garage:types", { models = want })
            end
        end

        -- Kontrol af bindinger (regel 3 og 4): entity væk eller anden model = teknisk tab.
        for _, rt in pairs(e.vehicles) do
            if rt.entity then
                if not n.DoesEntityExist(rt.entity) then
                    technicalLoss(rt, "missing")
                elseif n.GetEntityModel(rt.entity) ~= n.GetHashKey(rt.row.model) then
                    byEntity[rt.entity] = nil -- nummeret tilhører nu en anden entity
                    rt.entity = nil
                    technicalLoss(rt, "replaced")
                end
            end
        end

        -- Tilstedeværelse pr. station.
        local model = garage.Model
        for id, st in pairs(o.stations.all()) do
            local near, inside = false, false
            if st.center then
                local l2, u2 = st.LoadDistance * st.LoadDistance, st.UnloadDistance * st.UnloadDistance
                for _, p in ipairs(players) do
                    local d = dist2(p.x, p.y, p.z, st.center.x, st.center.y, st.center.z)
                    if d <= l2 then near = true end
                    if d <= u2 then inside = true end
                end
            end
            if inside then absentSince[id] = nil elseif not absentSince[id] then absentSince[id] = now end
            for _, rt in pairs(e.vehicles) do
                if rt.row.station == id and rt.row.issue_state == "parked"
                    and (rt.row.car_state or "space") == "space" then
                    if present(rt) and (model == "permanent" or (model == "dynamic" and near)) then
                        if rt.removing then rt.removing = nil end -- en spiller er kommet tilbage
                        enqueue(rt)
                    elseif rt.state == "loaded" then
                        local away = absentSince[id] and now - absentSince[id] >= garage.UnloadDelay * 1000
                        if model == "classic" or not present(rt) or (model == "dynamic" and away) then
                            requestRemoval(rt, model == "classic" and "classic" or "away")
                        end
                    elseif rt.state == "queued" and not (model == "permanent" or near) then
                        rt.state = "unloaded"
                    end
                end
            end
        end

        -- Udleverede køretøjer og biler, der ikke står på en plads (værksted, ude), genskabes på senest gyldige
        -- position, når en spiller er i nærheden. De fjernes aldrig af motoren.
        for _, rt in pairs(e.vehicles) do
            local roaming = rt.row.issue_state == "issued" or (rt.row.car_state or "space") ~= "space"
            if roaming and rt.state == "unloaded" and rt.row.archived_at == nil then
                local a = e.anchor(rt)
                if a then
                    local l2 = garage.LoadDistance * garage.LoadDistance
                    for _, p in ipairs(players) do
                        if dist2(p.x, p.y, p.z, a.coords.x, a.coords.y, a.coords.z) <= l2 then
                            enqueue(rt)
                            break
                        end
                    end
                end
            elseif rt.row.issue_state == "issued" and rt.state == "loaded" and rt.entity then
                measureTrip(rt, now)
            end
        end

        -- Ejere: anvend den gemte stand hos ejeren, og bed ejeren om målinger.
        for _, rt in pairs(e.vehicles) do
            if rt.state == "loaded" and rt.entity then
                local owner = n.NetworkGetEntityOwner(rt.entity)
                owner = (owner and owner > 0) and owner or nil
                if owner ~= rt.owner then
                    rt.owner = owner
                    rt.appliedSentAt = nil
                    if owner then o.send(owner, "garage:watch", { netId = rt.netId, token = rt.token }) end
                end
                if owner and not rt.applied and (not rt.appliedSentAt or now - rt.appliedSentAt >= APPLY_RETRY_MS) then
                    rt.appliedSentAt = now
                    if rt.extras == nil and o.extrasFor then rt.extras = o.extrasFor(rt) or false end
                    o.send(owner, "garage:apply", { netId = rt.netId, token = rt.token, plate = rt.row.plate,
                        condition = bestCondition(rt), fix = rt.fixNext == true, extras = rt.extras or nil })
                end
                if rt.removing and now - rt.removing.at >= SAMPLE_TIMEOUT_MS then
                    removeNow(rt, rt.removing.reason)
                end
                if rt.sample and not sameSample(rt.sample, rt.savedSample)
                    and now - (rt.lastSaveAt or 0) >= SAVE_EVERY_MS then
                    persist(rt)
                end
            end
        end

        -- Køen: højst SpawnsPerTick oprettelser pr. omgang. Resten venter til næste omgang.
        local made, rest = 0, {}
        for _, rt in ipairs(queue) do
            if rt.state == "queued" then
                if made < garage.SpawnsPerTick then
                    if spawn(rt, players) then made = made + 1 end
                else
                    rest[#rest + 1] = rt
                end
            end
        end
        queue = rest
    end

    ---entityRemoved fra FXServer.
    function e.onEntityRemoved(entity)
        local pending = pendingDeletes[entity]
        if pending then
            pendingDeletes[entity] = pending > 1 and pending - 1 or nil
            return "planned"
        end
        local rt = byEntity[entity]
        if not rt or rt.entity ~= entity then return "foreign" end
        technicalLoss(rt, "removed")
        return "loss"
    end

    -- Finder bindingen ud fra klientens netId og token. netId alene er aldrig nok.
    local function resolve(src, netId, token)
        local rt = type(token) == "string" and byToken[token] or nil
        if not rt or not rt.entity or math.type(netId) ~= "integer" then return nil end
        if n.NetworkGetEntityFromNetworkId(netId) ~= rt.entity then return nil end
        if n.NetworkGetEntityOwner(rt.entity) ~= src then return nil end
        return rt
    end

    function e.onApplied(src, netId, token)
        local rt = resolve(src, netId, token)
        if not rt then return false end
        rt.applied = true
        rt.fixNext = nil
        return true
    end

    ---Målte køretøjstyper fra en klient. En entity, der er skabt med en anden type, fjernes og skabes igen.
    function e.onTypes(types)
        for model, t in pairs(type(types) == "table" and types or {}) do
            if type(model) == "string" and #model <= 32 and VEHICLE_TYPES[t] then
                local m = model:lower()
                if e.types[m] ~= t then
                    e.types[m] = t
                    if n.SetResourceKvp then pcall(n.SetResourceKvp, TYPES_KVP, n.json.encode(e.types)) end
                    for _, rt in pairs(e.vehicles) do
                        local ent = rt.entity or (rt.clarify and rt.clarify.entity)
                        if tostring(rt.row.model):lower() == m and ent and n.GetVehicleType
                            and n.DoesEntityExist(ent) then
                            local actual = n.GetVehicleType(ent)
                            if actual and actual ~= t then
                                local info = { unit = rtLabel(rt), model = rt.row.model, actual = tostring(actual),
                                    expected = t }
                                -- Udleverede, flyttede eller besatte køretøjer røres ikke. De skabes med den rigtige
                                -- type næste gang, de indlæses på pladsen. removeNow gemmer standen først.
                                local keep = rt.row.issue_state == "issued" or (rt.row.car_state or "space") ~= "space"
                                    or occupied(ent)
                                if keep then
                                    log("warn", "garage.type_mismatch_kept", info)
                                elseif rt.entity then
                                    if removeNow(rt, "type") then log("warn", "garage.type_mismatch", info) end
                                else
                                    log("warn", "garage.type_mismatch", info)
                                    n.DeleteEntity(ent)
                                    rt.state, rt.clarify = "unloaded", nil
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    function e.onSample(src, netId, token, sample, size)
        local rt = resolve(src, netId, token)
        if not rt or not rt.applied then return false end
        local clean = Engine.validSample(sample)
        if not clean then return false end
        -- Modellens faktiske mål gemmes pr. model, så alle biler af samme model bruger dem.
        local measured = Engine.validSize(size)
        if measured then
            rt.size = measured
            e.sizes[rt.row.model] = measured
        end
        rt.sample = clean
        rt.sampleAt = o.clock()
        -- Fysisk tilstand: kun fra ejerens målinger. Ødelagt kræver to målinger i træk.
        -- Totalskade sættes aldrig her.
        if o.condition and rt.row.physical ~= "total_loss" then
            local p = Engine.physicalOf(clean, o.condition)
            if p == "destroyed" then
                rt.destroyedHits = (rt.destroyedHits or 0) + 1
                if rt.destroyedHits < 2 then p = rt.row.physical end
            else
                rt.destroyedHits = 0
            end
            if p ~= rt.row.physical then
                local from = rt.row.physical
                if o.registry.setPhysical(rt.row.vehicle_uid, p, from, rt.row.unit).ok then rt.row.physical = p end
            end
        end
        if rt.removing then removeNow(rt, rt.removing.reason) end
        return true
    end

    ---Administrativ afklaring: "adopt" (overtag den fundne entity), "remove" (slet den) eller "release"
    ---(intet findes; køretøjet kan indlæses igen). actor bruges i historikken.
    function e.resolveClarify(rt, action, actor)
        if rt.state ~= "clarify" then return false, "not_clarify" end
        local found = rt.clarify and rt.clarify.entity
        local valid = found and n.DoesEntityExist(found) and n.GetEntityModel(found) == n.GetHashKey(rt.row.model)
            and trimPlate(n.GetVehicleNumberPlateText(found)) == trimPlate(rt.row.plate) and not byEntity[found]
        if action == "adopt" then
            if not valid then return false, "no_entity" end
            bind(rt, found, true) -- entity'ens aktuelle stand er sandheden. Den overskrives ikke
        elseif action == "remove" then
            if valid then deleteEntity(found) end
            rt.state = "unloaded"
        elseif action == "release" then
            if valid then return false, "entity_exists" end
            rt.state = "unloaded"
        else
            return false, "action"
        end
        rt.clarify, rt.losses, rt.retryAt = nil, nil, nil
        o.registry.history(rt.row.vehicle_uid, "garage.clarified", { action = action }, actor)
        return true
    end

    -- Genstart af sx-fleet (samme serveropstart): bindinger gemmes i en server-KVP og genskabes kun, hvis
    -- entity, model og plade passer. Klientdata bruges aldrig.
    local function bootMarker() return (n.os.time() * 1000) - n.GetGameTimer() end

    function e.stop()
        local list = {}
        for uid, rt in pairs(e.vehicles) do
            if rt.entity and n.DoesEntityExist(rt.entity) then
                list[#list + 1] = { uid = uid, entity = rt.entity, model = n.GetHashKey(rt.row.model),
                    plate = rt.row.plate }
            end
        end
        n.SetResourceKvp(KVP, n.json.encode({ boot = bootMarker(), list = list }))
        return #list
    end

    function e.restore()
        local text = n.GetResourceKvpString(KVP)
        n.DeleteResourceKvp(KVP)
        local rebound = 0
        if text then
            local ok, data = pcall(n.json.decode, text)
            if ok and type(data) == "table" and math.abs((tonumber(data.boot) or 0) - bootMarker())
                <= BOOT_TOLERANCE_MS then
                for _, b in ipairs(type(data.list) == "table" and data.list or {}) do
                    local rt = e.vehicles[b.uid]
                    local ent = math.type(b.entity) == "integer" and b.entity or nil
                    if rt and ent and not rt.entity and not byEntity[ent] and n.DoesEntityExist(ent)
                        and n.GetEntityModel(ent) == b.model and b.model == n.GetHashKey(rt.row.model)
                        and trimPlate(n.GetVehicleNumberPlateText(ent)) == trimPlate(rt.row.plate) then
                        bind(rt, ent, true)
                        rebound = rebound + 1
                        -- Er pladsen flyttet i garage.lua, flyttes en bil, der aldrig er kørt fra den, til det nye
                        -- felt: den fjernes og skabes igen dér af den almindelige indlæsning.
                        local a = rt.row.last_position == nil and rt.row.issue_state ~= "issued" and present(rt)
                            and e.anchor(rt)
                        if a then
                            local x, y = xyz(n.GetEntityCoords(ent))
                            if dist2(x, y, 0, a.coords.x, a.coords.y, 0) > 1.0 then removeNow(rt, "space_moved") end
                        end
                    end
                end
            end
        end
        -- Ukendte køretøjer med samme model og plade som et ubundet flådekøretøj: afklaring, aldrig en dublet.
        local byPlate = {}
        for _, rt in pairs(e.vehicles) do
            if not rt.entity and rt.row.archived_at == nil then byPlate[trimPlate(rt.row.plate)] = rt end
        end
        local unclear = 0
        for _, veh in ipairs(n.GetAllVehicles()) do
            if not byEntity[veh] then
                local rt = byPlate[trimPlate(n.GetVehicleNumberPlateText(veh))]
                if rt and n.GetEntityModel(veh) == n.GetHashKey(rt.row.model) then
                    setClarify(rt, "existing_entity", veh)
                    unclear = unclear + 1
                end
            end
        end
        return rebound, unclear
    end

    ---Hvor køretøjet skal stå: på senest gyldige position, også på en plads (bilen står, hvor den blev parkeret,
    ---F5b). Uden position: på pladsen.
    ---@return { coords: table }?
    function e.anchor(rt)
        local p = rt.row.last_position
        if type(p) == "table" and tonumber(p.x) then
            return { coords = { x = tonumber(p.x), y = tonumber(p.y), z = tonumber(p.z) or 0, h = tonumber(p.h) or 0 } }
        end
        return o.stations.space(rt.row.station, rt.row.space)
    end

    ---Indlæs et parkeret køretøj med det samme (klassisk model ved udlevering). Returnerer true, når det findes.
    function e.loadNow(rt)
        if rt.entity then return true end
        if rt.state == "clarify" then return false end
        rt.state, rt.retryAt = "queued", nil
        return spawn(rt, playerPositions())
    end

    ---Planlagt fjernelse (fx efter aflevering). Fjernes kun, når ingen er i køretøjet.
    function e.release(rt, reason)
        if not rt.entity then return true end
        return removeNow(rt, reason)
    end

    ---Fjerner et arkiveret køretøj (solgt eller udfaset, F7) fra motoren. Enheden fjernes først, standen gemmes.
    function e.forget(rt)
        if rt.entity and not removeNow(rt, "archived") then return false end
        e.vehicles[rt.row.vehicle_uid] = nil
        return true
    end

    function e.setLocked(rt, locked)
        if not rt.entity then return false end
        n.SetVehicleDoorsLocked(rt.entity, locked and 2 or 1)
        rt.locked = locked
        return true
    end

    ---Gem kilometertal og position nu (fx ved aflevering).
    function e.flushTrip(rt)
        if rt.entity and rt.row.issue_state == "issued" then measureTrip(rt, o.clock()) end
        return rt.trip and rt.trip.odometer or tonumber(rt.row.odometer_m) or 0, rt.trip and rt.trip.position
    end

    ---Reparation på værkstedet (en aktiv handling): den nye stand sættes hos ejeren med SetVehicleFixed. Indtil
    ---ejeren har bekræftet, ignoreres målinger (de ville vise de gamle skader).
    function e.applyRepair(rt, fixed)
        rt.sample, rt.savedSample, rt.row.vehicle_condition = fixed, fixed, fixed
        rt.destroyedHits = 0
        if rt.entity then
            rt.applied, rt.appliedSentAt, rt.fixNext = false, nil, true
        end
    end

    ---Bjærgning: køretøjet fjernes, hvor det er, og vender tilbage til sin plads på stationen. Afklaring ophæves.
    function e.towHome(rt)
        rt.trip = nil
        if rt.state == "clarify" then
            rt.state, rt.clarify, rt.losses, rt.retryAt = "unloaded", nil, nil, nil
        end
        if rt.entity then return removeNow(rt, "towed") end
        return true
    end

    function e.isOccupied(rt) return rt.entity ~= nil and occupied(rt.entity) end

    function e.byEntity(entity) return byEntity[entity] end

    function e.bestCondition(rt) return bestCondition(rt) end

    function e.markSaved(rt)
        rt.savedSample = rt.sample
        if rt.sample then rt.row.vehicle_condition = rt.sample end
    end

    function e.stats()
        local s = { total = 0, loaded = 0, queued = 0, clarify = 0, issued = 0 }
        for _, rt in pairs(e.vehicles) do
            s.total = s.total + 1
            if rt.state == "loaded" then s.loaded = s.loaded + 1 end
            if rt.state == "queued" then s.queued = s.queued + 1 end
            if rt.state == "clarify" then s.clarify = s.clarify + 1 end
            if rt.row.issue_state == "issued" then s.issued = s.issued + 1 end
        end
        for k, v in pairs(stats) do s[k] = v end
        return s
    end

    -- Kun til tests og statuskommandoen.
    e._byEntity, e._pending = byEntity, pendingDeletes

    return e
end

return Engine
