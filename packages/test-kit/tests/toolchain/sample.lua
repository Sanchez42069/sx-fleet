-- Lille eksempelmodul, der kun findes for at bevise, at værktøjskæden virker
-- (luacheck, LuaLS-annotationer og LuaUnit). Bruges ikke af produkterne.

local Sample = {}

---Begrænser en værdi til intervallet [min, max].
---@param value number
---@param min number
---@param max number
---@return number
function Sample.clamp(value, min, max)
    if min > max then
        error(("min (%s) er større end max (%s)"):format(min, max), 2)
    end
    if value < min then
        return min
    end
    if value > max then
        return max
    end
    return value
end

return Sample
