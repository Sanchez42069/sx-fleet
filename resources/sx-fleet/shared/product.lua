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

-- Organisation og adgang (F11). Rollen afgør, hvad en person må, og tilknytningen (Indstillinger → Adgang) hvor.
-- Model "org": Rigspolitichef ser alt, Politidirektør sin politikreds, Flådeansvarlig sin station. Model "global":
-- alle med en portalrolle ser hele organisationen (en server med én kreds eller station). Administrator (ACE
-- sx-fleet.admin) ser altid alt. Scopes: områdets niveau pr. rolle (all, district, station eller none).
-- Labels: rollernes navne i portalen. Rollerne selv (job og grad) står i Access.roles.
fields.Org = { type = "table", default = {}, fields = {
    Model = { type = "enum", values = { "org", "global" }, default = "org" },
    Scopes = { type = "map", of = { type = "enum", values = { "all", "district", "station", "none" } }, default = {
        chief = "all", management = "district", fleet_manager = "station", mechanic = "station", officer = "none" } },
    Labels = { type = "map", of = { type = "string", min = 1, max = 32 }, default = {
        chief = "Rigspolitichef", management = "Politidirektør", fleet_manager = "Flådeansvarlig",
        mechanic = "Mekaniker", officer = "Betjent" } },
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
-- equipment er udstyrsreglerne ved køb (F7, ADR-0014): "standard" (monteres ved køb), "option" (tilvalg) eller
-- "none" (ikke tilgængeligt). Udstyr, der ikke står her, kan ikke vælges. Modellens kompatibilitet (Models) gælder
-- oven i: fastmonteret udstyr er altid med, og en model, der ikke kan have udstyret, får det aldrig.
local rule = { type = "enum", values = { "standard", "option", "none" } }
local category = { type = "table", fields = {
    label = { type = "string", min = 1, max = 48 },
    series = { type = "string", min = 0, max = 16, default = "" },
    digits = { type = "integer", min = 1, max = 4, default = 2 },
    models = { type = "array", of = { type = "string", min = 1, max = 32 }, default = {} },
    type = { type = "enum", values = { "automobile", "bike", "heli", "boat", "trailer" }, default = "automobile" },
    equipment = { type = "map", of = rule, default = {} },
} }
local function cat(label, series, models, rules, vtype)
    return { label = label, series = series, digits = 2, models = models, type = vtype or "automobile",
        equipment = rules or {} }
end
local STD = { bifrost = "standard" }
fields.Categories = { type = "map", of = category, default = {
    bravo = cat("Uniformeret patruljevogn", "Bravo", { "police", "police2" }, STD),
    rp = cat("Reaktionspatruljen", "", { "riot" }, STD),
    faerdsel = cat("Uniformeret færdselsvogn", "Bravo", { "police2", "police" },
        { bifrost = "standard", anpg = "option", pacetrack = "option" }),
    mikekilo = cat("Civil færdselsvogn", "Mike Kilo", { "police4", "fbi" }, { bifrost = "standard",
        pacetrack = "option" }),
    mike = cat("Motorcykel", "Mike", { "policeb" }, {}, "bike"),
    hotel = cat("Hundevogn", "Hotel", { "policet" }, STD),
    lima = cat("Indsatsleder", "Lima", { "police3" }, STD),
    kilo = cat("Kriminaltekniker", "Kilo", { "policet" }, { bifrost = "option" }),
    kilolima = cat("Kriminaltekniker (Kilo Lima)", "Kilo Lima", { "policet" }, { bifrost = "option" }),
    foxtrot = cat("Helikopter", "Foxtrot", { "polmav" }, {}, "heli"),
} }

-- Afdelinger (F7): filtre ved køb. En afdeling viser kun sine kategorier. En kategori kan høre til flere.
local department = { type = "table", fields = {
    label = { type = "string", min = 1, max = 48 },
    categories = { type = "array", of = { type = "string", min = 1, max = 32 }, default = {} },
    order = { type = "integer", min = 0, max = 999, default = 100 },
} }
local function dep(order, label, categories) return { label = label, categories = categories, order = order } end
fields.Departments = { type = "map", of = department, default = {
    beredskab = dep(1, "Beredskab", { "bravo", "rp" }),
    faerdsel = dep(2, "Færdsel", { "faerdsel", "mikekilo", "mike" }),
    hunde = dep(3, "Hundeafdelingen", { "hotel" }),
    ledelse = dep(4, "Ledelse", { "lima" }),
    efterforskning = dep(5, "Efterforskning", { "kilo", "kilolima" }),
    luftstoette = dep(6, "Luftstøtte", { "foxtrot" }),
} }

-- Politikredse (F7, Danmarks Statistik). Nøglen eller navnet matcher stationens politikreds (district i
-- garage.lua og Garage Creator), fx station district = "Københavns Politi". Indkøbsstedet er den modtagende
-- station, og kredsens nummer indgår i vognnummeret.
local district = { type = "table", fields = {
    number = { type = "string", min = 1, max = 4 },
    label = { type = "string", min = 1, max = 64 },
    active = { type = "boolean", default = true },
} }
local function kreds(number, label) return { number = number, label = label, active = true } end
fields.Districts = { type = "map", of = district, default = {
    nordjylland = kreds("01", "Nordjyllands Politi"), oestjylland = kreds("02", "Østjyllands Politi"),
    midtvestjylland = kreds("03", "Midt- og Vestjyllands Politi"),
    sydoestjylland = kreds("04", "Sydøstjyllands Politi"),
    sydsoenderjylland = kreds("05", "Syd- og Sønderjyllands Politi"), fyn = kreds("06", "Fyns Politi"),
    sydsjaelland = kreds("07", "Sydsjællands og Lolland-Falsters Politi"),
    midtvestsjaelland = kreds("08", "Midt- og Vestsjællands Politi"),
    nordsjaelland = kreds("09", "Nordsjællands Politi"), vestegnen = kreds("10", "Københavns Vestegns Politi"),
    koebenhavn = kreds("11", "Københavns Politi"), bornholm = kreds("12", "Bornholms Politi"),
} }

-- Vognnumre (F7, ADR-0014). Format med {series}, {district} (kredsens nummer) og {n}. PerDistrict: én tæller pr.
-- bogstavkode og kreds (formatet skal da indeholde {district}). Kan formatet ikke bruges sikkert, blokeres nye
-- køb med en fejl i portalen og konsollen, men resten af Fleet kører videre. Eksisterende vognnumre ændres aldrig.
fields.Numbering = { type = "table", default = {}, fields = {
    Format = { type = "string", min = 1, max = 32, default = "{series} {district} {n}" },
    PerDistrict = { type = "boolean", default = true },
} }

-- Indkøb (F7). DeliveryMinutes: klargøringstid (0 = straks). SaleShare: foreslået salgspris i procent af
-- købsprisen. Radio ID tildeles fra intervallet RadioFirst–RadioLast (unikt, afledes ikke af vognnummeret).
-- ExtrasOff: flådekøretøjer har alle extras slået fra, undtagen dem, der hører til monteret udstyr
-- (Models.<model>.extras, fx { anpg = 12 }) eller står som standard på modellen (Models.<model>.standardExtras).
-- DefaultModels = false: kataloget viser kun modellerne i kundens Models.
fields.Purchase = { type = "table", default = {}, fields = {
    DeliveryMinutes = { type = "integer", min = 0, max = 1440, default = 10 },
    SaleShare = { type = "integer", min = 0, max = 100, default = 60 },
    RadioFirst = { type = "integer", min = 1, max = 99999999, default = 5100001 },
    RadioLast = { type = "integer", min = 1, max = 99999999, default = 5199999 },
    ExtrasOff = { type = "boolean", default = true },
    MaxPerOrder = { type = "integer", min = 1, max = 200, default = 5 },
    DefaultModels = { type = "boolean", default = true },
} }

-- Registret. Stelnummer: præfiks + oprettelsesår + 10-cifret globalt løbenummer (SXQ20260000000001).
-- Automatiske plader: "random" eller et format, hvor {n} er et løbenummer, fx "FL{n:5}" → FL00001.
-- PlateFormat "random" (standard, F7): danske plader AB12345 (bogstaver uden I og Q, 10000–99999), unikke og
-- aldrig genbrugt. PlateBlocked: bogstavkombinationer, der ikke bruges.
fields.Register = { type = "table", default = {}, fields = {
    VinPrefix = { type = "string", min = 3, max = 3, default = "SXQ" },
    PlateFormat = { type = "string", min = 3, max = 16, default = "random" },
    PlateBlocked = { type = "array", of = { type = "string", min = 2, max = 2 }, default = { "SS", "SA", "KZ",
        "NS" } },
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
-- price: pris for udstyret som tilvalg ved køb (F7). requires: andet udstyr, der skal være monteret (F7b: ANPG
-- kræver Bifrost). Gælder køb, montering og afmontering i Fleet. ANPG og Bifrost virker stadig uden Fleet.
local equipmentItem = { type = "table", fields = {
    label = { type = "string", min = 1, max = 48 },
    price = { type = "integer", min = 0, max = 100000000, default = 0 },
    requires = { type = "array", of = { type = "string", min = 1, max = 32 }, default = {} },
} }
fields.Equipment = { type = "map", of = equipmentItem, default = {
    bifrost = { label = "Bifrost", price = 18000 }, anpg = { label = "ANPG", price = 45000, requires = { "bifrost" } },
    pacetrack = { label = "Pace Track", price = 32000 }, sine = { label = "SINE-radio" },
    emergency = { label = "Udrykningsudstyr" }, video = { label = "Videoudstyr", price = 28000 },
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
-- label, price og image bruges ved køb (F7): navnet i portalen (ikke spawnnavnet), grundpris i kr og billede
-- ("config/images/<fil>.png|jpg|webp" eller en https-adresse). Uden billede vises et neutralt standardbillede.
-- extras: udstyr knyttet til en vehicle extra, fx { anpg = 12 }. standardExtras: extras, der altid er slået til,
-- fx { 1, 3 }. Kundens Models flettes med standarderne (Purchase.DefaultModels = false: kun kundens).
local modelProfile = { type = "table", fields = {
    label = { type = "string", min = 0, max = 48, default = "" },
    price = { type = "integer", min = 0, max = 1000000000, default = 0 },
    image = { type = "string", min = 0, max = 200, default = "" },
    extras = { type = "map", of = { type = "integer", min = 0, max = 20 }, default = {} },
    standardExtras = { type = "array", of = { type = "integer", min = 0, max = 20 }, default = {} },
    equipment = { type = "map", of = fit, default = {} },
    kit = { type = "map", of = { type = "integer", min = 0, max = 99 }, default = {} },
} }
local function fx(required) return { mode = "fixed", required = required or false } end
local RETRO = { mode = "retrofit", required = false }
-- Bifrost, ANPG og Pace Track kan monteres (retrofit) i standardprofilen. Om de monteres ved køb, afgør kategoriens
-- udstyrsregler. Modeller med label/price/image, men uden equipment eller kit, bruger standardprofilens.
local civil = { equipment = { sine = fx(true), emergency = RETRO, bifrost = RETRO, anpg = RETRO, pacetrack = RETRO,
    video = RETRO }, kit = { firstaid = 1, extinguisher = 1, torch = 2 } }
local function model(label, price, profile)
    local p = { label = label, price = price, image = "" }
    for k, v in pairs(profile or {}) do p[k] = v end
    return p
end
fields.Models = { type = "map", of = modelProfile, default = {
    default = { equipment = { sine = fx(true), emergency = fx(true), bifrost = RETRO, anpg = RETRO,
        pacetrack = RETRO, video = RETRO },
        kit = { firstaid = 1, aed = 1, extinguisher = 1, cones = 6, barrier = 1, torch = 2, jumper = 1 } },
    police = model("Vapid Police Cruiser", 395000),
    police2 = model("Bravado Buffalo (politi)", 425000),
    police3 = model("Vapid Police Interceptor", 690000),
    police4 = model("Vapid Unmarked Cruiser", 360000, civil),
    fbi = model("Bravado FIB Buffalo", 520000, civil),
    policeb = model("Western Police Bike", 240000, { equipment = { sine = fx(true), emergency = fx(true),
        video = RETRO }, kit = { firstaid = 1, torch = 1 } }),
    policet = model("Declasse Police Transporter", 510000),
    riot = model("Brute Police Riot", 790000),
    polmav = model("Buckingham Police Maverick", 18500000, { equipment = { sine = fx(true) },
        kit = { firstaid = 1 } }),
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
        "server.modules.purchase.net", "server.modules.org", "server.modules.sites",
        "server.modules.admin.commands" },
    clientModules = { "client.modules.nui", "client.modules.entities", "client.modules.target",
        "client.modules.creator" },
    schema = schema,
}
