-- Fælles del af konfigurationsskemaet for produkterne (fase 1.1). Hvert produkt udvider det med egne felter.

local ConfigSchema = {}

ConfigSchema.logLevels = { "error", "warn", "info", "debug" }
ConfigSchema.frameworks = { "esx" }

---Sproget er fri tekst, så en kunde kan tilføje sin egen oversættelse i locales/. Findes filen ikke,
---bruges referencesproget med en advarsel.
---@param opts { locale: string, optional: string[] }
function ConfigSchema.base(opts)
    local integrations = {}
    for _, name in ipairs(opts.optional) do
        integrations[name] = { type = "enum", values = { "auto", false }, default = "auto" }
    end
    return {
        type = "table",
        fields = {
            Locale = { type = "string", default = opts.locale, min = 2, max = 16 },
            LogLevel = { type = "enum", values = ConfigSchema.logLevels, default = "info" },
            Framework = { type = "enum", values = ConfigSchema.frameworks, default = "esx" },
            Integrations = { type = "table", fields = integrations, default = {} },
            -- Tjenesteintegration (ADR-0035). Valgfri og slået fra som standard.
            Duty = {
                type = "table",
                default = {},
                fields = {
                    adapter = { type = "enum", values = { "none", "job-map", "esx-duty" }, default = "none" },
                    -- Kun job-map: de job, der betyder "i tjeneste". Ingen standardnavne.
                    onDutyJobs = { type = "array", of = { type = "string", min = 1, max = 64 }, default = {} },
                },
            },
            -- Notifikationer uden for skærmen. ox_lib er valgfri. Kører den valgte ikke, bruges native.
            Notify = {
                type = "table",
                default = {},
                fields = {
                    adapter = { type = "enum", values = { "auto", "native", "esx", "ox_lib" }, default = "auto" },
                    duration = { type = "integer", min = 500, max = 30000, default = 5000 },
                },
            },
            -- Adgang (docs/api/adgang.md). Kontrolleres af core/server/access.lua.
            Access = { type = "raw", default = {} },
            Database = {
                type = "table",
                default = {},
                fields = {
                    -- Sekunder, der højst ventes på oxmysql ved start.
                    ConnectTimeout = { type = "integer", min = 5, max = 600, default = 60 },
                    -- Sekunder, der højst ventes på databaselåsen, hvis en anden server migrerer.
                    LockTimeout = { type = "integer", min = 10, max = 900, default = 90 },
                    -- Sekunder, en enkelt forespørgsel højst må tage, før den meldes som timeout.
                    QueryTimeout = { type = "integer", min = 1, max = 120, default = 10 },
                },
            },
        },
    }
end

---Opbevaring (datamodel.md afsnit 9) for produkter med kernens tabeller (fase 1.5: sx-bifrost).
---Dage. false = slet aldrig automatisk. Idempotens ryddes altid efter udløb.
function ConfigSchema.retention()
    return {
        type = "table",
        default = {},
        fields = {
            enabled = { type = "boolean", default = true },
            days = {
                type = "table",
                default = {},
                fields = {
                    audit = { type = "integer", min = 1, max = 3650, default = 90, allowFalse = true },
                    -- Fase 1.9b (godkendt): behandlede inbox-beskeder 90 dage, leverede og kasserede outbox-beskeder
                    -- 30 dage. Ventende, fejlede, dead og expired slettes aldrig automatisk.
                    inbox = { type = "integer", min = 1, max = 3650, default = 90, allowFalse = true },
                    outbox = { type = "integer", min = 1, max = 3650, default = 30, allowFalse = true },
                },
            },
        },
    }
end

return ConfigSchema
