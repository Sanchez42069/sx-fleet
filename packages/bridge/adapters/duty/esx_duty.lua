-- Duty-adapter: esx-duty (valgfri, kontraktafvigelse 6). Læser ESX' egen tjenestestatus (xPlayer.job.onDuty,
-- ESX 1.16.3). Bifrost sætter aldrig tjenestestatus. Ændringer kommer via esx:setJob. Kræver Framework = esx.
local Result = require("packages.bridge.core.server.result")

local EsxDuty = {}

---@param opts { framework: table }
function EsxDuty.new(opts)
    local fw = opts.framework
    local listeners = {}
    local adapter = { id = "esx-duty", configured = true, capabilities = { read = true, changeEvents = true } }

    function adapter.IsOnDuty(src)
        if not fw.GetEsxDuty then
            return Result.fail("unsupported", { source = "duty:esx-duty", message = "framework is not esx" })
        end
        local r = fw.GetEsxDuty(src)
        if not r.ok then return r end
        return Result.ok({ onDuty = r.data }, "duty:esx-duty")
    end

    function adapter.OnChanged(cb) listeners[#listeners + 1] = cb end

    if fw.OnEsxDutyChanged then
        fw.OnEsxDutyChanged(function(src, onDuty)
            for _, cb in ipairs(listeners) do pcall(cb, src, { onDuty = onDuty }) end
        end)
    end
    return adapter
end

return EsxDuty
