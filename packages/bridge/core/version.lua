-- SemVer og API-version (ADR-0009). Ren Lua uden FiveM-natives.

local Version = {}

---Læser "MAJOR.MINOR.PATCH" (evt. med -prerelease). Returnerer nil ved ugyldig tekst.
---@param text any
---@return { major: integer, minor: integer, patch: integer, pre: string? }?
function Version.parse(text)
    if type(text) ~= "string" then return nil end
    local major, minor, patch, pre = text:match("^(%d+)%.(%d+)%.(%d+)%-?([%w%.%-]*)$")
    if not major then return nil end
    return {
        major = tonumber(major) --[[@as integer]],
        minor = tonumber(minor) --[[@as integer]],
        patch = tonumber(patch) --[[@as integer]],
        pre = pre ~= "" and pre or nil,
    }
end

---Sammenligner to versioner. Returnerer -1, 0 eller 1. En prerelease er lavere end samme version uden.
function Version.compare(a, b)
    for _, key in ipairs({ "major", "minor", "patch" }) do
        if a[key] ~= b[key] then return a[key] < b[key] and -1 or 1 end
    end
    if a.pre == b.pre then return 0 end
    if a.pre == nil then return 1 end
    if b.pre == nil then return -1 end
    return a.pre < b.pre and -1 or 1
end

---Læser API-versionen fra version.json (`{ major, minor }`) eller tekst "MAJOR.MINOR".
---@return { major: integer, minor: integer }?
function Version.parseApi(value)
    if type(value) == "table" then
        -- json.decode kan give 0.0 i stedet for 0. Hele, ikke-negative tal accepteres.
        local major = type(value.major) == "number" and math.tointeger(value.major) or nil
        local minor = type(value.minor) == "number" and math.tointeger(value.minor) or nil
        if major and minor and major >= 0 and minor >= 0 then return { major = major, minor = minor } end
        return nil
    end
    if type(value) == "string" then
        local major, minor = value:match("^(%d+)%.(%d+)$")
        if major then
            return { major = tonumber(major) --[[@as integer]], minor = tonumber(minor) --[[@as integer]] }
        end
    end
    return nil
end

---Kompatibilitetsreglen: samme major og minor ≥ minimum (versionering.md).
---@param have { major: integer, minor: integer }
---@param need { major: integer, minor: integer }
function Version.apiCompatible(have, need)
    return have.major == need.major and have.minor >= need.minor
end

function Version.formatApi(api)
    return ("%d.%d"):format(api.major, api.minor)
end

return Version
