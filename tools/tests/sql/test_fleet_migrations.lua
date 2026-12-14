-- Statiske tests af SQL-konventionerne i sx-fleets migrationer (ADR-0037 i sx-police). Overtaget fra
-- packages/test-kit/tests/sql/test_migrations.lua (sx-police 0049c45) og afgrænset til sx-fleet.
-- Den egentlige afprøvning sker i CI mod MariaDB 10.11, MariaDB 11.4 og MySQL 8.4.
local lu = require("luaunit")
local Sql = require("packages.test-kit.sql")

local PRODUCTS = { "sx-fleet" }

local function each(fn)
    for _, product in ipairs(PRODUCTS) do
        local dir = "resources/" .. product .. "/sql/migrations/"
        local manifest = dofile(dir .. "manifest.lua")
        for _, m in ipairs(manifest.migrations) do
            local _, tables = Sql.parseFile(dir .. m.file)
            fn(product, manifest, m, tables)
        end
    end
end

-- ULID: CHAR(26) ascii_bin. VARCHAR(26) ascii_bin er tilladt for kolonner, som en genereret kolonne bygger på
-- (MariaDB tillader ikke CHAR i genererede kolonner, sx_fleet_issues.vehicle_uid).
local function isUlid(def)
    return def:find("^CHAR%(26%) CHARACTER SET ascii COLLATE ascii_bin") ~= nil
        or def:find("^VARCHAR%(26%) CHARACTER SET ascii COLLATE ascii_bin") ~= nil
end

local TestMigrations = {}

function TestMigrations.testManifestsAreOrdered()
    for _, product in ipairs(PRODUCTS) do
        local manifest = dofile("resources/" .. product .. "/sql/migrations/manifest.lua")
        lu.assertIsString(manifest.prefix)
        for i, m in ipairs(manifest.migrations) do
            lu.assertEquals(m.version, i, product .. ": versioner skal være 1, 2, 3 …")
            lu.assertEquals(m.file, string.format("%04d_%s.sql", m.version, m.name), product)
        end
    end
end

