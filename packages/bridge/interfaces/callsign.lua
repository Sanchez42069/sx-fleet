-- Grænseflade: Callsign. Kaldenavn og radio-ID for en betjent (ADR-0028).
-- Hentes fra et eksisterende script via adapter. Ellers fra Bifrosts egen konfiguration ("config").
--
-- Manglende kaldenavn er manglende data (not_found), ikke en fejl i integrationen.
-- Patruljens stabile id er altid unitId (ADR-0014). Kaldenavn og radio-ID er kun visning og radio.
-- Kaldenavn hentes, når en betjent registreres som patrulje (ADR-0036), ikke når enheden åbnes.
-- Tildeling og format af kaldenavne (U1) og radio-ID (U2) er udskudt. Grænsefladen understøtter alle løsninger.
--
-- Eksempel (server):
--   local cs = Bridge.Callsign.GetCallsign(src)
--   local label = cs.ok and cs.data or Locale("unit.no_callsign")

---@class SxCallsignAdapter
---@field GetCallsign fun(src: SxPlayerId): SxResult
---@field GetRadioId fun(src: SxPlayerId): SxResult
---@field SetCallsign fun(src: SxPlayerId, callsign: string): SxResult
---@field OnChanged fun(cb: fun(src: SxPlayerId, callsign?: string, radioId?: string))

---@type SxInterfaceSpec
return {
    name = "Callsign",
    contract = 1,
    side = "server",
    required = false,
    default = "config",
    adapters = {
        { id = "config", basis = "egen", verify = "Tildeling pr. betjent eller køretøj i config/units.lua" },
    },
    capabilities = {
        callsign = "Kan levere kaldenavn.",
        radioId = "Kan levere radio-ID.",
        set = "Kan gemme et nyt kaldenavn i kilden.",
        changeEvents = "Melder ændringer.",
    },
    functions = {
        { name = "GetCallsign", side = "server", capability = "callsign", yields = true, errors = { "not_found" },
          sig = "GetCallsign(src: SxPlayerId): SxResult",
          desc = "Kaldenavn som tekst, fx \"P-12\". not_found, hvis betjenten ikke har et." },
        { name = "GetRadioId", side = "server", capability = "radioId", yields = true, errors = { "not_found" },
          sig = "GetRadioId(src: SxPlayerId): SxResult",
          desc = "Radio-ID som tekst, fx \"4512\". not_found, hvis betjenten ikke har et." },
        { name = "SetCallsign", side = "server", capability = "set", yields = true,
          errors = { "invalid_argument", "forbidden" },
          sig = "SetCallsign(src: SxPlayerId, callsign: string): SxResult",
          desc = "Gemmer kaldenavn i kilden. Kalderen har allerede tjekket rettigheder." },
        { name = "OnChanged", side = "server", capability = "changeEvents", yields = false, errors = {},
          sig = "OnChanged(cb: fun(src: SxPlayerId, callsign?: string, radioId?: string))",
          desc = "Kaldes, når kilden ændrer kaldenavn eller radio-ID." },
    },
}
