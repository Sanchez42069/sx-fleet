-- Grænseflade: VehicleRegistry. Køretøjsregister: plade, model, ejer og registreringsnøgle.
-- Nummerplader er ikke unikke (rapport 7.3). Søgning på plade returnerer derfor altid en liste.
-- Registry-nøglen bruges til permanent køretøjsidentifikation, men kun hvis registret har en unik nøgle
-- (kapabilitet uniqueKey, ADR-0013). Pladen bruges aldrig som nøgle.
--
-- Søgning:  ok = true og tom liste → registret svarede: ingen køretøjer med pladen.
-- Opslag:   GetByKey med ukendt nøgle → not_found.
--
-- Eksempel (server):
--   local r = Bridge.VehicleRegistry.FindByPlate("AB 12 345")
--   if not r.ok then return Reply.fail(r.err) end              -- "Register utilgængeligt"
--   if #r.data > 1 then ... end                                 -- "2 køretøjer med pladen AB 12 345"

---@class SxRegistryVehicle
---@field registryKey? string Unik nøgle i registret, hvis uniqueKey. Ellers nil.
---@field plate string
---@field model? string Modelnavn eller hash som tekst.
---@field ownerCharId? SxCharId
---@field ownerKind? "person"|"job"|"other"
---@field registered? boolean

---@class SxVehicleRegistryAdapter
---@field FindByPlate fun(plate: string): SxResult
---@field GetByKey fun(registryKey: string): SxResult
---@field FindByOwner fun(charId: SxCharId): SxResult
---@field GetOwnerName fun(charId: SxCharId): SxResult

---@type SxInterfaceSpec
return {
    name = "VehicleRegistry",
    contract = 1,
    side = "server",
    required = false,
    default = "esx-owned_vehicles",
    adapters = {
        { id = "esx-owned_vehicles", basis = "konvention",
          verify = "Tabel og kolonner er konfigurerbare. plate er eneste unikke nøgle: uniqueKey = false (0.10). "
              .. "Kun navngivne kolonner, aldrig SELECT *" },
    },
    capabilities = {
        plateSearch = "Kan søge på nummerplade.",
        uniqueKey = "Registret har en unik nøgle ud over pladen.",
        modelLookup = "Kan oplyse model.",
        ownerLookup = "Kan oplyse ejerens karakter-ID.",
        ownerName = "Kan oplyse ejerens navn.",
        ownerSearch = "Kan liste en persons køretøjer.",
    },
    functions = {
        { name = "FindByPlate", side = "server", capability = "plateSearch", yields = true,
          errors = { "invalid_argument" },
          sig = "FindByPlate(plate: string): SxResult",
          desc = "data = SxRegistryVehicle[]. Pladen normaliseres (store bogstaver, mellemrum) af adapteren." },
        { name = "GetByKey", side = "server", capability = "uniqueKey", yields = true, errors = { "not_found" },
          sig = "GetByKey(registryKey: string): SxResult",
          desc = "data = SxRegistryVehicle." },
        { name = "FindByOwner", side = "server", capability = "ownerSearch", yields = true, errors = {},
          sig = "FindByOwner(charId: SxCharId): SxResult",
          desc = "data = SxRegistryVehicle[]." },
        { name = "GetOwnerName", side = "server", capability = "ownerName", yields = true, errors = { "not_found" },
          sig = "GetOwnerName(charId: SxCharId): SxResult",
          desc = "data = SxName." },
    },
    rules = {
        "Pladen er aldrig en nøgle i vores data. Flere træf vises som liste.",
        "Konfigurerede tabel- og kolonnenavne valideres mod et mønster. Al SQL er parameteriseret.",
        "Persondata kopieres ikke til Bifrosts tabeller (rapport 6.8).",
    },
}
