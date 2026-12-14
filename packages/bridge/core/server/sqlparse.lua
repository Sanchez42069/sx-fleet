-- SQL til migrationsrunneren (fase 1.2, migrationer.md): deler en migrationsfil i sætninger, kontrollerer at
-- hver sætning er tilladt og kan køres igen, og udleder den forventede struktur (tabeller, kolonner, nøgler).
-- Forstår den delmængde af MySQL/MariaDB, migrationerne må bruge. Alt andet afvises med en tydelig fejl.
--
-- Direktiver står i en linjekommentar lige før sætningen:
--   -- sx:only-if missing-column sx_bifrost_units callsign_color
-- Sætningen køres kun, hvis betingelsen gælder. Betingelser: missing-/existing- + table, column, index, constraint.

local Sql = {}

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function squash(s)
    return trim(s:gsub("%s+", " "))
end

local function ident(s)
    return (s:gsub("`", "")):lower()
end

---Deler en tekst i sætninger ved `;` uden for citationstegn og kommentarer. Kommentarer fjernes (linjeskift
---bevares). Returnerer en liste `{ sql, line, index, directives }` eller nil og en fejl `{ code, line, detail }`.
---@param text string
function Sql.split(text)
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
    local out, buf, directives = {}, {}, {}
    local i, n, line = 1, #text, 1
    local startLine
    local function flush()
        local sql = trim(table.concat(buf))
        if sql ~= "" then
            out[#out + 1] = { sql = sql, line = startLine, index = #out + 1, directives = directives }
            directives = {}
        end
        buf, startLine = {}, nil
    end
    local function emit(s)
        if not startLine and s:find("%S") then startLine = line end
        buf[#buf + 1] = s
    end
    while i <= n do
        local c = text:sub(i, i)
        local two = text:sub(i, i + 1)
        if two == "--" and (i + 2 > n or text:sub(i + 2, i + 2):match("[ \t\n]")) or c == "#" then
            local e = text:find("\n", i, true) or n + 1
            local comment = text:sub(i, e - 1)
            local directive = comment:match("^%-%-%s*sx:(.*)$")
            if directive then
                if startLine then return nil, { code = "directive_inside", line = line } end
                local kind, cond, tbl, name = directive:match("^%s*(%S+)%s+(%S+)%s+(%S+)%s*(%S*)%s*$")
                if kind ~= "only-if" or not cond then
                    return nil, { code = "directive", line = line, detail = comment }
                end
                directives[#directives + 1] = { kind = kind, cond = cond, table = ident(tbl),
                    name = name ~= "" and ident(name) or nil, line = line }
            end
            buf[#buf + 1] = " "
            i = e
        elseif two == "/*" then
            if text:sub(i + 2, i + 2) == "!" then return nil, { code = "executable_comment", line = line } end
            local e = text:find("*/", i + 2, true)
            if not e then return nil, { code = "unterminated", line = line } end
            local body = text:sub(i, e + 1)
            local _, newlines = body:gsub("\n", "")
            emit(" " .. string.rep("\n", newlines))
            line = line + newlines
            i = e + 2
        elseif c == "'" or c == '"' or c == "`" then
            local j = i + 1
            while true do
                local d = text:sub(j, j)
                if d == "" then return nil, { code = "unterminated", line = line } end
                if d == "\\" and c ~= "`" then
                    j = j + 2
                elseif d == c then
                    if text:sub(j + 1, j + 1) == c then j = j + 2 else break end
                else
                    j = j + 1
                end
            end
            local s = text:sub(i, j)
            emit(s)
            local _, newlines = s:gsub("\n", "")
            line = line + newlines
            i = j + 1
        elseif c == ";" then
            flush()
            i = i + 1
        else
            if c == "\n" then line = line + 1 end
            emit(c)
            i = i + 1
        end
    end
    if trim(table.concat(buf)) ~= "" then flush() end
    if next(directives) then return nil, { code = "directive_without_statement", line = line } end
    return out
end

-- Deler ved kommaer på øverste niveau (uden for parenteser og citationstegn).
local function splitTop(body)
    local parts, depth, quote, start = {}, 0, nil, 1
    local i = 1
    while i <= #body do
        local c = body:sub(i, i)
        if quote then
            if c == "\\" then i = i + 1 elseif c == quote then quote = nil end
        elseif c == "'" or c == '"' or c == "`" then
            quote = c
        elseif c == "(" then
            depth = depth + 1
        elseif c == ")" then
            depth = depth - 1
        elseif c == "," and depth == 0 then
            parts[#parts + 1] = trim(body:sub(start, i - 1))
            start = i + 1
        end
        i = i + 1
    end
    parts[#parts + 1] = trim(body:sub(start))
    return parts
end

-- Indholdet af den første parentes fra position `from`. Returnerer indhold og positionen efter `)`.
local function paren(text, from)
    local s = text:find("%(", from)
    if not s then return nil end
    local depth, quote, i = 0, nil, s
    while i <= #text do
        local c = text:sub(i, i)
        if quote then
            if c == "\\" then i = i + 1 elseif c == quote then quote = nil end
        elseif c == "'" or c == '"' or c == "`" then
            quote = c
        elseif c == "(" then
            depth = depth + 1
        elseif c == ")" then
            depth = depth - 1
            if depth == 0 then return text:sub(s + 1, i - 1), i + 1 end
        end
        i = i + 1
    end
    return nil
end

local function columnList(text)
    local cols = {}
    for _, part in ipairs(splitTop(text)) do
        local name = part:match("^`?([%w_]+)`?")
        if name then cols[#cols + 1] = name:lower() end
    end
    return cols
end

local TYPE_ALIASES = { integer = "int", bool = "tinyint", boolean = "tinyint", dec = "decimal", numeric = "decimal" }

---Udleder den forventede kolonne af en kolonnedefinition.
---@return table column { name, type, length?, unsigned, enum?, collation?, nullable, generated }
function Sql.column(name, def)
    local upper = def:upper()
    local word = (def:match("^(%a+)") or ""):lower()
    local col = {
        name = ident(name),
        type = TYPE_ALIASES[word] or word,
        unsigned = upper:find("%f[%w]UNSIGNED%f[%W]") ~= nil,
        nullable = upper:find("%f[%w]NOT%s+NULL%f[%W]") == nil,
        generated = upper:find("%f[%w]GENERATED%s+ALWAYS%f[%W]") ~= nil or upper:find("%f[%w]AS%s*%(") ~= nil,
    }
    local params = def:match("^%a+%s*(%b())")
    if params then
        params = params:sub(2, -2)
        if col.type == "enum" or col.type == "set" then
            col.enum = {}
            for _, part in ipairs(splitTop(params)) do
                local v = part:match("^'(.*)'$")
                if v then col.enum[#col.enum + 1] = (v:gsub("''", "'"):gsub("\\(.)", "%1")) end
            end
        elseif col.type == "char" or col.type == "varchar" or col.type == "binary" or col.type == "varbinary" then
            col.length = tonumber(params:match("^%s*(%d+)"))
        end
    end
    if word == "bool" or word == "boolean" then col.length = nil end
    local collation = def:match("[Cc][Oo][Ll][Ll][Aa][Tt][Ee]%s+([%w_]+)")
    if collation then col.collation = collation:lower() end
    return col
end

local function newTable(name)
    return { name = name, columns = {}, columnOrder = {}, uniques = {}, indexes = {}, foreignKeys = {},
        checks = {}, dropIndexes = {}, dropConstraints = {} }
end

-- Et element i CREATE TABLE eller en ADD-del i ALTER TABLE.
local function addItem(t, item)
    local upper = item:upper()
    if upper:find("^PRIMARY%s+KEY%f[%W]") then
        t.primaryKey = columnList(paren(item, 1))
    elseif upper:find("^UNIQUE%f[%W]") then
        local name = item:match("^%a+%s+%a+%s+`?([%w_]+)`?%s*%(") or item:match("^%a+%s+`?([%w_]+)`?%s*%(")
        if not name then return "unique_without_name" end
        t.uniques[name:lower()] = columnList(paren(item, 1))
    elseif upper:find("^KEY%f[%W]") or upper:find("^INDEX%f[%W]") then
        local name = item:match("^%a+%s+`?([%w_]+)`?%s*%(")
        if not name then return "index_without_name" end
        t.indexes[name:lower()] = columnList(paren(item, 1))
    elseif upper:find("^CONSTRAINT%f[%W]") then
        local name, rest = item:match("^%a+%s+`?([%w_]+)`?%s+(.*)$")
        if not name then return "constraint_without_name" end
        local restUpper = rest:upper()
        if restUpper:find("^FOREIGN%s+KEY") then
            local ref = rest:match("[Rr][Ee][Ff][Ee][Rr][Ee][Nn][Cc][Ee][Ss]%s+`?([%w_]+)`?")
            t.foreignKeys[name:lower()] = { columns = columnList(paren(rest, 1)), refTable = ref and ref:lower() }
        elseif restUpper:find("^CHECK%s*%(") then
            t.checks[name:lower()] = true
        else
            return "constraint_kind"
        end
    elseif upper:find("^FOREIGN%s+KEY%f[%W]") or upper:find("^CHECK%s*%(") or upper:find("^FULLTEXT%f[%W]")
        or upper:find("^SPATIAL%f[%W]") then
        return "unnamed_constraint"
    else
        local name, def = item:match("^`?([%w_]+)`?%s+(.+)$")
        if not name then return "column" end
        local col = Sql.column(name, def)
        if not t.columns[col.name] then t.columnOrder[#t.columnOrder + 1] = col.name end
        t.columns[col.name] = col
    end
end

local DISALLOWED_ALTER = {
    "%f[%w]DROP%s+COLUMN%f[%W]", "%f[%w]DROP%s+PRIMARY%f[%W]", "%f[%w]RENAME%f[%W]", "%f[%w]CHANGE%f[%W]",
    "%f[%w]CONVERT%s+TO%f[%W]", "%f[%w]ENGINE%f[%W]", "%f[%w]DISCARD%f[%W]", "%f[%w]PARTITION%f[%W]",
}

---Klassificerer en sætning. Returnerer `{ verb, table, plan }` eller nil og en fejlkode.
---plan: forventet struktur for create_table/alter_table/create_index.
---@param sql string uden kommentarer
---@param prefix string fx "sx_bifrost_"
function Sql.classify(sql, prefix)
    if sql:find("?", 1, true) then return nil, "placeholder" end
    local flat = squash(sql)
    local upper = flat:upper()
    local function owned(name)
        return name and ident(name):sub(1, #prefix) == prefix and not name:find(".", 1, true)
    end

    local ine, name, rest = flat:match(
        "^[Cc][Rr][Ee][Aa][Tt][Ee]%s+[Tt][Aa][Bb][Ll][Ee]%s+(.-)`?([%w_%.]+)`?%s*(%(.*)$")
    if name then
        if not owned(name) then return nil, "foreign_table", name end
        local hasIne = ine:upper():find("IF%s+NOT%s+EXISTS") ~= nil
        local t = newTable(ident(name))
        local body, after = paren(rest, 1)
        if not body then return nil, "syntax" end
        for _, item in ipairs(splitTop(body)) do
            if item ~= "" then
                local err = addItem(t, item)
                if err then return nil, err end
            end
        end
        for _, fk in pairs(t.foreignKeys) do
            if not owned(fk.refTable) then return nil, "foreign_reference", fk.refTable end
        end
        local options = rest:sub(after):upper()
        t.engine = (options:match("ENGINE%s*=%s*(%w+)") or "InnoDB"):lower()
        return { verb = "create_table", table = t.name, ifNotExists = hasIne, plan = t }
    end

    name, rest = flat:match("^[Aa][Ll][Tt][Ee][Rr]%s+[Tt][Aa][Bb][Ll][Ee]%s+`?([%w_%.]+)`?%s+(.+)$")
    if name then
        if not owned(name) then return nil, "foreign_table", name end
        for _, pattern in ipairs(DISALLOWED_ALTER) do
            if rest:upper():find(pattern) then return nil, "destructive" end
        end
        local t = newTable(ident(name))
        t.partial = true
        for _, spec in ipairs(splitTop(rest)) do
            local su = spec:upper()
            if su:find("^ADD%s+COLUMN") or su:find("^MODIFY") then
                local def = spec:gsub("^%a+%s+", "", 1)
                if def:upper():find("^COLUMN%s") then def = def:gsub("^%a+%s+", "", 1) end
                def = def:gsub("^[Ii][Ff]%s+[Nn][Oo][Tt]%s+[Ee][Xx][Ii][Ss][Tt][Ss]%s+", "")
                def = def:gsub("%s+[Ff][Ii][Rr][Ss][Tt]$", ""):gsub("%s+[Aa][Ff][Tt][Ee][Rr]%s+`?[%w_]+`?$", "")
                local err = addItem(t, def)
                if err then return nil, err end
            elseif su:find("^ADD%s") then
                local item = spec:gsub("^%a+%s+", "", 1)
                local err = addItem(t, item)
                if err then return nil, err end
            elseif su:find("^DROP%s+INDEX") or su:find("^DROP%s+KEY") then
                t.dropIndexes[ident(spec:match("([%w_`]+)%s*$"))] = true
            elseif su:find("^DROP%s+FOREIGN%s+KEY") or su:find("^DROP%s+CHECK") or su:find("^DROP%s+CONSTRAINT") then
                t.dropConstraints[ident(spec:match("([%w_`]+)%s*$"))] = true
            else
                return nil, "alter_kind", spec
            end
        end
        for _, fk in pairs(t.foreignKeys) do
            if not owned(fk.refTable) then return nil, "foreign_reference", fk.refTable end
        end
        return { verb = "alter_table", table = t.name, plan = t }
    end

    local unique, iname, tname, cols = flat:match(
        "^[Cc][Rr][Ee][Aa][Tt][Ee]%s+(%a*)%s*[Ii][Nn][Dd][Ee][Xx]%s+`?([%w_]+)`?%s+[Oo][Nn]%s+`?([%w_%.]+)`?%s*(%b())")
    if iname then
        if unique ~= "" and unique:upper() ~= "UNIQUE" then return nil, "statement" end
        if not owned(tname) then return nil, "foreign_table", tname end
        local t = newTable(ident(tname))
        t.partial = true
        local list = columnList(cols:sub(2, -2))
        if unique ~= "" then t.uniques[iname:lower()] = list else t.indexes[iname:lower()] = list end
        return { verb = "create_index", table = t.name, plan = t }
    end

    local ignore, iTable = flat:match("^[Ii][Nn][Ss][Ee][Rr][Tt]%s+(%a*)%s*[Ii][Nn][Tt][Oo]%s+`?([%w_%.]+)`?")
    if iTable then
        if not owned(iTable) then return nil, "foreign_table", iTable end
        return { verb = "insert", table = ident(iTable), ignore = ignore:upper() == "IGNORE" }
    end

    local uTable = flat:match("^[Uu][Pp][Dd][Aa][Tt][Ee]%s+`?([%w_%.]+)`?%s")
    if uTable then
        if not owned(uTable) then return nil, "foreign_table", uTable end
        if upper:find("%f[%w]JOIN%f[%W]") or flat:match("^%a+%s+[%w_`]+%s*,") then return nil, "statement" end
        return { verb = "update", table = ident(uTable) }
    end

    return nil, "statement", upper:match("^(%a+%s*%a*)")
end

local CONDITIONS = {
    ["missing-table"] = true, ["existing-table"] = true, ["missing-column"] = true, ["existing-column"] = true,
    ["missing-index"] = true, ["existing-index"] = true, ["missing-constraint"] = true,
    ["existing-constraint"] = true,
}

---Kontrollerer, at en sætning er tilladt og sikker at køre igen efter en afbrudt migration.
---Returnerer klassifikationen eller nil, fejlkode og evt. detalje.
function Sql.check(stmt, prefix)
    local info, err, detail = Sql.classify(stmt.sql, prefix)
    if not info then return nil, err, detail end
    for _, d in ipairs(stmt.directives) do
        if not CONDITIONS[d.cond] then return nil, "directive", d.cond end
        if d.table:sub(1, #prefix) ~= prefix then return nil, "foreign_table", d.table end
        local needsName = d.cond:find("table$") == nil
        if needsName ~= (d.name ~= nil) then return nil, "directive", d.cond end
    end
    local guarded = #stmt.directives > 0
    if info.verb == "create_table" and not info.ifNotExists and not guarded then return nil, "not_idempotent" end
    if (info.verb == "alter_table" or info.verb == "create_index") and not guarded then
        return nil, "not_idempotent"
    end
    if info.verb == "insert" and not info.ignore and not guarded then return nil, "not_idempotent" end
    return info
end

---Lægger en plan oven i en akkumuleret forventning for samme tabel.
function Sql.merge(into, plan)
    if not into then
        into = newTable(plan.name)
        into.partial = plan.partial
    end
    if not plan.partial then into.partial = false end
    for _, name in ipairs(plan.columnOrder) do
        if not into.columns[name] then into.columnOrder[#into.columnOrder + 1] = name end
        into.columns[name] = plan.columns[name]
    end
    if plan.primaryKey then into.primaryKey = plan.primaryKey end
    for _, field in ipairs({ "uniques", "indexes", "foreignKeys", "checks" }) do
        for k, v in pairs(plan[field]) do into[field][k] = v end
    end
    for k in pairs(plan.dropIndexes) do
        into.uniques[k], into.indexes[k] = nil, nil
        into.dropIndexes[k] = true
    end
    for k in pairs(plan.dropConstraints) do
        into.foreignKeys[k], into.checks[k] = nil, nil
        into.dropConstraints[k] = true
    end
    into.engine = plan.engine or into.engine
    return into
end

return Sql
