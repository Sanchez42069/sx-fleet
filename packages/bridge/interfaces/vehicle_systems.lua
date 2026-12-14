-- Grænseflade: VehicleSystems. Motor, tænding og brændstof (visning i Bifrost, fx spænding og strøm).
-- Bifrost simulerer selv spænding ud fra motor og tænding (rapport 5.5).
--
-- Eksempel (klient):
--   local f = Bridge.VehicleSystems.GetFuel(entity)
--   ui.fuel = f.ok and f.data or nil     -- nil vises som "–", ikke som tom tank

---@class SxVehicleSystemsAdapter
---@field GetFuel fun(vehicle: integer): SxResult
---@field IsEngineOn fun(vehicle: integer): SxResult
---@field GetIgnition fun(vehicle: integer): SxResult

---@type SxInterfaceSpec
return {
    name = "VehicleSystems",
    contract = 1,
    side = "shared",
    required = false,
    default = "native",
    adapters = {
        { id = "native", basis = "dokumenteret", verify = "Natives for motor og brændstofniveau" },
        { id = "ox_fuel", basis = "readme", verify = "State bag fuel" },
        { id = "LegacyFuel", basis = "readme", verify = "Klient-exports GetFuel og SetFuel" },
    },
    capabilities = {
        fuel = "Kan læse brændstof i procent (0–100).",
        engine = "Kan læse, om motoren kører.",
        ignition = "Kan læse tænding adskilt fra motor.",
    },
    functions = {
        { name = "GetFuel", side = "shared", capability = "fuel", yields = false, errors = { "not_found" },
          sig = "GetFuel(vehicle: integer): SxResult",
          desc = "data = number 0–100. Klient: entity-handle. Server: netId. Kun visning." },
        { name = "IsEngineOn", side = "shared", capability = "engine", yields = false, errors = { "not_found" },
          sig = "IsEngineOn(vehicle: integer): SxResult",
          desc = "data = boolean." },
        { name = "GetIgnition", side = "shared", capability = "ignition", yields = false, errors = { "not_found" },
          sig = "GetIgnition(vehicle: integer): SxResult",
          desc = "data = boolean. Uden kapabiliteten bruger Bifrost IsEngineOn." },
    },
    rules = {
        "Kun læsning. Bifrost ændrer ikke brændstof eller motor via denne grænseflade.",
        "På klienten er vehicle et entity-handle. På serveren er det et netId.",
    },
}
