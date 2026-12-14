-- Patruljekilde (F2): er to betjente i samme patrulje? Fleet administrerer ikke patruljer, men læser dem.
--   * sx-bifrost: læses med den eksisterende, uændrede export GetUnitForPlayer (kun læsning).
--   * omik_polititablet: adapter kommer i F13. Indtil da giver den ingen patruljeadgang.
--   * none: ingen patruljeadgang.
-- Config.Patrols.source = "auto" vælger sx-bifrost, når den kører og ikke er slået fra i Config.Integrations.

local Patrols = {}

---@param app table
function Patrols.new(app)
    local n, cfg = app.natives, app.config
    local p = {}

    function p.source()
        local wanted = cfg.Patrols.source
        if wanted == "none" then return "none" end
        local bifrostOn = cfg.Integrations["sx-bifrost"] ~= false and n.GetResourceState("sx-bifrost") == "started"
        if (wanted == "auto" or wanted == "sx-bifrost") and bifrostOn then return "sx-bifrost" end
        return "none"
    end

    ---Er spilleren src i samme patrulje som karakteren holderCharId?
    function p.sameUnit(src, holderCharId)
        if p.source() ~= "sx-bifrost" or type(holderCharId) ~= "string" then return false end
        local ok, r = pcall(function() return n.exports["sx-bifrost"]:GetUnitForPlayer(src) end)
        if not ok or type(r) ~= "table" or not r.ok or type(r.data) ~= "table" then return false end
        for _, m in ipairs(r.data.members or {}) do
            if m.charId == holderCharId and m.state == "active" then return true end
        end
        return false
    end

    return p
end

return Patrols
