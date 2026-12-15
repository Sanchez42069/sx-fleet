-- Fast beskrivelse af sx-fleet til opstarten (F0). Ikke en kundeindstilling (se config/config.lua).
-- Bridgen er en versionsfastlåst kopi fra sx-police (packages/VENDOR.json, ADR-0002). sx-fleet virker alene:
-- alle andre SX-produkter er valgfrie integrationer, og ingen af dem kræves for at starte.
local Schema = require("packages.bridge.core.config_schema")

-- Valgfrie integrationer. Kun navne: selve integrationerne bygges i F13 (ingen eksisterende SX-resource ændres).
local optional = { "sx-bifrost", "sx-anpg", "sx-pacetrack", "omik_polititablet", "ox_lib", "ox_target" }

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

-- Køretøjskategorier (spec v1.0 afsnit 3). Hver kategori har sin egen vognnummerserie med egen tæller.
-- series er seriens navn (tom = kun tal, fx Reaktionspatruljen). Mindst `digits` cifre, fortsætter over 99.
-- models er de modeller, der må oprettes i kategorien. type er GTA's køretøjstype ved oprettelse på serveren.
local category = { type = "table", fields = {
    label = { type = "string", min = 1, max = 48 },
    series = { type = "string", min = 0, max = 16, default = "" },
    digits = { type = "integer", min = 1, max = 4, default = 2 },
    models = { type = "array", of = { type = "string", min = 1, max = 32 }, default = {} },
    type = { type = "enum", values = { "automobile", "bike", "heli", "boat", "trailer" }, default = "automobile" },
} }
local function cat(label, series, models, vtype)
    return { label = label, series = series, digits = 2, models = models, type = vtype or "automobile" }
end
fields.Categories = { type = "map", of = category, default = {
    lima = cat("Indsatsleder", "Lima", { "police3" }),
    foxtrot = cat("Foxtrot", "Foxtrot", { "fbi2" }),
    bravo = cat("Almen", "Bravo", { "police", "police2" }),
    hotel = cat("Hundevogn", "Hotel", { "policet" }),
    mikekilo = cat("Civil", "Mike Kilo", { "police4", "fbi" }),
    mike = cat("Motorcykel", "Mike", { "policeb" }, "bike"),
    rp = cat("Reaktionspatruljen", "", { "riot" }),
    kilo = cat("Kriminaltekniker", "Kilo", { "policet" }),
    kilolima = cat("Kriminaltekniker (Kilo Lima)", "Kilo Lima", { "policet" }),
} }

-- Registret. Stelnummer: præfiks + oprettelsesår + 10-cifret globalt løbenummer (SXQ20260000000001).
-- Automatiske plader: {n} erstattes af et løbenummer med det angivne antal cifre, fx "FL{n:5}" → FL00001.
fields.Register = { type = "table", default = {}, fields = {
    VinPrefix = { type = "string", min = 3, max = 3, default = "SXQ" },
    PlateFormat = { type = "string", min = 3, max = 16, default = "FL{n:5}" },
} }

-- Udlevering (F2). Afstande i meter.
fields.Issue = { type = "table", default = {}, fields = {
    TerminalDistance = { type = "number", default = 2.5 }, -- afstand til nøgleskabet (meter)
    ReturnDistance = { type = "number", default = 60.0 }, -- ikke brugt siden F5b (automatisk parkering)
} }

-- Interaktion med køretøjet via ox_target (F5): materiel og udstyr ved bilen, værkstedet i værkstedsområdet.
-- Distance i meter. Uden ox_target er interaktionen ikke tilgængelig (resten af Fleet virker).
fields.Target = { type = "table", default = {}, fields = {
    Distance = { type = "number", min = 1.0, max = 6.0, default = 3.0 },
} }

