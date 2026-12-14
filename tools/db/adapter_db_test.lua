-- Database-adapteren (fase 1.3) mod en rigtig database: MariaDB 10.11, MariaDB 11.4 og MySQL 8.4 i CI.
-- Køres af tools/db/verify-adapter.sh med packages/test-kit/run.lua. Adapteren taler med oxmysql-lignende
-- exports oven på mysql-klienten (packages/test-kit/oxmysqlcli.lua). Bruger kun databasen i SX_ADAPTER_DB med
-- testtabellen sx_test_adapter og en kopi af kundens tabel users, som kontrolleres for ændringer.
local lu = require("luaunit")
local Oxmysql = require("packages.bridge.adapters.database.oxmysql")
local Shim = require("packages.test-kit.oxmysqlcli")
local Cli = require("packages.test-kit.mysqlcli")

local DB = assert(os.getenv("SX_ADAPTER_DB"), "SX_ADAPTER_DB mangler")
local cli = Cli.new(DB)

-- Promise/Await og SetTimeout uden FiveM: oxmysqlcli svarer med det samme.
local promise = {
    new = function()
        local p = {}
        function p.resolve(self, v) self.value = v end
        return p
    end,
}
local Citizen = { Await = function(p) return p.value end }

local function adapter(env)
    local notes = {}
    local db = Oxmysql.new({
        exports = { oxmysql = Shim.new(DB, env) }, promise = promise, Citizen = Citizen,
        SetTimeout = function() end, GetResourceState = function() return "started" end, resource = "sx-ci",
        notify = function(level, key, params) notes[#notes + 1] = { level = level, key = key, params = params } end,
    })
    return db, notes
end

local function usersChecksum()
    return cli.raw("CHECKSUM TABLE users")[1].Checksum
end

local TestAdapterDb = {}

function TestAdapterDb.setUp()
    cli.raw("DROP TABLE IF EXISTS sx_test_adapter")
    cli.raw([[CREATE TABLE sx_test_adapter (
        id INT UNSIGNED NOT NULL AUTO_INCREMENT,
        plate VARCHAR(16) NOT NULL,
        note TEXT NULL,
        version INT UNSIGNED NOT NULL DEFAULT 0,
        PRIMARY KEY (id),
        UNIQUE KEY uq_test_plate (plate),
        CONSTRAINT ck_test_plate CHECK (plate <> '')
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
end

function TestAdapterDb.testCrudAndEmptyResults()
    local db = adapter()
    local ins = db.Insert("INSERT INTO sx_test_adapter (plate, note) VALUES (?, ?)", { "AB12345", "første" })
    lu.assertTrue(ins.ok, ins.err and ins.err.message)
    lu.assertEquals(ins.data, 1)
    lu.assertEquals(db.Insert("INSERT INTO sx_test_adapter (plate) VALUES (?)", { "CD67890" }).data, 2)
    lu.assertEquals(#db.Query("SELECT id FROM sx_test_adapter ORDER BY id").data, 2)
    lu.assertEquals(db.Single("SELECT note FROM sx_test_adapter WHERE plate = ?", { "AB12345" }).data.note, "første")
    lu.assertEquals(tonumber(db.Scalar("SELECT COUNT(*) FROM sx_test_adapter").data), 2)
    lu.assertEquals(db.Update("UPDATE sx_test_adapter SET note = ? WHERE id = ?", { "anden", 1 }).data, 1)
    lu.assertEquals(db.Update("UPDATE sx_test_adapter SET note = ? WHERE id = ?", { "x", 999 }).data, 0)
    local empty = db.Query("SELECT id FROM sx_test_adapter WHERE plate = ?", { "FINDES-IKKE" })
    lu.assertTrue(empty.ok)
    lu.assertEquals(#empty.data, 0)
    lu.assertTrue(db.Single("SELECT id FROM sx_test_adapter WHERE id = ?", { 999 }).ok)
    lu.assertIsNil(db.Single("SELECT id FROM sx_test_adapter WHERE id = ?", { 999 }).data)
    lu.assertIsNil(db.Scalar("SELECT id FROM sx_test_adapter WHERE id = ?", { 999 }).data)
end

function TestAdapterDb.testInjectionAttemptsAreStoredAsPlainValues()
    local db = adapter()
    local before = usersChecksum()
    local values = {
        "x'); DROP TABLE users; --",
        "' OR '1'='1",
        "\\'; DELETE FROM users; #",
        "Æblegrød Ø å 🚓 \"citat\" ; -- /* */",
    }
    for i, v in ipairs(values) do
        lu.assertTrue(db.Insert("INSERT INTO sx_test_adapter (plate, note) VALUES (?, ?)", { "P" .. i, v }).ok, v)
        lu.assertEquals(db.Single("SELECT note FROM sx_test_adapter WHERE plate = ?", { "P" .. i }).data.note, v)
        lu.assertEquals(#db.Query("SELECT id FROM sx_test_adapter WHERE note = ?", { v }).data, 1, v)
    end
    lu.assertEquals(#db.Query("SELECT id FROM sx_test_adapter WHERE plate = ?", { "' OR '1'='1" }).data, 0)
    lu.assertEquals(usersChecksum(), before, "users er uændret")
end

function TestAdapterDb.testNullViaHoles()
    local db = adapter()
    lu.assertTrue(db.Insert("INSERT INTO sx_test_adapter (plate, note) VALUES (?, ?)", table.pack("N1", nil)).ok)
    lu.assertTrue(db.Update("UPDATE sx_test_adapter SET note = ? WHERE plate = ?", { nil, "N1" }).ok)
    lu.assertEquals(tonumber(db.Scalar("SELECT COUNT(*) FROM sx_test_adapter WHERE note IS NULL").data), 1)
end

function TestAdapterDb.testDatabaseErrors()
    local db = adapter()
    lu.assertTrue(db.Insert("INSERT INTO sx_test_adapter (plate) VALUES (?)", { "DUP1" }).ok)
    local dup = db.Insert("INSERT INTO sx_test_adapter (plate) VALUES (?)", { "DUP1" })
    lu.assertEquals(dup.err.code, "conflict")
    lu.assertNil(dup.err.message:find("DUP1", 1, true), "værdien står ikke i fejlteksten")
    local check = db.Insert("INSERT INTO sx_test_adapter (plate) VALUES (?)", { "" })
    lu.assertEquals(check.err.code, "integration_error")
    lu.assertEquals(check.err.details.kind, "constraint")
    local syntax = db.Query("SELEC * FROM sx_test_adapter")
    lu.assertEquals(syntax.err.code, "integration_error")
    lu.assertStrContains(syntax.err.message, "SQL syntax")
    local missing = db.Query("SELECT * FROM sx_test_findes_ikke")
    lu.assertEquals(missing.err.code, "integration_error")
end

function TestAdapterDb.testTransactionCommitAndRollback()
    local db = adapter()
    local ok = db.Transaction({
        { "INSERT INTO sx_test_adapter (plate) VALUES (?)", { "T1" } },
        { "INSERT INTO sx_test_adapter (plate) VALUES (?)", { "T2" } },
    })
    lu.assertTrue(ok.ok)
    lu.assertEquals(tonumber(db.Scalar("SELECT COUNT(*) FROM sx_test_adapter").data), 2)
    local failed = db.Transaction({
        { "INSERT INTO sx_test_adapter (plate) VALUES (?)", { "T3" } },
        { "UPDATE sx_test_adapter SET note = ? WHERE plate = ?", { "ændret", "T1" } },
        { "INSERT INTO sx_test_adapter (plate) VALUES (?)", { "T2" } }, -- dublet: hele transaktionen rulles tilbage
    })
    lu.assertFalse(failed.ok)
    lu.assertEquals(failed.err.details.kind, "transaction")
    lu.assertEquals(tonumber(db.Scalar("SELECT COUNT(*) FROM sx_test_adapter").data), 2, "T3 er ikke gemt")
    lu.assertIsNil(db.Single("SELECT note FROM sx_test_adapter WHERE plate = ?", { "T1" }).data.note,
        "opdateringen er rullet tilbage")
end

function TestAdapterDb.testOptimisticLockingWithAffectedRows()
    local db = adapter()
    db.Insert("INSERT INTO sx_test_adapter (plate) VALUES (?)", { "V1" })
    local sql = "UPDATE sx_test_adapter SET note = ?, version = version + 1 WHERE plate = ? AND version = ?"
    lu.assertEquals(db.Update(sql, { "a", "V1", 0 }).data, 1, "første vinder")
    lu.assertEquals(db.Update(sql, { "b", "V1", 0 }).data, 0, "anden er forældet (stale)")
end

function TestAdapterDb.testUnavailableDatabase()
    local db, notes = adapter({ DB_PORT = "3399" })
    local r = db.Scalar("SELECT 1")
    lu.assertFalse(r.ok)
    lu.assertEquals(r.err.code, "unavailable")
    lu.assertTrue(r.err.retryable)
    lu.assertEquals(notes[1].key, "database.unavailable")
    lu.assertFalse(db.IsReady())
end

function TestAdapterDb.testInvalidCallsDoNotReachTheDatabase()
    local db = adapter()
    local before = usersChecksum()
    lu.assertEquals(db.Query("SELECT 1; DROP TABLE users").err.code, "invalid_argument")
    lu.assertEquals(db.Query("SELECT * FROM sx_test_adapter WHERE id = ? AND plate = ?", { 1 }).err.code,
        "invalid_argument")
    lu.assertEquals(usersChecksum(), before)
end

return { TestAdapterDb = TestAdapterDb }
