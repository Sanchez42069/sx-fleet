-- Grænseflade: Permissions (påkrævet). Afgør, om en spiller må udføre en handling (ADR-0034).
--
-- Adgang vurderes i to trin:
--   1. Enheden (kun handlinger med scope = "device"): køretøjet har Bifrost installeret, spilleren sidder
--      på et tilladt sæde, og enheden er tændt (undtagen device.open og device.power).
--      Det afgøres af Bifrost selv ud fra VehicleUnit og sendes med i ctx.device.
--   2. Modulets krav (Config.Access.modules[<modul>], tomt som standard).
--   3. Handlingens krav (SxRequirement) fra config/access.lua: roller, job og grad, tjeneste, enhedens
--      OPSLAG-session, sessionens ejer, medlemskab af en registreret patrulje, ACE eller en kundefunktion.
-- OPSLAG-sessionen tilhører enheden, ikke betjenten (ADR-0041). `login` er opfyldt for alle ved enheden,
-- når enheden er logget ind. Kunden kan kræve personlige rettigheder (roller, job) eller `sessionOwner`.
-- Job, grad og tjeneste afgør ikke adgangen til selve enheden, medmindre kunden konfigurerer det.
--
-- Et afslag er et gyldigt svar (ok = true, allowed = false) med `missing`, så UI kan forklare hvorfor.
-- ok = false betyder, at afgørelsen ikke kunne træffes. Så nægtes netop den handling (fail closed).
--
-- Eksempel (server):
--   local d = Bridge.Permissions.Can(src, "lookup.person", { device = dev, unitId = unitId })
--   if not d.ok then return Reply.fail(d.err) end
--   if not d.data.allowed then return Reply.fail(Bridge.Err("forbidden", { missing = d.data.missing })) end
--
-- Eksempel (config/access.lua, se docs/api/adgang.md):
--   Config.Access.actions["radio.talkgroup"] = { roles = { "police" } }
--   Config.Access.actions["nav.use"] = {}                         -- alle med adgang til enheden
--   Config.Access.actions["lookup.login"] = { roles = { "police" } }

---Krav til en handling. Alle angivne felter skal være opfyldt (OG). `anyOf` giver ELLER.
---`{}` betyder: ingen krav ud over enheden. `false` i config betyder: slået fra for alle.
---@class SxRequirement
---@field roles? string[] Mindst én af de navngivne roller fra Config.Access.roles.
---@field jobs? table<string, integer> Job → mindste grad. Mindst ét job skal passe.
---@field onDuty? boolean|"ifConfigured" true kræver tjenesteintegration. "ifConfigured" tjekkes kun med en.
---@field login? boolean Kræver, at enheden har en aktiv OPSLAG-session (på serveren, ADR-0041).
---@field sessionOwner? boolean Kun den karakter, der loggede enheden ind (personligt login som ekstra lås).
---@field unitMember? boolean Kræver medlemskab af en registreret patrulje (for køretøjet eller ctx.unitId).
---@field ace? string ACE-rettighed, fx "sx.bifrost.admin".
---@field custom? string Navn på en kundefunktion i den åbne config/access_custom.lua.
---@field anyOf? SxRequirement[] Mindst ét af kravene skal være opfyldt.

---@class SxRole
---@field jobs table<string, integer> Job → mindste grad.

---Fakta om enheden, som Bifrost lægger i ctx.device for handlinger med scope = "device".
---@class SxDeviceFacts
---@field installed boolean Køretøjet har Bifrost installeret.
---@field seatAllowed boolean Spilleren sidder på et tilladt sæde.
---@field powered boolean Enheden er tændt.
---@field vehicleUid? SxUlid
---@field lookupSession? boolean Enheden har en aktiv, ikke-udløbet OPSLAG-session.
---@field lookupOwner? SxCharId Sessionens ejer. Bruges kun til kravet sessionOwner.

---@alias SxAccessFact
---| "installed" | "seat" | "power" | "role" | "job" | "duty" | "login" | "owner" | "unit" | "ace" | "custom"
---| "disabled"

