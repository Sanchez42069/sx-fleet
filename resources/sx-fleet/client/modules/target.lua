-- Nøgleskab, ved bilen, værksted og lås (F5 og F5b). Klienten er relæ: serveren afgør adgang, afstand,
-- værkstedsområde og forretningsregler. Target-valgene kræver ox_target. Uden ox_target virker låsen (tast L) og
-- resten af Fleet, men skabet og valgene ved bilen findes ikke.
--   * "Åbn nøgleskab" ved stationens skab: tag, aflever og flyt nøgler (simulation S15).
--   * "Meld fejl" på flådebiler: kan køre / kan ikke køre, og udstyr, hvis modulet Udstyr er slået til.
--   * "Værksted" på flådebiler i et værkstedsområde: reparér, frigiv, ryd fejl, service og udstyr.
--   * "Bjærg til værksted" på flådebiler hvor som helst (mekaniker, flådeansvarlig).
-- Flådebiler kendes på statebaggen "sxFleet" (vognnummeret), som serveren sætter, når bilen bindes.

local Target = {}

---@param app table
function Target.start(app)
    local n, res = app.natives, app.resource
    local raw = type(app.config) == "table" and app.config or {}
    local distance = tonumber(type(raw.Target) == "table" and raw.Target.Distance) or 3.0
    local keys = type(raw.Keys) == "table" and raw.Keys or {}
    local lockDistance = tonumber(keys.LockDistance) or 5.0
    local keySound = type(raw.UI) == "table" and type(raw.UI.KeySound) == "string" and raw.UI.KeySound or ""
    local pending, info = {}, { equipment = false, workshops = {}, cabinets = {}, computers = {}, can = {} }
    local portalCommand = type(raw.UI) == "table" and type(raw.UI.Command) == "string" and raw.UI.Command or "fleet"
    local open = nil -- "cabinet" eller "vehicle"
    local current -- netId for bilens panel

    local function reqId()
        local t = {}
        for i = 1, 16 do t[i] = math.random(0, 255) end
        t[7] = (t[7] & 0x0F) | 0x40
        t[9] = (t[9] & 0x3F) | 0x80
        return ("%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x"):format(table.unpack(t))
    end

    local function request(name, data, cb)
        local id = reqId()
        pending[id] = cb
        n.TriggerServerEvent(res .. ":sv:" .. name, { v = 1, reqId = id, data = data or {} })
    end

    n.RegisterNetEvent(res .. ":cl:sys:reply", function(reply)
        if type(reply) ~= "table" or type(reply.reqId) ~= "string" then return end
        local cb = pending[reply.reqId]
        if not cb then return end
        pending[reply.reqId] = nil
        cb(reply)
    end)

    local function notify(text, kind)
        if app.notify then app.notify.Show({ text = text, type = kind or "info" }) end
    end

    -- Bilen står i et parkeringsfelt, men ikke korrekt (F5b).
    n.RegisterNetEvent(res .. ":cl:issue:hint", function(p)
        if type(p) == "table" and p.key == "park_fix" then notify(app:t("nui.park.fix"), "error") end
    end)

    local function errorText(reply)
        local d = reply.err and reply.err.details or {}
        local reason = d.reason or (reply.err and reply.err.code) or "unknown"
        local key = "nui.term.err." .. reason
        local text = app:t(key, d)
        if text == key then text = app:t("nui.term.err.generic", { code = reason }) end
        return text
    end

    local function send(kind, data) n.SendNUIMessage({ type = kind, v = 1, data = data or {} }) end

    local function strings()
        local out, loc = {}, app.locale
        for _, source in ipairs({ loc.fallback or {}, loc.strings or {} }) do
            for key in pairs(source) do
                if key:sub(1, 4) == "nui." then out[key] = loc:raw(key) end
            end
        end
        return out
    end

    local function refresh(after)
        request("target:info", {}, function(reply)
            if reply.ok and type(reply.data) == "table" then
                info = { equipment = reply.data.equipment == true, workshops = reply.data.workshops or {},
                    cabinets = reply.data.cabinets or {}, computers = reply.data.computers or {},
                    can = reply.data.can or {} }
            end
            if after then after() end
        end)
    end

    local function isFleet(entity)
        local ok, unit = pcall(function() return n.Entity(entity).state.sxFleet end)
        return ok and unit ~= nil
    end

    local function inWorkshop(entity)
        local c = n.GetEntityCoords(entity)
        for _, w in ipairs(info.workshops) do
            local dx, dy = c.x - w.x, c.y - w.y
            if dx * dx + dy * dy <= w.radius * w.radius and math.abs(c.z - w.z) <= 4.0 then return true end
        end
        return false
    end

    local function close()
        if not open then return end
        local was = open
        open, current = nil, nil
        n.SetNuiFocus(false, false)
        send(was == "cabinet" and "cab:close" or "veh:close")
    end

    local function show(kind, msg, data)
        open = kind
        send("ui:locale", { lang = app.locale.lang, strings = strings() })
        send(msg, data)
        n.SetNuiFocus(true, true)
    end

    -- Nøgleskabet -------------------------------------------------------------------------------------------

    ---Spillets visningsnavn for modellen (fx "Vapid Stanier"), ellers modelnavnet.
    local labels = {}
    local function modelLabel(model)
        if labels[model] then return labels[model] end
        local label = model
        pcall(function()
            local name = n.GetDisplayNameFromVehicleModel(n.GetHashKey(model))
            local text = name and n.GetLabelText(name)
            if text and text ~= "NULL" and text ~= "" then label = text elseif name and name ~= "CARNOTFOUND" then
                label = name
            end
            local make = n.GetMakeNameFromVehicleModel and n.GetMakeNameFromVehicleModel(n.GetHashKey(model))
            local makeText = make and n.GetLabelText(make)
            if makeText and makeText ~= "NULL" and makeText ~= "" and not label:find(makeText, 1, true) then
                label = makeText .. " " .. label
            end
        end)
        labels[model] = label
        return label
    end

    local function withLabels(cab)
        for _, k in ipairs(cab.keys or {}) do k.modelLabel = modelLabel(k.model) end
        return cab
    end

    local function openCabinet()
        if open then return end
        request("cabinet:open", {}, function(reply)
            if not reply.ok then return notify(errorText(reply), "error") end
            show("cabinet", "cab:open", { cabinet = withLabels(reply.data.cabinet), sound = keySound })
        end)
    end

    local CABINET = { cab_take = "cabinet:take", cab_return = "cabinet:return", cab_move = "cabinet:move" }
    local function hook(v) return math.tointeger(tonumber(v)) end

    n.RegisterNUICallback("cab:action", function(body, cb)
        local d = type(body) == "table" and type(body.data) == "table" and body.data or {}
        local name = CABINET[d.action]
        if not name or open ~= "cabinet" then return cb({ v = 1, ok = false }) end
        local data
        if d.action == "cab_move" then
            data = { from = hook(d.from), to = hook(d.to) }
            if not data.from or not data.to then return cb({ v = 1, ok = false }) end
        else
            data = { hook = hook(d.hook) }
            if not data.hook then return cb({ v = 1, ok = false }) end
        end
        request(name, data, function(reply)
            if reply.ok then
                cb({ v = 1, ok = true, data = { cabinet = withLabels(reply.data.cabinet) } })
            else
                -- Skabet viser ingen tekst. Kun når nøglen ikke kan afleveres, fordi bilen ikke er parkeret, får
                -- spilleren en enkel besked i spillet.
                local reason = reply.err and reply.err.details and reply.err.details.reason
                if reason == "park_first" then notify(app:t("nui.park.first"), "error") end
                cb({ v = 1, ok = false })
            end
        end)
    end)
    n.RegisterNUICallback("cab:close", function(_, cb)
        close()
        cb({ v = 1, ok = true })
    end)

    -- Ved bilen og værkstedet -------------------------------------------------------------------------------

    local function openPanel(entity, mode)
        if open or not n.NetworkGetEntityIsNetworked(entity) then return end
        local netId = n.NetworkGetNetworkIdFromEntity(entity)
        request("vehicle:panel", { netId = netId, mode = mode }, function(reply)
            if not reply.ok then return notify(errorText(reply), "error") end
            current = netId
            show("vehicle", "veh:open", { panel = reply.data.panel })
        end)
    end

    local function tow(entity)
        if not n.NetworkGetEntityIsNetworked(entity) then return end
        request("vehicle:tow", { netId = n.NetworkGetNetworkIdFromEntity(entity) }, function(reply)
            if reply.ok then
                notify(app:t("nui.term.done.tow", reply.data.done or {}), "success")
            else
                notify(errorText(reply), "error")
            end
        end)
    end

    local ACTIONS = { fault_normal = "vehicle:fault", fault_blocking = "vehicle:fault", eq_fault = "equipment:fault",
        repair = "workshop:repair", release = "workshop:release", clear = "vehicle:clear",
        service = "vehicle:service", eq_install = "equipment:install", eq_remove = "equipment:remove",
        eq_repair = "equipment:repair" }
    local ITEM = { eq_install = true, eq_remove = true, eq_fault = true, eq_repair = true }

    n.RegisterNUICallback("veh:action", function(body, cb)
        local d = type(body) == "table" and type(body.data) == "table" and body.data or {}
        local name = ACTIONS[d.action]
        if not name or not current then return cb({ v = 1, ok = false, err = { code = "invalid" } }) end
        local data = { netId = current }
        if ITEM[d.action] then
            if type(d.item) ~= "string" or d.item == "" or #d.item > 32 then return cb({ v = 1, ok = false }) end
            data.item = d.item
        elseif name == "vehicle:fault" then
            data.blocking = d.action == "fault_blocking"
        end
        request(name, data, function(reply)
            if reply.ok then
                cb({ v = 1, ok = true, data = { panel = reply.data.panel } })
                notify(app:t("nui.term.done." .. d.action, reply.data.done or {}), "success")
            else
                cb({ v = 1, ok = false, err = { text = errorText(reply) } })
            end
        end)
    end)
    n.RegisterNUICallback("veh:close", function(_, cb)
        close()
        cb({ v = 1, ok = true })
    end)

    -- ox_target ----------------------------------------------------------------------------------------------

    local zones = {}
    local function register()
        if n.GetResourceState("ox_target") ~= "started" then return false end
        local ox = n.exports["ox_target"]
        ox:addGlobalVehicle({
            {
                name = "sx-fleet:check", icon = "fa-solid fa-triangle-exclamation", label = app:t("nui.target.check"),
                distance = distance,
                canInteract = function(entity) return info.can["vehicle.fault.report"] and isFleet(entity) end,
                onSelect = function(data) openPanel(data.entity, "check") end,
            },
            {
                name = "sx-fleet:workshop", icon = "fa-solid fa-wrench", label = app:t("nui.target.workshop"),
                distance = distance,
                canInteract = function(entity)
                    return info.can["vehicle.repair"] and isFleet(entity) and inWorkshop(entity)
                end,
                onSelect = function(data) openPanel(data.entity, "workshop") end,
            },
            {
                name = "sx-fleet:tow", icon = "fa-solid fa-truck-pickup", label = app:t("nui.target.tow"),
                distance = distance,
                canInteract = function(entity)
                    return info.can["vehicle.tow"] and isFleet(entity) and not inWorkshop(entity)
                end,
                onSelect = function(data) tow(data.entity) end,
            },
        })
        return true
    end

    -- Nøgleskabe og administrationscomputere. Lægges ind igen, når en station gemmes i Garage Creator.
    -- Nøgleskabe som objekt (F11): Fleet stiller proppen på punktet fra Garage Creator. Kun på klienten, ikke
    -- netværket. Findes modellen ikke i spillets build, står der kun zonen (som "target").
    local props, gen = {}, 0
    local function clearProps()
        gen = gen + 1
        for _, e in ipairs(props) do
            if n.DoesEntityExist(e) then n.DeleteEntity(e) end
        end
        props = {}
    end
    local function placeProp(c, myGen)
        local hash = n.GetHashKey(c.prop)
        if not n.IsModelInCdimage(hash) then
            print(app:t("target.prop_missing", { model = c.prop }))
            return
        end
        n.RequestModel(hash)
        local waited = 0
        while not n.HasModelLoaded(hash) and waited < 5000 do
            n.Wait(50)
            waited = waited + 50
        end
        if not n.HasModelLoaded(hash) or myGen ~= gen then return end
        local e = n.CreateObjectNoOffset(hash, c.x, c.y, c.z, false, false, false)
        n.SetEntityHeading(e, c.h or 0.0)
        n.FreezeEntityPosition(e, true)
        n.SetModelAsNoLongerNeeded(hash)
        props[#props + 1] = e
    end

    local function registerZones()
        clearProps()
        local myGen = gen
        for _, c in ipairs(info.cabinets) do
            if c.prop then n.CreateThread(function() placeProp(c, myGen) end) end
        end
        if n.GetResourceState("ox_target") ~= "started" then return end
        local ox = n.exports["ox_target"]
        for _, id in ipairs(zones) do pcall(function() ox:removeZone(id) end) end
        zones = {}
        local function vec(c) return n.vector3 and n.vector3(c.x, c.y, c.z) or { x = c.x, y = c.y, z = c.z } end
        for _, c in ipairs(info.cabinets) do
            zones[#zones + 1] = ox:addSphereZone({ coords = vec(c), radius = 1.2, options = {
                { name = "sx-fleet:cabinet", icon = "fa-solid fa-key", label = app:t("nui.target.cabinet"),
                    distance = 2.0, onSelect = function() openCabinet() end },
            } })
        end
        for _, c in ipairs(info.computers) do
            zones[#zones + 1] = ox:addSphereZone({ coords = vec(c), radius = 1.0, options = {
                { name = "sx-fleet:computer", icon = "fa-solid fa-desktop", label = app:t("nui.target.computer"),
                    distance = 2.0, onSelect = function() n.ExecuteCommand(portalCommand) end },
            } })
        end
    end

    -- Zonerne lægges ind, når serverens svar er kommet, og igen hver gang listen af skabe og computere ændrer sig.
    -- Før blev de kun lagt ind én gang efter 5 sekunder, så et sent svar (langsom indlæsning ved relog) betød, at
    -- nøgleskabe og computere manglede, indtil resourcen blev genstartet (fund ved F7b-testen).
    local zoneKey = nil
    local function syncZones()
        local parts = {}
        for _, list in ipairs({ info.cabinets, info.computers }) do
            for _, c in ipairs(list) do
                local x, y, z = tonumber(c.x) or 0, tonumber(c.y) or 0, tonumber(c.z) or 0
                parts[#parts + 1] = ("%.1f,%.1f,%.1f,%.0f,%s"):format(x, y, z, tonumber(c.h) or 0, c.prop or "")
            end
            parts[#parts + 1] = "|"
        end
        local key = table.concat(parts, ";")
        if key == zoneKey then return end
        zoneKey = key
        registerZones()
    end

    n.CreateThread(function()
        n.Wait(3000)
        refresh(syncZones)
        n.Wait(2000) -- svaret fra serveren: skabe, værkstedsområder og rettigheder
        if not register() then return end
        while true do
            n.Wait(60000) -- jobskifte: rettighederne hentes igen hvert minut
            refresh(syncZones)
        end
    end)
    n.RegisterNetEvent("esx:setJob", function() refresh(syncZones) end)
    n.RegisterNetEvent(res .. ":cl:stations:changed", function()
        zoneKey = nil
        refresh(syncZones)
    end)

    -- Lås (tast L som standard). Kun flådekøretøjer: serveren svarer not_found for andre, og så vises intet.
    local function lockVehicle()
        local ped = n.PlayerPedId()
        local inside = n.GetVehiclePedIsIn(ped, false)
        if inside ~= 0 then return inside end
        local c = n.GetEntityCoords(ped)
        local best, bestD = nil, lockDistance
        for _, veh in ipairs(n.GetGamePool("CVehicle")) do
            local v = n.GetEntityCoords(veh)
            local dx, dy, dz = c.x - v.x, c.y - v.y, c.z - v.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d < bestD then best, bestD = veh, d end
        end
        return best
    end

    n.RegisterCommand("+fleetlock", function()
        local veh = lockVehicle()
        if not veh or not n.NetworkGetEntityIsNetworked(veh) then return end
        request("vehicle:lock", { netId = n.NetworkGetNetworkIdFromEntity(veh) }, function(reply)
            if reply.ok then
                notify(app:t(reply.data.locked and "nui.lock.locked" or "nui.lock.unlocked",
                    { unit = reply.data.unit }), "success")
            elseif reply.err and reply.err.details and reply.err.details.reason ~= "not_fleet" then
                notify(app:t("nui.lock.denied"), "error")
            end
        end)
    end, false)
    n.RegisterCommand("-fleetlock", function() end, false)
    if type(keys.LockKey) ~= "string" or keys.LockKey ~= "" then
        n.RegisterKeyMapping("+fleetlock", app:t("nui.key.lock"), "keyboard", keys.LockKey or "L")
    end

    n.AddEventHandler("onResourceStop", function(name)
        if name ~= res then return end
        if open then n.SetNuiFocus(false, false) end
        pcall(function()
            local ox = n.exports["ox_target"]
            ox:removeGlobalVehicle({ "sx-fleet:check", "sx-fleet:workshop", "sx-fleet:tow" })
            for _, id in ipairs(zones) do ox:removeZone(id) end
        end)
        clearProps()
    end)
end

return Target
