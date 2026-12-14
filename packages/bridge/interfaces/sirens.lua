-- Grænseflade: Sirens. Lys og sirener (BLÅ BLINK). ADR-0022.
-- Native styring er fallback. Aldrig to scripts, der styrer samme udstyr:
--   - Et andet udrykningsscript (fx LVC) står i ConflictingResources. Så låses Bifrosts knapper, og BLÅ BLINK
--     viser kun lys ud fra IsVehicleSirenOn (fase 0.10, afvigelse 3).
--   - "native" må kun styre, når den er valgt eksplicit, og ingen kendt konfliktresource kører.
--
-- Eksempel (server, anmodning fra BLÅ BLINK):
--   if not Bridge.has("sirens", "control") then return Reply.fail(Bridge.Err("unsupported")) end
--   local r = Bridge.Sirens.SetState(netId, { blue = true })
--
-- Eksempel (klient, visning):
--   Bridge.Sirens.OnStateChanged(function(entity, state) Nui.send("lights:state", state) end)

---@class SxSirenState
---@field blue boolean Blåt blink.
---@field siren boolean Sirene tændt.
---@field tone? string Aktiv tone (navn fra config eller adapter).
---@field program? string Aktivt lysprogram.
---@field horn? boolean

---@class SxSirensAdapter
---@field GetState fun(netId: SxNetId): SxResult
---@field SetState fun(netId: SxNetId, patch: table): SxResult
---@field OnStateChanged fun(cb: fun(entity: SxEntity, state: SxSirenState)) Klient.
---@field ConflictingResources fun(): string[]

---@type SxInterfaceSpec
return {
    name = "Sirens",
    contract = 1,
    side = "shared",
    required = false,
    default = "native",
    adapters = {
        { id = "native", basis = "dokumenteret",
          verify = "Styres hos ejer-klienten. Serveren læser kun IsVehicleSirenOn. Tavs sirene i egen state bag. "
              .. "Konfliktliste i config (LVC m.fl.)" },
    },
    capabilities = {
        readState = "Kan læse lys- og sirenetilstand.",
        control = "Må styre lys og sirener.",
        tones = "Kender flere sirenetoner.",
        lightPrograms = "Kender lysprogrammer.",
    },
    functions = {
        { name = "GetState", side = "server", capability = "readState", yields = false, errors = { "not_found" },
          sig = "GetState(netId: SxNetId): SxResult",
          desc = "data = SxSirenState. not_found, hvis entity'en ikke findes." },
        { name = "SetState", side = "server", capability = "control", yields = false,
          errors = { "not_found", "conflict" },
          sig = "SetState(netId: SxNetId, patch: table): SxResult",
          desc = "Ændrer de felter i SxSirenState, der er i patch. conflict, hvis et andet script styrer." },
        { name = "OnStateChanged", side = "client", capability = "readState", yields = false, errors = {},
          sig = "OnStateChanged(cb: fun(entity: SxEntity, state: SxSirenState))",
          desc = "Kaldes, når tilstanden ændres. Kun visning." },
        { name = "ConflictingResources", side = "server", yields = false, errors = {},
          sig = "ConflictingResources(): string[]",
          desc = "Kendte resources, der styrer samme udstyr. Kontrolleres ved start." },
    },
    rules = {
        "Bifrost styrer aldrig lys eller sirener, når en anden sirene-adapter er aktiv.",
        "native kræver eksplicit valg i config og at ingen resource fra ConflictingResources() kører.",
    },
}
