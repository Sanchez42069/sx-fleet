-- Falsk es_extended 1.16.3 til FiveM-simulatoren (kun udviklingsværktøj). Samme funktioner og events, som
-- adapters/framework/esx.lua bruger (verificeret mod es_extended 1.16.3 i fase 1.4):
--   ESX.GetPlayerFromId, ESX.IsPlayerLoaded, ESX.GetExtendedPlayers(key, val, minimal),
--   xPlayer.getIdentifier/getJob/get/getName, events esx:playerLoaded, esx:playerDropped, esx:setJob.

local FakeEsx = {}

---@param sim table FiveM-simulatoren
---@param emit fun(name: string, ...) sender et lokalt server-event (Mock.emit)
function FakeEsx.new(sim, emit)
    local esx = { players = {} }
    local ESX = {}

    function ESX.GetPlayerFromId(src)
        local p = esx.players[tonumber(src)]
        return p and p.x or nil
    end
    function ESX.IsPlayerLoaded(src) return esx.players[tonumber(src)] ~= nil end
    function ESX.GetExtendedPlayers(key, val, minimal)
        local out = {}
        for src, p in pairs(esx.players) do
            if key == nil or (key == "job" and p.job.name == val) then out[#out + 1] = minimal and src or p.x end
        end
        table.sort(out, function(a, b) return (minimal and a or a.source) < (minimal and b or b.source) end)
        return out
    end

    local function copy(t)
        local c = {}
        for k, v in pairs(t) do c[k] = v end
        return c
    end

    ---@param def { identifier: string, job: table, firstName: string?, lastName: string?, name: string? }
    function esx.add(src, def)
        local p = { job = copy(def.job), vars = { firstName = def.firstName, lastName = def.lastName } }
        p.x = {
            source = src,
            getIdentifier = function() return def.identifier end,
            getJob = function() return p.job end,
            get = function(k) return p.vars[k] end,
            getName = function() return def.name or ((def.firstName or "") .. " " .. (def.lastName or "")) end,
        }
        esx.players[src] = p
        emit("esx:playerLoaded", src, p.x, false)
        return p.x
    end

    function esx.setJob(src, name, grade, onDuty)
        local p = esx.players[src]
        local last = copy(p.job)
        p.job = { name = name, label = name:gsub("^%l", string.upper), grade = grade, grade_name = "g" .. grade,
            grade_label = "Grade " .. grade, onDuty = onDuty == nil and true or onDuty }
        emit("esx:setJob", src, p.job, last)
    end

    function esx.drop(src, reason)
        if not esx.players[src] then return end
        emit("esx:playerDropped", src, reason or "disconnect")
        esx.players[src] = nil
    end

    ---Karakterskift (esx_multicharacter): logout giver esx:playerDropped, derefter indlæses den nye karakter.
    function esx.switch(src, def)
        esx.drop(src, "esx_player_logout")
        return esx.add(src, def)
    end

    esx.shared = ESX
    sim.exports.es_extended = { getSharedObject = function() return ESX end }
    sim.states.es_extended = "started"
    return esx
end

return FakeEsx
