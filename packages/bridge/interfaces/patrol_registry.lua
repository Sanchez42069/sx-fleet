-- Grænseflade: PatrolRegistry (valgfri). Patruljeregistrering i kundens eget system (ADR-0036).
--
-- Bifrost kan registrere patruljer på tre måder (Config.Units.mode):
--   "auto"     – Bifrost registrerer berettigede betjente, når de stiger ind i et godkendt patruljekøretøj.
--   "manual"   – Bifrost registrerer ved check-in på konfigurerede lokationer med en separat brugerflade.
--   "external" – kundens MDT-, dispatch- eller patruljesystem ejer patruljerne via denne grænseflade.
-- Der er altid præcis én ejer af patruljerne. I "external" opretter, ændrer og lukker Bifrost ingen
-- patruljer selv. Den spejler det eksterne system og sender kun anmodninger, hvor adapteren kan modtage dem.
--
-- Indgående beskeder bruger samme konvolut og samme inbox-regler som Dispatch (SxDispatchMessage,
-- ADR-0017 og ADR-0033): { v, msgId, type, extRef, seq, at, data }. extRef er det eksterne patrulje-id.
-- Bifrost giver hver ekstern patrulje sit eget stabile unitId (ADR-0014) og husker koblingen til extRef.
--
-- Eksempel (adapter → Bifrost):
--   handler({ v = 1, msgId = "mdt-5521", type = "unit.member_joined", extRef = "PATROL-17", seq = 3,
--             at = 1764800000000, data = { charId = "char1:abc", role = "member" } })

---@alias SxUnitStatus "available"|"busy"|"unavailable"

---@class SxExternalUnit
---@field extRef string Det eksterne systems id.
---@field callsign string
---@field radioId? string
---@field type? string Patruljetype, fx "Færdsel".
---@field status SxUnitStatus
---@field members { charId: SxCharId, role?: string }[]
---@field vehicleRef? string Køretøjets registryKey eller plade fra det eksterne system.
---@field seq integer

---@class SxPatrolRegistryAdapter
---@field OnInbound fun(handler: fun(msg: SxDispatchMessage): SxResult)
---@field Send fun(msg: SxDispatchMessage): SxResult
---@field Resync fun(): SxResult
---@field GetHealth fun(): SxResult

local Spec = {
    name = "PatrolRegistry",
    contract = 1,
    side = "server",
    required = false,
    default = "none",
    adapters = {
        { id = "custom", basis = "kunde",
          verify = "Kundens system" },
        { id = "omik_polititablet", basis = "dokumenteret",
          verify = "Fleet Management (2.7.8, lukket kode): exports Join, Leave, Link, Update, Reset, GetOfficer og "
              .. "events fleetJoin m.fl. med patrolNumber. Bygges i fase 10 efter test (afvigelse 4, 0.10)" },
    },
    capabilities = {
        unitInbound = "Melder oprettede, ændrede og lukkede patruljer.",
        memberInbound = "Melder medlemmer, der tilslutter sig eller forlader en patrulje.",
        vehicleInbound = "Melder køretøjstilknytning.",
        statusInbound = "Melder patruljestatus.",
        vehicleOutbound = "Kan modtage Bifrosts anmodning om at tilknytte et køretøj.",
        statusOutbound = "Kan modtage Bifrosts anmodning om ny patruljestatus.",
        resync = "Kan levere alle aktive patruljer efter et udfald.",
        health = "Kan oplyse, om systemet er tilgængeligt.",
    },
    functions = {
        { name = "OnInbound", side = "server", capability = "unitInbound", yields = false, errors = {},
          sig = "OnInbound(handler: fun(msg: SxDispatchMessage): SxResult)",
          desc = "Bifrost registrerer én modtager. Adapteren kalder den for hver besked i Spec.inbound." },
        { name = "Send", side = "server", capability = "vehicleOutbound", yields = true,
          errors = { "not_found", "stale" },
          sig = "Send(msg: SxDispatchMessage): SxResult",
          desc = "Anmodning til det eksterne system (Spec.outbound). Sendes kun fra outboxen." },
        { name = "Resync", side = "server", capability = "resync", yields = true, errors = {},
          sig = "Resync(): SxResult",
          desc = "data = { units = SxExternalUnit[], at }. Det eksterne system vinder." },
        { name = "GetHealth", side = "server", capability = "health", yields = true, errors = {},
          sig = "GetHealth(): SxResult",
          desc = "data = { available, lastOkAt? }." },
    },
    rules = {
        "Kun ét system ejer patruljerne. Med mode = 'external' er Bifrosts egen registrering slået fra.",
        "Patruljer fra det eksterne system får et stabilt unitId i Bifrost. extRef er kun koblingen.",
        "Under udfald vises patruljerne som 'sidst kendte'. Opgaver og nødkald fortsætter for kendte medlemmer.",
    },
}

-- Indgående beskeder (eksternt system → Bifrost).
Spec.inbound = {
    ["unit.created"] = { capability = "unitInbound", data = "SxExternalUnit" },
    ["unit.updated"] = { capability = "unitInbound", data = "{ callsign?, radioId?, type? }" },
    ["unit.closed"] = { capability = "unitInbound", data = "{ reason? }" },
    ["unit.member_joined"] = { capability = "memberInbound", data = "{ charId, role? }" },
    ["unit.member_left"] = { capability = "memberInbound", data = "{ charId }" },
    ["unit.vehicle"] = { capability = "vehicleInbound", data = "{ vehicleRef? }" },
    ["unit.status"] = { capability = "statusInbound", data = "{ status: SxUnitStatus }" },
}

-- Udgående anmodninger (Bifrost → eksternt system).
Spec.outbound = {
    ["unit.vehicle"] = { capability = "vehicleOutbound", data = "{ vehicleRef }" },
    ["unit.status"] = { capability = "statusOutbound", data = "{ status: SxUnitStatus }" },
}

---@type SxInterfaceSpec
return Spec
