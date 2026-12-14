-- Sammenligner den forventede struktur (fra migrationerne, core/server/sqlparse) med databasens faktiske struktur
-- (fra information_schema, core/server/migrate_store). Bruges, før en migration registreres som gennemført, og før
-- runneren tager eksisterende tabeller i brug (migrationer.md, fase 1.2).
--
-- Fejl: noget, migrationen kræver, mangler eller er anderledes. Migrationen registreres ikke.
-- Advarsler: noget ekstra (kolonne eller indeks), som migrationen ikke kender. Data røres ikke.

local Check = {}

-- MariaDB gemmer JSON som LONGTEXT med en CHECK (json_valid). MySQL har en egen JSON-type.
local TYPE_EQUIVALENTS = { json = { json = true, longtext = true } }

local NUMERIC = { tinyint = true, smallint = true, mediumint = true, int = true, bigint = true, decimal = true,
    float = true, double = true }

local function sameList(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

local function list(v) return table.concat(v or {}, ", ") end

local function compareColumn(exp, act)
    local accepted = TYPE_EQUIVALENTS[exp.type]
    if accepted and not accepted[act.type] or not accepted and exp.type ~= act.type then
        return "type", exp.type, act.type
    end
    if exp.length and exp.length ~= act.length then return "length", exp.length, act.length end
    if NUMERIC[exp.type] and exp.unsigned ~= act.unsigned then
        return "unsigned", exp.unsigned and "UNSIGNED" or "SIGNED", act.unsigned and "UNSIGNED" or "SIGNED"
    end
    if exp.enum and not sameList(exp.enum, act.enum or {}) then return "enum", list(exp.enum), list(act.enum) end
    if exp.collation and exp.collation ~= act.collation then return "collation", exp.collation, act.collation end
    if exp.generated ~= (act.generated == true) then
        return "generated", tostring(exp.generated), tostring(act.generated == true)
    end
    if not exp.generated and exp.nullable ~= act.nullable then
        return "nullable", exp.nullable and "NULL" or "NOT NULL", act.nullable and "NULL" or "NOT NULL"
    end
end

---@param expected table<string, table> tabelnavn → forventning (sqlparse-plan, evt. flettet)
---@param actual table<string, table> tabelnavn → faktisk struktur (nil = findes ikke)
---@return table errors, table warnings  hver `{ code, table, name?, expected?, got? }`
function Check.compare(expected, actual)
    local errors, warnings = {}, {}
    local names = {}
    for name in pairs(expected) do names[#names + 1] = name end
    table.sort(names)
    local function err(code, t, name, e, g)
        errors[#errors + 1] = { code = code, table = t, name = name, expected = e, got = g }
    end
    local function warn(code, t, name)
        warnings[#warnings + 1] = { code = code, table = t, name = name }
    end
    for _, tname in ipairs(names) do
        local exp, act = expected[tname], actual[tname]
        if not act then
            err("table_missing", tname)
        else
            if exp.engine and act.engine and exp.engine ~= act.engine then
                err("engine", tname, nil, exp.engine, act.engine)
            end
            for _, cname in ipairs(exp.columnOrder) do
                local ac = act.columns[cname]
                if not ac then
                    err("column_missing", tname, cname)
                else
                    local code, e, g = compareColumn(exp.columns[cname], ac)
                    if code then err("column_" .. code, tname, cname, e, g) end
                end
            end
            if not exp.partial then
                local extra = {}
                for cname in pairs(act.columns) do
                    if not exp.columns[cname] then extra[#extra + 1] = cname end
                end
                table.sort(extra)
                for _, cname in ipairs(extra) do warn("extra_column", tname, cname) end
            end
            if exp.primaryKey and not sameList(exp.primaryKey, act.primaryKey or {}) then
                err("primary_key", tname, nil, list(exp.primaryKey), list(act.primaryKey))
            end
            for _, kind in ipairs({ "uniques", "indexes" }) do
                local keys = {}
                for k in pairs(exp[kind]) do keys[#keys + 1] = k end
                table.sort(keys)
                for _, k in ipairs(keys) do
                    local got = act[kind][k]
                    if not got then
                        err(kind == "uniques" and "unique_missing" or "index_missing", tname, k, list(exp[kind][k]))
                    elseif not sameList(exp[kind][k], got) then
                        err(kind == "uniques" and "unique_columns" or "index_columns", tname, k,
                            list(exp[kind][k]), list(got))
                    end
                end
            end
            for k in pairs(exp.dropIndexes or {}) do
                if act.uniques[k] or act.indexes[k] then err("index_not_dropped", tname, k) end
            end
            for k, fk in pairs(exp.foreignKeys) do
                local got = act.foreignKeys[k]
                if not got then
                    err("foreign_key_missing", tname, k, fk.refTable)
                elseif fk.refTable and got.refTable ~= fk.refTable then
                    err("foreign_key_reference", tname, k, fk.refTable, got.refTable)
                end
            end
            for k in pairs(exp.checks) do
                if not act.checks[k] then err("check_missing", tname, k) end
            end
            for k in pairs(exp.dropConstraints or {}) do
                if act.foreignKeys[k] or act.checks[k] then err("constraint_not_dropped", tname, k) end
            end
            if not exp.partial then
                local extra = {}
                for _, kind in ipairs({ "uniques", "indexes" }) do
                    for k in pairs(act[kind]) do
                        -- MySQL og MariaDB opretter selv et indeks med fremmednøglens navn, hvis der mangler et.
                        if not exp.uniques[k] and not exp.indexes[k] and not exp.foreignKeys[k] then
                            extra[#extra + 1] = k
                        end
                    end
                end
                table.sort(extra)
                for _, k in ipairs(extra) do warn("extra_index", tname, k) end
            end
        end
    end
    return errors, warnings
end

return Check
