-- Udleveringsterminalen og låsen på klienten (F2). Klienten er relæ: serveren afgør alt (adgang, afstand,
-- forretningsregler) og svarer med stationens oversigt. Ingen løkke for spillere uden adgang til terminalen.

local Terminal = {}

---@param app table
function Terminal.start(app)
    local n, res = app.natives, app.resource
    local raw = type(app.config) == "table" and app.config or {}
    local issueCfg = type(raw.Issue) == "table" and raw.Issue or {}
    local keys = type(raw.Keys) == "table" and raw.Keys or {}
    local near = tonumber(issueCfg.TerminalDistance) or 2.5
    local lockDistance = tonumber(keys.LockDistance) or 5.0
    local points, open, nearPoint = {}, false, false
    local pending = {}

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

    local function notify(key, params, kind)
        if app.notify then app.notify.Show({ text = app:t(key, params or {}), type = kind or "info" }) end
    end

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

    local function close()
        if not open then return end
        open = false
        n.SetNuiFocus(false, false)
        send("term:close")
    end

    local function openTerminal()
        if open then return end
        request("terminal:open", {}, function(reply)
            if not reply.ok then return notify("nui.term.denied", nil, "error") end
            open = true
            send("ui:locale", { lang = app.locale.lang, strings = strings() })
            send("term:open", { view = reply.data.view, org = raw.Organisation or {} })
            n.SetNuiFocus(true, true)
        end)
    end

    -- NUI → server (validering her og igen på serveren).
    local ACTIONS = { issue = "vehicle:issue", ["return"] = "vehicle:return", grant = "access:grant",
        clear = "vehicle:clear", service = "vehicle:service", checkin = "workshop:checkin",
        repair = "workshop:repair", release = "workshop:release", tow = "workshop:tow",
        eq_install = "equipment:install", eq_remove = "equipment:remove", eq_fault = "equipment:fault",
        eq_repair = "equipment:repair", kit_count = "kit:count", kit_refill = "kit:refill" }
    local ITEM = { eq_install = true, eq_remove = true, eq_fault = true, eq_repair = true }

    ---Optællingen fra NUI: højst 24 rækker med hele tal 0-99. nil = ugyldig.
    local function counts(list)
        if type(list) ~= "table" or #list == 0 or #list > 24 then return nil end
        local out = {}
        for i, c in ipairs(list) do
            if type(c) ~= "table" or type(c.item) ~= "string" or #c.item > 32 then return nil end
            local q, dmg = math.tointeger(tonumber(c.quantity)), math.tointeger(tonumber(c.damaged))
            if not q or not dmg or q < 0 or q > 99 or dmg < 0 or dmg > 99 then return nil end
            out[i] = { item = c.item, quantity = q, damaged = dmg }
        end
        return out
    end
    n.RegisterNUICallback("term:action", function(body, cb)
        local d = type(body) == "table" and type(body.data) == "table" and body.data or {}
        local name = ACTIONS[d.action]
        if not name or type(d.unit) ~= "string" or #d.unit > 24 then
            return cb({ v = 1, ok = false, err = { code = "invalid" } })
        end
        local data = { unit = d.unit }
        if d.action == "return" and (d.faultKind == "normal" or d.faultKind == "blocking") then
            if type(d.faultText) ~= "string" or d.faultText == "" or #d.faultText > 200 then
                return cb({ v = 1, ok = false, err = { text = app:t("nui.term.err.fault_text") } })
            end
            data.faultKind, data.faultText = d.faultKind, d.faultText
        elseif d.action == "grant" then
            if d.kind ~= "mechanic" and d.kind ~= "tow" then return cb({ v = 1, ok = false }) end
            data.kind = d.kind
        elseif ITEM[d.action] then
            if type(d.item) ~= "string" or d.item == "" or #d.item > 32 then return cb({ v = 1, ok = false }) end
            data.item = d.item
        elseif d.action == "kit_count" then
            data.counts = counts(d.counts)
            if not data.counts then
                return cb({ v = 1, ok = false, err = { text = app:t("nui.term.err.kit_number") } })
            end
        end
        request(name, data, function(reply)
            if reply.ok then
                cb({ v = 1, ok = true, data = { view = reply.data.view } })
                notify("nui.term.done." .. d.action, reply.data.done or {}, "success")
            else
                cb({ v = 1, ok = false, err = { text = errorText(reply) } })
            end
        end)
    end)
    n.RegisterNUICallback("term:close", function(_, cb)
        close()
        cb({ v = 1, ok = true })
    end)

    -- Interaktion ved terminalen (tast E som standard, kan ændres i FiveMs tastindstillinger).
    n.RegisterCommand("+fleetinteract", function() if nearPoint and not open then openTerminal() end end, false)
    n.RegisterCommand("-fleetinteract", function() end, false)
    if type(keys.InteractKey) ~= "string" or keys.InteractKey ~= "" then
        n.RegisterKeyMapping("+fleetinteract", app:t("nui.key.interact"), "keyboard", keys.InteractKey or "E")
    end

    local function nearestPoint()
        local c = n.GetEntityCoords(n.PlayerPedId())
        local best = math.huge
        for _, p in ipairs(points) do
            local dx, dy, dz = c.x - p.x, c.y - p.y, c.z - p.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d < best then best = d end
        end
        return best
    end

    local function helpLoop()
        n.CreateThread(function()
            local text = app:t("nui.term.help", { key = keys.InteractKey or "E" })
            while nearPoint do
                if not open then
                    n.BeginTextCommandDisplayHelp("STRING")
                    n.AddTextComponentSubstringPlayerName(text)
                    n.EndTextCommandDisplayHelp(0, false, false, -1)
                end
                n.Wait(0)
            end
        end)
    end

    n.CreateThread(function()
        n.Wait(3000)
        while true do
            if #points == 0 then
                request("terminal:points", {}, function(reply)
                    if reply.ok and type(reply.data.points) == "table" then points = reply.data.points end
                end)
                n.Wait(60000) -- ingen adgang eller ingen terminaler: spørg igen om et minut (fx efter jobskifte)
            else
                local d = nearestPoint()
                local was = nearPoint
                nearPoint = d <= near
                if nearPoint and not was then helpLoop() end
                if not nearPoint and open then close() end
                n.Wait(d < 30 and 250 or 1000)
            end
        end
    end)

    -- Lås (tast L som standard). Kun flådekøretøjer: serveren svarer not_found for andre, og så vises intet.
    local function targetVehicle()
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
        local veh = targetVehicle()
        if not veh or not n.NetworkGetEntityIsNetworked(veh) then return end
        request("vehicle:lock", { netId = n.NetworkGetNetworkIdFromEntity(veh) }, function(reply)
            if reply.ok then
                notify(reply.data.locked and "nui.lock.locked" or "nui.lock.unlocked", { unit = reply.data.unit },
                    "success")
            elseif reply.err and reply.err.details and reply.err.details.reason ~= "not_fleet" then
                notify("nui.lock.denied", nil, "error")
            end
        end)
    end, false)
    n.RegisterCommand("-fleetlock", function() end, false)
    if type(keys.LockKey) ~= "string" or keys.LockKey ~= "" then
        n.RegisterKeyMapping("+fleetlock", app:t("nui.key.lock"), "keyboard", keys.LockKey or "L")
    end

    n.AddEventHandler("onResourceStop", function(name)
        if name == res and open then n.SetNuiFocus(false, false) end
    end)
end

return Terminal
