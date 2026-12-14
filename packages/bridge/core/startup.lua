-- Opstart af et produkt (fase 1.1, A4): version, konfiguration, locale, afhængigheder, kapabilitetsrapport,
-- versionslog, statuskommando og oprydning ved stop. Bruges af både sx-bifrost og sx-anpg.
--
-- Status:
--   starting  opstarten kører (venter evt. på krævede resources)
--   ready     klar
--   degraded  en krævet resource er stoppet efter start. Produktet skal genstartes, når den kører igen
--   failed    opstarten er afbrudt. Årsagerne står i loggen og i statuskommandoen
--
-- Natives hentes fra resourcens miljø, men kan sendes ind (tests og FiveM-simulator).

local Version = require("packages.bridge.core.version")
local Log = require("packages.bridge.core.log")
local Locale = require("packages.bridge.core.locale")
local Validate = require("packages.bridge.core.validate")
local Capabilities = require("packages.bridge.core.capabilities")

local Startup = {}

local NATIVES = {
    "GetCurrentResourceName", "GetResourceState", "GetResourceMetadata", "GetConvar", "LoadResourceFile",
    "AddEventHandler", "RegisterCommand", "CreateThread", "Wait", "GetGameTimer", "print", "json",
    "exports", "promise", "Citizen", "SetTimeout",
    "IsPlayerAceAllowed", "RegisterNetEvent", "TriggerClientEvent", "TriggerServerEvent", "LocalPlayer",
    "BeginTextCommandThefeedPost", "AddTextComponentSubstringPlayerName", "EndTextCommandThefeedPostTicker",
    -- Fase 1.5: serverkernen og Bifrost-enheden.
    "os", "GetPlayerPed", "GetPlayerName", "GetVehiclePedIsIn", "GetPedInVehicleSeat", "GetEntityModel",
    "GetHashKey", "DoesEntityExist", "NetworkGetEntityFromNetworkId", "NetworkGetNetworkIdFromEntity", "Entity",
    "PlayerPedId",
    -- Fase 1.6: køretøjsidentitet, fjernelse og genstart.
    "GetInvokingResource", "GetEntityType", "GetVehicleNumberPlateText", "GetEntityHealth", "GetAllVehicles",
    "SetResourceKvp", "GetResourceKvpString", "DeleteResourceKvp",
    -- Fase 1.6b: ødelæggelse fastslås kun med en netværksejer (pålidelige værdier).
    "NetworkGetEntityOwner", "GetVehicleEngineHealth",
    -- Fase 1.7: patruljer, check-in og positioner (ADR-0015).
    "GetPlayers", "GetEntityCoords",
    -- Fase 1.8: handshake mellem produkterne.
    "TriggerEvent",
    -- Fase 2: NUI (Bifrost-skærmen) på klienten.
    "SendNUIMessage", "SetNuiFocus", "RegisterNUICallback", "RegisterKeyMapping", "IsPedDeadOrDying",
    "GetIsVehicleEngineRunning",
}

local function defaultNatives(env)
    local out = {}
    for _, name in ipairs(NATIVES) do out[name] = env[name] end
    return out
end

-- Det objekt, Startup.server og Startup.client returnerer.
local App = {}
App.__index = App

function App:t(key, params) return self.locale:t(key, params) end

