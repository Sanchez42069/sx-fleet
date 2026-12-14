-- Tests af database-adapteren til oxmysql (fase 1.3) i FiveM-simulatoren: tråde, promise/Await, SetTimeout og en
-- scriptet oxmysql, der svarer med forsinkelse. Den rigtige SQL afprøves i CI mod MariaDB og MySQL
-- (tools/db/verify-adapter.sh) og på FXServer med `sxtest db`.
local lu = require("luaunit")
local REPO = arg and arg[1] or "."
local Mock = dofile(REPO .. "/test-server/resources/[sx-test]/tests/fivem_mock.lua")
local Oxmysql = require("packages.bridge.adapters.database.oxmysql")

local SECRET = "AB12345-hemmelig"

-- Scriptet oxmysql: `respond(method, sql, params)` returnerer { delay, result, error, throw }.
local function setup(respond, opts)
    opts = opts or {}
    local sim = Mock.new(REPO)
    sim.states.oxmysql = opts.state or "started"
    local calls, notes = {}, {}
    local ox = { isReady = function() return opts.ready ~= false end }
    for _, method in ipairs({ "query", "single", "scalar", "insert", "update", "transaction" }) do
        ox[method] = function(sql, params, cb, resource, isPromise)
            calls[#calls + 1] = { method = method, sql = sql, params = params, resource = resource,
                isPromise = isPromise }
            local r = respond(method, sql, params) or {}
            if r.throw then error(r.throw) end
            sim.G.SetTimeout(r.delay or 0, function()
                if r.error then cb(nil, r.error) else cb(r.result) end
            end)
        end
    end
    sim.exports.oxmysql = ox
    local db = Oxmysql.new({
        exports = sim.G.exports, promise = sim.G.promise, Citizen = sim.G.Citizen, SetTimeout = sim.G.SetTimeout,
        GetResourceState = sim.G.GetResourceState, resource = "sx-bifrost", timeoutMs = opts.timeoutMs or 1000,
        notify = function(level, key, params) notes[#notes + 1] = { level = level, key = key, params = params } end,
    })
    return sim, db, calls, notes
end

-- Kører fn i en simuleret tråd og returnerer dens resultater.
local function inThread(sim, fn, ms)
    local out
    sim.G.CreateThread(function() out = table.pack(fn()) end)
    Mock.run(sim, ms or 5000)
    assert(out, "tråden blev ikke færdig")
    return table.unpack(out, 1, out.n)
end

local function noteKeys(notes)
    local keys = {}
    for _, n in ipairs(notes) do keys[#keys + 1] = n.key end
    return table.concat(keys, " ")
end

local TestDatabase = {}

function TestDatabase.testReadInsertUpdateAndEmptyResults()
    local sim, db, calls = setup(function(method, sql)
        if sql:find("WHERE 1 = 0", 1, true) then
            return { result = (method == "query") and {} or nil }
        end
        return ({ query = { result = { { id = 1 }, { id = 2 } } }, single = { result = { id = 1 } },
            scalar = { result = 42 }, insert = { result = 7 }, update = { result = 3 } })[method]
    end)
    inThread(sim, function()
        lu.assertEquals(db.Query("SELECT id FROM t").data, { { id = 1 }, { id = 2 } })
        lu.assertEquals(db.Single("SELECT id FROM t WHERE id = ?", { 1 }).data, { id = 1 })
        lu.assertEquals(db.Scalar("SELECT COUNT(*) FROM t").data, 42)
        lu.assertEquals(db.Insert("INSERT INTO t (a) VALUES (?)", { "x" }).data, 7)
        lu.assertEquals(db.Update("UPDATE t SET a = ? WHERE id = ?", { "y", 1 }).data, 3)
        local empty = db.Query("SELECT id FROM t WHERE 1 = 0")
        lu.assertTrue(empty.ok)
        lu.assertEquals(empty.data, {}, "ingen rækker er en tom liste, ikke en fejl")
        local none = db.Single("SELECT id FROM t WHERE 1 = 0")
        lu.assertTrue(none.ok)
        lu.assertIsNil(none.data)
    end)
    lu.assertEquals(calls[1].resource, "sx-bifrost")
    lu.assertTrue(calls[1].isPromise, "promise-varianten, så fejl kommer tilbage")
end

function TestDatabase.testParametersAreSentSeparatelyNeverInterpolated()
    local sim, db, calls = setup(function() return { result = 1 } end)
    local evil = "x'); DROP TABLE users; -- " .. SECRET
    inThread(sim, function()
        lu.assertTrue(db.Update("UPDATE sx_test SET name = ? WHERE id = ?", { evil, 5 }).ok)
    end)
    lu.assertEquals(calls[1].sql, "UPDATE sx_test SET name = ? WHERE id = ?")
    lu.assertEquals(calls[1].params, { evil, 5 })
end

function TestDatabase.testNullsViaHolesAndTablePack()
    local sim, db, calls = setup(function() return { result = 1 } end)
    inThread(sim, function()
        lu.assertTrue(db.Update("UPDATE t SET a = ?, b = ? WHERE id = ?", { nil, "b", 1 }).ok)
        lu.assertTrue(db.Update("UPDATE t SET a = ?, b = ?", table.pack("a", nil)).ok)
        local r = db.Update("UPDATE t SET a = ?, b = ?", { "a", nil })
        lu.assertFalse(r.ok, "et nil til sidst kræver table.pack (n)")
        lu.assertEquals(r.err.code, "invalid_argument")
    end)
    lu.assertEquals(#calls, 2)
    lu.assertIsNil(calls[2].params.n, "n sendes ikke videre")
end

function TestDatabase.testInvalidCallsNeverReachTheDatabase()
    local sim, db, calls, notes = setup(function() return { result = {} } end)
    local cases = {
        { "SELECT * FROM t WHERE a = ? AND b = ?", { 1 }, "params_count" },
        { "SELECT * FROM t", { 1 }, "params_count" },
        { "SELECT * FROM t WHERE a = ?", { {} }, "value_type" },
        { "SELECT * FROM t WHERE a = ?", { print }, "value_type" },
        { "SELECT * FROM t WHERE a = ?", { 0 / 0 }, "number_not_finite" },
        { "SELECT * FROM t WHERE a = ?", { math.maxinteger }, "integer_precision" },
        { "SELECT * FROM t WHERE a = ?", { a = 1 }, "params_keys" },
        { "SELECT * FROM t WHERE a = ?", "1", "params_type" },
        { "SELECT 1; DROP TABLE users", nil, "multiple_statements" },
        { "SELECT * FROM t WHERE a = :a", nil, "named_placeholder" },
        { "SELECT * FROM t WHERE a = @a", nil, "named_placeholder" },
        { "SELECT * FROM t WHERE a = 'hvad?'", nil, "placeholder_in_literal" },
        { "SELECT * FROM t -- hvorfor?\n", nil, "placeholder_in_literal" },
        { "SELECT * FROM ?? WHERE a = 1", nil, "identifier_placeholder" },
        { "SELECT 'uafsluttet", nil, "unterminated_string" },
        { "   ", nil, "sql_type" },
        { 42, nil, "sql_type" },
    }
    inThread(sim, function()
        for _, c in ipairs(cases) do
            local r = db.Query(c[1], c[2])
            lu.assertFalse(r.ok, tostring(c[1]))
            lu.assertEquals(r.err.code, "invalid_argument", tostring(c[1]))
            lu.assertEquals(r.err.category, "request")
            lu.assertFalse(r.err.retryable)
            lu.assertEquals(r.err.details.reason, c[3], tostring(c[1]))
        end
        lu.assertTrue(db.Query("SELECT 'a;b' AS x, \"c?\" = '' FROM t;", nil).ok == false)
        lu.assertTrue(db.Query("SELECT 'a;b', '12:30' FROM t WHERE x = ?;", { 1 }).ok)
    end)
    lu.assertEquals(#calls, 1, "kun det gyldige kald når oxmysql")
    lu.assertStrContains(noteKeys(notes), "database.invalid_call")
end

function TestDatabase.testSqlErrorsAreClassifiedAndSanitized()
    local sim, db, _, notes = setup(function(_, sql)
        if sql:find("dup", 1, true) then
            return { error = "sx-bifrost was unable to execute a query!\nQuery: INSERT dup\n[\"" .. SECRET
                .. "\"]\nDuplicate entry '" .. SECRET .. "' for key 'uq_plate'" }
        end
        return { error = "sx-bifrost was unable to execute a query!\nQuery: SELEC\n[]\n"
            .. "You have an error in your SQL syntax; check the manual near 'SELEC' at line 1" }
    end)
    inThread(sim, function()
        local dup = db.Insert("INSERT INTO dup (p) VALUES (?)", { SECRET })
        lu.assertEquals(dup.err.code, "conflict")
        lu.assertEquals(dup.err.details.kind, "duplicate")
        lu.assertNil(dup.err.message:find(SECRET, 1, true), "ingen værdier i fejlteksten")
        local syntax = db.Query("SELEC")
        lu.assertEquals(syntax.err.code, "integration_error")
        lu.assertTrue(syntax.err.retryable)
        lu.assertStrContains(syntax.err.message, "error in your SQL syntax")
    end)
    for _, n in ipairs(notes) do
        for _, v in pairs(n.params) do lu.assertNil(tostring(v):find(SECRET, 1, true), n.key) end
    end
end

function TestDatabase.testUnavailableAndRecovery()
    local down = true
    local sim, db, calls, notes = setup(function()
        if down then return { error = "x was unable to execute a query!\nconnect ECONNREFUSED 127.0.0.1:3306" } end
        return { result = 1 }
    end)
    inThread(sim, function()
        for _ = 1, 3 do
            local r = db.Scalar("SELECT 1")
            lu.assertEquals(r.err.code, "unavailable")
            lu.assertEquals(r.err.category, "integration")
            lu.assertTrue(r.err.retryable)
        end
        down = false
        lu.assertTrue(db.Scalar("SELECT 1").ok)
    end)
    lu.assertEquals(noteKeys(notes), "database.unavailable database.recovered", "én advarsel, ikke tre")
    lu.assertEquals(#calls, 4)
    lu.assertFalse(db.Stats().available == false)
end

function TestDatabase.testOxmysqlStoppedOrExportMissing()
    local sim, db, calls = setup(function() return { result = 1 } end, { state = "stopped" })
    inThread(sim, function()
        local r = db.Query("SELECT 1")
        lu.assertEquals(r.err.code, "unavailable")
        lu.assertEquals(r.err.details.kind, "resource")
        lu.assertFalse(db.IsReady())
    end)
    lu.assertEquals(#calls, 0)
    local sim2, db2 = setup(function() return { throw = "No such export query in resource oxmysql" } end)
    inThread(sim2, function()
        local r = db2.Query("SELECT 1")
        lu.assertEquals(r.err.code, "unavailable")
        lu.assertEquals(r.err.details.kind, "export")
    end)
    local sim3, db3 = setup(function() return { result = 1 } end, { ready = false })
    inThread(sim3, function() lu.assertFalse(db3.IsReady()) end)
end

function TestDatabase.testTimeoutThenLateAnswerIsIgnored()
    local slow = true
    local sim, db, _, notes = setup(function()
        if slow then return { delay = 5000, result = { { late = true } } } end
        return { result = { { ok = true } } }
    end, { timeoutMs = 1000 })
    inThread(sim, function()
        local r = db.Query("SELECT SLEEP(5)")
        lu.assertEquals(r.err.code, "timeout")
        lu.assertEquals(r.err.details.outcome, "unknown")
        slow = false
        lu.assertEquals(db.Query("SELECT 1").data, { { ok = true } })
    end, 8000)
    lu.assertStrContains(noteKeys(notes), "database.timeout")
    lu.assertEquals(db.Stats().inflight, 0)
    lu.assertEquals(db.Stats().timeouts, 1)
end

function TestDatabase.testTransactionsCommitRollbackAndValidation()
    local commit = true
    local sim, db, calls = setup(function(method)
        assert(method == "transaction")
        return { result = commit }
    end)
    inThread(sim, function()
        local ok = db.Transaction({
            { "UPDATE t SET state = ? WHERE id = ? AND version = ?", { "closed", "id1", 3 } },
            { "INSERT INTO o (id, payload) VALUES (?, ?)", { "o1", "{}" } },
        })
        lu.assertTrue(ok.ok)
        lu.assertTrue(ok.data)
        commit = false
        local rolled = db.Transaction({ { "INSERT INTO t (id) VALUES (?)", { "x" } } })
        lu.assertFalse(rolled.ok)
        lu.assertEquals(rolled.err.code, "integration_error")
        lu.assertEquals(rolled.err.details.kind, "transaction")
        local invalid = db.Transaction({ { "UPDATE t SET a = ?", {} } })
        lu.assertEquals(invalid.err.code, "invalid_argument")
        lu.assertEquals(invalid.err.details.statement, 1)
        lu.assertEquals(db.Transaction({}).err.code, "invalid_argument")
    end)
    lu.assertEquals(#calls, 2)
    lu.assertEquals(calls[1].sql[2], { "INSERT INTO o (id, payload) VALUES (?, ?)", { "o1", "{}" } })
end

function TestDatabase.testConcurrentQueriesGetTheirOwnAnswers()
    local sim, db = setup(function(_, _, params)
        -- Svar i omvendt rækkefølge: de første kald venter længst.
        return { delay = (21 - params[1]) * 30, result = { id = params[1] } }
    end)
    local answers = {}
    for i = 1, 20 do
        sim.G.CreateThread(function()
            answers[i] = db.Single("SELECT id FROM t WHERE id = ?", { i })
        end)
    end
    Mock.run(sim, 1500)
    for i = 1, 20 do
        lu.assertTrue(answers[i] and answers[i].ok, tostring(i))
        lu.assertEquals(answers[i].data.id, i)
    end
    lu.assertEquals(db.Stats().inflight, 0)
    lu.assertEquals(db.Stats().calls, 20)
end

-- F8: loggen viser kun sætningstype, tabel og en kort kontrolsum, aldrig den fulde SQL-tekst.
function TestDatabase.testLogsNeverContainFullSql()
    local sim, db, _, notes = setup(function() return { error = "x\nYou have an error in your SQL syntax" } end)
    inThread(sim, function()
        db.Query("SELECT 1; DROP TABLE users")
        db.Query("SELECT name FROM sx_bifrost_units WHERE plate = '" .. SECRET .. "' AND id = ?", { 1, 2 })
        db.Update("UPDATE sx_bifrost_units SET note = 'AB12345' WHERE id = 7")
    end)
    lu.assertEquals(#notes, 3)
    lu.assertStrMatches(notes[1].params.sql, "SELECT #%x%x%x%x%x%x%x%x")
    lu.assertStrMatches(notes[2].params.sql, "SELECT sx_bifrost_units #%x+")
    lu.assertStrMatches(notes[3].params.sql, "UPDATE sx_bifrost_units #%x+")
    for _, n in ipairs(notes) do
        for _, bad in ipairs({ "DROP", SECRET, "AB12345", "WHERE", "note" }) do
            lu.assertNil(n.params.sql:find(bad, 1, true), n.key .. ": " .. bad)
        end
    end
    lu.assertEquals(Oxmysql.describe("  insert into sx_t (a) values (1)"):match("^(%S+ %S+)"), "INSERT sx_t")
end

function TestDatabase.testIdentifierCheck()
    local _, db = setup(function() return {} end)
    lu.assertTrue(db.Identifier("sx_bifrost_units"))
    lu.assertFalse(db.Identifier("users; DROP"))
    lu.assertFalse(db.Identifier("a.b"))
    lu.assertFalse(db.Identifier(nil))
end

return { TestDatabase = TestDatabase }
