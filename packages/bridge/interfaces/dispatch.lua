-- Grænseflade: Dispatch. Forbindelse til et eksternt dispatch-system (ADR-0016, ADR-0017, ADR-0033).
--
-- Niveauer afledes af kapabiliteterne (arkitekturrapport 5.2):
--   0 Ingen    – ingen adapter. Bifrost ejer opgaverne (auto/manual).
--   1 Alerts   – sendAlert. Envejs. Bifrost ejer stadig opgaverne. Alerts er kopier.
--   2 Fuld     – sendAlert, createInbound, assignInbound, statusOutbound, closeInbound og resync.
--                Det eksterne system ejer opgaverne. Bifrosts handlinger er anmodninger.
-- Der er altid præcis én ejer. Config kan ikke vælge en ejer, der strider mod niveauet.
--
-- Udgående beskeder sendes kun fra outboxen (aldrig direkte fra et event), så de overlever genstart.
-- Indgående beskeder registreres i inboxen med (adapter, msgId), så dubletter ignoreres.
-- Leveringen er "mindst én gang". Beskeder bærer msgId, så modtageren kan fjerne dubletter.
--
-- Eksempel (adapter, niveau 2 – indgående tildeling):
--   Dispatch.OnInbound(function(msg) ... end) registreres af Bifrost. Adapteren kalder den med:
--   { v = 1, msgId = "cad-88121", type = "unit.assign", extRef = "INC-2231", seq = 7, at = 1764800000000,
--     data = { unitRef = "P-12" } }
--   Bifrost svarer { ok = true } (eller { ok = false, err = { code = "stale" ... } }).

---@alias SxAssignmentStatus "new"|"ack"|"enroute"|"onscene"|"cleared"|"removed"
---@alias SxDispatchPriority 1|2|3 1 = højest.

---@class SxDispatchAlert
---@field kind "alert"|"panic"|"panic_clear"|"backup"
---@field code string Opgavetype eller alarmkode fra config, fx "10-50".
---@field title string Kort, ikke-følsom titel.
---@field description? string Uden persondata (ADR-0012, arkitekturrapport 7.6).
---@field priority SxDispatchPriority
---@field coords SxCoords
---@field address? string
---@field unitRef? string Kaldenavn for afsenderen, hvis relevant.
---@field taskId? SxUlid Bifrosts opgave, hvis alerten hører til en.
---@field at SxTimestamp

---Fælles konvolut for alle dispatch-beskeder i begge retninger.
---@class SxDispatchMessage
---@field v integer Kontraktversion (1).
---@field msgId string Unik pr. besked. Udgående: outbox-id. Indgående: systemets eget id.
---@field type string Se `Spec.inbound` og `Spec.outbound`.
---@field extRef? string Det eksterne systems id for hændelsen.
---@field taskId? SxUlid Bifrosts id, når det kendes.
---@field seq? integer Stigende pr. hændelse. Ældre seq end den kendte afvises som "stale".
---@field at SxTimestamp Afsenderens tidspunkt.
---@field data table Typespecifikke felter.

---@class SxDispatchSnapshot
---@field incidents table[] Åbne hændelser: { extRef, seq, code, title, priority, coords, address?, state }.
---@field assignments table[] Tildelinger: { extRef, unitRef, status: SxAssignmentStatus, seq }.
---@field at SxTimestamp

---@class SxDispatchHealth
---@field available boolean
---@field lastOkAt? SxTimestamp
---@field reason? string

---@class SxDispatchAdapter
---@field SendAlert fun(alert: SxDispatchAlert, msgId: string): SxResult
---@field Send fun(msg: SxDispatchMessage): SxResult
---@field OnInbound fun(handler: fun(msg: SxDispatchMessage): SxResult)
---@field Resync fun(): SxResult
---@field GetHealth fun(): SxResult