---Registrerer oprydning, der køres, når resourcen stopper (i omvendt rækkefølge).
function App:onStop(fn) self.stopHandlers[#self.stopHandlers + 1] = fn end

function App:fail(key, params)
    self.status = "failed"
    self.problems[#self.problems + 1] = self:t(key, params)
    self.log:error(self:t(key, params))
end

local function readVersion(app)
    local n = app.natives
    local text = n.LoadResourceFile(app.resource, "version.json")
    if not text then return nil, "startup.version_missing" end
    local ok, data = pcall(n.json.decode, text)
    if not ok or type(data) ~= "table" then return nil, "startup.version_invalid" end
    local version, api = Version.parse(data.version), Version.parseApi(data.apiVersion)
    if not version or not api or data.product ~= app.product then return nil, "startup.version_invalid" end
    return {
        product = data.product,
        version = data.version,
        api = api,
        status = data.status,
        schema = data.schemaVersion,
        bridge = data.bridgeVersion,
        bridgeChecksum = data.bridgeChecksum,
    }
end

local function checkManifest(app)
    local n, v = app.natives, app.version
    local function meta(key)
        local value = n.GetResourceMetadata(app.resource, key, 0)
        return value ~= "" and value or nil
    end
    local pairsToCheck = {
        { "version", v.version },
        { "sx_api_version", Version.formatApi(v.api) },
        { "sx_bridge_version", v.bridge },
    }
    for _, p in ipairs(pairsToCheck) do
        local found = meta(p[1])
        if p[2] ~= nil and found ~= p[2] then
            app.log:warn(app:t("startup.manifest_mismatch", { key = p[1], manifest = found or "-", file = p[2] }))
        end
    end
    if app.resource ~= app.product then
        app.log:warn(app:t("startup.renamed", { resource = app.resource, product = app.product }))
    end
end

---Konfigurationen er en åben Lua-fil (ADR-0010), der returnerer en tabel. Den læses med LoadResourceFile,
---så en syntaksfejl kan meldes tydeligt med fil og linje i stedet for at stoppe resourcen.
---Filen køres i et eget miljø: den kan læse globale navne (fx vector3), men ikke ændre dem.
local function loadConfig(app, spec)
    local n = app.natives
    local text = n.LoadResourceFile(app.resource, spec.configFile)
    if not text then return nil, "config.missing", nil end
    local env = setmetatable({}, { __index = app.env })
    local chunk, err = load(text, ("@@%s/%s"):format(app.resource, spec.configFile), "t", env)
    if not chunk then return nil, "config.syntax", err end
    local ok, result = pcall(chunk)
    if not ok then return nil, "config.runtime", result end
    if type(result) ~= "table" then return nil, "config.not_table", type(result) end
    return result
end

local function reportConfigIssues(app, errors, warnings)
    for _, w in ipairs(warnings) do
        app.log:warn(app:t("config.warning." .. w.code, { path = w.path }))
    end
    for _, e in ipairs(errors) do
        app.problems[#app.problems + 1] = app:t("config.error." .. e.code, {
            path = e.path,
            expected = e.code == "type" and tostring(e.expected) or Validate.describe(e.expected),
            got = e.code == "type" and tostring(e.got) or Validate.describe(e.got),
        })
        app.log:error(app.problems[#app.problems])
    end
end

---Kapabilitetsrapport som tekstlinjer.
function App:report()
    local lines = {}
    local v = self.version
    if v then
        lines[#lines + 1] = self:t("startup.version", {
            product = v.product,
            version = v.version,
            status = v.status or "-",
            api = Version.formatApi(v.api),
            bridge = v.bridge or "-",
            checksum = v.bridgeChecksum and v.bridgeChecksum:sub(1, 12) or "-",
            schema = v.schema or "-",
        })
    end
    lines[#lines + 1] = self:t("startup.state", { state = self:t("state." .. self.status) })
    if self.config then
        lines[#lines + 1] = self:t("startup.settings", {
            framework = self.config.Framework, locale = self.locale.lang, level = self.config.LogLevel,
        })
        if self.servicesInfo then
            lines[#lines + 1] = self:t("startup.services", {
                duty = self.servicesInfo.duty,
                notify = self.servicesInfo.notify .. (self.servicesInfo.notifyFallback and " (fallback)" or ""),
            })
        end
        if self.core and self.device then
            local d, c = self.device.stats(), self.core.stats()
            -- Fase 1.9b: i rapporten ved opstart er aktive køer opstartsopgaver (indlæsning af spillere og
            -- patruljer), som er færdige få sekunder efter. Det skrives, så tallet ikke ligner en hængende kø.
            local queue = c.queue.keys
            if self.reportingStartup and queue > 0 then queue = self:t("core.queue_startup", { n = queue }) end
            lines[#lines + 1] = self:t("core.status", { devices = d.devices, attached = d.attached,
                queue = queue, pending = c.idem.pending, remembered = c.idem.remembered })
        end
    end
    if self.database and self.database.unverified and self.database.version ~= "?" then
        lines[#lines + 1] = self:t("report.database_unverified", self.database)
    elseif self.database then
        lines[#lines + 1] = self:t("report.database", self.database)
    elseif self.spec and self.spec.migrations then
        lines[#lines + 1] = self:t("report.database_unknown")
    end
    lines[#lines + 1] = self:t("report.header")
    for _, dep in ipairs(self.caps:rows()) do
        -- Vores egne produkter vises med handshakets tilstand, ikke kun FiveM's resource-tilstand (fase 1.8).
        local partner = self.partners and self.partners.list[dep.name]
        lines[#lines + 1] = self:t("report.row", {
            name = dep.name,
            kind = self:t("kind." .. dep.kind),
            status = partner and self.partners.describe(dep.name) or self:t("status." .. dep.status),
            version = (not partner and dep.version) and (" " .. dep.version) or "",
        })
    end
    for _, problem in ipairs(self.problems) do
        lines[#lines + 1] = self:t("report.problem", { problem = problem })
    end
    return lines
end

function App:printReport()
    for _, line in ipairs(self:report()) do
        if self.status == "failed" or self.status == "degraded" then self.log:warn(line) else self.log:info(line) end
    end
end

local function track(app)
    local n = app.natives
    n.AddEventHandler("onResourceStop", function(name)
        if name == app.resource then
            for i = #app.stopHandlers, 1, -1 do
                local ok, err = pcall(app.stopHandlers[i])
                if not ok then app.log:error(app:t("startup.stop_handler_failed", { error = tostring(err) })) end
            end
            app.status = "stopped"
            app.log:info(app:t("startup.stopped"))
            return
        end
        local dep = app.caps:get(name)
        if not dep or dep.status == "disabled" then return end
        dep.status, dep.state, dep.version = "stopped", "stopped", nil
        local partner = app.partners and app.partners.list[name]
        if dep.kind == "required" and (app.status == "ready" or app.status == "degraded") then
            app.status = "degraded"
            app.log:warn(app:t("capability.required_stopped", { name = name, product = app.resource }))
        elseif dep.kind == "optional" and not partner then
            app.log:info(app:t("capability.optional_stopped", { name = name }))
        end
    end)
    n.AddEventHandler("onResourceStart", function(name)
        local dep = app.caps:get(name)
        if not dep or dep.status == "disabled" then return end
        -- Status sættes direkte ud fra eventet, uanset hvad GetResourceState svarer i samme øjeblik.
        dep.status, dep.state = "ok", "started"
        local version = n.GetResourceMetadata(name, "version", 0)
        dep.version = version ~= "" and version or nil
        local partner = app.partners and app.partners.list[name]
        if dep.kind == "required" and app.status == "degraded" then
            app.log:warn(app:t("capability.required_restarted", { name = name, product = app.resource }))
        elseif dep.kind == "optional" and app.status ~= "starting" and not partner then
            -- Vores egne produkter: "started" betyder ikke klar. Handshaket melder integrationen (fase 1.8, F1).
            app.log:info(app:t("capability.optional_started", { name = name }))
        end
    end)
end

---GetApiVersion (fase 1.8, ADR-0051): produktets API-version og faktiske tilstand til partnerens handshake.
---Svaret læses live, så en partner kan se starting, ready, degraded, failed eller stopped.
local function exportApiVersion(app, spec)
    local n = app.natives
    app.instance = ("%d-%d"):format(n.os.time(), n.GetGameTimer())
    local caps = {}
    for _, c in ipairs(spec.capabilities or {}) do caps[#caps + 1] = c end
    n.exports("GetApiVersion", function()
        local v = app.version
        local ready = app.status == "ready" or app.status == "degraded"
        return { product = v.product, major = v.api.major, minor = v.api.minor, build = v.version,
            status = app.status, ready = ready, instance = app.instance, bridge = v.bridge,
            capabilities = ready and caps or {} }
    end)
end

---Uden gyldig konfiguration kendes frameworket ikke. Dets resource vises som "ikke kontrolleret" (fund F3).
local function markFrameworkUnchecked(app, spec)
    local names = {}
    for _, resource in pairs(spec.frameworks or {}) do names[#names + 1] = resource end
    table.sort(names)
    for _, resource in ipairs(names) do
        app.caps:add(resource, "required")
        local dep = app.caps:get(resource)
        dep.status, dep.version = "unchecked", nil
    end
end

local function waitForRequired(app, timeoutMs)
    local n = app.natives
    local started = n.GetGameTimer()
    local announced = false
    while true do
        app.caps:refresh()
        local missing = app.caps:missingRequired()
        if #missing == 0 then return true end
        if n.GetGameTimer() - started >= timeoutMs then
            for _, dep in ipairs(missing) do
                local key = dep.name == "onesync" and "startup.onesync_missing" or "startup.required_missing"
                app:fail(key, { name = dep.name, state = dep.state or "missing", product = app.resource })
            end
            return false
        end
        if not announced then
            local names = {}
            for i, dep in ipairs(missing) do names[i] = dep.name end
            app.log:info(app:t("startup.waiting", { names = table.concat(names, ", "), seconds = timeoutMs // 1000 }))
            announced = true
        end
        n.Wait(250)
    end
end

-- ----------------------------------------------------------------------------------------------------
-- Databasemigrationer (fase 1.2, core/server/migrate). Produktet bliver først "klar", når de er gennemført.
-- ----------------------------------------------------------------------------------------------------

local function loadManifest(app, path)
    local text = app.natives.LoadResourceFile(app.resource, path)
    if not text then return nil, "missing" end
    local chunk, err = load(text, ("@@%s/%s"):format(app.resource, path), "t", {})
    if not chunk then return nil, err end
    local ok, manifest = pcall(chunk)
    if not ok or type(manifest) ~= "table" then return nil, tostring(manifest) end
    return manifest
end

local function migrationParams(app, params)
    local out = { product = app.resource }
    for k, v in pairs(params or {}) do out[k] = v end
    if out.reason then out.reason = app:t("migrate." .. out.reason) end
    return out
end

local function runMigrations(app, spec)
    -- Kun på serveren: modulerne i bridge/core/server sendes ikke til klienterne.
    local Migrate = require("packages.bridge.core.server.migrate")
    local SqlExec = require("packages.bridge.core.server.sqlexec")
    local Sha256 = require("packages.bridge.core.server.sha256")
    local n, cfg = app.natives, app.config.Database
    local executor = spec.executor or SqlExec.oxmysql(n)
    local started, announced = n.GetGameTimer(), false
    while not executor.ready() do
        if n.GetGameTimer() - started >= cfg.ConnectTimeout * 1000 then
            app:fail("migrate.db_timeout", { seconds = cfg.ConnectTimeout, product = app.resource })
            return false
        end
        if not announced then
            app.log:info(app:t("migrate.waiting_db", { seconds = cfg.ConnectTimeout }))
            announced = true
        end
        n.Wait(500)
    end
    local dir = spec.migrations.dir
    local manifest, err = loadManifest(app, dir .. "manifest.lua")
    if not manifest then
        app:fail("migrate.manifest", { problem = tostring(err), product = app.resource })
        return false
    end
    local owner = Sha256.hex(table.concat({ app.resource, tostring(n.GetGameTimer()), tostring({}),
        tostring(math.random()) }, "|")):sub(1, 32)
    local ok, result = Migrate.run({
        executor = executor,
        prefix = spec.migrations.prefix,
        manifest = manifest,
        read = function(file) return n.LoadResourceFile(app.resource, dir .. file) end,
        holder = ("%s/%s"):format(app.resource, owner:sub(1, 8)),
        owner = owner,
        lockTimeoutMs = cfg.LockTimeout * 1000,
        sleep = n.Wait,
        clock = n.GetGameTimer,
        spawn = n.CreateThread,
        notify = function(level, key, params)
            app.log:write(level, app:t(key, migrationParams(app, params)))
        end,
    })
    local target = #manifest.migrations
    if not ok then
        -- F6: vis den registrerede version, hvis runneren nåede at læse den.
        app.database = { version = result.registered or "?", target = target, unverified = true }
        app:fail(result.key, migrationParams(app, result.params))
        return false
    end
    app.database = { version = result.to, target = target }
    -- Databaseadapteren (fase 1.3), som produktets moduler bruger fra fase 1.5.
    local Oxmysql = require("packages.bridge.adapters.database.oxmysql")
    app.db = Oxmysql.new({
        exports = n.exports, promise = n.promise, Citizen = n.Citizen, SetTimeout = n.SetTimeout,
        GetResourceState = n.GetResourceState, resource = app.resource, timeoutMs = cfg.QueryTimeout * 1000,
        clock = n.GetGameTimer,
        notify = function(level, key, params) app.log:write(level, app:t(key, params)) end,
    })
    if #result.applied == 0 then
        app.log:info(app:t("migrate.up_to_date", { version = result.to }))
    else
        app.log:info(app:t("migrate.done", { from = result.from, to = result.to, ms = result.ms }))
    end
    return true
end

---Serverkernen og produktets servermoduler (fase 1.5, ADR-0048). Fejler start, hvis genopretningen efter
---genstart ikke kan gennemføres (fx OPSLAG-sessioner, der skal afsluttes).
---@return boolean ok
function Startup.startCore(app, spec)
    local Kernel = require("packages.bridge.core.server.kernel")
    local okStart, core, failure = pcall(Kernel.start, app, spec)
    if not okStart or not core then
        local why = okStart and failure and failure.err and failure.err.code or tostring(core)
        app:fail("core.start_failed", { error = why })
        return false
    end
    app.core = core
    for _, name in ipairs(spec.serverModules or {}) do
        local okModule, err = pcall(function() require(name).start(app) end)
        if not okModule then
            app:fail("core.start_failed", { error = tostring(err) })
            return false
        end
    end
    return true
end

---Starter produktet på serveren. Returnerer app-objektet med det samme. Selve opstarten kører i en tråd,
---fordi den kan vente på krævede resources.
---@param spec { product: string, reference: string, configFile: string, schema: table,
---  required: string[], optional: string[], frameworks: table?, command: string?, waitMs: integer?,
---  natives: table?, env: table?, onReady: fun(app)?, migrations: { dir: string, prefix: string }?,
---  executor: table?, services: boolean?, access: { catalog: string }?, accessCommand: string?,
---  adminAce: string?, core: table?, serverModules: string[]?, clientModules: string[]?,
---  partners: table<string, { major: integer, minMinor: integer }>? }
function Startup.server(spec)
    local n = spec.natives or defaultNatives(_ENV)
    local app = setmetatable({
        product = spec.product,
        resource = n.GetCurrentResourceName(),
        natives = n,
        spec = spec,
        env = spec.env or _ENV,
        status = "starting",
        problems = {},
        stopHandlers = {},
    }, App)
    app.log = Log.new({ prefix = app.resource, sink = n.print })
    local startedAt = n.GetGameTimer()

    -- Konfiguration først (sprog og logniveau), men fejl meldes først, når teksterne er indlæst.
    local raw, configKey, configError = loadConfig(app, spec)
    local readLocale = function(lang) return n.LoadResourceFile(app.resource, ("locales/%s.json"):format(lang)) end
    local localeProblem
    app.locale, localeProblem = Locale.new({
        read = readLocale, decode = n.json.decode, reference = spec.reference,
        lang = raw and type(raw.Locale) == "string" and raw.Locale or nil,
    })
    if raw and type(raw.LogLevel) == "string" then app.log:setLevel(raw.LogLevel) end
    if localeProblem then
        local wanted = tostring(raw and raw.Locale)
        app.log:warn(app:t("startup.locale_problem", { lang = wanted, reference = spec.reference }))
    end

    app.caps = Capabilities.new(n)
    local integrations = raw and type(raw.Integrations) == "table" and raw.Integrations or {}
    for _, name in ipairs(spec.required) do app.caps:add(name, "required") end
    for _, name in ipairs(spec.optional) do
        local setting = integrations[name]
        if setting == nil then setting = "auto" end
        app.caps:add(name, "optional", setting)
    end

    if spec.command then
        n.RegisterCommand(spec.command, function(source)
            if source ~= 0 then return end
            app:printReport()
        end, true)
        -- Fase 1.9: målinger (docs/performance/maaleprotokol.md). Kun serverkonsollen.
        local perfCommand = spec.command:gsub(":status$", ":perf")
        if perfCommand ~= spec.command then
            app.perfSince = n.GetGameTimer()
            n.RegisterCommand(perfCommand, function(source, args)
                if source ~= 0 then return end
                local Perf = require("packages.bridge.core.server.perf")
                if args and args[1] == "reset" then
                    Perf.reset(app, n.GetGameTimer())
                    app.log:info(app:t("perf.reset"))
                    return
                end
                if args and args[1] == "gc" then
                    local before, after = Perf.collect()
                    app.log:info(app:t("perf.gc", { before = before, after = after, freed = before - after }))
                end
                for _, line in ipairs(Perf.lines(app, n.GetGameTimer())) do app.log:info(line) end
            end, true)
        end
    end
    track(app)

    local version, versionError = readVersion(app)
    if not version then
        app:fail(versionError, { product = app.product })
        return app
    end
    app.version = version
    checkManifest(app)
    exportApiVersion(app, spec)

    if not raw then
        app:fail(configKey, { file = spec.configFile, error = tostring(configError) })
        markFrameworkUnchecked(app, spec)
        app:printReport()
        return app
    end
    local config, errors, warnings = Validate.check(spec.schema, raw, "Config")
    reportConfigIssues(app, errors, warnings)
    if #errors > 0 then
        app.status = "failed"
        app:fail("config.invalid", { count = #errors })
        markFrameworkUnchecked(app, spec)
        app:printReport()
        return app
    end
    app.config = config
    app.log:setLevel(config.LogLevel)
    -- Handshake med vores andre produkter (fase 1.8). Partnerne er produktfakta i spec.partners.
    if spec.partners then
        local Partners = require("packages.bridge.core.server.partners")
        app.partners = Partners.new(app, spec.partners, config.Integrations or {})
        app.caps.partners = app.partners
    end
    -- Frameworkets resource er krævet (ESX: es_extended). Andre frameworks kommer senere (ADR-0006).
    local frameworkResource = spec.frameworks and spec.frameworks[config.Framework]
    if frameworkResource then app.caps:add(frameworkResource, "required") end

    -- Adgang, tjeneste og notifikationer (fase 1.4): konfigurationen kontrolleres før start.
    local prepared
    if spec.services then
        local Services = require("packages.bridge.core.server.services")
        prepared = Services.prepare(app, spec)
        if not prepared then
            app:printReport()
            return app
        end
    end

    n.CreateThread(function()
        if not waitForRequired(app, spec.waitMs or 15000) then
            app:printReport()
            return
        end
        if spec.migrations and not runMigrations(app, spec) then
            app:printReport()
            return
        end
        if prepared then
            local okStart, err = pcall(require("packages.bridge.core.server.services").start, app, spec, prepared)
            if not okStart then
                app:fail("access.start_failed", { error = tostring(err) })
                app:printReport()
                return
            end
        end
        if spec.core and not Startup.startCore(app, spec) then
            app:printReport()
            return
        end
        if app.status == "starting" then app.status = "ready" end
        -- Fase 1.8: handshake med partnerne og klarmelding til dem (server-lokalt signal) før rapporten, så
        -- rapporten viser integrationens faktiske tilstand.
        if app.partners then
            app:onStop(function()
                n.TriggerEvent(app.resource .. ":pub:product:stopping", { product = app.product,
                    instance = app.instance })
            end)
            app.partners.start()
            n.TriggerEvent(app.resource .. ":pub:product:ready", { product = app.product, instance = app.instance })
        end
        app.reportingStartup = true
        app:printReport()
        app.reportingStartup = false
        app.log:info(app:t("startup.ready", { ms = n.GetGameTimer() - startedAt }))
        if spec.onReady then spec.onReady(app) end
    end)
    return app
end

---Klientside: indlæser konfiguration og logniveau. Fejl i konfigurationen meldes på serveren.
---@param spec { product: string, configFile: string, reference: string, natives: table?, env: table?, schema: table?,
---  services: boolean?, clientModules: string[]? }
function Startup.client(spec)
    local n = spec.natives or defaultNatives(_ENV)
    local app = setmetatable({ product = spec.product, resource = n.GetCurrentResourceName(), natives = n,
        env = spec.env or _ENV, status = "ready", problems = {}, stopHandlers = {} }, App)
    app.log = Log.new({ prefix = app.resource, sink = n.print })
    local raw = loadConfig(app, spec)
    if raw and type(raw.LogLevel) == "string" then app.log:setLevel(raw.LogLevel) end
    app.locale = Locale.new({
        read = function(lang) return n.LoadResourceFile(app.resource, ("locales/%s.json"):format(lang)) end,
        decode = n.json.decode, reference = spec.reference,
        lang = raw and type(raw.Locale) == "string" and raw.Locale or nil,
    })
    -- ADR-0053: også klienten bruger schemaets standardværdier, så en config fra en ældre version (uden nye
    -- afsnit) virker uændret. Fejl i konfigurationen meldes kun på serveren; her bruges så den rå værdi.
    if raw and spec.schema then
        local config, errors = Validate.check(spec.schema, raw, "Config")
        if #errors == 0 then raw = config end
    end
    app.config = raw
    if spec.services then Startup.clientServices(app) end
    for _, name in ipairs(spec.clientModules or {}) do
        local ok, err = pcall(function() require(name).start(app) end)
        if not ok then app.log:error(app:t("core.start_failed", { error = tostring(err) })) end
    end
    app.log:debug(app:t("client.ready", { product = spec.product }))
    return app
end

---Klient: Framework (kun visning), Notify og spillerens afgørelser fra serveren (fase 1.4).
---Klienten afgør aldrig adgang. Den spørger serveren og viser svaret.
function Startup.clientServices(app)
    local n = app.natives
    local Notify = require("packages.bridge.core.notify")
    local raw = type(app.config) == "table" and app.config or {}
    local notifyCfg = type(raw.Notify) == "table" and raw.Notify or {}
    app.notify = Notify.client({
        resource = app.resource, choice = notifyCfg.adapter, duration = notifyCfg.duration, natives = n,
        RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
        warn = function(choice) app.log:warn(app:t("notify.fallback", { adapter = choice })) end,
    })
    local framework = require("packages.bridge.adapters.framework.esx_client").new({
        LocalPlayer = n.LocalPlayer, RegisterNetEvent = n.RegisterNetEvent, AddEventHandler = n.AddEventHandler,
    })
    app.framework = framework
    app.accessState = nil
    local function request() n.TriggerServerEvent(app.resource .. ":access:request") end
    framework.OnLocalLoaded(request)
    framework.OnLocalJobChanged(request)
    n.RegisterNetEvent(app.resource .. ":access:state")
    n.AddEventHandler(app.resource .. ":access:state", function(state)
        app.accessState = state
        app.log:debug(app:t("client.access_state"))
    end)
    n.RegisterNetEvent(app.resource .. ":access:denied")
    n.AddEventHandler(app.resource .. ":access:denied", function(info)
        app.log:debug(app:t("client.access_denied", { action = tostring(info and info.action),
            reason = tostring(info and info.reason) }))
    end)
    n.RegisterNetEvent(app.resource .. ":admin:status")
    n.AddEventHandler(app.resource .. ":admin:status", function(lines)
        for _, line in ipairs(type(lines) == "table" and lines or {}) do app.log:info(tostring(line)) end
    end)
    -- Spilleren kan allerede være indlæst (genstart af resourcen).
    if n.LocalPlayer and n.LocalPlayer.state and n.LocalPlayer.state.job then request() end
end

return Startup
