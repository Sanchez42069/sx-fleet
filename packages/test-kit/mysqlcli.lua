-- Executor til migrationsrunneren via mysql/mariadb-klienten (kun udviklingsværktøj, CI). Samme grænseflade som
-- packages/bridge/core/server/sqlexec.lua: query, update, exec og ready. Hver sætning er ét klientkald.
-- Forbindelsen læses fra DB_HOST, DB_PORT og DB_USER. Adgangskoden fra MYSQL_PWD (sættes af det kaldende script).

local Cli = {}

local function shellQuote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function literal(v)
    if v == nil then return "NULL" end
    if type(v) == "number" then return tostring(math.tointeger(v) or v) end
    if type(v) == "boolean" then return v and "1" or "0" end
    return "'" .. tostring(v):gsub("\\", "\\\\"):gsub("'", "''") .. "'"
end

-- Erstatter ? med værdier (kun til tests; den rigtige executor sender parametre til oxmysql).
local function bind(sql, params)
    local i = 0
    local out = sql:gsub("%?", function()
        i = i + 1
        return literal(params and params[i])
    end)
    return out
end

local function unescape(v)
    if v == "NULL" then return nil end
    return (v:gsub("\\(.)", { n = "\n", t = "\t", ["0"] = "\0", ["\\"] = "\\" }))
end

local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return "" end
    local s = f:read("a")
    f:close()
    return s
end

---@param database string
---@param env table? overskriver DB_HOST, DB_PORT eller DB_USER (fx en port uden database i tests)
function Cli.new(database, env)
    local function get(name, default) return (env and env[name]) or os.getenv(name) or default end
    local client = get("DB_CLIENT", "mariadb")
    local base = table.concat({ client, "--protocol=TCP", "-h", shellQuote(get("DB_HOST", "127.0.0.1")),
        "-P", shellQuote(get("DB_PORT", "3306")), "-u", shellQuote(get("DB_USER", "root")), "--connect-timeout=3",
        "--default-character-set=utf8mb4", "--batch", shellQuote(database) }, " ")
    local tmp = os.tmpname()

    local function run(sql)
        local f = assert(io.open(tmp .. ".sql", "wb"))
        f:write(sql, ";\n")
        f:close()
        local ok = os.execute(("%s < %s > %s 2> %s"):format(base, tmp .. ".sql", tmp .. ".out", tmp .. ".err"))
        if not ok then
            local message = readAll(tmp .. ".err"):gsub("^ERROR %d+ %([%w]+%) at line %d+: ", ""):gsub("%s+$", "")
            error(message ~= "" and message or "mysql-klienten fejlede", 0)
        end
        local rows, header = {}, nil
        for line in readAll(tmp .. ".out"):gmatch("[^\n]+") do
            local fields = {}
            for v in (line .. "\t"):gmatch("([^\t]*)\t") do fields[#fields + 1] = v end
            if not header then
                header = fields
            else
                local row = {}
                for i, name in ipairs(header) do row[name] = unescape(fields[i] or "NULL") end
                rows[#rows + 1] = row
            end
        end
        rows.header = header or {}
        return rows
    end

    return {
        query = function(sql, params) return run(bind(sql, params)) end,
        update = function(sql, params)
            local rows = run(bind(sql, params) .. "; SELECT ROW_COUNT() AS n")
            return tonumber(rows[#rows] and rows[#rows].n) or 0
        end,
        exec = function(sql) run(sql) end,
        ready = function() return pcall(run, "SELECT 1") end,
        raw = run,
        bind = bind,
    }
end

return Cli