local Spec = {
    name = "Dispatch",
    contract = 1,
    side = "server",
    required = false,
    default = "none",
    adapters = {
        { id = "ps-dispatch", basis = "readme", verify = "Kun indgående alerts dokumenteret: niveau 1" },
        { id = "rcore_dispatch", basis = "readme", verify = "Kun indgående alerts dokumenteret: niveau 1" },
        { id = "core_dispatch", basis = "readme", verify = "Kun indgående alerts dokumenteret: niveau 1" },
        { id = "fakecad", basis = "egen", verify = "Testsystem til niveau 2 (sx-test-fakecad, fase 0.9)" },
    },
    capabilities = {
        sendAlert = "Kan modtage en alert fra Bifrost (niveau 1).",
        createInbound = "Melder nye og ændrede hændelser til Bifrost.",
        assignInbound = "Melder tildelinger og frakoblinger til Bifrost.",
        statusOutbound = "Kan modtage status-anmodninger fra Bifrost (ack, enroute, onscene, cleared).",
        statusConfirm = "Bekræfter status. Uden den vises status som 'sendt' i stedet for 'bekræftet'.",
        closeInbound = "Melder lukkede hændelser til Bifrost.",
        messageInbound = "Sender beskeder og noter til patruljer.",
        backupOutbound = "Kan modtage assistance-anmodninger som egen type (ellers sendes en alert).",
        panicOutbound = "Kan modtage nødkald som egen type (ellers sendes en alert).",
        resync = "Kan levere alle åbne hændelser og tildelinger efter et udfald.",
        health = "Kan oplyse, om systemet er tilgængeligt.",
    },
    functions = {
        { name = "SendAlert", side = "server", capability = "sendAlert", yields = true, errors = {},
          sig = "SendAlert(alert: SxDispatchAlert, msgId: string): SxResult",
          desc = "Niveau 1 og 2. ok = leveret til systemet, ikke nødvendigvis vist. Kaldes kun fra outboxen." },
        { name = "Send", side = "server", capability = "statusOutbound", yields = true,
          errors = { "not_found", "closed", "stale" },
          sig = "Send(msg: SxDispatchMessage): SxResult",
          desc = "Niveau 2. Udgående anmodning (se Spec.outbound). Kaldes kun fra outboxen." },
        { name = "OnInbound", side = "server", capability = "createInbound", yields = false, errors = {},
          sig = "OnInbound(handler: fun(msg: SxDispatchMessage): SxResult)",
          desc = "Bifrost registrerer én modtager. Adapteren kalder den for hver indgående besked (se Spec.inbound)." },
        { name = "Resync", side = "server", capability = "resync", yields = true, errors = {},
          sig = "Resync(): SxResult",
          desc = "data = SxDispatchSnapshot. Kaldes efter genforbindelse. Det eksterne system vinder (rapport 8.5)." },
        { name = "GetHealth", side = "server", capability = "health", yields = true, errors = {},
          sig = "GetHealth(): SxResult",
          desc = "data = SxDispatchHealth. Bruges til 'Dispatch utilgængelig' og til at genoptage outboxen." },
    },
    rules = {
        "Niveau og ejer afledes af kapabiliteterne. Niveau 0–1: ejer = bifrost. Niveau 2: ejer = external.",
        "Ved ejer = external er Bifrosts handlinger anmodninger og vises som 'afventer' til bekræftelse.",
        "Udgående beskeder sendes kun fra outboxen. Indgående registreres i inboxen før behandling (ADR-0017).",
        "Et teknisk udfald (adapter) holdes adskilt fra et simuleret SINE-udfald i Bifrost (ADR-0016).",
        "Lokal fallback ved udfald er slået fra som standard (ADR-0016).",
        "Alerts indeholder ingen persondata ud over kaldenavn og adresse.",
        "Kun registrerede patruljer modtager opgaver og indgår i auto-dispatch (ADR-0036).",
        "Nødkald fra en spiller uden patrulje knyttes til køretøjet og sendes som alert uden unitRef.",
        "Adgang til enheden registrerer aldrig en patrulje. En civil i en politibil er ikke en patrulje.",
    },
}

-- Kapabiliteter, der kræves for hvert niveau.
Spec.levels = {
    [1] = { "sendAlert" },
    [2] = { "sendAlert", "createInbound", "assignInbound", "statusOutbound", "closeInbound", "resync" },
}

-- Indgående beskeder (eksternt system → Bifrost). Kun niveau 2.
Spec.inbound = {
    ["incident.create"] = { capability = "createInbound",
        data = "{ code, title, priority, coords, address?, description? }" },
    ["incident.update"] = { capability = "createInbound",
        data = "{ title?, priority?, coords?, address?, description? }" },
    ["incident.close"] = { capability = "closeInbound", data = "{ result? }" },
    ["unit.assign"] = { capability = "assignInbound", data = "{ unitRef }" },
    ["unit.unassign"] = { capability = "assignInbound", data = "{ unitRef }" },
    ["unit.status"] = { capability = "statusConfirm", data = "{ unitRef, status: SxAssignmentStatus, requestId? }" },
    ["message"] = { capability = "messageInbound", data = "{ unitRef?, text }" },
}

-- Udgående beskeder (Bifrost → eksternt system). Sendes via outboxen.
Spec.outbound = {
    ["alert"] = { capability = "sendAlert", data = "SxDispatchAlert" },
    ["unit.status"] = { capability = "statusOutbound", data = "{ unitRef, status: SxAssignmentStatus }" },
    ["backup.request"] = { capability = "backupOutbound", data = "{ unitRef, level, coords }" },
    ["panic"] = { capability = "panicOutbound", data = "{ unitRef, emergencyId, coords, talkgroup? }" },
    ["panic.clear"] = { capability = "panicOutbound", data = "{ unitRef, emergencyId, result }" },
    ["note"] = { capability = "statusOutbound", data = "{ unitRef, text }" },
}

---@type SxInterfaceSpec
return Spec
