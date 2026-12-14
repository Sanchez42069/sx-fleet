-- Framework-adapter: ESX Legacy 1.16.3, serverdel (fase 1.4). Grænseflade: interfaces/framework.lua.
-- Åben fil (ADR-0010). Verificeret mod es_extended 1.16.3 (verificeringsnoter §1):
--   * xPlayer.getIdentifier() er karakter-ID'et (charN:<license> med esx_multicharacter).
--   * Events (server): esx:playerLoaded (src, xPlayer, isNew), esx:playerDropped (src, reason) – også ved
--     karakterskift (esx:playerLogout giver esx:playerDropped), esx:setJob (src, job, lastJob).
--   * job.onDuty hører til Duty (esx-duty), ikke til SxJob.
-- ESX-objekter (xPlayer) forlader aldrig adapteren. Job og grad er fakta. Adapteren afgør aldrig adgang.
-- QBCore og Qbox får hver sin fil i adapters/framework/ med samme funktioner (fase 14).

local Result = require("packages.bridge.core.server.result")

local Esx = {}

local SOURCE = "esx"

---@class SxEsxOptions
---@field exports table
---@field GetResourceState fun(name: string): string
---@field AddEventHandler fun(name: string, fn: function)
---@field resource string?             es_extended (standard)
---@field source (fun(): any)?         giver `source` i et event (spillerens nummer ved playerDropped)
---@field onError (fun(err: any))?     fejl i en lytter (logges af produktet)

---@param job table? ESX-job
---@return SxJob?
function Esx.job(job)
    if type(job) ~= "table" or type(job.name) ~= "string" then return nil end
    return {
        name = job.name,
        label = job.label or job.name,
        grade = math.tointeger(tonumber(job.grade) or 0) or 0,
        gradeName = job.grade_name,
        gradeLabel = job.grade_label,
    }
end

