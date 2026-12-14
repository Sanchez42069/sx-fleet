-- Kapabiliteter og afhængigheder (ADR-0023, arkitekturrapport §4.1).
-- Fase 1.1: hvilke krævede og valgfrie resources findes, og hvilke integrationer er slået til.
-- Adapter-kapabiliteter (Bridge.has(kind, cap)) registreres her fra fase 1.4.
-- Natives sendes ind, så modulet kan testes uden FiveM.

local Capabilities = {}
Capabilities.__index = Capabilities

---@class SxDependency
---@field name string        resource-navn (eller "onesync")
---@field kind "required"|"optional"
---@field setting any        fra config: "auto" eller false for valgfrie
---@field status string      ok | missing | stopped | starting | disabled
---@field state string?      GetResourceState
---@field version string?    fra resourcens fxmanifest

---@param natives { GetResourceState: function, GetResourceMetadata: function, GetConvar: function }
function Capabilities.new(natives)
    return setmetatable({ natives = natives, deps = {}, order = {}, caps = {} }, Capabilities)
end

local function statusOf(state)
    if state == "started" then return "ok" end
    if state == "starting" then return "starting" end
    if state == "stopped" or state == "stopping" then return "stopped" end
    return "missing"
end

function Capabilities:add(name, kind, setting)
    if not self.deps[name] then self.order[#self.order + 1] = name end
    self.deps[name] = { name = name, kind = kind, setting = setting }
    self:refresh(name)
end

---Opdaterer status for én afhængighed (eller alle). Returnerer den gamle og den nye status.
function Capabilities:refresh(name)
    if not name then
        for _, n in ipairs(self.order) do self:refresh(n) end
        return
    end
    local dep = self.deps[name]
    if not dep then return end
    local before = dep.status
    if dep.kind == "optional" and dep.setting == false then
        dep.status, dep.state, dep.version = "disabled", nil, nil
    elseif name == "onesync" then
        local mode = self.natives.GetConvar("onesync", "off")
        dep.state = mode
        dep.status = (mode ~= "off" and mode ~= "") and "ok" or "missing"
    else
        dep.state = self.natives.GetResourceState(name)
        dep.status = statusOf(dep.state)
        local version = dep.status == "ok" and self.natives.GetResourceMetadata(name, "version", 0) or nil
        dep.version = (version ~= nil and version ~= "") and version or nil
    end
    return before, dep.status
end

function Capabilities:get(name)
    return self.deps[name]
end

---Er en valgfri integration tilgængelig (findes, er startet og ikke slået fra)?
function Capabilities:available(name)
    -- Vores egne produkter er kun tilgængelige efter et gennemført handshake (fase 1.8).
    if self.partners and self.partners.list[name] then return self.partners.connected(name) end
    local dep = self.deps[name]
    return dep ~= nil and dep.status == "ok"
end

---Krævede afhængigheder, der ikke er klar.
function Capabilities:missingRequired()
    local out = {}
    for _, name in ipairs(self.order) do
        local dep = self.deps[name]
        if dep.kind == "required" and dep.status ~= "ok" then out[#out + 1] = dep end
    end
    return out
end

---Rækker til kapabilitetsrapporten i rækkefølge: krævede først, derefter valgfrie.
function Capabilities:rows()
    local rows = {}
    for _, kind in ipairs({ "required", "optional" }) do
        for _, name in ipairs(self.order) do
            if self.deps[name].kind == kind then rows[#rows + 1] = self.deps[name] end
        end
    end
    return rows
end

---Adapter-kapabilitet (fra fase 1.4). Ukendte kapabiliteter er false (ADR-0023).
function Capabilities:has(kind, cap)
    local caps = self.caps[kind]
    return caps ~= nil and caps[cap] == true
end

return Capabilities
