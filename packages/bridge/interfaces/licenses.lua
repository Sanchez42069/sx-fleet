-- Grænseflade: Licenses. Kørekort og andre licenser. Kun læsning.
--
-- ok = true og tom liste → kilden svarede: ingen licenser.
-- En fejl betyder "ukendt" og må ikke vises som "ingen kørekort".
--
-- Eksempel (server):
--   local l = Bridge.Licenses.GetLicenses(charId)
--   section.licenses = l.ok and { known = true, list = l.data } or { known = false, err = l.err }

---@class SxLicense
---@field type string Teknisk type, fx "drive".
---@field label string Visningsnavn.
---@field valid boolean Gyldig nu. Frakendte eller udløbne er false.
---@field note? string Fx "Frakendt" eller udløbsdato som tekst.

---@class SxLicensesAdapter
---@field GetLicenses fun(charId: SxCharId): SxResult
---@field GetTypes fun(): SxResult

---@type SxInterfaceSpec
return {
    name = "Licenses",
    contract = 1,
    side = "server",
    required = false,
    default = "esx_license",
    adapters = {
        { id = "esx_license", basis = "readme",
          verify = "Læser tabellerne user_licenses og licenses, da events kun svarer for online spillere. "
              .. "Ingen gyldighed: validity = false (afvigelse 1, 0.10)" },
    },
    capabilities = {
        read = "Kan læse en persons licenser.",
        types = "Kan liste licenstyper.",
        validity = "Skelner mellem gyldige og ugyldige licenser.",
    },
    functions = {
        { name = "GetLicenses", side = "server", capability = "read", yields = true, errors = {},
          sig = "GetLicenses(charId: SxCharId): SxResult",
          desc = "data = SxLicense[]. Uden validity er valid = true for alle registrerede licenser." },
        { name = "GetTypes", side = "server", capability = "types", yields = true, errors = {},
          sig = "GetTypes(): SxResult",
          desc = "data = { { type, label } }." },
    },
    rules = {
        "Kun læsning. Bifrost giver eller fjerner aldrig licenser.",
    },
}
