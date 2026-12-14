-- Stationer og pladser (M2, F1) fra config/garage.lua. Kun serveren læser filen.
-- Filen kontrolleres ved start. Fejl vises med sti og gør, at garagemotoren ikke starter (resten kører videre).

local Validate = require("packages.bridge.core.validate")

local Stations = {}

local coords = { type = "table", fields = {
    x = { type = "number" }, y = { type = "number" }, z = { type = "number" },
    h = { type = "number", default = 0.0 },
} }

Stations.schema = { type = "table", fields = {
    Model = { type = "enum", values = { "classic", "dynamic", "permanent" }, default = "dynamic" },
    Experimental = { type = "table", default = {}, fields = {
        Permanent = { type = "boolean", default = false },
    } },
    LoadDistance = { type = "number", default = 150.0 },
    UnloadDistance = { type = "number", default = 200.0 },
    UnloadDelay = { type = "integer", min = 0, max = 3600, default = 30 },
    SpawnsPerTick = { type = "integer", min = 1, max = 10, default = 2 },
    TickMs = { type = "integer", min = 100, max = 5000, default = 500 },
    SpaceClearance = { type = "number", default = 2.5 },
    Stations = { type = "map", default = {}, of = { type = "table", fields = {
        label = { type = "string", min = 1, max = 48 },
        district = { type = "string", min = 0, max = 48, default = "" },
        center = { type = "table", optional = true, fields = coords.fields },
        -- Nøgleskabet (F5b): åbnes med ox_target ved punktet. hooks = antal kroge.
        cabinet = { type = "table", optional = true, fields = {
            x = { type = "number" }, y = { type = "number" }, z = { type = "number" },
            hooks = { type = "integer", min = 1, max = 60, default = 20 },
        } },
        -- Udleveringsterminaler fra F2-F5. Ikke brugt siden F5b: har stationen intet nøgleskab, står det ved den
        -- første terminal.
        terminals = { type = "array", default = {}, of = { type = "table", fields = {
            x = { type = "number" }, y = { type = "number" }, z = { type = "number" },
        } } },
        -- Værkstedsområder (F5): en bil, der står inden for radius (meter) af midtpunktet, er "på værkstedet".
        workshops = { type = "array", default = {}, of = { type = "table", fields = {
            id = { type = "string", min = 1, max = 32 },
            x = { type = "number" }, y = { type = "number" }, z = { type = "number" },
            radius = { type = "number", min = 1.0, max = 50.0, default = 6.0 },
        } } },
        LoadDistance = { type = "number", optional = true },
        UnloadDistance = { type = "number", optional = true },
        spaces = { type = "array", default = {}, of = { type = "table", fields = {
            id = { type = "string", min = 1, max = 32 },
            coords = coords,
            -- Parkeringsfeltet (F5b): bredde og længde i meter. Uden size gælder Parking.SpaceWidth/SpaceLength.
            size = { type = "table", optional = true, fields = {
                w = { type = "number", min = 0.8, max = 6.0 }, l = { type = "number", min = 1.5, max = 15.0 },
            } },
            heightTolerance = { type = "number", optional = true, min = 0.3, max = 5.0 },
            categories = { type = "array", optional = true, of = { type = "string", min = 1, max = 32 } },
        } } },
    } } },
} }

---Kontrollerer og forbereder konfigurationen. Returnerer (garage, problems).
---@return table? garage, string[] problems
function Stations.prepare(raw)
    local value, errors = Validate.check(Stations.schema, raw, "Garage")
    local problems = {}
    for _, e in ipairs(errors) do
        problems[#problems + 1] = ("%s: %s%s"):format(e.path, e.code,
            e.expected and (" (" .. Validate.describe(e.expected) .. ")") or "")
    end
    if #problems > 0 then return nil, problems end
    if value.UnloadDistance <= value.LoadDistance then
        problems[#problems + 1] = "Garage.UnloadDistance skal være større end LoadDistance"
    end
    if value.Model == "permanent" and not value.Experimental.Permanent then
        problems[#problems + 1] = 'Garage.Model = "permanent" kræver Experimental.Permanent = true (eksperimentel)'
    end
    for id, st in pairs(value.Stations) do
        if not id:match("^[a-z0-9_]+$") or #id > 32 then
            problems[#problems + 1] = ("Garage.Stations.%s: id må kun have små bogstaver, tal og _"):format(id)
        end
        st.id = id
        st.spaceById = {}
        local sx, sy, sz = 0, 0, 0
        for i, sp in ipairs(st.spaces) do
            if st.spaceById[sp.id] then
                problems[#problems + 1] = ("Garage.Stations.%s.spaces.%d: pladsen %s findes allerede"):format(id, i,
                    sp.id)
            end
            st.spaceById[sp.id] = sp
            sx, sy, sz = sx + sp.coords.x, sy + sp.coords.y, sz + sp.coords.z
        end
        if not st.center and #st.spaces > 0 then
            st.center = { x = sx / #st.spaces, y = sy / #st.spaces, z = sz / #st.spaces }
        end
        st.LoadDistance = st.LoadDistance or value.LoadDistance
        st.UnloadDistance = st.UnloadDistance or value.UnloadDistance
        if st.UnloadDistance <= st.LoadDistance then
            problems[#problems + 1] = ("Garage.Stations.%s: UnloadDistance skal være større end LoadDistance"):format(
                id)
        end
    end
    if #problems > 0 then return nil, problems end
    return value, problems
end

---@param garage table resultatet af Stations.prepare
function Stations.new(garage)
    local s = { garage = garage }
    function s.get(id) return garage.Stations[id] end
    function s.all() return garage.Stations end
    function s.space(station, space)
        local st = garage.Stations[station or ""]
        return st and st.spaceById[space or ""] or nil
    end
    ---Stationens nøgleskab { x, y, z, hooks } (eller den første terminal fra før F5b), ellers nil.
    function s.cabinet(id)
        local st = garage.Stations[id or ""]
        if not st then return nil end
        if st.cabinet then return st.cabinet end
        local t = (st.terminals or {})[1]
        return t and { x = t.x, y = t.y, z = t.z, hooks = 20 } or nil
    end

    ---Det værkstedsområde, punktet ligger i (højst 4 m over eller under midtpunktet). Returnerer (station, område).
    function s.workshopAt(x, y, z)
        for id, st in pairs(garage.Stations) do
            for _, w in ipairs(st.workshops or {}) do
                local dx, dy = x - w.x, y - w.y
                if dx * dx + dy * dy <= w.radius * w.radius and math.abs(z - w.z) <= 4.0 then return id, w end
            end
        end
        return nil
    end
    function s.spaceAllows(sp, category)
        if not sp.categories or #sp.categories == 0 then return true end
        for _, c in ipairs(sp.categories) do
            if c == category then return true end
        end
        return false
    end
    return s
end

---Læser config/garage.lua som en åben fil uden adgang til andet end ren Lua.
---@return table? raw, string? problem
function Stations.load(n, resource)
    local text = n.LoadResourceFile(resource, "config/garage.lua")
    if not text then return nil, "config/garage.lua mangler" end
    local chunk, err = load(text, ("@@%s/config/garage.lua"):format(resource), "t", {})
    if not chunk then return nil, tostring(err) end
    local ok, raw = pcall(chunk)
    if not ok then return nil, tostring(raw) end
    if type(raw) ~= "table" then return nil, "config/garage.lua skal returnere en tabel" end
    return raw
end

return Stations