---@class SxDecision
---@field allowed boolean
---@field missing? SxAccessFact[] Hvilke krav der ikke var opfyldt.
---@field reason? string Locale-nøgle, fx "access.login_required".

---@class SxActionDef
---@field module "device"|"nav"|"radio"|"lights"|"anpg"|"tasks"|"emergency"|"lookup"|"unit"|"dispatch"|"admin"
---@field scope "device"|"player" "device" kræver adgang til enheden først. "player" gælder overalt.
---@field sensitive boolean Giver adgang til følsomme data eller påvirker andre spillere.
---@field audit boolean Logges i revisionssporet med spiller, køretøj og objekt.
---@field default SxRequirement|false Foreslået standard. Kunden ændrer det i config/access.lua.
---@field desc string

---@class SxPermissionsAdapter
---@field Can fun(src: SxPlayerId, action: string, ctx?: table): SxResult
---@field Check fun(src: SxPlayerId, requirement: SxRequirement, ctx?: table): SxResult
---@field Summary fun(src: SxPlayerId, actions: string[], ctx?: table): SxResult
---@field OnChanged fun(cb: fun(src: SxPlayerId))

local Spec = {
    name = "Permissions",
    contract = 1,
    side = "server",
    required = true,
    default = "config",
    adapters = {
        { id = "config", basis = "egen",
          verify = "Regler i config/access.lua (roller, job/grad, tjeneste, OPSLAG-session, sessionsejer, " ..
              "patrulje, ACE, kundefunktion)" },
    },
    capabilities = {
        jobGrade = "Kan bruge job og grad fra Framework.",
        duty = "Kan bruge tjenestestatus fra Duty (kun hvis en integration er valgt).",
        ace = "Kan bruge ACE-rettigheder.",
        customRules = "Kan kalde kundefunktioner fra config/access_custom.lua.",
        changeEvents = "Melder, når en spillers rettigheder kan være ændret.",
    },
    functions = {
        { name = "Can", side = "server", yields = false, errors = {},
          sig = "Can(src: SxPlayerId, action: string, ctx?: table): SxResult",
          desc = "Afgørelse (SxDecision) for en kendt handling. Slår kravet op i config og kalder Check." },
        { name = "Check", side = "server", yields = false, errors = { "invalid_argument" },
          sig = "Check(src: SxPlayerId, requirement: SxRequirement, ctx?: table): SxResult",
          desc = "Afgørelse (SxDecision) for et konkret krav. ctx.device skal være udfyldt for scope = device." },
        { name = "Summary", side = "server", yields = false, errors = {},
          sig = "Summary(src: SxPlayerId, actions: string[], ctx?: table): SxResult",
          desc = "data = table<string, boolean>. Bruges til at vise og skjule knapper (kun visning)." },
        { name = "OnChanged", side = "server", capability = "changeEvents", yields = false, errors = {},
          sig = "OnChanged(cb: fun(src: SxPlayerId))",
          desc = "Kaldes ved jobskift, tjenesteskift, login, patruljeskift eller sædeskift. Ved jobskift tjekkes " ..
              "også de OPSLAG-sessioner, spilleren ejer (access_lost, ADR-0041)." },
    },
    rules = {
        "Enheden kræver kun installeret udstyr, tilladt sæde og strøm, medmindre kunden konfigurerer mere.",
        "Kunden kan låse hele enheden, et modul (Config.Access.modules) og den enkelte handling. Alle skal opfyldes.",
        "Åbne standarder tilsidesætter aldrig tredjepartssystemers egne begrænsninger (fx radiokanaler).",
        "Åbne handlinger valideres stadig på serveren, og handlinger med audit = true logges.",
        "Job, grad og tjeneste er fakta i krav. De er aldrig et skjult krav for at åbne enheden.",
        "Fail closed pr. handling: kan et krav ikke afgøres, nægtes den handling. Resten af enheden virker.",
        "onDuty = true uden valgt tjenesteintegration giver en advarsel ved start og nægter handlingen.",
        "Klienten får kun afgørelser til visning. Serveren tjekker igen ved hver handling.",
        "OPSLAG-sessionen tilhører enheden. login = true er opfyldt for alle ved enheden, mens den er logget ind.",
        "Mister en sessionsejer kravet til lookup.login (fx politijobbet), afsluttes altid alle sessioner, " ..
            "ejeren har oprettet (access_lost). Det kan ikke slås fra. Kontrollen ser bort fra onDuty: " ..
            "tjenestestatus afslutter aldrig en session. Den sker ved jobskift (OnChanged), når ejeren indlæses " ..
            "igen, og kan udløses administrativt med lookup.revoke.",
        "Mister en spiller adgangen til enheden (sæde, udstigning, låse), ryddes kun spillerens lokale data. " ..
            "Enhedens session fortsætter.",
    },
}

