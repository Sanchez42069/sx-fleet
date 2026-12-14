-- Framework-adapter: ESX Legacy 1.16.3, klientdel (fase 1.4). Kun til visning: serveren afgør adgang (ADR-0012).
-- Jobbet læses fra spillerens replikerede state bag `job` (es_extended 1.16.3 sætter Player(src).state.job),
-- så klienten ikke behøver ESX' delte objekt. Events: esx:playerLoaded og esx:setJob (net-events fra serveren).

local Esx = {}

local function toJob(job)
    if type(job) ~= "table" or type(job.name) ~= "string" then return nil end
    return { name = job.name, label = job.label or job.name, grade = math.tointeger(tonumber(job.grade) or 0) or 0,
        gradeName = job.grade_name, gradeLabel = job.grade_label }
end

---@param opts { LocalPlayer: table, RegisterNetEvent: function, AddEventHandler: function }
function Esx.new(opts)
    local fw = { source = "esx" }
    local loadedCbs, jobCbs = {}, {}

    function fw.GetLocalJob()
        local job = toJob(opts.LocalPlayer and opts.LocalPlayer.state and opts.LocalPlayer.state.job)
        if not job then
            return { ok = false, err = { code = "unavailable", category = "integration", retryable = true,
                source = "esx" } }
        end
        return { ok = true, data = job, source = "esx" }
    end

    function fw.OnLocalLoaded(cb) loadedCbs[#loadedCbs + 1] = cb end
    function fw.OnLocalJobChanged(cb) jobCbs[#jobCbs + 1] = cb end

    opts.RegisterNetEvent("esx:playerLoaded")
    opts.AddEventHandler("esx:playerLoaded", function()
        for _, cb in ipairs(loadedCbs) do pcall(cb) end
    end)
    opts.RegisterNetEvent("esx:setJob")
    opts.AddEventHandler("esx:setJob", function(job)
        local j = toJob(job)
        if not j then return end
        for _, cb in ipairs(jobCbs) do pcall(cb, j) end
    end)
    return fw
end

return Esx
