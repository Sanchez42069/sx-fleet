-- Database-adapter: oxmysql 2.14.4 (fase 1.3). Grænseflade: packages/bridge/interfaces/database.lua.
-- Åben fil (ADR-0010): kunden må tilpasse den, fx til en anden version af oxmysql.
--
-- Verificeringsnoter §5 og kontraktafvigelse 10:
--   * oxmysql kalder ikke en almindelig callback ved fejl. Adapteren bruger derfor samme kald som oxmysqls egen
--     MySQL.query.await (callback(result, fejl) med isPromise = true) og venter med Citizen.Await.
--   * For få parametre bliver stille til NULL. Adapteren tæller ? og afviser forkerte kald (invalid_argument).
--   * Navngivne pladsholdere (:navn, @navn) bruges ikke og afvises.
--   * transaction giver kun true/false. Fejlteksten står i oxmysqls konsollog.
--
-- Værdier sættes aldrig ind i SQL-teksten. Parametre sendes separat, og oxmysql/mysql2 escaper dem.
-- Logning indeholder aldrig parametre og aldrig den fulde SQL-tekst (kun sætningstype, tabel og en kort
-- kontrolsum, F8). Databasens fejltekst logges uden citerede værdier (fx plader i "Duplicate entry '...'").
--
-- Alle funktioner venter på svaret og skal kaldes fra en tråd (CreateThread) eller en event-handler.

local Result = require("packages.bridge.core.server.result")

local Oxmysql = {}

local SOURCE = "oxmysql"
local MAX_SQL = 65536
local MAX_EXACT_INT = 9007199254740992 -- 2^53: større heltal mister præcision i JavaScript
local MAX_STATEMENTS = 100

-- ----------------------------------------------------------------------------------------------------
-- Kontrol af SQL og parametre
-- ----------------------------------------------------------------------------------------------------

---Tæller ? uden for citationstegn og kommentarer. Afviser flere sætninger og navngivne pladsholdere.
---@return integer? count, string? problem
function Oxmysql.scan(sql)
    local count, i, n = 0, 1, #sql
    while i <= n do
        local c = sql:sub(i, i)
        if c == "'" or c == '"' or c == "`" then
            local j = i + 1
            while j <= n do
                local d = sql:sub(j, j)
                if d == "\\" and c ~= "`" then
                    j = j + 2
                elseif d == c then
                    if sql:sub(j + 1, j + 1) == c then j = j + 2 else break end
                else
                    j = j + 1
                end
            end
            if j > n then return nil, "unterminated_string" end
            -- oxmysql og mysql2 tæller og erstatter ? overalt, også i tekst og kommentarer.
            if sql:sub(i, j):find("?", 1, true) then return nil, "placeholder_in_literal" end
            i = j + 1
        elseif sql:sub(i, i + 1) == "--" or c == "#" then
            local e = (sql:find("\n", i, true) or n)
            if sql:sub(i, e):find("?", 1, true) then return nil, "placeholder_in_literal" end
            i = e + 1
        elseif sql:sub(i, i + 1) == "/*" then
            local e = sql:find("*/", i + 2, true)
            if not e then return nil, "unterminated_comment" end
            if sql:sub(i, e):find("?", 1, true) then return nil, "placeholder_in_literal" end
            i = e + 2
        elseif c == "?" then
            if sql:sub(i + 1, i + 1) == "?" then return nil, "identifier_placeholder" end
            count = count + 1
            i = i + 1
        elseif c == ";" then
            if sql:sub(i + 1):find("%S") then return nil, "multiple_statements" end
            i = i + 1
        elseif (c == ":" or c == "@") and sql:sub(i + 1, i + 1):match("[%a_]") then
            return nil, "named_placeholder"
        else
            i = i + 1
        end
    end
    return count
end

local function checkValue(v)
    local t = type(v)
    if t == "string" or t == "boolean" or t == "nil" then return true end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return false, "number_not_finite" end
        if math.type(v) == "integer" and (v > MAX_EXACT_INT or v < -MAX_EXACT_INT) then
            return false, "integer_precision"
        end
        return true
    end
    return false, "value_type"
end

