-- Køretøjsinteraktion og værksted via ox_target (F5). Klienten er relæ: serveren afgør adgang, afstand,
-- værkstedsområde og forretningsregler. Uden ox_target registreres intet (resten af Fleet virker).
--   * "Materiel og udstyr" på flådebiler: kontrol af materiel og fejlmelding af udstyr.
--   * "Værksted" på flådebiler i et værkstedsområde: eftermontering, afmontering, reparation af udstyr og
--     genopfyldning af materiel.
-- Flådebiler kendes på statebaggen "sxFleet" (vognnummeret), som serveren sætter, når bilen bindes.

local Target = {}

---@param app table
function Target.start(app)
    local n, res = app.natives, app.resource
    local raw = type(app.config) == "table" and app.config or {}
    local distance = tonumber(type(raw.Target) == "table" and raw.Target.Distance) or 3.0
    local pending, info, open = {}, { workshops = {}, can = {} }, false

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

    local function refresh()
        request("target:info", {}, function(reply)
            if reply.ok and type(reply.data) == "table" then
                info = { workshops = reply.data.workshops or {}, can = reply.data.can or {} }
            else
                info = { workshops = {}, can = {} }
            end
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

    local current -- netId for det åbne panel

    local function close()
        if not open then return end
        open, current = false, nil
        n.SetNuiFocus(false, false)
        send("veh:close")
    end

    local function openPanel(entity, mode)
        if open or not n.NetworkGetEntityIsNetworked(entity) then return end
        local netId = n.NetworkGetNetworkIdFromEntity(entity)
        request("vehicle:panel", { netId = netId, mode = mode }, function(reply)
            if not reply.ok then return notify(errorText(reply), "error") end
            open, current = true, netId
            send("ui:locale", { lang = app.locale.lang, strings = strings() })
            send("veh:open", { panel = reply.data.panel })
            n.SetNuiFocus(true, true)
        end)
    end

    -- NUI → server (validering her og igen på serveren).
    local ACTIONS = { eq_install = "equipment:install", eq_remove = "equipment:remove", eq_fault = "equipment:fault",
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

    n.RegisterNUICallback("veh:action", function(body, cb)
        local d = type(body) == "table" and type(body.data) == "table" and body.data or {}
        local name = ACTIONS[d.action]
        if not name or not current then return cb({ v = 1, ok = false, err = { code = "invalid" } }) end
        local data = { netId = current }
        if ITEM[d.action] then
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

    local function register()
        if n.GetResourceState("ox_target") ~= "started" then return false end
        local ox = n.exports["ox_target"]
        ox:addGlobalVehicle({
            {
                name = "sx-fleet:check", icon = "fa-solid fa-toolbox", label = app:t("nui.target.check"),
                distance = distance,
                canInteract = function(entity)
                    return (info.can["equipment.report"] or info.can["kit.count"]) and isFleet(entity)
                end,
                onSelect = function(data) openPanel(data.entity, "check") end,
            },
            {
                name = "sx-fleet:workshop", icon = "fa-solid fa-wrench", label = app:t("nui.target.workshop"),
                distance = distance,
                canInteract = function(entity)
                    return (info.can["equipment.install"] or info.can["kit.refill"]) and isFleet(entity)
                        and inWorkshop(entity)
                end,
                onSelect = function(data) openPanel(data.entity, "workshop") end,
            },
        })
        return true
    end

    n.CreateThread(function()
        n.Wait(3000)
        refresh()
        if not register() then return end
        while true do
            n.Wait(60000) -- jobskifte: rettighederne hentes igen hvert minut
            refresh()
        end
    end)
    n.RegisterNetEvent("esx:setJob", function() refresh() end)

    n.AddEventHandler("onResourceStop", function(name)
        if name == "ox_target" or name ~= res then return end
        if open then n.SetNuiFocus(false, false) end
        pcall(function() n.exports["ox_target"]:removeGlobalVehicle({ "sx-fleet:check", "sx-fleet:workshop" }) end)
    end)
end

return Target