function TestMigrations.testTablesFollowConventions()
    local count = 0
    each(function(product, manifest, m, tables)
        for name, t in pairs(tables) do
            count = count + 1
            local where = product .. "/" .. m.file .. "/" .. name .. ": "
            lu.assertEquals(name:sub(1, #manifest.prefix), manifest.prefix, where .. "præfiks")
            lu.assertTrue(t.ifNotExists, where .. "CREATE TABLE IF NOT EXISTS (idempotent)")
            lu.assertNotNil(t.primaryKey, where .. "primærnøgle")
            lu.assertStrContains(t.options, "ENGINE=InnoDB", false, where .. "InnoDB")
            lu.assertStrContains(t.options, "CHARSET=utf8mb4", false, where .. "utf8mb4")
        end
    end)
    lu.assertTrue(count >= 8)
end

function TestMigrations.testIdsAndTimestamps()
    each(function(product, _, m, tables)
        for name, t in pairs(tables) do
            for cname, c in pairs(t.columns) do
                local where = product .. "/" .. m.file .. "/" .. name .. "." .. cname .. ": "
                if cname:match("_uid$") or cname == "unit_id" or cname == "task_id" or cname == "emergency_id"
                    or cname == "session_id" or cname == "note_id" or cname == "hotlist_id" or cname == "entry_id"
                    or cname == "read_id" or cname == "operation_id" then
                    lu.assertTrue(isUlid(c.def), where .. "ULID skal være CHAR(26) ascii_bin")
                end
                if cname:match("_at$") then
                    lu.assertStrContains(c.def, "BIGINT UNSIGNED", false, where .. "tidspunkt i ms (BIGINT UNSIGNED)")
                end
            end
        end
    end)
end

function TestMigrations.testPlatesAreNeverUniqueOrKeys()
    each(function(product, _, m, tables)
        for name, t in pairs(tables) do
            local where = product .. "/" .. m.file .. "/" .. name .. ": "
            lu.assertNil((t.primaryKey or ""):find("plate"), where .. "plade i primærnøgle")
            for kname, cols in pairs(t.uniques) do
                lu.assertNil(cols:find("plate"), where .. kname .. ": plade i unik nøgle")
            end
        end
    end)
end

function TestMigrations.testNoPersonalDataColumns()
    -- Persondata fra registre kopieres ikke (rapport 6.8). Kun karakter-id'er og vores egne data.
    local forbidden = { "first_name", "last_name", "firstname", "lastname", "dob", "birth", "owner_name",
        "license", "phone", "address_owner" }
    each(function(product, _, _, tables)
        for name, t in pairs(tables) do
            for cname in pairs(t.columns) do
                for _, f in ipairs(forbidden) do
                    lu.assertNil(cname:find(f, 1, true), product .. "/" .. name .. "." .. cname .. ": persondata")
                end
            end
        end
    end)
end

function TestMigrations.testForeignKeysPointToOwnProduct()
    each(function(product, manifest, _, tables)
        for name, t in pairs(tables) do
            for fk, def in pairs(t.foreignKeys) do
                lu.assertEquals(def.refTable:sub(1, #manifest.prefix), manifest.prefix,
                    product .. "/" .. name .. "." .. fk .. ": fremmednøgle til et andet produkt")
                lu.assertNotNil(tables[def.refTable], product .. "/" .. name .. "." .. fk .. ": ukendt tabel")
            end
        end
    end)
end

function TestMigrations.testNoCascadingDeletes()
    -- Rækker lukkes i stedet for at blive slettet. Fremmednøgler bruger standard (RESTRICT).
    for _, product in ipairs(PRODUCTS) do
        local dir = "resources/" .. product .. "/sql/migrations/"
        for _, m in ipairs(dofile(dir .. "manifest.lua").migrations) do
            local f = assert(io.open(dir .. m.file, "r"))
            local text = f:read("a"):upper()
            f:close()
            lu.assertNil(text:find("ON DELETE", 1, true), product .. "/" .. m.file .. ": ON DELETE")
            lu.assertNil(text:find("DROP ", 1, true), product .. "/" .. m.file .. ": DROP")
        end
    end
end

local function readMigrations(product)
    local dir = "resources/" .. product .. "/sql/migrations/"
    local out = {}
    for _, m in ipairs(dofile(dir .. "manifest.lua").migrations) do
        local f = assert(io.open(dir .. m.file, "r"))
        out[#out + 1] = { file = m.file, text = f:read("a"):gsub("%-%-[^\n]*", "") }
        f:close()
    end
    return out
end

function TestMigrations.testMigrationsOnlyTouchOwnTables()
    -- Kundens framework-, MDT- og øvrige tabeller må aldrig ændres (fase 0.5).
    local verbs = { "CREATE TABLE IF NOT EXISTS", "CREATE TABLE", "ALTER TABLE", "DROP TABLE", "TRUNCATE TABLE",
        "RENAME TABLE", "INSERT INTO", "REPLACE INTO", "UPDATE", "DELETE FROM", "REFERENCES", "CREATE INDEX" }
    for _, product in ipairs(PRODUCTS) do
        local prefix = dofile("resources/" .. product .. "/sql/migrations/manifest.lua").prefix
        for _, m in ipairs(readMigrations(product)) do
            local upper = m.text:upper()
            for _, verb in ipairs(verbs) do
                local pos = 1
                while true do
                    local s, e = upper:find(verb .. "%s+", pos)
                    if not s then break end
                    local name = m.text:sub(e + 1):match("^`?([%w_]+)")
                    if verb ~= "CREATE TABLE" or name:upper() ~= "IF" then
                        lu.assertEquals(name:sub(1, #prefix), prefix,
                            product .. "/" .. m.file .. ": " .. verb .. " " .. tostring(name))
                    end
                    pos = e + 1
                end
            end
        end
    end
end

return { TestFleetMigrationsSql = TestMigrations }
