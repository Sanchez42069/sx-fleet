-- Notify (fase 1.4, interfaces/notify.lua). Notifikationer uden for Bifrost-skærmen.
-- Serveren sender et event til spillerens klient. Klienten viser med den valgte adapter:
--   Config.Notify.adapter = "auto" (standard): ox_lib, hvis den kører, ellers esx (kræver esx_notify),
--   ellers native. "native", "esx" eller "ox_lib" vælger én. Kører den valgte ikke, bruges native (fallback).
-- Teksten er allerede oversat af kalderen. Ingen persondata eller opslagsresultater i notifikationer.

local Notify = {}

local ADAPTERS = {
    native = "packages.bridge.adapters.notify.native",
    esx = "packages.bridge.adapters.notify.esx",
    ox_lib = "packages.bridge.adapters.notify.ox_lib",
}
local AUTO = { "ox_lib", "esx", "native" }
local TYPES = { info = true, success = true, warning = true, error = true }
local MAX_TEXT = 500

Notify.ids = { "auto", "native", "esx", "ox_lib" }

---Kontrollerer og normaliserer en notifikation. Returnerer nil og en grund ved fejl.
---@return SxNotification? n, string? problem
function Notify.normalize(n, defaultDuration)
    if type(n) ~= "table" or type(n.text) ~= "string" or n.text == "" then return nil, "text" end
    if #n.text > MAX_TEXT then return nil, "text_length" end
    if n.title ~= nil and type(n.title) ~= "string" then return nil, "title" end
    local kind = n.type or "info"
    if not TYPES[kind] then return nil, "type" end
    local duration = n.duration or defaultDuration or 5000
    if math.type(duration) ~= "integer" or duration < 500 or duration > 30000 then return nil, "duration" end
    return { text = n.text, title = n.title, type = kind, duration = duration }
end

---Hvilken adapter der bruges med de resources, der kører nu (samme regel på server og klient).
---@return table adapter, boolean fallback
function Notify.resolve(choice, natives)
    if choice == "auto" or choice == nil then
        for _, id in ipairs(AUTO) do
            local a = require(ADAPTERS[id])
            if a.available(natives) then return a, false end
        end
    end
    local a = ADAPTERS[choice] and require(ADAPTERS[choice])
    if a and a.available(natives) then return a, false end
    return require(ADAPTERS.native), true
end

---Serverdel: Send(src, n) sender til én spiller via produktets klient-event.
---@param opts { resource: string, TriggerClientEvent: function, duration: integer? }
function Notify.server(opts)
    local Result = require("packages.bridge.core.server.result")
    local event = opts.resource .. ":notify"
    return {
        event = event,
        Send = function(src, n)
            local clean, why = Notify.normalize(n, opts.duration)
            if not clean then
                return Result.fail("invalid_argument", { source = "notify", message = why, details = { reason = why } })
            end
            if type(src) ~= "number" or src <= 0 then
                return Result.fail("invalid_argument", { source = "notify", message = "src" })
            end
            opts.TriggerClientEvent(event, src, clean)
            return Result.ok(true, "notify")
        end,
    }
end

---Klientdel: Show(n) viser lokalt og modtager serverens notifikationer.
---@param opts { resource: string, choice: string?, duration: integer?, natives: table,
---  RegisterNetEvent: function, AddEventHandler: function, warn: fun(text: string)? }
function Notify.client(opts)
    local warned = false
    local notify = {}
    function notify.Show(n)
        local clean, why = Notify.normalize(n, opts.duration)
        if not clean then
            return { ok = false, err = { code = "invalid_argument", category = "request", retryable = false,
                message = why, source = "notify" } }
        end
        local adapter, fallback = Notify.resolve(opts.choice, opts.natives)
        if fallback and opts.choice ~= "native" and not warned and opts.warn then
            warned = true
            opts.warn(opts.choice or "auto")
        end
        local ok, err = pcall(adapter.show, clean, opts.natives)
        if not ok and adapter.id ~= "native" then
            ok, err = pcall(require(ADAPTERS.native).show, clean, opts.natives)
        end
        if not ok then
            return { ok = false, err = { code = "integration_error", category = "integration", retryable = true,
                message = tostring(err), source = "notify:" .. adapter.id } }
        end
        return { ok = true, data = adapter.id, source = "notify:" .. adapter.id }
    end
    opts.RegisterNetEvent(opts.resource .. ":notify")
    opts.AddEventHandler(opts.resource .. ":notify", function(n) notify.Show(n) end)
    return notify
end

return Notify