-- Automatisk aflevering (F5b, ADR-0011): parkeringsfelter som roterede rektangler. Se config/config.lua.
fields.Parking = { type = "table", default = {}, fields = {
    Seconds = { type = "integer", min = 2, max = 60, default = 5 },
    Tolerance = { type = "number", min = 0.0, max = 1.0, default = 0.3 },
    MaxAngle = { type = "number", min = 1.0, max = 45.0, default = 15.0 },
    SpaceWidth = { type = "number", min = 0.8, max = 6.0, default = 2.8 },
    SpaceLength = { type = "number", min = 1.5, max = 15.0, default = 5.6 },
    HeightTolerance = { type = "number", min = 0.3, max = 5.0, default = 1.5 },
    LeaveMargin = { type = "number", min = 0.0, max = 10.0, default = 1.0 },
} }

-- Virtuelle nøgler og lås (F2). PatrolAccess: patruljens øvrige medlemmer må bruge patruljens udleverede
-- køretøj (kræver en patruljekilde, se Patrols). TempAccessMinutes: mekaniker- og bjærgningsadgang.
fields.Keys = { type = "table", default = {}, fields = {
    PatrolAccess = { type = "boolean", default = true },
    TempAccessMinutes = { type = "integer", min = 5, max = 1440, default = 60 },
    LockDistance = { type = "number", default = 5.0 },
    LockKey = { type = "string", min = 0, max = 16, default = "L" },
    InteractKey = { type = "string", min = 0, max = 16, default = "E" },
} }

-- Brændstof (F3). "auto" bruger ox_fuel eller LegacyFuel, hvis de kører, ellers GTA's eget niveau.
-- Fleet sætter og læser niveauet, men optanker aldrig.
fields.Fuel = { type = "table", default = {}, fields = {
    adapter = { type = "enum", values = { "auto", "gta", "ox_fuel", "LegacyFuel" }, default = "auto" },
} }

-- Fysisk tilstand (F3) ud fra målinger fra køretøjets netværksejer. GTA's værdier: 1000 = hel.
fields.Condition = { type = "table", default = {}, fields = {
    DamagedBody = { type = "number", default = 900.0 },
    DamagedEngine = { type = "number", default = 900.0 },
    DestroyedEngine = { type = "number", default = -3999.0 },
} }

-- Service (F3). Mode "auto" følger profilen: simple = fra, balanced = påmindelse, realistic = spærring.
fields.Service = { type = "table", default = {}, fields = {
    Mode = { type = "enum", values = { "auto", "off", "reminder", "block" }, default = "auto" },
    IntervalKm = { type = "integer", min = 100, max = 1000000, default = 15000 },
} }

-- Værksted og bjærgning (F4). Hele kroner. Beløb registreres på arbejdsordren, bogføres først i F6.
fields.Workshop = { type = "table", default = {}, fields = {
    RepairLimit = { type = "integer", min = 0, max = 100000000, default = 25000 },
    TowFee = { type = "integer", min = 0, max = 1000000, default = 1800 },
    Base = { type = "integer", min = 0, max = 1000000, default = 1500 },
    PerPoint = { type = "number", default = 8.0 },
    Tyre = { type = "integer", min = 0, max = 1000000, default = 800 },
    Window = { type = "integer", min = 0, max = 1000000, default = 1200 },
    Door = { type = "integer", min = 0, max = 1000000, default = 2500 },
} }

-- Økonomi (F6, ADR-0013). Mode "auto": slået fra i Simpel, ellers til. Source: kredsens konto i Fleet ("fleet")
-- eller serverens økonomi ("esx": ESX society-kontoen Society via esx_addonaccount). StationBudgets: egne konti
-- for stationerne. Districts: kilde pr. politikreds (navnet fra stationerne), fx
-- ["Vestby Politikreds"] = { source = "esx", society = "society_police" }. Indstillingerne kan ændres i portalen.
local districtEconomy = { type = "table", fields = {
    source = { type = "enum", values = { "fleet", "esx" }, default = "fleet" },
    society = { type = "string", min = 1, max = 64, default = "society_police" },
} }
fields.Economy = { type = "table", default = {}, fields = {
    Mode = { type = "enum", values = { "auto", "on", "off" }, default = "auto" },
    Source = { type = "enum", values = { "fleet", "esx" }, default = "fleet" },
    Society = { type = "string", min = 1, max = 64, default = "society_police" },
    StationBudgets = { type = "boolean", default = false },
    Districts = { type = "map", of = districtEconomy, default = {} },
} }

