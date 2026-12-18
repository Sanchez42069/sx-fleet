-- Garage Creator på serveren (F5c, ADR-0011). Kun administratorer (handlingen garage.creator, ACE sx-fleet.admin).
--
-- Stationer gemmes i sx_fleet_station_setups og erstatter stationen med samme id fra config/garage.lua. En gemt
-- station gælder med det samme uden genstart: stationerne skiftes ud i hukommelsen, og alle klienter får besked.
-- Køretøjer og historik går aldrig tabt:
--   * en plads, hvor en bil er parkeret, kan flyttes, men ikke slettes, og bilen bliver stående, hvor den er,
--   * en station med køretøjer kan ikke slettes.
-- Stationen sendes som JSON i dele, fordi net-payloads højst må være 8 KB.

local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Events = require("shared.events")
local Garage = require("server.modules.garage.init")
local Stations = require("server.modules.stations")

local Creator = {}

local UPLOAD_TTL_MS = 60000

local function fail(code, reason, extra)
    local details = { reason = reason }
    for k, v in pairs(extra or {}) do details[k] = v end
    return Result.fail(code, { details = details })
end

local function moved(a, b)
    local function d(x, y) return math.abs((tonumber(x) or 0) - (tonumber(y) or 0)) end
    return d(a.coords.x, b.coords.x) > 0.01 or d(a.coords.y, b.coords.y) > 0.01 or d(a.coords.z, b.coords.z) > 0.01
        or d(a.coords.h, b.coords.h) > 0.1
end

