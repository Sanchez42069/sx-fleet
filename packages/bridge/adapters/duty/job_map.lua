-- Duty-adapter: job-map (valgfri, ADR-0035). Kunden angiver selv, hvilke job der betyder "i tjeneste"
-- (Config.Duty.onDutyJobs). Ingen standardnavne. Bygger på Framework (job). Ændringer meldes ved jobskift.
local Result = require("packages.bridge.core.server.result")

local JobMap = {}

---@param opts { framework: table, onDutyJobs: string[] }
function JobMap.new(opts)
    local set = {}
    for _, job in ipairs(opts.onDutyJobs or {}) do set[job] = true end
    local listeners = {}
    local adapter = { id = "job-map", configured = true, capabilities = { read = true, changeEvents = true } }

    function adapter.IsOnDuty(src)
        local job = opts.framework.GetJob(src)
        if not job.ok then return job end
        return Result.ok({ onDuty = set[job.data.name] == true }, "duty:job-map")
    end

    function adapter.OnChanged(cb) listeners[#listeners + 1] = cb end

    opts.framework.OnJobChanged(function(src, job, previous)
        local now, before = set[job.name] == true, previous ~= nil and set[previous.name] == true
        if now ~= before then
            for _, cb in ipairs(listeners) do pcall(cb, src, { onDuty = now }) end
        end
    end)
    return adapter
end

return JobMap
