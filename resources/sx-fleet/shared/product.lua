-- Fast beskrivelse af sx-fleet til opstarten (F0). Ikke en kundeindstilling (se config/config.lua).
-- Bridgen er en versionsfastlåst kopi fra sx-police (packages/VENDOR.json, ADR-0002). sx-fleet virker alene:
-- alle andre SX-produkter er valgfrie integrationer, og ingen af dem kræves for at starte.
local Schema = require("packages.bridge.core.config_schema")

-- Valgfrie integrationer. Kun navne: selve integrationerne bygges i F13 (ingen eksisterende SX-resource ændres).
local optional = { "sx-bifrost", "sx-anpg", "sx-pacetrack", "omik_polititablet", "ox_lib" }

local schema = Schema.base({ locale = "da", optional = optional })
local fields = schema.fields

-- Teknisk opbevaring (kernens log- og køtabeller). Forretningsdata (flådehistorik) slettes aldrig automatisk.
fields.Retention = Schema.retention()

-- Konfigurationsprofil (spec v1.0 afsnit 3). Profiler er forvalg: hver indstilling kan ændres for sig.
fields.Profile = { type = "enum", values = { "simple", "balanced", "realistic" }, default = "balanced" }

-- Organisation. Ingen officielle myndighedslogoer i produktet: kunden kan selv lægge et logo i web/brand/.
fields.Organisation = { type = "table", default = {}, fields = {
    name = { type = "string", min = 1, max = 48, default = "Flådestyring" },
    unit = { type = "string", min = 0, max = 64, default = "" },
    logo = { type = "string", min = 0, max = 64, default = "" },
} }

-- Patruljekilde, når både Bifrost og omik_polititablet kører (godkendt 14. december 2026). Fleet administrerer
-- ikke patruljer og kaldenavne, kun køretøjer.
fields.Patrols = { type = "table", default = {}, fields = {
    source = { type = "enum", values = { "auto", "sx-bifrost", "omik_polititablet", "none" }, default = "auto" },
} }

-- Hvilke resources der må kalde de følsomme API'er (F13). Tom = ingen udover sx-fleets egne.
fields.Api = { type = "table", default = {}, fields = {
    Allowed = { type = "array", of = { type = "string", min = 1, max = 64 }, default = {} },
} }

-- Brugerfladen (portalen). Kommandoen kan bindes til en tast i FiveMs tastindstillinger.
fields.UI = { type = "table", default = {}, fields = {
    Command = { type = "string", min = 1, max = 32, default = "flaade" },
    Key = { type = "string", min = 0, max = 16, default = "" },
} }

-- Ekstern logning (fx Discord-webhook) er valgfri og slået fra som standard. Bygges i en senere fase.
fields.ExternalLog = { type = "table", default = {}, fields = {
    enabled = { type = "boolean", default = false },
} }

return {
    product = "sx-fleet",
    reference = "da",
    configFile = "config/config.lua",
    command = "sx-fleet:status",
    required = { "onesync", "oxmysql" },
    optional = optional,
    frameworks = { esx = "es_extended" },
    migrations = { dir = "sql/migrations/", prefix = "sx_fleet_" },
    services = true,
    access = { catalog = "server.modules.actions" },
    accessCommand = "sx-fleet:access",
    adminAce = "sx-fleet.admin",
    -- Serverkernen (ADR-0048 i sx-police): idempotens, revisionsspor, outbox, inbox og kø pr. nøgle.
    core = { prefix = "sx_fleet_", outboxCommand = "sx-fleet:outbox" },
    -- F0 erklærer ingen partnere og ingen kapabiliteter. Integrationerne kommer i F13.
    capabilities = {},
    -- dbguard først: Fleet bruger kun egne tabeller og aldrig kernens Bifrost-SQL.
    serverModules = { "server.modules.dbguard", "server.modules.portal" },
    clientModules = { "client.modules.nui" },
    schema = schema,
}
