-- Tests af migrationsrunneren med en falsk database (fase 1.2). Den rigtige SQL afprøves i CI mod
-- MariaDB 10.11, MariaDB 11.4 og MySQL 8.4 (tools/db/runner-scenarios.lua).
local lu = require("luaunit")
local Migrate = require("packages.bridge.core.server.migrate")
local Sha256 = require("packages.bridge.core.server.sha256")
local Sql = require("packages.bridge.core.server.sqlparse")
local Fake = require("packages.test-kit.fakestore")

local function readFile(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("a")
    f:close()
    return text
end

local PRODUCTS = {
    ["sx-bifrost"] = "sx_bifrost_",
    ["sx-anpg"] = "sx_anpg_",
}

local function product(name)
    local dir = "resources/" .. name .. "/sql/migrations/"
    local manifest = dofile(dir .. "manifest.lua")
    local files = {}
    for _, m in ipairs(manifest.migrations) do files[m.file] = readFile(dir .. m.file) end
    return manifest, files
end

local function run(fake, manifest, files, extra)
    local log = {}
    local opts = {
        store = fake, prefix = fake.prefix, manifest = manifest,
        read = function(file) return files[file] end,
        holder = "test", owner = extra and extra.owner or ("a"):rep(32),
        clock = function() return fake.now end,
        sleep = function(ms) fake.now = fake.now + ms end,
        notify = function(level, key, params) log[#log + 1] = { level = level, key = key, params = params } end,
        lockTimeoutMs = 10000,
    }
    for k, v in pairs(extra or {}) do opts[k] = v end
    local ok, result = Migrate.run(opts)
    return ok, result, log
end

local function keys(log)
    local out = {}
    for _, e in ipairs(log) do out[#out + 1] = e.key end
    return table.concat(out, " ")
end

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-- Kører alle sætninger direkte (som da tabellerne blev oprettet manuelt på testserveren i fase 0.8).
local function createManually(fake, text)
    for _, stmt in ipairs(assert(Sql.split(text))) do fake:exec(stmt.sql) end
    fake.executed = {}
end

local TestMigrate = {}

function TestMigrate.testEmptyDatabaseBothProducts()
    for name, prefix in pairs(PRODUCTS) do
        local manifest, files = product(name)
        local fake = Fake.new(prefix)
        local ok, result, log = run(fake, manifest, files)
        lu.assertTrue(ok, name .. ": " .. tostring(result.key))
        lu.assertEquals(result.from, 0)
        lu.assertEquals(result.to, #manifest.migrations)
        lu.assertEquals(result.adopted, {})
        lu.assertEquals(fake.rows[1].checksum, Sha256.migration(files["0001_init.sql"]))
        lu.assertIsNil(fake.lock, "låsen frigives")
        lu.assertStrContains(keys(log), "migrate.applied")
        lu.assertNil(keys(log):find("warning", 1, true), keys(log))
        for tname in pairs(fake.tables) do lu.assertEquals(tname:sub(1, #prefix), prefix) end
    end
end

function TestMigrate.testSecondRunIsNoOp()
    local manifest, files = product("sx-bifrost")
    local fake = Fake.new("sx_bifrost_")
    lu.assertTrue((run(fake, manifest, files)))
    fake.executed = {}
    local ok, result = run(fake, manifest, files)
    lu.assertTrue(ok)
    lu.assertEquals(result.applied, {})
    lu.assertEquals(result.from, 2, "migration 2 (fase 1.9b) er også kørt")
    lu.assertEquals(#fake.executed, 2, "kun låsetabel og migrationstabel (IF NOT EXISTS)")
end

function TestMigrate.testAdoptsManuallyCreatedTablesAfterCheckingStructure()
    local manifest, files = product("sx-bifrost")
    local fake = Fake.new("sx_bifrost_")
    createManually(fake, files["0001_init.sql"])
    local before = count(fake.tables)
    local ok, result, log = run(fake, manifest, files)
    lu.assertTrue(ok, tostring(result.key))
    lu.assertEquals(#result.adopted, before - 1, "alle tabeller undtagen migrationstabellen")
    lu.assertEquals(fake.rows[1].version, 1)
    lu.assertStrContains(keys(log), "migrate.adopted")
end

function TestMigrate.testWrongExistingStructureStopsBeforeAnyChange()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    createManually(fake, files["0001_init.sql"])
    fake.tables.sx_anpg_hotlists.columns.name.length = 32
    fake.tables.sx_anpg_reads = nil -- en manglende tabel må ikke oprettes, når en anden er forkert
    local ok, result, log = run(fake, manifest, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.structure_before")
    lu.assertStrContains(keys(log), "migrate.issue.column_length")
    lu.assertIsNil(fake.tables.sx_anpg_reads, "intet er kørt")
    lu.assertEquals(fake.rows, {})
    lu.assertIsNil(fake.lock)
end

function TestMigrate.testExtraColumnIsOnlyAWarning()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    createManually(fake, files["0001_init.sql"])
    fake.tables.sx_anpg_hotlists.columns.customer_note = { type = "text", nullable = true }
    local ok, _, log = run(fake, manifest, files)
    lu.assertTrue(ok)
    lu.assertStrContains(keys(log), "migrate.warning.extra_column")
end

function TestMigrate.testChangedChecksumNewerDatabaseAndGap()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    lu.assertTrue((run(fake, manifest, files)))
    local original = fake.rows[1].checksum
    fake.rows[1].checksum = ("0"):rep(64)
    local ok, result = run(fake, manifest, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.checksum")
    lu.assertEquals(result.params.version, 1)

    fake.rows[1].checksum = original
    fake.rows[2] = { version = 2, name = "future", checksum = ("1"):rep(64) }
    ok, result = run(fake, manifest, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.db_newer")
    lu.assertEquals(result.params.db, 2)
    lu.assertEquals(result.params.resource, 1)

    local m2 = { prefix = "sx_anpg_", migrations = { manifest.migrations[1],
        { version = 2, name = "two", file = "0002_two.sql" },
        { version = 3, name = "three", file = "0003_three.sql" } } }
    files["0002_two.sql"] = "INSERT IGNORE INTO sx_anpg_hotlists (hotlist_id) VALUES ('x');"
    files["0003_three.sql"] = files["0002_two.sql"]
    fake.rows[2] = nil
    fake.rows[3] = { version = 3, name = "three", checksum = Sha256.migration(files["0003_three.sql"]) }
    ok, result = run(fake, m2, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.gap")
    lu.assertEquals(result.params.version, 2)
end

local GUARDED = [[
-- sx:only-if missing-column sx_anpg_hotlists colour
ALTER TABLE sx_anpg_hotlists ADD COLUMN colour VARCHAR(16) NULL;
-- sx:only-if missing-index sx_anpg_hotlists ix_hotlists_colour
CREATE INDEX ix_hotlists_colour ON sx_anpg_hotlists (colour);
INSERT IGNORE INTO sx_anpg_hotlists (hotlist_id, name) VALUES ('01J0000000000000000000000A', 'x');
]]

function TestMigrate.testInterruptedMigrationIsSafeToRerun()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    lu.assertTrue((run(fake, manifest, files)))
    local m2 = { prefix = "sx_anpg_", migrations = { manifest.migrations[1],
        { version = 2, name = "colour", file = "0002_colour.sql" } } }
    files["0002_colour.sql"] = GUARDED
    -- Afbrudt: kolonnen er tilføjet, indekset fejler (som et nedbrud midt i migrationen).
    fake.failAt = function(sql) if sql:find("CREATE INDEX", 1, true) then return "Lost connection" end end
    local ok, result = run(fake, m2, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.statement_failed")
    lu.assertEquals(result.params.statement, 2)
    lu.assertEquals(result.params.line, 4)
    lu.assertStrContains(result.params.error, "Lost connection")
    lu.assertIsNil(fake.rows[2], "ikke registreret")
    lu.assertNotNil(fake.tables.sx_anpg_hotlists.columns.colour, "kolonnen blev tilføjet (DDL committer)")
    lu.assertIsNil(fake.lock)

    fake.failAt = nil
    local log
    ok, result, log = run(fake, m2, files)
    lu.assertTrue(ok, tostring(result.key))
    lu.assertEquals(result.applied, { 2 })
    lu.assertStrContains(keys(log), "migrate.skipped", "ALTER springes over, fordi kolonnen findes")
    lu.assertEquals(fake.rows[2].name, "colour")
end

function TestMigrate.testStaleLockFromCrashedRunIsTakenOver()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    fake.lock = { owner = ("b"):rep(32), holder = "sx-anpg/crashed", version = 1, statement = 4, expires = -1 }
    local ok, _, log = run(fake, manifest, files)
    lu.assertTrue(ok)
    lu.assertEquals(log[1].key, "migrate.stale_lock")
    lu.assertEquals(log[1].params.statement, 4)
end

-- F7: en udløbet lås fra en version, der allerede er registreret, betyder ikke, at noget køres igen.
function TestMigrate.testStaleLockMessageFollowsWhatActuallyHappens()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    lu.assertTrue((run(fake, manifest, files)))
    fake.lock = { owner = ("b"):rep(32), holder = "sx-anpg/crashed", version = 1, statement = 3, expires = -1 }
    local ok, result, log = run(fake, manifest, files)
    lu.assertTrue(ok)
    lu.assertEquals(result.applied, {})
    lu.assertEquals(log[1].key, "migrate.stale_lock_done")
    fake.lock = { owner = ("b"):rep(32), holder = "sx-anpg/crashed", expires = -1 }
    ok, result, log = run(fake, manifest, files)
    lu.assertTrue(ok)
    lu.assertEquals(result.applied, {})
    lu.assertEquals(log[1].key, "migrate.stale_lock_empty")
end

-- F6: fejlen bærer den registrerede version.
function TestMigrate.testFailureCarriesRegisteredVersion()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    lu.assertTrue((run(fake, manifest, files)))
    fake.rows[1].checksum = ("0"):rep(64)
    local ok, result = run(fake, manifest, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.registered, 1)
    local fresh = Fake.new("sx_anpg_")
    fresh.lock = { owner = ("b"):rep(32), holder = "x", expires = 10 ^ 9 }
    ok, result = run(fresh, manifest, files)
    lu.assertFalse(ok)
    lu.assertIsNil(result.registered, "låsen blev aldrig taget, så versionen er ukendt")
end

function TestMigrate.testActiveLockMakesRunnerWaitThenGiveUp()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    fake.lock = { owner = ("b"):rep(32), holder = "other-server", expires = 10 ^ 9 }
    local ok, result, log = run(fake, manifest, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.lock_timeout")
    lu.assertEquals(result.params.holder, "other-server")
    lu.assertStrContains(keys(log), "migrate.waiting_lock")
    lu.assertEquals(fake.lock.holder, "other-server", "den andens lås røres ikke")
    lu.assertEquals(fake.rows, {})
end

function TestMigrate.testLockReleasedByOtherWhileWaiting()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    fake.lock = { owner = ("b"):rep(32), holder = "other-server", expires = 3000 }
    local ok, result = run(fake, manifest, files)
    lu.assertTrue(ok, tostring(result.key))
end

function TestMigrate.testLostLockStopsBeforeRegistering()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    local renew = fake.renew
    local calls = 0
    rawset(fake, "renew", function(self, ...)
        calls = calls + 1
        if calls == 3 then self.lock.owner = ("c"):rep(32) end
        return renew(self, ...)
    end)
    local ok, result = run(fake, manifest, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.lock_lost")
    lu.assertEquals(fake.rows, {})
end

function TestMigrate.testRefusedStatementsAreNeverRun()
    local manifest, files = product("sx-anpg")
    local cases = {
        { "DROP TABLE sx_anpg_reads;", "reason.statement" },
        { "ALTER TABLE users ADD COLUMN x INT;", "reason.foreign_table" },
        { "-- sx:only-if missing-column sx_anpg_reads x\nALTER TABLE sx_anpg_reads DROP COLUMN plate;",
            "reason.destructive" },
        { "ALTER TABLE sx_anpg_reads ADD COLUMN x INT NULL;", "reason.not_idempotent" },
        { "INSERT INTO sx_anpg_reads (read_id) VALUES (?);", "reason.placeholder" },
        { "DELETE FROM sx_anpg_reads;", "reason.statement" },
        { "TRUNCATE sx_anpg_reads;", "reason.statement" },
        { "CREATE TABLE IF NOT EXISTS sx_anpg_x (id INT NOT NULL, owner VARCHAR(60), PRIMARY KEY (id),"
            .. " CONSTRAINT fk_x FOREIGN KEY (owner) REFERENCES users (identifier));", "reason.foreign_reference" },
        { "/*!50000 CREATE TABLE sx_anpg_y (id INT) */;", "reason.executable_comment" },
        { "UPDATE owned_vehicles SET plate = 'X';", "reason.foreign_table" },
    }
    for _, case in ipairs(cases) do
        local fake = Fake.new("sx_anpg_")
        local m2 = { prefix = "sx_anpg_", migrations = { manifest.migrations[1],
            { version = 2, name = "bad", file = "0002_bad.sql" } } }
        files["0002_bad.sql"] = case[1]
        local ok, result = run(fake, m2, files)
        lu.assertFalse(ok, case[1])
        lu.assertEquals(result.key, "migrate.refused", case[1])
        lu.assertEquals(result.params.reason, case[2], case[1])
        lu.assertEquals(fake.executed, {}, "intet køres, heller ikke migration 1: " .. case[1])
    end
end

function TestMigrate.testInvalidManifestAndMissingFile()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    local ok, result = run(fake, { prefix = "sx_bifrost_", migrations = manifest.migrations }, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.manifest")
    local wrong = { prefix = "sx_anpg_", migrations = { { version = 2, name = "init", file = "0002_init.sql" } } }
    ok, result = run(fake, wrong, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.manifest")
    ok, result = run(fake, manifest, {})
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.file_missing")
end

function TestMigrate.testUnexpectedDatabaseErrorReleasesLock()
    local manifest, files = product("sx-anpg")
    local fake = Fake.new("sx_anpg_")
    rawset(fake, "applied", function() error("Table 'sx_anpg_schema_migrations' is marked as crashed", 0) end)
    local ok, result = run(fake, manifest, files)
    lu.assertFalse(ok)
    lu.assertEquals(result.key, "migrate.db_error")
    lu.assertStrContains(result.params.error, "crashed")
    lu.assertIsNil(fake.lock)
end

local TestSqlParse = {}

function TestSqlParse.testSplitHandlesQuotesCommentsAndLines()
    local text = "-- a; b\nCREATE TABLE IF NOT EXISTS sx_a_t (\n  x VARCHAR(8) DEFAULT 'a;b', -- c;\n"
        .. "  y TEXT /* d; */ NULL, PRIMARY KEY (x)\n);\n\n# e;\nINSERT IGNORE INTO sx_a_t (x) VALUES ('it''s;');"
    local st = assert(Sql.split(text))
    lu.assertEquals(#st, 2)
    lu.assertEquals(st[1].line, 2)
    lu.assertEquals(st[2].line, 8)
    lu.assertStrContains(st[1].sql, "'a;b'")
    lu.assertNil(st[1].sql:find("c;", 1, true), "kommentarer fjernes")
    lu.assertStrContains(st[2].sql, "'it''s;'")
end

function TestSqlParse.testRealMigrationsAreAllowedAndParsed()
    for name, prefix in pairs(PRODUCTS) do
        local manifest, files = product(name)
        for _, m in ipairs(manifest.migrations) do
            local st = assert(Sql.split(files[m.file]))
            for _, stmt in ipairs(st) do
                local info, code, detail = Sql.check(stmt, prefix)
                lu.assertNotNil(info, ("%s:%d %s %s"):format(m.file, stmt.line, tostring(code), tostring(detail)))
            end
        end
    end
end

function TestSqlParse.testColumnParsing()
    local c = Sql.column("g", "ENUM('a','b''c') NOT NULL DEFAULT 'a'")
    lu.assertEquals(c.enum, { "a", "b'c" })
    lu.assertFalse(c.nullable)
    c = Sql.column("u", "CHAR(26) CHARACTER SET ascii COLLATE ascii_bin NOT NULL")
    lu.assertEquals({ c.type, c.length, c.collation }, { "char", 26, "ascii_bin" })
    c = Sql.column("v", "VARCHAR(64) GENERATED ALWAYS AS (IF(state <> 'left', char_id, NULL)) STORED")
    lu.assertTrue(c.generated)
    c = Sql.column("n", "BIGINT UNSIGNED NULL")
    lu.assertEquals({ c.type, c.unsigned, c.nullable }, { "bigint", true, true })
    lu.assertEquals(Sql.column("b", "TINYINT(1) NOT NULL DEFAULT 0").unsigned, false)
end

return { TestMigrate = TestMigrate, TestSqlParse = TestSqlParse }