-- Katalog, udstyr og materiel (F5). Equipment og Kit er kataloget over udstyr og løst materiel (id = navn i
-- konfigurationen). Models giver udstyrsprofilen pr. FiveM-model:
--   equipment: id = { mode = "fixed" (fastmonteret), "retrofit" (kan eftermonteres) eller "none",
--                     required = true (påkrævet: mangler eller fejler det, er køretøjet ikke driftsklart) }
--   kit:       id = standardantal
-- Modeller, der ikke står i Models, bruger profilen "default". Profilen kopieres til køretøjet, når det oprettes,
-- så senere ændringer i kataloget ændrer aldrig eksisterende køretøjer.
-- Udstyr og materiel er slået fra som standard (beslutning 14. december 2026: fokus er at tage biler ud og stille
-- dem på plads). Slået fra: ingen target-valg, intet i portalen. Profilen kopieres stadig til nye køretøjer, så
-- udstyret er klar, hvis det slås til senere.
fields.Modules = { type = "table", default = {}, fields = {
    Equipment = { type = "boolean", default = false },
} }
local labelled = { type = "table", fields = { label = { type = "string", min = 1, max = 48 } } }
fields.Equipment = { type = "map", of = labelled, default = {
    bifrost = { label = "Bifrost" }, anpg = { label = "ANPG" }, pacetrack = { label = "Pace Track" },
    sine = { label = "SINE-radio" }, emergency = { label = "Udrykningsudstyr" }, video = { label = "Videoudstyr" },
} }
fields.Kit = { type = "map", of = labelled, default = {
    firstaid = { label = "Førstehjælpskasse" }, aed = { label = "Hjertestarter" },
    extinguisher = { label = "Brandslukker" }, cones = { label = "Trafikkegler" },
    barrier = { label = "Afspærringsmateriel" }, torch = { label = "Lommelygte" }, jumper = { label = "Startkabler" },
} }
local fit = { type = "table", fields = {
    mode = { type = "enum", values = { "fixed", "retrofit", "none" }, default = "none" },
    required = { type = "boolean", default = false },
} }
local modelProfile = { type = "table", fields = {
    equipment = { type = "map", of = fit, default = {} },
    kit = { type = "map", of = { type = "integer", min = 0, max = 99 }, default = {} },
} }
local function fx(required) return { mode = "fixed", required = required or false } end
local RETRO = { mode = "retrofit", required = false }
local civil = { equipment = { sine = fx(true), emergency = RETRO, bifrost = fx(), anpg = RETRO, pacetrack = RETRO,
    video = RETRO }, kit = { firstaid = 1, extinguisher = 1, torch = 2 } }
fields.Models = { type = "map", of = modelProfile, default = {
    default = { equipment = { sine = fx(true), emergency = fx(true), bifrost = fx(), anpg = RETRO,
        pacetrack = RETRO, video = RETRO },
        kit = { firstaid = 1, aed = 1, extinguisher = 1, cones = 6, barrier = 1, torch = 2, jumper = 1 } },
    police4 = civil,
    fbi = civil,
    policeb = { equipment = { sine = fx(true), emergency = fx(true), video = RETRO },
        kit = { firstaid = 1, torch = 1 } },
} }

-- Brugerfladen (portalen). Kommandoen kan bindes til en tast i FiveMs tastindstillinger.
fields.UI = { type = "table", default = {}, fields = {
    Command = { type = "string", min = 1, max = 32, default = "fleet" },
    Key = { type = "string", min = 0, max = 16, default = "" },
    -- Egen nøglelyd i nøgleskabet (F5c): fx "config/sounds/keys.mp3". Tom = den indbyggede lyd.
    KeySound = { type = "string", min = 0, max = 64, default = "" },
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
    serverModules = { "server.modules.dbguard", "server.modules.portal", "server.modules.garage.init",
        "server.modules.issue.net", "server.modules.creator.net", "server.modules.economy.net",
        "server.modules.admin.commands" },
    clientModules = { "client.modules.nui", "client.modules.entities", "client.modules.target",
        "client.modules.creator" },
    schema = schema,
}
