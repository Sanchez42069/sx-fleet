-- sx-fleet – konfiguration. Åben fil: du må ændre værdierne. Filen bevares ved opdateringer (ADR-0006).
-- Filen skal returnere en tabel. Fejl vises i serverkonsollen ved start med fil og linje, og produktet starter
-- ikke, før de er rettet. Ukendte felter giver en advarsel.
-- Ændringer gælder efter genstart: `restart sx-fleet`.

return {
    -- Sprog: "da" (standard) eller "en". Filerne ligger i locales/.
    Locale = "da",

    -- Logniveau i serverkonsollen: "error", "warn", "info" (standard) eller "debug".
    LogLevel = "info",

    -- Framework. Første udgave understøtter ESX Legacy ("esx"). QBCore og Qbox kommer senere.
    Framework = "esx",

    -- Konfigurationsprofil: "simple", "balanced" (standard) eller "realistic". En profil er et forvalg.
    -- Skift af profil gælder kun nye handlinger. Indgåede forpligtelser og historik ændres aldrig.
    Profile = "balanced",

    -- Køretøjskategorier og vognnummerserier. Hver serie har sin egen tæller, og numre genbruges aldrig.
    --   series: seriens navn ("" = kun tal), digits: mindst antal cifre, models: tilladte modeller,
    --   type: "automobile", "bike", "heli", "boat" eller "trailer".
    -- Udelad Categories for at bruge standarderne (Lima, Foxtrot, Bravo, Hotel, Mike Kilo, Mike,
    -- Reaktionspatruljen, Kilo og Kilo Lima). Angiver du Categories, gælder kun dem, du skriver her.
    -- Categories = {
    --     bravo = { label = "Almen", series = "Bravo", digits = 2, models = { "police", "police2" } },
    -- },

    -- Registret: stelnummerpræfiks (3 tegn) og format for automatiske nummerplader ({n:5} = 5 cifre).
    Register = {
        VinPrefix = "SXQ",
        PlateFormat = "FL{n:5}",
    },

    -- Stationer, pladser, nøgleskabe, værkstedsområder og garagemotor står i config/garage.lua.

    -- Nøgleskabet: hvor tæt på skabet spilleren skal stå (meter).
    Issue = {
        TerminalDistance = 2.5,
    },

    -- Automatisk aflevering: en udleveret bil, der står stille og forladt i Seconds sekunder, er parkeret, når hele
    -- dens grundflade ligger i en ledig plads (Tolerance meter), og retningen afviger højst MaxAngle grader
    -- (forlæns eller baglæns). Pladser uden size i garage.lua er SpaceWidth × SpaceLength meter, og uden
    -- heightTolerance gælder HeightTolerance (meter, etagen). LeaveMargin: bilen har forladt pladsen, når
    -- midtpunktet er så langt uden for feltet (meter).
    Parking = {
        Seconds = 5,
        Tolerance = 0.3,
        MaxAngle = 15,
        SpaceWidth = 2.8,
        SpaceLength = 5.6,
        HeightTolerance = 1.5,
        LeaveMargin = 1.0,
    },

    -- Brændstof: "auto" (ox_fuel eller LegacyFuel, hvis de kører, ellers GTA), "gta", "ox_fuel" eller
    -- "LegacyFuel". Fleet gemmer og sætter niveauet, men optanker aldrig.
    Fuel = {
        adapter = "auto",
    },

    -- Fysisk tilstand ud fra målinger (GTA: 1000 = hel). Under Damaged* er køretøjet beskadiget. Motor på eller
    -- under DestroyedEngine i to målinger i træk = ødelagt (kan ikke udleveres). Ødelagt koster intet og giver
    -- hverken tyveri eller kassation.
    Condition = {
        DamagedBody = 900.0,
        DamagedEngine = 900.0,
        DestroyedEngine = -3999.0,
    },

    -- Service: Mode "auto" følger profilen (simple = fra, balanced = påmindelse i terminalen,
    -- realistic = spærring, til en mekaniker eller flådeansvarlig melder service udført).
    Service = {
        Mode = "auto",
        IntervalKm = 15000,
    },

    -- Værksted og bjærgning (beløb i hele kroner, registreres på ordren, bogføres først med økonomien).
    --   RepairLimit: over grænsen kræver reparationen godkendelse (flådeansvarlig/ledelse), ikke i Simpel.
    --   TowFee: bjærgningsgebyr. Base, PerPoint, Tyre, Window, Door: overslag ud fra skaderne.
    Workshop = {
        RepairLimit = 25000,
        TowFee = 1800,
        Base = 1500,
        PerPoint = 8.0,
        Tyre = 800,
        Window = 1200,
        Door = 2500,
    },

    -- Interaktion ved køretøjet (kræver ox_target): "Materiel og udstyr" ved bilen og "Værksted", når bilen
    -- står i et værkstedsområde (config/garage.lua). Distance i meter.
    Target = {
        Distance = 3.0,
    },

    -- Udstyr og materiel (valgfrit modul, slået fra som standard). Slå til med Equipment = true: så kan
    -- betjente melde fejl på udstyr ved bilen, og værkstedet kan eftermontere og reparere. Fejl blokerer aldrig.
    Modules = {
        Equipment = false,
    },

    -- Økonomi (F6). Kan også ændres i portalen (Økonomi → Indstillinger, kun administrator). Portalens valg
    -- gælder frem for værdierne her.
    --   Mode: "auto" (slået fra i Simpel, ellers til), "on" eller "off".
    --   Source: politikredsens konto i Fleet ("fleet") eller serverens økonomi ("esx": ESX society-kontoen
    --           Society via esx_addonaccount). Med "esx" er saldoen de rigtige penge, som chefmenuen også viser.
    --           Svarer serverens økonomi ikke, skifter Fleet aldrig til intern økonomi.
    --   StationBudgets: false = én fælles konto for politikredsen. true = egne budgetter for stationerne, og køb
    --                   betales af den modtagende station.
    --   Districts: kilde pr. politikreds (kredsens navn fra stationerne), fx
    --              ["Vestby Politikreds"] = { source = "esx", society = "society_police" }.
    Economy = {
        Mode = "auto",
        Source = "fleet",
        Society = "society_police",
        StationBudgets = false,
    },

    -- Katalog, udstyr og materiel. Udelad felterne for at bruge standarderne. Angiver du et af dem, gælder kun
    -- det, du skriver (som Categories).
    --   Equipment: udstyr (fx Bifrost, ANPG, SINE-radio). Kit: løst materiel (fx førstehjælpskasse, kegler).
    --   Models: udstyrsprofil pr. FiveM-model. mode = "fixed" (fastmonteret), "retrofit" (kan eftermonteres)
    --   eller "none". required = true: køretøjet er ikke driftsklart, hvis udstyret mangler eller fejler.
    --   kit = standardantal. Modeller uden egen profil bruger "default". Egne add-on-biler skrives her.
    --   Profilen kopieres til køretøjet ved oprettelsen. Senere ændringer ændrer ikke eksisterende køretøjer.
    -- Models = {
    --     default = {
    --         equipment = { sine = { mode = "fixed", required = true }, anpg = { mode = "retrofit" } },
    --         kit = { firstaid = 1, cones = 6 },
    --     },
    --     bfVector24_politi = {
    --         equipment = { sine = { mode = "fixed", required = true }, emergency = { mode = "fixed" } },
    --         kit = { firstaid = 1, aed = 1, cones = 6 },
    --     },
    -- },

    -- Virtuelle nøgler og lås. Nøglerne er knyttet til køretøjet, ikke til pladen.
    --   PatrolAccess: patruljens øvrige medlemmer må bruge patruljens udleverede køretøj (kræver en
    --                 patruljekilde, fx sx-bifrost, se Patrols).
    --   TempAccessMinutes: hvor længe mekaniker- og bjærgningsadgang gælder.
    --   LockKey og InteractKey er standardtaster. Spilleren kan ændre dem i FiveMs tastindstillinger.
    Keys = {
        PatrolAccess = true,
        TempAccessMinutes = 60,
        LockDistance = 5.0,
        LockKey = "L",
        InteractKey = "E",
    },

    -- Organisationens navn og enhed i portalen. Brug ikke officielle myndighedslogoer.
    -- logo: filnavn i web/brand/ (PNG, SVG eller JPG). Tom = neutralt mærke.
    Organisation = {
        name = "Flådestyring",
        unit = "",
        logo = "",
    },

    -- Valgfrie integrationer. sx-fleet virker uden dem alle.
    --   "auto": bruges, hvis resourcen kører.
    --   false:  bruges ikke, heller ikke hvis den kører.
    Integrations = {
        ["sx-bifrost"] = "auto",
        ["sx-anpg"] = "auto",
        ["sx-pacetrack"] = "auto",
        ["omik_polititablet"] = "auto",
        ["ox_lib"] = "auto",
        ["ox_target"] = "auto",
    },

    -- Patruljekilde, hvis både sx-bifrost og omik_polititablet kører: "auto", "sx-bifrost",
    -- "omik_polititablet" eller "none". sx-fleet administrerer køretøjer, ikke patruljer eller kaldenavne.
    Patrols = {
        source = "auto",
    },

    -- Portalen. Command er chatkommandoen. Key er en valgfri standardtast (fx "F7"). Spilleren kan selv ændre
    -- tasten i FiveMs tastindstillinger.
    -- KeySound: egen lyd i nøgleskabet. Læg filen i config/sounds/ og skriv stien, fx "config/sounds/keys.mp3".
    -- Tom = den indbyggede nøglelyd.
    UI = {
        Command = "fleet",
        Key = "",
        KeySound = "",
    },

    -- Tjenesteintegration (valgfri, slået fra som standard).
    --   "none":     tjeneste bruges ikke.
    --   "job-map":  jobbene i onDutyJobs betyder "i tjeneste", fx { "police" }.
    --   "esx-duty": ESX' egen tjenestestatus (xPlayer.job.onDuty).
    Duty = {
        adapter = "none",
        onDutyJobs = {},
    },

    -- Notifikationer: "auto" (ox_lib, ellers esx_notify, ellers GTA), "native", "esx" eller "ox_lib".
    Notify = {
        adapter = "auto",
        duration = 5000,
    },

    -- Adgang. Tom = standarder. Rollerne er et forslag, som du retter her (job og mindste grad):
    --   roles = {
    --       officer = { jobs = { police = 0 } },        -- Betjent
    --       fleet_manager = { jobs = { police = 3 } },  -- Flådeansvarlig
    --       management = { jobs = { police = 4 } },     -- Politidirektør
    --       chief = { jobs = { police = 6 } },          -- Rigspolitichef
    --       mechanic = { jobs = { mechanic = 0 } },     -- Mekaniker
    --   },
    -- Administrator kræver ACE-rettigheden sx-fleet.admin i server.cfg, fx:
    --   add_ace group.admin sx-fleet.admin allow
    -- Egne regler (custom) skrives i config/access_custom.lua.
    Access = {},

    -- Organisation (F11). Rollen afgør, hvad en person må, og tilknytningen (portalen → Indstillinger → Adgang)
    -- hvor. "org": Rigspolitichef ser alt, Politidirektør sin politikreds, Flådeansvarlig sin station. "global": alle
    -- med en portalrolle ser hele organisationen (en server med én kreds eller station). Administrator ser altid alt.
    --   Org = {
    --       Model = "org",
    --       Scopes = { chief = "all", management = "district", fleet_manager = "station" },
    --       Labels = { chief = "Rigspolitichef", management = "Politidirektør", fleet_manager = "Flådeansvarlig" },
    --   },

    -- Hvilke andre resources der må kalde sx-fleets følsomme API'er. Tom = ingen.
    Api = {
        Allowed = {},
    },

    -- Teknisk opbevaring i dage. false = slet aldrig automatisk. Flådens forretningsdata (køretøjer, historik,
    -- økonomi) slettes aldrig automatisk. Standarderne fastsættes endeligt efter målinger på testserveren.
    Retention = {
        enabled = true,
        days = {
            audit = false,
            inbox = 90,
            outbox = 30,
        },
    },

    -- Ekstern logning (fx webhook). Valgfri og slået fra som standard.
    ExternalLog = {
        enabled = false,
    },

    -- Database (oxmysql). sx-fleet opretter og opdaterer kun sine egne tabeller (sx_fleet_*) ved start.
    -- Andre tabeller (fx ESX) røres aldrig.
    Database = {
        ConnectTimeout = 60,
        LockTimeout = 90,
        QueryTimeout = 10,
    },
}
