-- Portalen på klienten (F0). Klienten er relæ: den spørger serveren om adgang og åbner først brugerfladen,
-- når serveren har sagt ja. Fokus frigives altid ved lukning og ved resource-stop. Ingen løkker.
local Nui = {}

---@param app table
function Nui.start(app)
    local n = app.natives
    local res = app.resource
    local ui = type(app.config) == "table" and type(app.config.UI) == "table" and app.config.UI or {}
    local org = type(app.config) == "table" and type(app.config.Organisation) == "table" and app.config.Organisation
        or {}
    local open, pending = false, {}

    local function send(kind, data) n.SendNUIMessage({ type = kind, v = 1, data = data or {} }) end

    local function close()
        if not open then return end
        open = false
        n.SetNuiFocus(false, false)
        send("ui:close")
    end

    local function strings()
        local out, loc = {}, app.locale
        for _, source in ipairs({ loc.fallback or {}, loc.strings or {} }) do
            for key in pairs(source) do
                if key:sub(1, 4) == "nui." then out[key] = loc:raw(key) end
            end
        end
        return out
    end

    -- reqId som UUID v4 (samme kontrakt som sx-police). Serveren afviser andre formater.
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

    local function openUi()
        if open then return end
        request("portal:open", {}, function(reply)
            if not reply.ok then
                if app.notify then app.notify.Show({ text = app:t("nui.err.denied"), type = "error" }) end
                return
            end
            open = true
            send("ui:locale", { lang = app.locale.lang, strings = strings() })
            send("ui:open", { actions = reply.data and reply.data.actions or {},
                equipment = reply.data and reply.data.equipment == true,
                org = { name = org.name, unit = org.unit, logo = org.logo } })
            n.SetNuiFocus(true, true)
        end)
    end

    local command = ui.Command or "fleet"
    n.RegisterCommand(command, function()
        if open then close() else openUi() end
    end, false)
    if type(ui.Key) == "string" and ui.Key ~= "" then
        n.RegisterKeyMapping(command, app:t("nui.key.toggle"), "keyboard", ui.Key)
    end

    -- Portalens sider (F5, kun visning): klienten videresender og svarer NUI med serverens data.
    for _, name in ipairs({ "portal:vehicles", "portal:catalog" }) do
        n.RegisterNUICallback(name, function(_, cb)
            if not open then return cb({ v = 1, ok = false }) end
            request(name, {}, function(reply)
                cb({ v = 1, ok = reply.ok == true, data = reply.ok and reply.data or nil,
                    err = not reply.ok and { code = reply.err and reply.err.code or "error" } or nil })
            end)
        end)
    end

    -- Økonomi (F6): data videresendes, serveren kontrollerer skema og rettigheder. Fejlens årsag sendes med, så
    -- siden kan vise den.
    for _, name in ipairs({ "economy:view", "economy:tx", "economy:transfer", "economy:adjust", "economy:reconcile",
        "economy:settings", "purchase:view", "purchase:buy", "purchase:cancel", "vehicle:sell", "vehicle:move",
        "org:view", "org:assign", "portal:stations", "portal:station", "portal:history" }) do
        n.RegisterNUICallback(name, function(body, cb)
            local data = type(body) == "table" and type(body.data) == "table" and body.data or {}
            if not open then return cb({ v = 1, ok = false }) end
            request(name, data, function(reply)
                local err
                if not reply.ok then
                    -- Kun enkle værdier fra fejlens detaljer (årsag, konto, linje, udstyr osv.) sendes videre.
                    local details = {}
                    for k, v in pairs(reply.err and reply.err.details or {}) do
                        if type(v) == "string" or type(v) == "number" or type(v) == "boolean" then details[k] = v end
                    end
                    err = { code = reply.err and reply.err.code or "error", details = details }
                end
                cb({ v = 1, ok = reply.ok == true, data = reply.ok and reply.data or nil, err = err })
            end)
        end)
    end

    n.RegisterNUICallback("portal:revoke", function(body, cb)
        local data = type(body) == "table" and body.data or nil
        if not open or type(data) ~= "table" or type(data.unit) ~= "string" then return cb({ v = 1, ok = false }) end
        request("portal:revoke", { unit = data.unit }, function(reply)
            cb({ v = 1, ok = reply.ok == true })
        end)
    end)

    n.RegisterNUICallback("ui:close", function(_, cb)
        close()
        cb({ v = 1, ok = true })
    end)

    n.AddEventHandler("onResourceStop", function(name)
        if name == res and open then
            open = false
            n.SetNuiFocus(false, false)
        end
    end)
end

return Nui
