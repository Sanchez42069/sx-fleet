-- Skema-validering af konfiguration og senere payloads (fase-0-plan §2.1). Ren Lua.
--
-- Et skema er en tabel med `type` og evt.:
--   default   værdi, når feltet mangler (kopieres for tabeller)
--   optional  true: feltet må mangle uden default
--   values    tilladte værdier (type "enum")
--   min, max  grænser for tal og tekstlængde
--   fields    felter for type "table". Ukendte felter giver en advarsel, ikke en fejl
--   of        skema for elementerne i "array" og værdierne i "map"
--   allowFalse type "integer": false er også tilladt (fx Config.Retention.days.audit = false)
--
-- Resultatet er en ny, normaliseret værdi med defaults, en liste med fejl og en liste med advarsler.
-- Hver fejl/advarsel er `{ path = "Integrations.ox_lib", code = "type", expected = "boolean", got = "string" }`.

local Validate = {}

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

local function join(path, key)
    if path == "" then return tostring(key) end
    if type(key) == "number" then return ("%s[%d]"):format(path, key) end
    return path .. "." .. tostring(key)
end

local function typeName(value)
    if math.type(value) == "integer" then return "integer" end
    return type(value)
end

local function isArray(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true
end

local check

local function bounds(spec, value, size, path, errors)
    if spec.min and size < spec.min then
        errors[#errors + 1] = { path = path, code = "min", expected = spec.min, got = value }
        return false
    end
    if spec.max and size > spec.max then
        errors[#errors + 1] = { path = path, code = "max", expected = spec.max, got = value }
        return false
    end
    return true
end

local checkers = {}

function checkers.string(spec, value, path, errors)
    if type(value) ~= "string" then return false end
    bounds(spec, value, #value, path, errors)
    return true, value
end

function checkers.number(spec, value, path, errors)
    if type(value) ~= "number" then return false end
    bounds(spec, value, value, path, errors)
    return true, value
end

function checkers.integer(spec, value, path, errors)
    if value == false and spec.allowFalse then return true, false end -- fx "slet aldrig" i Config.Retention
    local int = type(value) == "number" and math.tointeger(value) or nil
    if not int then return false end
    bounds(spec, int, int, path, errors)
    return true, int
end

-- "raw": en tabel, der kontrolleres af modtageren (fx Config.Access, core/server/access.lua).
function checkers.raw(_, value)
    return type(value) == "table", value
end

function checkers.boolean(_, value)
    return type(value) == "boolean", value
end

function checkers.enum(spec, value, path, errors)
    for _, allowed in ipairs(spec.values) do
        if value == allowed then return true, value end
    end
    errors[#errors + 1] = { path = path, code = "enum", expected = spec.values, got = value }
    return true, value
end

function checkers.table(spec, value, path, errors, warnings)
    if type(value) ~= "table" then return false end
    local out = {}
    for key, field in pairs(spec.fields or {}) do
        local result = check(field, value[key], join(path, key), errors, warnings)
        if result ~= nil then out[key] = result end
    end
    for key in pairs(value) do
        if not (spec.fields and spec.fields[key]) then
            warnings[#warnings + 1] = { path = join(path, key), code = "unknown" }
        end
    end
    return true, out
end

function checkers.array(spec, value, path, errors, warnings)
    if type(value) ~= "table" or not isArray(value) then return false end
    bounds(spec, value, #value, path, errors)
    local out = {}
    for i, item in ipairs(value) do out[i] = check(spec.of, item, join(path, i), errors, warnings) end
    return true, out
end

function checkers.map(spec, value, path, errors, warnings)
    if type(value) ~= "table" then return false end
    local out = {}
    for key, item in pairs(value) do
        if type(key) ~= "string" then
            errors[#errors + 1] = { path = join(path, key), code = "key", expected = "string", got = typeName(key) }
        else
            out[key] = check(spec.of, item, join(path, key), errors, warnings)
        end
    end
    return true, out
end

check = function(spec, value, path, errors, warnings)
    if value == nil then
        if spec.default ~= nil then
            value = copy(spec.default)
        elseif spec.optional then
            return nil
        else
            errors[#errors + 1] = { path = path, code = "required", expected = spec.type }
            return nil
        end
    end
    local checker = checkers[spec.type]
    if not checker then error(("ukendt skematype '%s' ved %s"):format(tostring(spec.type), path), 0) end
    local ok, result = checker(spec, value, path, errors, warnings)
    if not ok then
        errors[#errors + 1] = { path = path, code = "type", expected = spec.type, got = typeName(value) }
        return nil
    end
    return result
end

---@return any normalized, table errors, table warnings
function Validate.check(spec, value, rootPath)
    local errors, warnings = {}, {}
    local result = check(spec, value, rootPath or "", errors, warnings)
    local byPath = function(a, b) return a.path < b.path end
    table.sort(errors, byPath)
    table.sort(warnings, byPath)
    return result, errors, warnings
end

---Gør en forventet værdi læsbar i en fejlmeddelelse (lister vises som "a, b, c").
function Validate.describe(value)
    if type(value) == "table" then
        local parts = {}
        for i, v in ipairs(value) do parts[i] = tostring(v) end
        return table.concat(parts, ", ")
    end
    if type(value) == "string" then return ('"%s"'):format(value) end
    return tostring(value)
end

return Validate