---Kontrollerer parametre mod antallet af ?. Huller (nil) er tilladt. Et nil som sidste parameter kræver `n`
---(fx table.pack). Returnerer en ren kopi (indeks 1..n, uden `n`).
---@return table? params, string? problem, table? details
function Oxmysql.params(params, expected)
    if params == nil then params = {} end
    if type(params) ~= "table" then return nil, "params_type" end
    local max = 0
    for k, v in pairs(params) do
        if k ~= "n" then
            if math.type(k) ~= "integer" or k < 1 then return nil, "params_keys" end
            local ok, why = checkValue(v)
            if not ok then return nil, why, { index = k } end
            if k > max then max = k end
        end
    end
    local n = params.n
    if n ~= nil and (math.type(n) ~= "integer" or n < max) then return nil, "params_n" end
    n = n or max
    if n ~= expected then return nil, "params_count", { expected = expected, got = n } end
    local copy = {}
    for i = 1, n do copy[i] = params[i] end
    return copy
end

local function validate(sql, params)
    if type(sql) ~= "string" or sql:find("%S") == nil then return nil, nil, "sql_type" end
    if #sql > MAX_SQL then return nil, nil, "sql_length" end
    local count, problem = Oxmysql.scan(sql)
    if not count then return nil, nil, problem end
    local clean, why, details = Oxmysql.params(params, count)
    if not clean then return nil, nil, why, details end
    return sql, clean
end

-- ----------------------------------------------------------------------------------------------------
-- Fejl fra databasen
-- ----------------------------------------------------------------------------------------------------

local UNAVAILABLE = {
    "ECONNREFUSED", "ETIMEDOUT", "ENOTFOUND", "ECONNRESET", "EHOSTUNREACH", "EPIPE", "PROTOCOL_CONNECTION_LOST",
    "Connection lost", "connection is in closed state", "Can't connect", "server has gone away",
    "Too many connections", "Pool is closed", "pool is closed", "Access denied", "Unknown database",
}

---Databasens besked uden citerede værdier og uden oxmysqls forespørgsel og parametre (kun sidste linje).
function Oxmysql.sanitize(message)
    local text = tostring(message or "")
    local last = text:match("([^\n]*%S[^\n]*)%s*$") or text
    last = last:gsub("'[^']*'", "'…'"):gsub('"[^"]*"', '"…"')
    if #last > 300 then last = last:sub(1, 300) .. "…" end
    return last
end

---Oversætter en fejltekst fra oxmysql til et SxResult.
function Oxmysql.classify(message)
    local text = tostring(message or "")
    local clean = Oxmysql.sanitize(text)
    for _, pattern in ipairs(UNAVAILABLE) do
        if text:find(pattern, 1, true) then
            return Result.fail("unavailable", { message = clean, source = SOURCE, details = { kind = "connection" } })
        end
    end
    local kind = "sql"
    if text:find("Duplicate entry", 1, true) then
        return Result.fail("conflict", { message = clean, source = SOURCE, details = { kind = "duplicate" } })
    elseif text:find("Deadlock", 1, true) or text:find("Lock wait timeout", 1, true) then
        kind = "lock"
    elseif text:find("foreign key constraint", 1, true) or text:find("CONSTRAINT", 1, true)
        or text:find("[Cc]heck constraint") then
        kind = "constraint"
    elseif text:find("Data too long", 1, true) or text:find("Incorrect", 1, true)
        or text:find("Out of range", 1, true) or text:find("cannot be null", 1, true) then
        kind = "data"
    end
    return Result.fail("integration_error", { message = clean, source = SOURCE, details = { kind = kind } })
end

local Sha256 = require("packages.bridge.core.server.sha256")

local VERBS = {
    { "^SELECT", "%f[%w][Ff][Rr][Oo][Mm]%s+`?([%w_]+)" },
    { "^INSERT", "[Ii][Nn][Tt][Oo]%s+`?([%w_]+)" },
    { "^REPLACE", "[Ii][Nn][Tt][Oo]%s+`?([%w_]+)" },
    { "^UPDATE", "^%a+%s+`?([%w_]+)" },
    { "^DELETE", "%f[%w][Ff][Rr][Oo][Mm]%s+`?([%w_]+)" },
}

---Kort beskrivelse af en SQL-sætning til logning (F8, ADR-0046): kun sætningstype, første tabel og en kort
---kontrolsum af teksten. Aldrig den fulde SQL-tekst, så værdier, der ved en fejl er sat direkte ind i teksten,
---ikke havner i loggen.
function Oxmysql.describe(sql)
    if type(sql) ~= "string" then return "(" .. type(sql) .. ")" end
    local flat = sql:gsub("^%s+", "")
    local upper = flat:upper()
    local verb = upper:match("^(%a+)") or "?"
    local tableName
    for _, v in ipairs(VERBS) do
        if upper:find(v[1]) then
            tableName = flat:match(v[2])
            break
        end
    end
    local hash = Sha256.hex(sql):sub(1, 8)
    if tableName and #tableName <= 64 then return ("%s %s #%s"):format(verb, tableName, hash) end
    return ("%s #%s"):format(verb, hash)
