-- Duty-adapter: none (standard, ADR-0035). Ingen tjenesteintegration. Krav med onDuty = "ifConfigured"
-- springes over. onDuty = true giver en advarsel ved start og nægter handlingen.
local Result = require("packages.bridge.core.server.result")

local None = {}

function None.new()
    return {
        id = "none",
        configured = false,
        capabilities = { read = false, changeEvents = false },
        IsOnDuty = function()
            return Result.fail("unsupported", { source = "duty:none", message = "no duty integration" })
        end,
        OnChanged = function() end,
    }
end

return None
