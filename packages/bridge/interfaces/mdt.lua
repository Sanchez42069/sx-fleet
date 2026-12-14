-- Grænseflade: MDT. Efterlysninger, noter og køretøjsmarkeringer fra kundens MDT.
-- Bifrost viser data. Den ændrer dem aldrig i MDT'en.
--
-- Vigtigt (ADR-0030): "ikke efterlyst" må kun vises, når kilden faktisk har svaret.
--   ok = true,  data.wanted = false  → kilden svarede: ingen efterlysning.
--   ok = false, err.code = "unsupported" → MDT'en kan ikke svare på det: vis "Ukendt – ikke understøttet".
--   ok = false, err.category = "integration" → MDT'en kunne ikke spørges: vis "Ukendt – register utilgængeligt".
-- Fallback for efterlysninger er sx-anpg-hotlister (rapport 5.4). Den vises som en separat kilde.
--
-- Eksempel (server):
--   local w = Bridge.MDT.GetWanted({ charId = person.charId })
--   section.wanted = w.ok and { known = true, wanted = w.data.wanted, entries = w.data.entries }
--                       or { known = false, err = w.err }

---@class SxWantedQuery
---@field charId? SxCharId
---@field plate? string
---@field registryKey? string

---@class SxWantedEntry
---@field kind "person"|"vehicle"
---@field reason string Kort tekst fra MDT'en.
---@field level? "info"|"caution"|"danger"
---@field since? SxTimestamp
---@field ref? string MDT'ens eget id.

---@class SxWantedInfo
---@field wanted boolean
---@field entries SxWantedEntry[]

---@class SxMdtAdapter
---@field GetWanted fun(query: SxWantedQuery): SxResult
---@field GetPersonNotes fun(charId: SxCharId): SxResult
---@field GetVehicleFlags fun(registryKey: string): SxResult
---@field Open fun(): SxResult Klient.

---@type SxInterfaceSpec
return {
    name = "MDT",
    contract = 1,
    side = "shared",
    required = false,
    default = "none",
    adapters = {
        { id = "custom", basis = "kunde",
          verify = "Kendte MDT'er dokumenterer ikke efterlysninger (fx ps-mdt kun OpenMDT, IsLEOJob, IsCidFelon)" },
    },
    capabilities = {
        wantedPerson = "Kan svare på, om en person er efterlyst.",
        wantedVehicle = "Kan svare på, om et køretøj er efterlyst.",
        notes = "Kan levere noter om en person.",
        vehicleFlags = "Kan levere markeringer på et køretøj.",
        open = "Kan åbne MDT'ens egen brugerflade på klienten.",
    },
    functions = {
        { name = "GetWanted", side = "server", capability = "wantedPerson", yields = true,
          errors = { "invalid_argument" },
          sig = "GetWanted(query: SxWantedQuery): SxResult",
          desc = "data = SxWantedInfo. Med plate/registryKey kræves wantedVehicle. " ..
              "Kun et svar fra kilden kan give wanted = false." },
        { name = "GetPersonNotes", side = "server", capability = "notes", yields = true, errors = { "not_found" },
          sig = "GetPersonNotes(charId: SxCharId): SxResult",
          desc = "data = { { text, at, author? } }. Tom liste betyder ingen noter." },
        { name = "GetVehicleFlags", side = "server", capability = "vehicleFlags", yields = true,
          errors = { "not_found" },
          sig = "GetVehicleFlags(registryKey: string): SxResult",
          desc = "data = { { flag, text, at? } }. Tom liste betyder ingen markeringer." },
        { name = "Open", side = "client", capability = "open", yields = false, errors = {},
          sig = "Open(): SxResult",
          desc = "Åbner MDT'ens egen UI. Rettighed er tjekket af serveren forinden." },
    },
    rules = {
        "Et manglende eller fejlende svar må aldrig vises som 'ikke efterlyst'.",
        "Resultater sendes kun til den betjent, der slog op (ADR-0018). Aldrig i state bags.",
    },
}