end

local shortSql = Oxmysql.describe

-- ----------------------------------------------------------------------------------------------------
-- Adapteren
-- ----------------------------------------------------------------------------------------------------

---@class SxOxmysqlOptions
---@field exports table                 FiveMs exports
---@field promise table                 CfxLua promise
---@field Citizen table                 CfxLua Citizen (Await)
---@field SetTimeout fun(ms: integer, fn: function)
---@field GetResourceState fun(name: string): string
---@field resource string               den kaldende resource (vises i oxmysqls log)
---@field timeoutMs integer?            standard 10000
---@field oxmysql string?               resource-navnet, standard "oxmysql"
---@field notify (fun(level: string, key: string, params: table))?
---@field clock (fun(): integer)?          ms-ur til tidsmåling pr. forespørgsel (fase 1.9)
---@field slowMs integer?              grænse for langsomme forespørgsler i målingen, standard 50

---@class SxOxmysqlAdapter: SxDatabaseAdapter
---@field Identifier fun(value: any): boolean  kontrol af konfigurerede tabel- og kolonnenavne
---@field Stats fun(): table                   tællere til status og målinger
---@field ResetStats fun()                     nulstiller tidsmålingen (fase 1.9)
---@field source string
---@field capabilities table<string, boolean>

---@param opts SxOxmysqlOptions
---@return SxOxmysqlAdapter
function Oxmysql.new(opts)
    local name = opts.oxmysql or "oxmysql"
    local timeoutMs = opts.timeoutMs or 10000
    local notify = opts.notify or function() end
    local state = { available = true, inflight = 0, calls = 0, failures = 0, timeouts = 0 }
    -- Fase 1.9: tid pr. forespørgsel til målinger. Kun sætningstype, tabel og kontrolsum (describe), aldrig SQL.
    local timing = { n = 0, totalMs = 0, maxMs = 0, slow = 0, labels = {}, labelCount = 0 }
    local slowMs = opts.slowMs or 50
    local function measure(label, ms)
        timing.n = timing.n + 1
        timing.totalMs = timing.totalMs + ms
        if ms > timing.maxMs then timing.maxMs = ms end
        if ms >= slowMs then timing.slow = timing.slow + 1 end
        local l = timing.labels[label]
        if not l then
            if timing.labelCount >= 64 then return end
            l = { n = 0, totalMs = 0, maxMs = 0 }
            timing.labels[label] = l
            timing.labelCount = timing.labelCount + 1
        end
        l.n, l.totalMs = l.n + 1, l.totalMs + ms
        if ms > l.maxMs then l.maxMs = ms end
    end
    local db = {}

    local function isReady()
        if opts.GetResourceState(name) ~= "started" then return false end
        local ok, ready = pcall(function() return opts.exports[name]:isReady() end)
        return ok and ready == true
    end

    local function unavailable(result)
        state.failures = state.failures + 1
        if state.available then
            state.available = false
            notify("warn", "database.unavailable", { error = result.err.message or "-" })
        end
        return result
    end

    local function succeeded()
        if not state.available then
            state.available = true
            notify("info", "database.recovered", {})
        end
    end

    -- Ét kald til oxmysql. Returnerer svaret eller et SxResult med fejl.
    local function call(method, sql, payload, label)
        state.calls = state.calls + 1
        if opts.GetResourceState(name) ~= "started" then
            return nil, unavailable(Result.fail("unavailable", { source = SOURCE,
                message = name .. " is not started", details = { kind = "resource" } }))
        end
        local p = opts.promise.new()
        local settled = false
        local startedAt = opts.clock and opts.clock() or nil
        local function settle(value)
            if settled then return end
            settled = true
            p:resolve(value)
        end
        state.inflight = state.inflight + 1
        local ok, err = pcall(function()
            local ox = opts.exports[name]
            ox[method](ox, sql, payload, function(result, failure)
                if failure then settle({ false, failure }) else settle({ true, result }) end
            end, opts.resource, true)
        end)
        if not ok then
            settle({ false, "export: " .. tostring(err), true })
        else
            opts.SetTimeout(timeoutMs, function() settle({ false, nil, false, true }) end)
        end
        local r = opts.Citizen.Await(p)
        state.inflight = state.inflight - 1
        if startedAt then measure(label or method, opts.clock() - startedAt) end
        if r[1] then
            succeeded()
            return r[2]
        end
        if r[4] then
            state.timeouts = state.timeouts + 1
            state.failures = state.failures + 1
            notify("warn", "database.timeout", { sql = label, ms = timeoutMs })
            return nil, Result.fail("timeout", { source = SOURCE, message = ("no answer after %d ms"):format(timeoutMs),
                details = { ms = timeoutMs, outcome = "unknown" } })
        end
        if r[3] then
            return nil, unavailable(Result.fail("unavailable", { source = SOURCE, message = Oxmysql.sanitize(r[2]),
                details = { kind = "export" } }))
        end
        local failure = Oxmysql.classify(r[2])
        if failure.err.code == "unavailable" then return nil, unavailable(failure) end
        state.failures = state.failures + 1
        notify("warn", "database.query_failed", { sql = label, code = failure.err.code, error = failure.err.message })
        return nil, failure
    end

    local function invalid(sql, why, details)
        notify("warn", "database.invalid_call", { sql = shortSql(sql), reason = why })
        local d = details or {}
        d.reason = why
        return Result.fail("invalid_argument", { source = SOURCE, message = why, details = d })
    end

    local function single(method, convert)
        return function(sql, params)
            local query, clean, why, details = validate(sql, params)
            if not query then return invalid(sql, why, details) end
            local data, failure = call(method, query, clean, shortSql(query))
            if failure then return failure end
            return Result.ok(convert(data), SOURCE)
        end
    end

    local function identity(v) return v end

    db.Query = single("query", function(rows) return type(rows) == "table" and rows or {} end)
    db.Single = single("single", identity)
    db.Scalar = single("scalar", identity)
    db.Insert = single("insert", identity)
    db.Update = single("update", function(n) return tonumber(n) or 0 end)

    ---Alle eller ingen. Ved fejl ruller oxmysql transaktionen tilbage (BEGIN … ROLLBACK på én forbindelse).
    function db.Transaction(statements)
        if type(statements) ~= "table" or #statements == 0 or #statements > MAX_STATEMENTS then
            return invalid("", "statements")
        end
        local queries = {}
        for i, stmt in ipairs(statements) do
            if type(stmt) ~= "table" then return invalid("", "statements", { index = i }) end
            local query, clean, why, details = validate(stmt[1], stmt[2])
            if not query then
                local d = details or {}
                d.statement = i
                return invalid(stmt[1], why, d)
            end
            queries[i] = { query, clean }
        end
        local label = ("transaction(%d): %s"):format(#queries, shortSql(queries[1][1]))
        local ok, failure = call("transaction", queries, {}, label)
        if failure then return failure end
        if ok ~= true then
            state.failures = state.failures + 1
            notify("warn", "database.transaction_failed", { sql = label })
            return Result.fail("integration_error", { source = SOURCE, message = "transaction rolled back",
                details = { kind = "transaction" } })
        end
        return Result.ok(true, SOURCE)
    end

    function db.IsReady()
        return isReady()
    end

    ---Kontrollerer et konfigureret tabel- eller kolonnenavn (interfaces/database.lua, regler).
    function db.Identifier(value)
        return type(value) == "string" and value:match("^[%w_]+$") ~= nil and #value <= 64
    end

    ---Tællere til status og målinger.
    ---Nulstiller tidsmålingen (fase 1.9: start på en måleperiode). Tællerne for fejl og kald bevares.
    function db.ResetStats()
        timing = { n = 0, totalMs = 0, maxMs = 0, slow = 0, labels = {}, labelCount = 0 }
    end

    function db.Stats()
        local labels = {}
        for label, l in pairs(timing.labels) do
            labels[#labels + 1] = { label = label, n = l.n, totalMs = l.totalMs, maxMs = l.maxMs }
        end
        table.sort(labels, function(a, b)
            if a.n ~= b.n then return a.n > b.n end
            return a.label < b.label
        end)
        return { available = state.available, inflight = state.inflight, calls = state.calls,
            failures = state.failures, timeouts = state.timeouts, timed = timing.n, totalMs = timing.totalMs,
            maxMs = timing.maxMs, slow = timing.slow, slowMs = slowMs, labels = labels }
    end

    db.source = SOURCE
    db.capabilities = { transactions = true, insertId = true, affectedRows = true }
    return db
end

return Oxmysql
