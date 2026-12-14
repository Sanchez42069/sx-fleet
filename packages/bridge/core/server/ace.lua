-- ACE-kontrol for alle SX-produkter (ADR-0047, fund 1 fra FXServer-testen i fase 1.4).
-- FXServers Lua-runtime kan returnere 1 i stedet for true fra IsPlayerAceAllowed. Kun true og 1 giver adgang.
-- Alt andet afvises: false, 0, nil, tekst, andre tal og tabeller. En almindelig sandhedstest bruges ikke,
-- fordi 0 er sand i Lua og ville give alle adgang.

local Ace = {}

---@param value any  IsPlayerAceAllowed' rå returværdi
---@return boolean
function Ace.granted(value)
    return value == true or (math.type(value) == "integer" and value == 1)
end

---Laver kontrollen ud fra nativen. Fejl i nativen eller et ugyldigt ACE-navn giver afvisning.
---@param native function?  IsPlayerAceAllowed
---@return fun(src: integer|string, ace: string?): boolean
function Ace.check(native)
    return function(src, ace)
        if type(native) ~= "function" or type(ace) ~= "string" or ace == "" then return false end
        local ok, value = pcall(native, tostring(src), ace)
        return ok and Ace.granted(value)
    end
end

return Ace
