-- Serverens økonomi: ESX society-konti via esx_addonaccount (F6). Fleet bruger kun esx_addonaccounts eget API
-- (eventet esx_addonaccount:getSharedAccount) og aldrig SQL mod andre tabeller.
--
-- Hver ændring kontrolleres ved at læse saldoen før og efter:
--   ok      saldoen ændrede sig med præcis beløbet,
--   failed  saldoen er uændret (intet er sket),
--   unknown alt andet (fejl undervejs, eller saldoen ændrede sig med et andet beløb). Fleet gentager eller
--           tilbagebetaler aldrig selv: betalingen afstemmes af en administrator.
-- Svarer esx_addonaccount ikke, er serverens økonomi utilgængelig, og Fleet skifter aldrig til intern økonomi.

local Society = {}

Society.RESOURCE = "esx_addonaccount"

---@param n table natives (GetResourceState, TriggerEvent)
function Society.new(n)
    local s = {}

    local function account(name)
        if n.GetResourceState(Society.RESOURCE) ~= "started" then return nil, "not_started" end
        local acc
        local ok = pcall(n.TriggerEvent, "esx_addonaccount:getSharedAccount", name, function(a) acc = a end)
        if not ok then return nil, "error" end
        if type(acc) ~= "table" then return nil, "no_account" end
        return acc
    end

    ---Saldoen på society-kontoen. nil = utilgængelig (med årsag).
    ---@return integer|nil, string|nil
    function s.balance(name)
        local acc, why = account(name)
        if not acc then return nil, why end
        local m = tonumber(acc.money)
        if not m then return nil, "no_balance" end
        return math.floor(m)
    end

    ---Ændrer saldoen med delta (positiv = indsæt, negativ = træk). Returnerer udfald og saldoen efter, hvis kendt.
    ---@return string, integer|nil
    function s.change(name, delta)
        local acc = account(name)
        if not acc then return "failed", nil end
        local before = tonumber(acc.money)
        if not before then return "failed", nil end
        local fn = delta >= 0 and acc.addMoney or acc.removeMoney
        if fn == nil then return "failed", math.floor(before) end
        pcall(fn, math.abs(delta))
        local after = s.balance(name)
        if after == nil then return "unknown", nil end
        if after == math.floor(before) + delta then return "ok", after end
        if after == math.floor(before) then return "failed", after end
        return "unknown", after
    end

    return s
end

return Society
