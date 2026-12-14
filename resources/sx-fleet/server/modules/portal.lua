-- Portalen på serveren (F0): adgangskontrol, før brugerfladen åbnes. Klienten får kun afgørelser til visning.
-- Serveren kontrollerer igen ved hver handling i de senere faser.
local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Events = require("shared.events")

local Portal = {}

-- Handlinger, hvis afgørelse sendes til portalen (kun visning af menupunkter).
Portal.VISIBLE = { "portal.open", "admin.status", "admin.settings" }

---@param app table
function Portal.start(app)
    local n, core, access = app.natives, app.core, app.access
    local rpc = Rpc.new({
        resource = app.resource, product = app.product, specs = Events, access = access,
        framework = app.framework, idem = core.idem, queue = core.queue, store = core.store,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        TriggerClientEvent = n.TriggerClientEvent, source = function() return app.env.source end,
        clock = n.GetGameTimer,
        log = function(level, key, params) app.log:write(level, app:t(key, params)) end,
    })
    Portal.rpc = rpc

    rpc.handle(app.resource .. ":sv:portal:open", {
        context = function() return Result.ok({}) end,
        key = function() return "portal" end,
        run = function(req)
            local s = access.Summary(req.src, Portal.VISIBLE, {})
            return Result.ok({ actions = s.ok and s.data or {} })
        end,
    })
end

return Portal
