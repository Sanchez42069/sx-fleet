-- Grænseflade: Interaction (klient). Interaktion med steder i verden, fx check-in på politistationer.
-- Standard er "native": markør og tekst med tasten E. ox_target er valgfri og aldrig en afhængighed (ADR-0036).
-- Interaktionen er kun en genvej. Serveren kontrollerer selv afstand og rettigheder, når anmodningen kommer.
--
-- Eksempel (klient):
--   Bridge.Interaction.AddPoint({ id = "checkin:station_1", coords = loc.coords, radius = loc.radius,
--       label = Locale("unit.checkin"), icon = "fa-solid fa-id-badge" },
--       function() Net.request("sx-bifrost:sv:unit:checkin", { locationId = loc.id }) end)

---@class SxInteractionPoint
---@field id string Unikt id i resourcen.
---@field coords SxCoords
---@field radius number Meter.
---@field label string Oversat tekst.
---@field icon? string Bruges kun af adapters med kapabiliteten icons.
---@field key? integer Tast for "native" (standard E = 38).

---@class SxInteractionAdapter
---@field AddPoint fun(point: SxInteractionPoint, onSelect: fun()): SxResult
---@field RemovePoint fun(id: string): SxResult

---@type SxInterfaceSpec
return {
    name = "Interaction",
    contract = 1,
    side = "client",
    required = false,
    default = "native",
    adapters = {
        { id = "native", basis = "dokumenteret", verify = "Markør, hjælpetekst og tastetryk via natives" },
        { id = "ox_target", basis = "dokumenteret",
          verify = "addSphereZone → id, removeZone(id or name). Kræver ox_lib. Valgfri (1.18.1, 0.10)" },
    },
    capabilities = {
        points = "Kan oprette interaktionspunkter.",
        icons = "Viser ikoner.",
        multipleOptions = "Kan vise flere valg på samme punkt.",
    },
    functions = {
        { name = "AddPoint", side = "client", capability = "points", yields = false, errors = { "invalid_argument" },
          sig = "AddPoint(point: SxInteractionPoint, onSelect: fun()): SxResult",
          desc = "Opretter et punkt. onSelect kaldes, når spilleren vælger det." },
        { name = "RemovePoint", side = "client", capability = "points", yields = false, errors = { "not_found" },
          sig = "RemovePoint(id: string): SxResult",
          desc = "Fjerner punktet. Alle punkter fjernes også, når resourcen stopper." },
    },
    rules = {
        "ox_target bruges kun, hvis kunden vælger det, og resourcen er startet. Ellers bruges native.",
        "Interaktion giver ingen adgang i sig selv. Serveren tjekker afstand og krav ved anmodningen.",
    },
}
