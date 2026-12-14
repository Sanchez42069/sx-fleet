-- Framework, Duty, Notify og adgangsstyring for et produkt (fase 1.4). Kun server.
--   Services.prepare: kontrollerer Config.Access, Config.Duty og config/access_custom.lua ved start.
--   Services.start:   opretter adapterne, net-events og konsolkommandoen <produkt>:access.
--
-- Net-events fra klienten (alle gennem netguard):
--   <resource>:access:request  → <resource>:access:state   (kun til visning: spillerens afgørelser)
--   <resource>:admin:status    → <resource>:admin:status   (kræver handlingen admin.status, fx ACE)
-- Serveren sender <resource>:access:state igen, når rettighederne kan være ændret (job, tjeneste, indlæsning).

local Ace = require("packages.bridge.core.server.ace")
local Access = require("packages.bridge.core.server.access")
local Guard = require("packages.bridge.core.server.netguard")
local Notify = require("packages.bridge.core.notify")

local Services = {}

local FRAMEWORKS = { esx = "packages.bridge.adapters.framework.esx" }
local DUTY = {
    none = "packages.bridge.adapters.duty.none",
    ["job-map"] = "packages.bridge.adapters.duty.job_map",
    ["esx-duty"] = "packages.bridge.adapters.duty.esx_duty",
}

local function loadCustoms(app)
    local n = app.natives
    local text = n.LoadResourceFile(app.resource, "config/access_custom.lua")
    if not text then return {} end
    local chunk, err = load(text, ("@@%s/config/access_custom.lua"):format(app.resource), "t",
        setmetatable({}, { __index = app.env }))
    if not chunk then return nil, err end
    local ok, result = pcall(chunk)
    if not ok then return nil, result end
    if type(result) ~= "table" then return nil, "access_custom.lua skal returnere en tabel" end
    return result
end

