-- Flådekøretøjer på klienten (F1). Kun køretøjets netværksejer arbejder med det:
--   * garage:apply – sæt den gemte stand (skader, brændstof, snavs, dæk, døre, ruder) og meld tilbage.
--   * garage:watch – mål standen hvert andet sekund og send ændringer. Serveren kontrollerer, at afsenderen er
--     ejeren, og at tokenet passer. Klienten bestemmer aldrig selv, hvilket køretøj det er.
--   * garage:sample – send en måling med det samme (før serveren fjerner køretøjet).
-- Ingen løkke, når spilleren ikke ejer et flådekøretøj.

local Fuel = require("client.modules.fuel")

local Entities = {}

local TYRES, DOORS = 5, 5

-- GTA's rudeindeks og deres knogler. En rude, bilen ikke har, melder også "ikke hel" (fejl set på FXServer i F1
-- og F3: biler, der aldrig var skadet, stod som beskadiget). Kun ruder, der findes på modellen, tælles.
local WINDOW_BONES = { [0] = "window_lf", [1] = "window_rf", [2] = "window_lr", [3] = "window_rr",
    [4] = "window_lm", [5] = "window_rm", [6] = "windscreen", [7] = "windscreen_r" }

---Ødelagte døre og ruder, kun dem modellen faktisk har.
function Entities.broken(n, veh)
    local doors, windows = {}, {}
    for i = 0, DOORS do
        if n.DoesVehicleHaveDoor(veh, i) and n.IsVehicleDoorDamaged(veh, i) then doors[#doors + 1] = i end
    end
    for i = 0, 7 do
        if n.GetEntityBoneIndexByName(veh, WINDOW_BONES[i]) ~= -1 and not n.IsVehicleWindowIntact(veh, i) then
            windows[#windows + 1] = i
        end
    end
    return doors, windows
end

---@param app table
function Entities.start(app)
    local n, res = app.natives, app.resource
    local watched, running = {}, false
    local raw = type(app.config) == "table" and app.config or {}
    local fuel
    local function fuelAdapter()
        -- Vælges ved første brug, så et brændstofscript, der starter efter sx-fleet, også findes.
        fuel = fuel or Fuel.new(n, type(raw.Fuel) == "table" and raw.Fuel.adapter or "auto")
        return fuel
    end

    local function vehicleOf(netId)
        if not n.NetworkDoesEntityExistWithNetworkId(netId) then return nil end
        local veh = n.NetworkGetEntityFromNetworkId(netId)
        if veh == 0 or not n.DoesEntityExist(veh) then return nil end
        return veh
    end

    local function iOwn(veh) return n.NetworkGetEntityOwner(veh) == n.PlayerId() end

    local function round(v) return math.floor((tonumber(v) or 0) * 10 + 0.5) / 10 end

    local function sample(veh)
        local tyres = {}
        for i = 0, TYRES do
            if n.IsVehicleTyreBurst(veh, i, false) then tyres[#tyres + 1] = i end
        end
        local doors, windows = Entities.broken(n, veh)
        return {
            engine = math.max(-4000, math.min(1000, round(n.GetVehicleEngineHealth(veh)))),
            body = math.max(0, math.min(1000, round(n.GetVehicleBodyHealth(veh)))),
            tank = math.max(-1000, math.min(1000, round(n.GetVehiclePetrolTankHealth(veh)))),
            fuel = round(fuelAdapter().get(veh)),
            dirt = math.max(0, math.min(15, round(n.GetVehicleDirtLevel(veh)))),
            tyres = tyres, doors = doors, windows = windows,
        }
    end

    local function key(s) return n.json.encode(s) end

    -- Modellens grundflade (bredde og længde i meter) til parkeringskontrollen (F5b). Kun klienten kender den.
    local sizes = {}
    local function sizeOf(veh)
        local model = n.GetEntityModel(veh)
        if sizes[model] == nil and n.GetModelDimensions then
            local lo, hi = n.GetModelDimensions(model)
            sizes[model] = lo and hi and { w = round(hi.x - lo.x), l = round(hi.y - lo.y) } or false
        end
        return sizes[model] or nil
    end

    local function send(netId, w, veh)
        local s = sample(veh)
        local k = key(s)
        if k == w.last then return end
        w.last = k
        n.TriggerServerEvent(res .. ":sv:garage:sample", { netId = netId, token = w.token, condition = s,
            size = sizeOf(veh) })
    end

    local function loop()
        if running then return end
        running = true
        n.CreateThread(function()
            while next(watched) do
                for netId, w in pairs(watched) do
                    local veh = vehicleOf(netId)
                    if not veh or not iOwn(veh) then
                        watched[netId] = nil
                    elseif w.applied then
                        send(netId, w, veh)
                    end
                end
                n.Wait(2000)
            end
            running = false
        end)
    end

    local function apply(veh, c)
        if type(c) ~= "table" then return end
        if c.engine then n.SetVehicleEngineHealth(veh, c.engine + 0.0) end
        if c.body then n.SetVehicleBodyHealth(veh, c.body + 0.0) end
        if c.tank then n.SetVehiclePetrolTankHealth(veh, c.tank + 0.0) end
        if c.fuel then fuelAdapter().set(veh, c.fuel) end
        if c.dirt then n.SetVehicleDirtLevel(veh, c.dirt + 0.0) end
        for _, i in ipairs(c.tyres or {}) do n.SetVehicleTyreBurst(veh, i, true, 1000.0) end
        for _, i in ipairs(c.doors or {}) do n.SetVehicleDoorBroken(veh, i, true) end
        for _, i in ipairs(c.windows or {}) do n.SmashVehicleWindow(veh, i) end
    end

    n.RegisterNetEvent(res .. ":cl:garage:watch", function(p)
        if type(p) ~= "table" or math.type(p.netId) ~= "integer" or type(p.token) ~= "string" then return end
        local w = watched[p.netId]
        if not w or w.token ~= p.token then
            watched[p.netId] = { token = p.token, applied = false }
        end
        loop()
    end)

    n.RegisterNetEvent(res .. ":cl:garage:apply", function(p)
        if type(p) ~= "table" or math.type(p.netId) ~= "integer" or type(p.token) ~= "string" then return end
        n.CreateThread(function()
            for _ = 1, 25 do -- højst 5 sekunder på at få entity'en
                local veh = vehicleOf(p.netId)
                if veh and iOwn(veh) then
                    if type(p.plate) == "string" then n.SetVehicleNumberPlateText(veh, p.plate) end
                    if p.fix == true then -- reparation på værkstedet (en aktiv handling, aldrig automatisk)
                        n.SetVehicleFixed(veh)
                        n.SetVehicleDeformationFixed(veh)
                    end
                    -- Extras (F7): alle slået fra, undtagen dem, der hører til monteret udstyr. Før standen, fordi
                    -- SetVehicleExtra reparerer karosseriet.
                    local x = p.extras
                    if type(x) == "table" and type(x.on) == "table" and type(x.ids) == "table" then
                        local on, ids = {}, {}
                        for _, id in ipairs(x.on) do on[id] = true end
                        if x.all == true then
                            for id = 0, 20 do ids[#ids + 1] = id end
                        else
                            ids = x.ids
                        end
                        for _, id in ipairs(ids) do
                            if math.type(id) == "integer" and n.DoesExtraExist(veh, id) then
                                n.SetVehicleExtra(veh, id, not on[id])
                            end
                        end
                    end
                    apply(veh, p.condition)
                    watched[p.netId] = { token = p.token, applied = true }
                    n.TriggerServerEvent(res .. ":sv:garage:applied", { netId = p.netId, token = p.token })
                    loop()
                    return
                end
                n.Wait(200)
            end
        end)
    end)

    -- Køretøjstypen pr. model (til serverens CreateVehicleServerSetter). Serveren beder om de modeller, den ikke
    -- kender typen på.
    local function typeOf(hash)
        if not n.IsModelInCdimage(hash) or not n.IsModelAVehicle(hash) then return nil end
        if n.IsThisModelAHeli(hash) then return "heli" end
        if n.IsThisModelAPlane(hash) then return "plane" end
        if n.IsThisModelABoat(hash) or n.IsThisModelAJetski(hash) then return "boat" end
        if n.IsThisModelATrain(hash) then return "train" end
        if n.IsThisModelABike(hash) or n.IsThisModelABicycle(hash) then return "bike" end
        if n.IsThisModelACar(hash) or n.IsThisModelAQuadbike(hash) then return "automobile" end
        return "trailer"
    end
    n.RegisterNetEvent(res .. ":cl:garage:types", function(p)
        if type(p) ~= "table" or type(p.models) ~= "table" then return end
        local out = {}
        for i, m in ipairs(p.models) do
            if i > 64 then break end
            if type(m) == "string" and #m <= 32 then out[m] = typeOf(n.GetHashKey(m)) end
        end
        n.TriggerServerEvent(res .. ":sv:garage:types", { types = out })
    end)

    n.RegisterNetEvent(res .. ":cl:garage:sample", function(p)
        if type(p) ~= "table" or math.type(p.netId) ~= "integer" then return end
        local w = watched[p.netId]
        local veh = vehicleOf(p.netId)
        if not w or w.token ~= p.token or not veh or not iOwn(veh) then return end
        w.last = nil
        send(p.netId, w, veh)
    end)

    n.RegisterNetEvent(res .. ":cl:admin:print", function(text)
        if type(text) == "string" then print(text) end
    end)

    -- Hjælp til config/garage.lua: skriver en pladslinje i F8-konsollen. Sidder spilleren i en bil, der holder lige
    -- midt i båsen, bliver feltet bilens midtpunkt på jorden og retning, og størrelsen bilens mål plus lidt luft.
    n.RegisterCommand("fleetpos", function()
        local ped = n.PlayerPedId()
        local target = n.GetVehiclePedIsIn(ped, false)
        local ent = target ~= 0 and target or ped
        local c = n.GetEntityCoords(ent)
        local z = c.z - (n.GetEntityHeightAboveGround and n.GetEntityHeightAboveGround(ent) or 0)
        local line = ('{ id = "pXX", coords = { x = %.2f, y = %.2f, z = %.2f, h = %.1f } },'):format(c.x, c.y, z,
            n.GetEntityHeading(ent))
        local size = target ~= 0 and sizeOf(target)
        if size then
            line = line:sub(1, -4) .. (", size = { w = %.1f, l = %.1f } },"):format(size.w + 0.8, size.l + 0.6)
        end
        print(line)
        if app.notify then app.notify.Show({ text = app:t("nui.fleetpos", { line = line }), type = "info" }) end
    end, false)
end

return Entities