---@param app table
function Creator.start(app)
    local g = Garage.current
    if not g or g.disabled then return end
    local n, res, core = app.natives, app.resource, app.core

    local rpc = Rpc.new({
        resource = res, product = app.product, specs = Events, access = app.access, framework = app.framework,
        idem = core.idem, queue = core.queue, store = core.store,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        TriggerClientEvent = n.TriggerClientEvent, source = function() return app.env.source end,
        clock = n.GetGameTimer,
        log = function(level, key, params) app.log:write(level, app:t(key, params)) end,
    })

    ---Alle stationer, som de er gemt (uden de felter, Fleet selv beregner).
    local function stationList()
        local merged = Stations.merge(g.raw, g.setups)
        local list = {}
        for id, st in pairs(merged.Stations) do
            -- En etage gemt med en tekstnøgle (fejl i 0.8.0 før rettelsen) vises med teksten.
            for _, f in ipairs(type(st.floors) == "table" and st.floors or {}) do
                if type(f.label) == "string" and f.label:sub(1, 4) == "nui." then f.label = app:t(f.label) end
            end
            list[#list + 1] = { id = id, setup = st, source = g.setups[id] and "creator" or "config" }
        end
        table.sort(list, function(a, b) return a.id < b.id end)
        return list
    end

    ---Pladser, hvor en bil er parkeret: station → plads → vognnummer.
    local function occupied()
        local out = {}
        for _, rt in pairs(g.engine.vehicles) do
            local r = rt.row
            if r.archived_at == nil and r.station and r.space and (r.car_state or "space") == "space" then
                out[r.station] = out[r.station] or {}
                out[r.station][r.space] = r.unit
            end
        end
        return out
    end

    local function models()
        local seen, list = {}, {}
        for _, rt in pairs(g.engine.vehicles) do
            local m = rt.row.model
            if m and not seen[m] then
                seen[m] = true
                list[#list + 1] = m
            end
        end
        if #list == 0 then list[1] = "police" end
        table.sort(list)
        return list
    end

    local function categories()
        local list = {}
        for key, c in pairs(app.config.Categories or {}) do list[#list + 1] = { key = key, label = c.label or key } end
        table.sort(list, function(a, b) return a.label < b.label end)
        return list
    end

    local function rules()
        local p = app.config.Parking
        return { tolerance = p.Tolerance, maxAngle = p.MaxAngle, spaceWidth = p.SpaceWidth,
            spaceLength = p.SpaceLength, heightTolerance = p.HeightTolerance, seconds = p.Seconds }
    end

    local function snapshot()
        return { stations = stationList(), occupied = occupied() }
    end

    rpc.handle(res .. ":sv:creator:open", {
        context = function() return Result.ok({}) end,
        key = function() return "creator" end,
        run = function()
            local s = snapshot()
            s.models, s.categories, s.rules = models(), categories(), rules()
            return Result.ok(s)
        end,
    })

    -- Gem en station ------------------------------------------------------------------------------------------

    local function apply(src, doc)
        if type(doc) ~= "table" or type(doc.id) ~= "string" or not doc.id:match("^[a-z0-9_]+$") or #doc.id > 32 then
            return fail("invalid_argument", "station_id")
        end
        local id, deleted = doc.id, doc.deleted == true
        if not deleted and type(doc.setup) ~= "table" then return fail("invalid_argument", "setup") end
        local setups = {}
        for k, v in pairs(g.setups) do setups[k] = v end
        setups[id] = deleted and { deleted = true, setup = {} } or { setup = doc.setup }
        local prepared, problems = Stations.prepare(Stations.merge(g.raw, setups))
        if not prepared then return fail("invalid_argument", "invalid", { problems = problems }) end
        local newSt = prepared.Stations[id]

        local repo, now, actor = g.registry.repo, core.clock(), g.issue.actor(src)
        local statements, keep, inUse = {}, {}, {}
        for _, rt in pairs(g.engine.vehicles) do
            local r = rt.row
            if r.archived_at == nil and r.station == id then
                local parked = (r.car_state or "space") == "space" and r.space ~= nil
                if deleted then
                    inUse[#inUse + 1] = r.unit
                elseif parked and not newSt.spaceById[r.space] then
                    inUse[#inUse + 1] = r.unit .. " (" .. r.space .. ")"
                elseif parked and r.last_position == nil then
                    -- Pladsen er flyttet: bilen bliver stående, hvor den er.
                    local old = g.stations.space(id, r.space)
                    if old and moved(old, newSt.spaceById[r.space]) then
                        local p = { x = old.coords.x, y = old.coords.y, z = old.coords.z, h = old.coords.h or 0.0 }
                        if rt.entity then
                            -- En usynlig eller ikke-indlæst bil kan give NaN: så bruges pladsens gamle position.
                            local c = n.GetEntityCoords(rt.entity)
                            local e = { x = tonumber(c and c.x), y = tonumber(c and c.y), z = tonumber(c and c.z),
                                h = n.GetEntityHeading and tonumber(n.GetEntityHeading(rt.entity)) or p.h }
                            if repo.finitePosition(e) then p = e end
                        end
                        keep[#keep + 1] = { rt = rt, p = p }
                        statements[#statements + 1] = repo.setPlaceStatement(r.vehicle_uid, "space", id, r.space,
                            p, now)
                    end
                end
            end
        end
        if #inUse > 0 then
            table.sort(inUse)
            return fail("conflict", deleted and "station_in_use" or "space_in_use", { units = inUse })
        end
        statements[#statements + 1] = repo.stationSetupStatement(id, deleted and {} or doc.setup, deleted, actor, now)
        statements[#statements + 1] = repo.historyStatement({ id = core.newId(), operationId = core.newId(),
            at = now, type = deleted and "station.deleted" or "station.saved", subjectType = "station",
            subjectId = id, actorType = "player", charId = actor.charId, name = actor.name,
            data = { station = id, spaces = newSt and #newSt.spaces or 0 } })
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict", "conflict_db", { code = t.err.code }) end
        for _, k in ipairs(keep) do k.rt.row.last_position = k.p end
        g.setups = setups
        g.stations.replace(prepared)
        app.log:info(app:t(deleted and "creator.deleted" or "creator.saved", { station = id,
            name = actor.name or "?", spaces = newSt and #newSt.spaces or 0 }))
        n.TriggerClientEvent(res .. ":cl:stations:changed", -1, { station = id })
        -- En ny station eller kreds får sin konto i økonomien med det samme.
        local EconomyNet = require("server.modules.economy.net")
        if EconomyNet.rearrange then app.core.queue.push("economy", EconomyNet.rearrange) end
        return Result.ok(snapshot())
    end

    local uploads = {} -- src → { upload, parts, chunks, at }

    rpc.handle(res .. ":sv:creator:save", {
        context = function() return Result.ok({}) end,
        key = function() return "creator" end,
        run = function(req)
            local d, now = req.data, n.GetGameTimer()
            local u = uploads[req.src]
            if d.part == 1 then
                u = { upload = d.upload, parts = d.parts, chunks = {}, at = now }
                uploads[req.src] = u
            end
            if not u or u.upload ~= d.upload or u.parts ~= d.parts or d.part > d.parts
                or now - u.at > UPLOAD_TTL_MS then
                uploads[req.src] = nil
                return fail("invalid_argument", "upload")
            end
            u.chunks[d.part] = d.text
            for i = 1, u.parts do
                if not u.chunks[i] then return Result.ok({ received = d.part }) end
            end
            uploads[req.src] = nil
            local ok, doc = pcall(n.json.decode, table.concat(u.chunks))
            if not ok then return fail("invalid_argument", "json") end
            return apply(req.src, doc)
        end,
    })
    n.AddEventHandler("playerDropped", function() uploads[app.env.source] = nil end)
end

return Creator