-- Rollenavne, som standardkravene bruger. Indholdet er udskudt (U3, docs/architecture/udskudte-beslutninger.md):
-- kunden angiver job og mindste grad i config/access.lua. En tom rolle opfyldes af ingen.
Spec.defaultRoles = {
    police = { jobs = { police = 0 } },
    supervisor = { jobs = {} },
}

-- Adgang til selve enheden. requires er tom som standard: kun installeret, sæde og strøm (ADR-0034).
-- Kunden kan låse hele enheden (device.requires) og hvert modul (modules[<modul>]) ud over handlingerne.
Spec.deviceDefaults = { seats = { -1, 0 }, requires = {} }

Spec.modules = { "device", "nav", "radio", "lights", "anpg", "tasks", "emergency", "lookup", "unit", "dispatch",
    "admin" }

local OPEN = {} -- ingen krav ud over enheden
local POLICE = { roles = { "police" } }
local SUPERVISOR = { roles = { "supervisor" } }
local MEMBER = { unitMember = true }
local LOGIN = { login = true }
local ADMIN = { ace = "sx.bifrost.admin" }

---@param module string
---@param scope "device"|"player"
---@param sensitive boolean
---@param audit boolean
---@param default SxRequirement|false
---@param desc string
local function action(module, scope, sensitive, audit, default, desc)
    return { module = module, scope = scope, sensitive = sensitive, audit = audit, default = default, desc = desc }
end