---@param opts SxEsxOptions
function Esx.new(opts)
    local name = opts.resource or "es_extended"
    local shared
    local loaded = {}     -- src → charId (spillere, adapteren har set blive indlæst)
    local listeners = { loaded = {}, unloaded = {}, job = {}, duty = {} }
    local fw = { source = SOURCE, capabilities = { characterId = true, jobGrades = true, jobEvents = true,
        playersByJob = true } }

    local function esx()
        if opts.GetResourceState(name) ~= "started" then
            shared = nil
            return nil
        end
        if not shared then
            local ok, obj = pcall(function() return opts.exports[name]:getSharedObject() end)
            if ok and type(obj) == "table" then shared = obj end
        end
        return shared
    end

    local function unavailable(kind)
        return Result.fail("unavailable", { source = SOURCE, message = kind, details = { kind = kind } })
    end

    -- xPlayer eller et SxResult med fejl.
    ---@return table? xp
    ---@return SxResult? err
    local function xPlayer(src)
        local E = esx()
        if not E then return nil, unavailable("framework") end
        local ok, xp = pcall(E.GetPlayerFromId, tonumber(src))
        if not ok then return nil, unavailable("framework") end
        if not xp then return nil, unavailable("not_loaded") end
        return xp
    end

    local function emit(list, ...)
        for _, cb in ipairs(list) do
            local ok, err = pcall(cb, ...)
            if not ok and opts.onError then opts.onError(err) end
        end
    end

    function fw.IsAvailable()
        return esx() ~= nil
    end

    function fw.IsLoaded(src)
        local E = esx()
        if not E then return false end
        local ok, isLoaded = pcall(E.IsPlayerLoaded, tonumber(src))
        return ok and isLoaded == true
    end

    ---@return SxResult
    function fw.GetCharacterId(src)
        local xp, err = xPlayer(src)
        if not xp then return err or unavailable("framework") end
        local ok, id = pcall(xp.getIdentifier)
        if not ok or type(id) ~= "string" or id == "" then return unavailable("identifier") end
        return Result.ok(id, SOURCE)
    end

    function fw.GetName(src)
        local xp, err = xPlayer(src)
        if not xp then return err end
        local ok, first, last = pcall(function() return xp.get("firstName"), xp.get("lastName") end)
        if not ok then return unavailable("framework") end
        if type(first) ~= "string" or type(last) ~= "string" then
            -- Uden identitetsdata (fx ingen esx_identity) findes kun det samlede navn.
            local okName, full = pcall(xp.getName)
            if not okName or type(full) ~= "string" then return unavailable("name") end
            first, last = full:match("^(%S+)%s*(.*)$")
        end
        return Result.ok({ first = first or "", last = last or "" }, SOURCE)
    end

    function fw.GetJob(src)
        local xp, err = xPlayer(src)
        if not xp then return err end
        local ok, raw = pcall(xp.getJob)
        local job = ok and Esx.job(raw) or nil
        if not job then return unavailable("job") end
        return Result.ok(job, SOURCE)
    end

    ---Kun til Duty-adapteren esx-duty: ESX' egen tjenestestatus (job.onDuty).
    function fw.GetEsxDuty(src)
        local xp, err = xPlayer(src)
        if not xp then return err end
        local ok, raw = pcall(xp.getJob)
        if not ok or type(raw) ~= "table" or type(raw.onDuty) ~= "boolean" then return unavailable("duty") end
        return Result.ok(raw.onDuty, SOURCE)
    end

    function fw.GetPlayersByJob(jobs)
        if type(jobs) ~= "table" then
            return Result.fail("invalid_argument", { source = SOURCE, message = "jobs" })
        end
        local E = esx()
        if not E then return unavailable("framework") end
        local seen, out = {}, {}
        for _, job in ipairs(jobs) do
            local ok, list = pcall(E.GetExtendedPlayers, "job", job, true)
            if not ok then return unavailable("framework") end
            for _, src in ipairs(list or {}) do
                if not seen[src] then
                    seen[src] = true
                    out[#out + 1] = src
                end
            end
        end
        table.sort(out)
        return Result.ok(out, SOURCE)
    end

    ---Spillere, adapteren kender som indlæst (src → charId).
    function fw.LoadedPlayers()
        local out = {}
        for src, charId in pairs(loaded) do out[src] = charId end
        return out
    end

    function fw.OnLoaded(cb) listeners.loaded[#listeners.loaded + 1] = cb end
    function fw.OnUnloaded(cb) listeners.unloaded[#listeners.unloaded + 1] = cb end
    function fw.OnJobChanged(cb) listeners.job[#listeners.job + 1] = cb end
    ---Kun til esx-duty: kaldes, når ESX' job.onDuty ændres (via esx:setJob).
    function fw.OnEsxDutyChanged(cb) listeners.duty[#listeners.duty + 1] = cb end

    local function markLoaded(src, charId)
        local previous = loaded[src]
        if previous == charId then return end
        if previous then
            loaded[src] = nil
            emit(listeners.unloaded, src, previous)
        end
        loaded[src] = charId
        emit(listeners.loaded, src, charId)
    end

    local function markUnloaded(src)
        local charId = loaded[src]
        if not charId then return end
        loaded[src] = nil
        emit(listeners.unloaded, src, charId)
    end

    opts.AddEventHandler("esx:playerLoaded", function(src, xp)
        src = tonumber(src)
        local ok, id = pcall(function() return xp and xp.getIdentifier and xp.getIdentifier() end)
        if not ok or type(id) ~= "string" then
            local r = fw.GetCharacterId(src)
            id = r.ok and r.data or nil
        end
        if src and id then markLoaded(src, id) end
    end)
    opts.AddEventHandler("esx:playerDropped", function(src)
        markUnloaded(tonumber(src))
    end)
    opts.AddEventHandler("playerDropped", function()
        -- Sikkerhedsnet, hvis esx:playerDropped ikke kom (fx ESX genstartet). `source` er spilleren.
        local src = tonumber(opts.source and opts.source())
        if src then markUnloaded(src) end
    end)
    opts.AddEventHandler("esx:setJob", function(src, job, lastJob)
        src = tonumber(src)
        if not src then return end
        local now, before = Esx.job(job), Esx.job(lastJob)
        if now and (not before or now.name ~= before.name or now.grade ~= before.grade) then
            emit(listeners.job, src, now, before)
        end
        local dutyNow = type(job) == "table" and job.onDuty
        local dutyBefore = type(lastJob) == "table" and lastJob.onDuty
        if type(dutyNow) == "boolean" and dutyNow ~= dutyBefore then emit(listeners.duty, src, dutyNow) end
    end)
    opts.AddEventHandler("onResourceStart", function(res)
        if res == name then shared = nil end
    end)
    opts.AddEventHandler("onResourceStop", function(res)
        if res == name then shared = nil end
    end)

    ---Indlæser spillere, der allerede er inde (efter genstart af produktet eller ESX). Kalder OnLoaded for dem.
    function fw.Sync()
        local E = esx()
        if not E then return false end
        local ok, list = pcall(E.GetExtendedPlayers, nil, nil, true)
        if not ok then return false end
        for _, src in ipairs(list or {}) do
            local r = fw.GetCharacterId(src)
            if r.ok then markLoaded(tonumber(src), r.data) end
        end
        return true
    end

    return fw
end

return Esx
