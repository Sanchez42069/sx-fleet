-- Grænseflade: Duty (valgfri). Tjenestestatus fra kundens eget tjenestesystem (ADR-0035).
--
-- Bifrost har intet eget tjenestesystem og kræver ingen bestemt jobstruktur (fx police/offpolice).
-- Standard er "none": der er ingen tjenesteintegration, og intet i Bifrost kræver tjeneste.
-- Tjenestestatus bruges kun, hvor kunden har sat onDuty i et krav (config/access.lua).
--
-- Fem forskellige begreber, der ikke må blandes:
--   job og grad         → Framework
--   tjenestestatus      → Duty (denne grænseflade, valgfri)
--   patruljestatus      → Bifrosts Unit (registrering: auto, check-in eller ekstern, ADR-0036)
--   adgang til udstyret → installeret, sæde og strøm (VehicleUnit)
--   beskyttede funktioner → krav pr. handling (Permissions)
--
-- Er integrationen valgt, men utilgængelig, nægtes kun handlinger, der kræver tjeneste.
-- Enheden og alle andre handlinger virker videre.
--
-- Eksempel (server, inde i Permissions-adapteren):
--   local d = Bridge.Duty.IsOnDuty(src)
--   if not d.ok then return deny("duty", d.err) end       -- kun denne handling nægtes
--   if not d.data.onDuty then return deny("duty") end

---@class SxDutyStatus
---@field onDuty boolean
---@field since? SxTimestamp

---@class SxDutyAdapter
---@field IsOnDuty fun(src: SxPlayerId): SxResult
---@field OnChanged fun(cb: fun(src: SxPlayerId, status: SxDutyStatus))

---@type SxInterfaceSpec
return {
    name = "Duty",
    contract = 1,
    side = "server",
    required = false,
    default = "none",
    adapters = {
        { id = "job-map", basis = "konvention",
          verify = "Valgfri. Kunden angiver selv, hvilke job der betyder i tjeneste. Ingen standardnavne" },
        { id = "esx-duty", basis = "dokumenteret",
          verify = "Læser xPlayer.job.onDuty (ESX 1.16.3). Ændringer via esx:setJob. Valgfri (afvigelse 6, 0.10)" },
    },
    capabilities = {
        read = "Kan afgøre tjenestestatus.",
        changeEvents = "Melder ændringer i tjenestestatus.",
    },
    functions = {
        { name = "IsOnDuty", side = "server", capability = "read", yields = false, errors = {},
          sig = "IsOnDuty(src: SxPlayerId): SxResult",
          desc = "data = SxDutyStatus. Fejl betyder ukendt status, aldrig 'ikke i tjeneste'." },
        { name = "OnChanged", side = "server", capability = "changeEvents", yields = false, errors = {},
          sig = "OnChanged(cb: fun(src: SxPlayerId, status: SxDutyStatus))",
          desc = "Kaldes ved ændring. Bruges til at opdatere adgang i UI." },
    },
    rules = {
        "Bifrost sætter aldrig tjenestestatus og har ingen egen tjenesteknap.",
        "Uden integration (none) bruges tjeneste ikke. Krav med onDuty = 'ifConfigured' springes over.",
        "En utilgængelig integration låser kun de handlinger, der kræver tjeneste.",
    },
}
