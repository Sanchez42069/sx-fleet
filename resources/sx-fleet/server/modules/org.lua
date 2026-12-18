-- Organisation og adgang (F11). Rollen (job og grad) afgør, hvad en person må, og tilknytningen afgør hvor:
-- Rigspolitiet (alt), en politikreds eller en politistation. Tilknytningen gemmes på karakteren (char_id) i
-- sx_fleet_org_members. Alle portalens sider spørger her, hvilke stationer og konti brugeren må se og ændre.
-- Administrator (ACE sx-fleet.admin) ser altid alt. Organisatorisk ledelse giver ikke tekniske rettigheder.

local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Events = require("shared.events")
local EconomyService = require("server.modules.economy.service")

local Org = {}


-- Bredeste område først: har en person flere roller, gælder den bredeste.
local ORDER = { all = 1, district = 2, station = 3, none = 4 }

---Den rene logik (uden FiveM). o: { cfg, check(src, roleId) -> bool, admin(src) -> bool, charOf(src),
---stations() -> map id -> { district }, members = map charId -> row }
function Org.new(o)
    local org = { members = o.members or {} }
    local cfg = o.cfg

    ---Kredsens nøgle i Districts for en station (samme regel som indkøb og økonomi).
    function org.districtOf(stationId)
        local st = o.stations()[stationId or ""]
        if not st or not st.district or st.district == "" then return nil end
        local want = EconomyService.slug(st.district)
        local keys = {}
        for k in pairs(cfg.Districts or {}) do keys[#keys + 1] = k end
        table.sort(keys)
        for _, k in ipairs(keys) do
            local d = cfg.Districts[k]
            if k == want or EconomyService.slug(d.label) == want or d.number == st.district then return k end
        end
        return nil
    end

    ---Brugerens rolle og område. Returnerer { role, level, at, all, stations = set, districts = set }.
    ---districts er de kredse, brugeren dækker helt (kredskonti og hele kredsens oversigt).
    function org.scope(src)
        local out = { all = false, stations = {}, districts = {}, level = "none" }
        if o.admin(src) then
            out.role, out.level, out.all, out.admin = "admin", "all", true, true
        else
            local best
            for roleId, level in pairs(cfg.Org.Scopes or {}) do
                if o.check(src, roleId) then
                    if not best or ORDER[level] < ORDER[best.level]
                        or (ORDER[level] == ORDER[best.level] and roleId < best.role) then
                        best = { role = roleId, level = level }
                    end
                end
            end
            if best then out.role, out.level = best.role, best.level end
            if out.level ~= "none" and cfg.Org.Model == "global" then out.level, out.all = "all", true end
            if out.level == "all" then out.all = true end
        end
        local stations = o.stations()
        if out.all then
            for id in pairs(stations) do out.stations[id] = true end
            for k in pairs(cfg.Districts or {}) do out.districts[k] = true end
            return out
        end
        local char = o.charOf(src)
        local m = char and org.members[char]
        out.charId = char
        if not m then return out end
        if out.level == "district" and m.level == "district" then
            out.at = m.target
            out.districts[m.target] = true
            for id in pairs(stations) do
                if org.districtOf(id) == m.target then out.stations[id] = true end
            end
        elseif out.level == "station" and m.level == "station" and stations[m.target] then
            out.at = m.target
            out.stations[m.target] = true
        end
        return out
    end

    ---Må brugeren se eller ændre noget på stationen?
    function org.station(scope, stationId) return scope.all or scope.stations[stationId or ""] == true end

    ---Må brugeren se kontoen? Stationskonti følger stationen. Kredskonti ses af den, der dækker kredsen, og af
    ---en flådeansvarlig på en station i kredsen (kun visning; overførsler kræver at dække kredsen).
    function org.account(scope, acc, write)
        if scope.all then return true end
        if not acc then return false end
        if acc.level == "station" then
            local id = acc.station or (acc.id or ""):match("^station:(.+)$")
            return scope.stations[id or ""] == true
        end
        local key = acc.district or (acc.id or ""):match("^district:(.+)$")
        for k in pairs(scope.districts) do
            if k == key or EconomyService.slug((cfg.Districts[k] or {}).label or "") == key then return true end
        end
        if write then return false end
        for id in pairs(scope.stations) do
            local d = org.districtOf(id)
            if d and (d == key or EconomyService.slug((cfg.Districts[d] or {}).label or "") == key) then return true end
        end
        return false
    end

    return org
end

---@param app table
function Org.start(app)
    local n, core, cfg, access = app.natives, app.core, app.config, app.access
    local log = function(level, key, params) app.log:write(level, app:t(key, params)) end
    local repo = require("server.modules.registry.repo").new({ db = app.db, encode = n.json.encode,
        decode = n.json.decode })
    local members = {}
    local q = repo.orgMembers()
    if q.ok then
        for _, r in ipairs(q.data or {}) do members[r.char_id] = r end
    else
        log("error", "org.load_failed", { code = q.err and q.err.code or "?" })
    end

    local function stations()
        local g = require("server.modules.garage.init").current
        return g and g.stations and g.stations.all() or {}
    end
    local function charOf(src)
        local c = app.framework.GetCharacterId(src)
        return c.ok and c.data or nil
    end
    local function nameOf(src)
        local c = app.framework.GetName and app.framework.GetName(src)
        if c and c.ok and type(c.data) == "table" then
            local full = ((c.data.first or "") .. " " .. (c.data.last or "")):gsub("^%s+", ""):gsub("%s+$", "")
            if full ~= "" then return full end
        end
        return n.GetPlayerName and n.GetPlayerName(src) or tostring(src)
    end
    local org = Org.new({ cfg = cfg, members = members, stations = stations, charOf = charOf,
        admin = function(src)
            local d = access.Can(src, "admin.settings", {})
            return d.ok and d.data.allowed == true
        end,
        check = function(src, roleId)
            local d = access.Check(src, { roles = { roleId } }, {})
            return d.ok and d.data.allowed == true
        end })
    Org.current = org

    local rpc = Rpc.new({
        resource = app.resource, product = app.product, specs = Events, access = access,
        framework = app.framework, idem = core.idem, queue = core.queue, store = core.store,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        TriggerClientEvent = n.TriggerClientEvent, source = function() return app.env.source end,
        clock = n.GetGameTimer, log = log,
    })

    local function roleLabel(id)
        if id == "admin" then return app:t("nui.org.admin") end
        return (cfg.Org.Labels or {})[id or ""] or id
    end

    -- Organisationstræet, som brugeren må vælge i: kredse med stationer.
    local function tree(scope)
        local districts, byKey = {}, {}
        local sts = stations()
        local ids = {}
        for id in pairs(sts) do ids[#ids + 1] = id end
        table.sort(ids, function(a, b) return (sts[a].label or a) < (sts[b].label or b) end)
        for _, id in ipairs(ids) do
            if org.station(scope, id) then
                local key = org.districtOf(id) or ""
                local d = byKey[key]
                if not d then
                    local def = cfg.Districts[key]
                    d = { id = key, label = def and def.label or app:t("nui.org.no_district"),
                        number = def and def.number or "", stations = {} }
                    byKey[key] = d
                    districts[#districts + 1] = d
                end
                d.stations[#d.stations + 1] = { id = id, label = sts[id].label or id }
            end
        end
        table.sort(districts, function(a, b) return a.number < b.number end)
        return districts
    end

    local function people()
        local out, seen = {}, {}
        for _, p in ipairs(n.GetPlayers and n.GetPlayers() or {}) do
            local src = tonumber(p)
            local char = src and charOf(src)
            if char then
                local s = org.scope(src)
                seen[char] = true
                local m = members[char]
                out[#out + 1] = { charId = char, name = nameOf(src), role = s.role, roleLabel = roleLabel(s.role),
                    level = s.level, online = true, at = m and m.target, atLevel = m and m.level }
            end
        end
        for char, m in pairs(members) do
            if not seen[char] then
                out[#out + 1] = { charId = char, name = m.name or char, online = false, at = m.target,
                    atLevel = m.level, level = m.level }
            end
        end
        table.sort(out, function(a, b) return (a.name or "") < (b.name or "") end)
        return out
    end

    local function view(src)
        local s = org.scope(src)
        local admin = s.admin == true
        local v = { role = s.role, roleLabel = roleLabel(s.role), level = s.level, at = s.at, all = s.all,
            model = cfg.Org.Model, tree = tree(s), name = nameOf(src) }
        if admin then
            local roles = {}
            for id, level in pairs(cfg.Org.Scopes or {}) do
                local jobs = ((app.accessConfig or {}).roles or {})[id]
                roles[#roles + 1] = { id = id, label = roleLabel(id), level = level, jobs = jobs and jobs.jobs }
            end
            table.sort(roles, function(a, b) return ORDER[a.level] < ORDER[b.level] end)
            local all = { all = true, stations = {}, districts = {} }
            for id in pairs(stations()) do all.stations[id] = true end
            v.admin = { people = people(), roles = roles, everything = tree(all), districts = {} }
            for k, d in pairs(cfg.Districts) do
                v.admin.districts[#v.admin.districts + 1] = { id = k, label = d.label, number = d.number }
            end
            table.sort(v.admin.districts, function(a, b) return a.number < b.number end)
        end
        return v
    end
    Org.view = view

    rpc.handle(app.resource .. ":sv:org:view", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function(req) return Result.ok({ org = view(req.src) }) end,
    })

    rpc.handle(app.resource .. ":sv:org:assign", {
        context = function() return Result.ok({}) end,
        key = function() return "org" end,
        run = function(req)
            local d = req.data
            local by = nameOf(req.src)
            if d.level == "none" then
                local r = repo.orgMemberRemove(d.char)
                if not r.ok then return r end
                members[d.char] = nil
                log("info", "org.unassigned", { char = d.name or d.char, by = by })
                return Result.ok({ org = view(req.src) })
            end
            if d.level == "district" and not cfg.Districts[d.target or ""] then
                return Result.fail("invalid_argument", { details = { reason = "unknown_district" } })
            end
            if d.level == "station" and not stations()[d.target or ""] then
                return Result.fail("invalid_argument", { details = { reason = "unknown_station" } })
            end
            local now = core.clock()
            local r = repo.orgMemberSave({ char = d.char, name = d.name, level = d.level, target = d.target, by = by,
                at = now })
            if not r.ok then return r end
            members[d.char] = { char_id = d.char, name = d.name, level = d.level, target = d.target,
                assigned_by = by, updated_at = now }
            log("info", "org.assigned", { char = d.name or d.char, level = d.level, target = d.target, by = by })
            return Result.ok({ org = view(req.src) })
        end,
    })
end

return Org