---Kontrollerer adgangskonfigurationen. Fejl melder produktet som ikke startet (som andre config-fejl).
---@return table? prepared, integer errorCount
function Services.prepare(app, spec)
    local cfg = app.config
    local customs, customErr = loadCustoms(app)
    if not customs then
        app:fail("access.custom_failed", { error = tostring(customErr) })
        return nil, 1
    end
    if cfg.Duty.adapter == "esx-duty" and cfg.Framework ~= "esx" then
        app:fail("duty.esx_requires_esx", {})
        return nil, 1
    end
    if cfg.Duty.adapter == "job-map" and #cfg.Duty.onDutyJobs == 0 then
        app.log:warn(app:t("duty.job_map_empty"))
    end
    local catalog = spec.access and require(spec.access.catalog) or { actions = {}, defaultRoles = {},
        deviceDefaults = { seats = { -1, 0 }, requires = {} }, modules = {} }
    local merged, errors, warnings = Access.prepare(cfg.Access, {
        catalog = catalog.actions, roles = catalog.defaultRoles, device = catalog.deviceDefaults,
        modules = catalog.modules,
    }, customs, cfg.Duty.adapter ~= "none")
    for _, w in ipairs(warnings) do
        app.log:warn(app:t("access.config.warning." .. w.code, { path = w.path }))
    end
    for _, e in ipairs(errors) do
        app.problems[#app.problems + 1] = app:t("access.config.error." .. e.code, { path = e.path,
            detail = e.detail or "" })
        app.log:error(app.problems[#app.problems])
    end
    if #errors > 0 then
        app:fail("config.invalid", { count = #errors })
        return nil, #errors
    end
    return { catalog = catalog.actions, config = merged, customs = customs }, 0
end

local function describeJob(r)
    if not r or not r.ok then return "-" end
    return ("%s %d"):format(r.data.name, r.data.grade)
end

---Opretter adapterne og net-events. Kaldes efter migrationerne.
function Services.start(app, spec, prepared)
    local n, cfg = app.natives, app.config
    local log = function(level, key, params) app.log:write(level, app:t(key, params)) end
    local onError = function(err) app.log:error(app:t("access.listener_failed", { error = tostring(err) })) end

    local framework = require(FRAMEWORKS[cfg.Framework]).new({
        exports = n.exports, GetResourceState = n.GetResourceState, AddEventHandler = n.AddEventHandler,
        source = function() return app.env.source end, onError = onError,
    })
    local duty = require(DUTY[cfg.Duty.adapter]).new({ framework = framework, onDutyJobs = cfg.Duty.onDutyJobs })
    local access = Access.new({
        catalog = prepared.catalog, config = prepared.config, framework = framework, duty = duty,
        customs = prepared.customs, onError = onError,
        ace = Ace.check(n.IsPlayerAceAllowed),
    })
    local notify = Notify.server({ resource = app.resource, TriggerClientEvent = n.TriggerClientEvent,
        duration = cfg.Notify.duration })
    local guard = Guard.new({
        resource = app.resource, access = access, RegisterNetEvent = n.RegisterNetEvent,
        AddEventHandler = n.AddEventHandler, TriggerClientEvent = n.TriggerClientEvent,
        source = function() return app.env.source end, clock = n.GetGameTimer, log = log,
    })
    app.framework, app.duty, app.access, app.notify, app.guard = framework, duty, access, notify, guard
    app.accessCatalog, app.accessConfig = prepared.catalog, prepared.config
    local notifyAdapter, notifyFallback = Notify.resolve(cfg.Notify.adapter, n)
    app.servicesInfo = { duty = duty.id, notify = notifyAdapter.id, notifyFallback = notifyFallback }
    if notifyFallback and cfg.Notify.adapter ~= "native" then
        app.log:warn(app:t("notify.fallback", { adapter = cfg.Notify.adapter }))
    end

    -- Spillerens afgørelser til visning. Kun handlinger, der kan afgøres uden en enhed.
    local subscribed = {}
    local function state(src)
        local job = framework.GetJob(src)
        local d = duty.configured and duty.IsOnDuty(src) or nil
        return {
            loaded = framework.IsLoaded(src),
            job = job.ok and { name = job.data.name, grade = job.data.grade, label = job.data.label } or nil,
            onDuty = d and d.ok and d.data.onDuty or nil,
            actions = access.Summary(src, access.PlayerActions()).data,
        }
    end
    local function push(src)
        if subscribed[src] then n.TriggerClientEvent(app.resource .. ":access:state", src, state(src)) end
    end

    guard.on(app.resource .. ":access:request", { perSecond = 2 }, function(src)
        subscribed[src] = true
        push(src)
    end)
    guard.on(app.resource .. ":admin:status", { action = "admin.status", perSecond = 1 }, function(src)
        n.TriggerClientEvent(app.resource .. ":admin:status", src, app:report())
    end)

    access.OnChanged(function(src) push(src) end)
    framework.OnLoaded(function(src) access.Changed(src, "loaded") end)
    framework.OnUnloaded(function(src)
        subscribed[src] = nil
        guard.forget(src)
    end)
    framework.OnJobChanged(function(src) access.Changed(src, "job") end)
    duty.OnChanged(function(src) access.Changed(src, "duty") end)
    framework.Sync()

    if spec.accessCommand then
        n.RegisterCommand(spec.accessCommand, function(source, args)
            if source ~= 0 then return end
            Services.printAccess(app, tonumber(args[1]), args[2])
        end, true)
    end
end

---Konsol: <produkt>:access <spiller-id> [device|seat|off]. Viser fakta og afgørelser for alle handlinger.
---Enhedsfakta er simulerede (køretøjsmodulet kommer senere): device = installeret, tilladt sæde og tændt.
function Services.printAccess(app, src, mode)
    if not src then
        app.log:info(app:t("access.cmd.usage", { command = app.spec.accessCommand }))
        return
    end
    local fw, duty, access = app.framework, app.duty, app.access
    local char = fw.GetCharacterId(src)
    local d = duty.configured and duty.IsOnDuty(src) or nil
    app.log:info(app:t("access.cmd.facts", {
        src = src,
        loaded = tostring(fw.IsLoaded(src)),
        char = char.ok and app:t("access.cmd.yes") or char.err.code,
        job = describeJob(fw.GetJob(src)),
        duty = duty.id .. (d and (": " .. (d.ok and tostring(d.data.onDuty) or d.err.code)) or ""),
        ace = app.spec.adminAce or "-",
        admin = app:t(Ace.check(app.natives.IsPlayerAceAllowed)(src, app.spec.adminAce or "")
            and "access.cmd.yes" or "access.cmd.no"),
    }))
    local device
    if mode then
        device = { installed = mode ~= "notinstalled", seatAllowed = mode ~= "seat", powered = mode ~= "off" }
    end
    local names = {}
    for name in pairs(access.config.actions) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local r = access.Can(src, name, { device = device })
        local text
        if not r.ok then
            text = r.err.code == "invalid_argument" and app:t("access.cmd.needs_device")
                or app:t("access.cmd.undecided", { code = r.err.code })
        elseif r.data.allowed then
            text = app:t("access.cmd.yes")
        else
            text = app:t("access.cmd.denied", { missing = table.concat(r.data.missing, ", ") })
        end
        app.log:info(("  %-22s %s"):format(name, text))
    end
end

return Services
