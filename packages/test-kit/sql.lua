-- Lille parser til statiske tests af vores SQL-migrationer (kun udviklingsværktøj).
-- Forstår kun den delmængde, migrationerne bruger: CREATE TABLE IF NOT EXISTS med kolonner, nøgler og
-- constraints. Den erstatter ikke en database: CI kører migrationerne mod MariaDB og MySQL.

local Sql = {}

local function stripComments(text)
    return (text:gsub("%-%-[^\n]*", ""))
end

-- Deler en tekst ved kommaer på øverste niveau (uden for parenteser og citationstegn).
local function splitTopLevel(body)
    local parts, depth, quote, start = {}, 0, nil, 1
    for i = 1, #body do
        local c = body:sub(i, i)
        if quote then
            if c == quote then quote = nil end
        elseif c == "'" or c == '"' then
            quote = c
        elseif c == "(" then
            depth = depth + 1
        elseif c == ")" then
            depth = depth - 1
        elseif c == "," and depth == 0 then
            parts[#parts + 1] = body:sub(start, i - 1)
            start = i + 1
        end
    end
    parts[#parts + 1] = body:sub(start)
    return parts
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "))
end

local function enumValues(def)
    local inner = def:match("^ENUM%s*%((.-)%)")
    if not inner then return nil end
    local values = {}
    for v in inner:gmatch("'([^']*)'") do values[#values + 1] = v end
    return values
end

---@class SxSqlColumn
---@field name string
---@field def string Hele definitionen efter navnet.
---@field enum? string[]
---@field notNull boolean
---@field generated boolean

---@class SxSqlTable
---@field name string
---@field columns table<string, SxSqlColumn>
---@field columnOrder string[]
---@field primaryKey? string
---@field uniques table<string, string> Navn → kolonneliste.
---@field keys table<string, string>
---@field foreignKeys table<string, { columns: string, refTable: string }>
---@field checks table<string, string>
---@field options string Tekst efter den afsluttende parentes (ENGINE, CHARSET).
---@field ifNotExists boolean

---Parser alle CREATE TABLE-sætninger.
---@param text string
---@return table<string, table<string, SxSqlColumn>> columns Tabel → kolonner (genvej til tests).
---@return table<string, SxSqlTable> tables
function Sql.parse(text)
    text = stripComments(text)
    local tables, columns = {}, {}
    local pos = 1
    while true do
        local s, e, ine, name = text:find("CREATE TABLE%s+(IF NOT EXISTS%s+)([%w_]+)%s*%(", pos)
        if not s then
            s, e, name = text:find("CREATE TABLE%s+([%w_]+)%s*%(", pos)
            ine = nil
        end
        if not s then break end
        -- Find den afsluttende parentes for tabeldefinitionen.
        local depth, i = 1, e + 1
        while depth > 0 and i <= #text do
            local c = text:sub(i, i)
            if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1 end
            i = i + 1
        end
        local body = text:sub(e + 1, i - 2)
        local semi = text:find(";", i, true) or #text
        local t = {
            name = name, columns = {}, columnOrder = {}, uniques = {}, keys = {}, foreignKeys = {}, checks = {},
            options = trim(text:sub(i, semi - 1)), ifNotExists = ine ~= nil,
        }
        for _, raw in ipairs(splitTopLevel(body)) do
            local item = trim(raw)
            local upper = item:upper()
            if upper:find("^PRIMARY KEY") then
                t.primaryKey = item:match("%((.-)%)")
            elseif upper:find("^UNIQUE KEY") then
                local kname, cols = item:match("^UNIQUE KEY%s+([%w_]+)%s*%((.-)%)")
                t.uniques[kname] = cols
            elseif upper:find("^KEY") then
                local kname, cols = item:match("^KEY%s+([%w_]+)%s*%((.-)%)")
                t.keys[kname] = cols
            elseif upper:find("^CONSTRAINT") then
                local cname, rest = item:match("^CONSTRAINT%s+([%w_]+)%s+(.*)$")
                if rest:upper():find("^FOREIGN KEY") then
                    local cols, ref = rest:match("FOREIGN KEY%s*%((.-)%)%s*REFERENCES%s+([%w_]+)")
                    t.foreignKeys[cname] = { columns = cols, refTable = ref }
                else
                    t.checks[cname] = rest
                end
            elseif item ~= "" then
                local cname, def = item:match("^([%w_]+)%s+(.*)$")
                t.columns[cname] = {
                    name = cname, def = def, enum = enumValues(def),
                    notNull = def:upper():find("NOT NULL", 1, true) ~= nil,
                    generated = def:upper():find("GENERATED ALWAYS", 1, true) ~= nil,
                }
                t.columnOrder[#t.columnOrder + 1] = cname
            end
        end
        tables[name] = t
        columns[name] = t.columns
        pos = semi + 1
    end
    return columns, tables
end

---@param path string
function Sql.parseFile(path)
    local f = assert(io.open(path, "r"), "kan ikke åbne " .. path)
    local text = f:read("a")
    f:close()
    return Sql.parse(text)
end

return Sql
