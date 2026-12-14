-- Kontrol af indgående net-payloads mod event-kontrakten (konventioner §7 trin 1-3, ADR-0031, ADR-0048).
-- Skemaerne står i packages/bridge/interfaces/events/. Ukendte felter afvises. "any" er aldrig tilladt
-- i indgående payloads.

local Ulid = require("packages.bridge.core.server.ulid")
local EventSchema = require("packages.bridge.interfaces.events.schema")

local Payload = {}

local LIMITS = EventSchema.limits

---Groft skøn over payloadens størrelse i byte og dens dybde. Stopper ved grænserne.
---@return boolean ok, string? why
function Payload.shape(value)
    local bytes = 0
    local function walk(v, depth)
        local t = type(v)
        if t == "table" then
            if depth > LIMITS.maxDepth then return false, "depth" end
            for k, item in pairs(v) do
                if type(k) ~= "string" and math.type(k) ~= "integer" then return false, "key" end
                bytes = bytes + (type(k) == "string" and #k or 8) + 4
                if bytes > LIMITS.maxPayloadBytes then return false, "size" end
                local ok, why = walk(item, depth + 1)
                if not ok then return false, why end
            end
            return true
        elseif t == "string" then
            bytes = bytes + #v + 2
        elseif t == "number" or t == "boolean" then
            bytes = bytes + 8
        else
            return false, "value"
        end
        if bytes > LIMITS.maxPayloadBytes then return false, "size" end
        return true
    end
    return walk(value, 1)
end

local UUID = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-4%x%x%x%-[89abAB]%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"

function Payload.reqId(value)
    return type(value) == "string" and (value:match(UUID) ~= nil or Ulid.valid(value))
end

local function len(s)
    local ok, n = pcall(utf8.len, s)
    return ok and n or #s
end

local check

local function field(spec, value, path)
    local t = spec.type
    if t == "string" then
        if type(value) ~= "string" then return path end
        local n = len(value)
        if n > (spec.max or LIMITS.maxStringDefault) or (spec.min and n < spec.min) then return path end
    elseif t == "integer" then
        if math.type(value) ~= "integer" then
            -- JSON fra klienten kan give 5.0 for 5.
            if type(value) ~= "number" or math.tointeger(value) == nil then return path end
            value = math.tointeger(value)
        end
        if (spec.min and value < spec.min) or (spec.max and value > spec.max) then return path end
    elseif t == "number" then
        if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then return path end
        if (spec.min and value < spec.min) or (spec.max and value > spec.max) then return path end
    elseif t == "boolean" then
        if type(value) ~= "boolean" then return path end
    elseif t == "ulid" then
        if not Ulid.valid(value) then return path end
    elseif t == "reqid" then
        if not Payload.reqId(value) then return path end
    elseif t == "enum" then
        local found = false
        for _, v in ipairs(spec.values or {}) do
            if v == value then found = true break end
        end
        if not found then return path end
    elseif t == "coords" then
        if type(value) ~= "table" then return path end
        for k, v in pairs(value) do
            if (k ~= "x" and k ~= "y" and k ~= "z") or type(v) ~= "number" then return path end
        end
        if value.x == nil or value.y == nil or value.z == nil then return path end
    elseif t == "object" then
        if type(value) ~= "table" then return path end
        return check(spec.fields or {}, value, path)
    elseif t == "array" then
        if type(value) ~= "table" then return path end
        local n = 0
        for k in pairs(value) do
            if math.type(k) ~= "integer" or k < 1 then return path end
            n = n + 1
        end
        if n > (spec.max or 0) then return path end
        for i = 1, n do
            if value[i] == nil then return path end
            local bad = field(spec.items, value[i], ("%s[%d]"):format(path, i))
            if bad then return bad end
        end
    else
        return path -- "any" og ukendte typer afvises i indgående payloads
    end
    return nil
end

---@return string? path  feltet, der ikke passer (nil = gyldigt)
function check(fields, value, path)
    for k in pairs(value) do
        if type(k) ~= "string" or fields[k] == nil then return path .. "." .. tostring(k) end
    end
    for name, spec in pairs(fields) do
        local v = value[name]
        if v == nil then
            if not spec.optional then return path .. "." .. name end
        else
            local bad = field(spec, v, path .. "." .. name)
            if bad then return bad end
        end
    end
    return nil
end

---Kontrollerer data mod eventets skema.
---@param spec table SxEventSpec
---@return string? path
function Payload.data(spec, data)
    if type(data) ~= "table" then return "data" end
    return check(spec.data or {}, data, "data")
end

return Payload
