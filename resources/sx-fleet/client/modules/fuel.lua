-- Brændstof på klienten (F3). Adapter efter Config.Fuel.adapter:
--   ox_fuel:    state bag "fuel" på køretøjet (ox_fuel læser og skriver den selv).
--   LegacyFuel: exports GetFuel/SetFuel.
--   gta:        GetVehicleFuelLevel/SetVehicleFuelLevel.
--   auto:       ox_fuel eller LegacyFuel, hvis de kører, ellers gta.
-- Fleet læser og sætter kun niveauet. Det optanker aldrig.

local Fuel = {}

---@param n table natives
---@param choice string?
function Fuel.new(n, choice)
    choice = choice or "auto"
    if choice == "auto" then
        if n.GetResourceState("ox_fuel") == "started" then
            choice = "ox_fuel"
        elseif n.GetResourceState("LegacyFuel") == "started" then
            choice = "LegacyFuel"
        else
            choice = "gta"
        end
    end
    local f = { name = choice }

    local function clamp(v) return math.max(0.0, math.min(100.0, (tonumber(v) or 0) + 0.0)) end

    if choice == "ox_fuel" then
        function f.get(veh)
            local v = n.Entity(veh).state.fuel
            return clamp(v ~= nil and v or n.GetVehicleFuelLevel(veh))
        end
        function f.set(veh, v)
            n.SetVehicleFuelLevel(veh, clamp(v))
            n.Entity(veh).state:set("fuel", clamp(v), true)
        end
    elseif choice == "LegacyFuel" then
        function f.get(veh) return clamp(n.exports["LegacyFuel"]:GetFuel(veh)) end
        function f.set(veh, v) n.exports["LegacyFuel"]:SetFuel(veh, clamp(v)) end
    else
        function f.get(veh) return clamp(n.GetVehicleFuelLevel(veh)) end
        function f.set(veh, v) n.SetVehicleFuelLevel(veh, clamp(v)) end
    end
    return f
end

return Fuel