-- Handlingskatalog med standardkrav (ADR-0034). Nye handlinger øger API-minor.
-- audit = true: handlingen valideres og logges i revisionssporet, også når den er åben for alle.
---@type table<string, SxActionDef>
Spec.actions = {
    -- Enhed
    ["device.open"] = action("device", "device", false, false, OPEN,
        "Åbne skærmen. Kræver installeret Bifrost og tilladt sæde. Virker også slukket."),
    ["device.power"] = action("device", "device", false, false, OPEN, "Tænde og slukke enheden."),
    ["device.volume"] = action("device", "device", false, false, OPEN, "Lydstyrke og lysstyrke."),
    -- NAVIGATION
    ["nav.use"] = action("nav", "device", false, false, OPEN, "Navigation og waypoint."),
    -- RADIO
    ["radio.view"] = action("radio", "device", false, false, OPEN, "Radiomodulet og bilens eget radio-ID."),
    ["radio.talkgroup"] = action("radio", "device", true, true, OPEN,
        "Skifte talegruppe. Radio-scriptets egne kanalbegrænsninger gælder stadig."),
    -- BLÅ BLINK
    ["lights.control"] = action("lights", "device", false, false, OPEN, "Blå blink og sirene."),
    -- ANPG
    ["anpg.control"] = action("anpg", "device", false, false, OPEN, "Tænde og slukke ANPG-udstyret."),
    ["anpg.hits"] = action("anpg", "device", true, false, OPEN, "Se hotlist-træf fra køretøjets ANPG."),
    ["anpg.hotlist.edit"] = action("anpg", "device", true, true, OPEN,
        "Redigere hotlister fra køretøjet. Valideres og logges på serveren."),
    -- OPGAVER (i bilen – ikke vagtcentralen)
    ["tasks.view"] = action("tasks", "device", true, false, OPEN,
        "Se opgaver for den patrulje, køretøjet er tilknyttet. Uden patrulje er listen tom."),
    ["tasks.status"] = action("tasks", "device", true, true, OPEN,
        "Kvittering og status for køretøjets patrulje (KVITTÉR, PÅ VEJ, FREMME, AFSLUT)."),
    ["tasks.assist"] = action("tasks", "device", true, true, OPEN, "Anmode om assistance."),
    ["tasks.note"] = action("tasks", "device", true, true, OPEN, "Skrive noter på en opgave."),
    -- NØD
    ["emergency.activate"] = action("emergency", "device", true, true, OPEN,
        "Udløse NØD. Uden patrulje knyttes nødkaldet til køretøjet (ADR-0035)."),
    ["emergency.end.own"] = action("emergency", "device", true, true, OPEN,
        "Annullere eller afslutte et nødkald, spilleren selv har udløst."),
    ["emergency.end.any"] = action("emergency", "player", true, true, SUPERVISOR, "Afslutte andres nødkald."),
    -- OPSLAG (sessionen følger enheden, ADR-0041)
    ["lookup.login"] = action("lookup", "device", true, true, POLICE,
        "Logge enheden ind i OPSLAG. Spilleren bliver sessionens ejer. Sessionen følger enheden."),
    ["lookup.logout"] = action("lookup", "device", false, true, OPEN,
        "Logge enheden ud af OPSLAG. Alle ved enheden kan gøre det."),
    ["lookup.view"] = action("lookup", "device", true, false, LOGIN,
        "Se OPSLAG-skærmen med enhedens seneste resultat og synlige sessionshistorik."),
    ["lookup.person"] = action("lookup", "device", true, true, LOGIN, "Personopslag med enhedens session."),
    ["lookup.vehicle"] = action("lookup", "device", true, true, LOGIN, "Køretøjsopslag med enhedens session."),
    ["lookup.revoke"] = action("lookup", "player", true, true, { anyOf = { SUPERVISOR, ADMIN } },
        "Tilbagekalde en enheds session eller alle sessioner, en karakter har startet."),
    ["lookup.audit"] = action("lookup", "player", true, true, { anyOf = { SUPERVISOR, ADMIN } },
        "Se databasens revisionsspor for OPSLAG (sessioner og opslag). Administrativ, ikke en del af skærmen."),
    -- Patruljeregistrering (ADR-0036)
    ["unit.register"] = action("unit", "player", true, true, { roles = { "police" }, onDuty = "ifConfigured" },
        "Kan registreres som patrulje: automatisk, ved check-in eller ved at oprette/tilslutte."),
    ["unit.leave"] = action("unit", "player", false, true, MEMBER, "Checke ud eller forlade patruljen."),
    ["unit.status"] = action("unit", "player", false, true, MEMBER, "Ændre patruljens status."),
    ["unit.vehicle"] = action("unit", "player", false, true, MEMBER, "Tilknytte eller frakoble et køretøj."),
    ["unit.callsign"] = action("unit", "player", false, true, MEMBER,
        "Ændre patruljens kaldenavn. Kun den ansvarlige, og kun når Config.Callsign tillader det (fase 1.7)."),
    ["unit.leader"] = action("unit", "player", false, true, MEMBER,
        "Give ansvaret for patruljen videre. Kun den ansvarlige (fase 1.7)."),
    ["unit.manage"] = action("unit", "player", true, true, SUPERVISOR,
        "Administrere andres patruljer (fjerne medlemmer, lukke patruljer)."),
    -- Vagtcentral (administrativ adgang – ikke det samme som OPGAVER i bilen)
    ["tasks.create"] = action("dispatch", "player", true, true, SUPERVISOR, "Oprette opgaver."),
    ["dispatch.manage"] = action("dispatch", "player", true, true, SUPERVISOR,
        "Manuel vagtcentral og skift mellem auto og manuel."),
    -- Drift
    ["vehicle.register"] = action("admin", "device", true, true, { anyOf = { SUPERVISOR, ADMIN } },
        "Montere Bifrost permanent i køretøjet (ADR-0013)."),
    ["admin.status"] = action("admin", "player", false, false, ADMIN, "Kapabilitetsrapport og status."),
    ["admin.config"] = action("admin", "player", true, true, ADMIN, "Driftsindstillinger."),
}

---@type SxInterfaceSpec
return Spec
