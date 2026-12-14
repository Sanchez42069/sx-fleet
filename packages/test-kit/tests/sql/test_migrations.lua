-- Statiske tests af SQL-konventionerne i alle produkters migrationer (ADR-0037).
-- Den egentlige afprøvning sker i CI mod MariaDB 10.11, MariaDB 11.4 og MySQL 8.4.
local lu = require("luaunit")
local Sql = require("packages.test-kit.sql")

local PRODUCTS = { "sx-bifrost", "sx-anpg" }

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

local function isUlid(def)
    return def:find("^CHAR%(26%) CHARACTER SET ascii COLLATE ascii_bin") ~= nil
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
    lu.assertTrue(count >= 20)
end

function TestMigrations.testIdsAndTimestamps()
    each(function(product, _, m, tables)
        for name, t in pairs(tables) do
            for cname, c in pairs(t.columns) do
                local where = product .. "/" .. m.file .. "/" .. name .. "." .. cname .. ": "
                if cname:match("_uid$") or cname == "unit_id" or cname == "task_id" or cname == "emergency_id"
                    or cname == "session_id" or cname == "note_id" or cname == "hotlist_id" or cname == "entry_id"
                    or cname == "read_id" then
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
                -- Undtagelse: højst én aktiv post pr. plade på samme hotliste (ikke en global nøgle).
                if kname ~= "uq_entries_active" then
                    lu.assertNil(cols:find("plate"), where .. kname .. ": plade i unik nøgle")
                end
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

function TestMigrations.testAnpgIsIndependentOfBifrost()
    for _, m in ipairs(readMigrations("sx-anpg")) do
        lu.assertNil(m.text:find("sx_bifrost_", 1, true), "sx-anpg/" .. m.file .. " refererer til sx-bifrost")
    end
end

function TestMigrations.testDeferredDecisionsAreNotLockedInSchema()
    local _, t = Sql.parseFile("resources/sx-bifrost/sql/migrations/0001_init.sql")
    local units = t.sx_bifrost_units
    lu.assertFalse(units.columns.callsign.notNull, "kaldenavn skal kunne mangle (U1)")
    lu.assertFalse(units.columns.radio_id.notNull, "radio-ID skal kunne mangle (U2)")
    for kname, cols in pairs(units.uniques) do
        lu.assertNil(cols:find("callsign"), kname .. ": kaldenavn må ikke være unikt i databasen (U1)")
        lu.assertNil(cols:find("radio_id"), kname .. ": radio-ID må ikke være unikt i databasen (U2)")
    end
    lu.assertEquals(units.columns.source.enum, { "auto", "manual", "external" })
end

function TestMigrations.testLookupSessionFollowsDevice()
    -- ADR-0041: højst én aktiv session pr. enhed, ingen regel pr. karakter, valgfrit udløb.
    local _, t = Sql.parseFile("resources/sx-bifrost/sql/migrations/0001_init.sql")
    local s = t.sx_bifrost_lookup_sessions
    local active = t.sx_bifrost_lookup_active
    lu.assertNotNil(active, "sx_bifrost_lookup_active håndhæver én aktiv session pr. enhed")
    lu.assertEquals(active.primaryKey, "vehicle_uid")
    lu.assertEquals(active.uniques.uq_lookup_active_session, "session_id")
    lu.assertNil(active.columns.char_id, "ingen regel pr. karakter")
    for kname, cols in pairs(s.uniques) do
        lu.assertNil(cols:find("char_id"), kname .. ": en betjent må være logget ind på flere enheder")
    end
    for cname, c in pairs(s.columns) do
        -- MariaDB afviser genererede kolonner, der læser en CHAR-kolonne (fx et ULID).
        lu.assertFalse(c.generated, cname .. ": brug relationstabellen, ikke en genereret kolonne")
    end
    lu.assertFalse(s.columns.expires_at.notNull, "udløb er slået fra som standard (NULL)")
    lu.assertFalse(s.columns.vehicle_uid.notNull, "midlertidige køretøjer har ingen vehicle_uid")
    lu.assertTrue(s.columns.session_char_id.notNull, "sessionens ejer (session_char_id) skal altid kendes")
    lu.assertNil(s.columns.char_id, "tvetydigt: brug session_char_id som i opslagsloggen")
    lu.assertNotNil(s.columns.ended_by_char_id, "hvem loggede ud eller tilbagekaldte")
    local reasons = {}
    for _, r in ipairs(s.columns.end_reason.enum) do reasons[r] = true end
    lu.assertTrue(reasons.power_off, "slukning af Bifrost afslutter sessionen")
    lu.assertTrue(reasons.vehicle_removed, "faktisk fjernelse afslutter sessionen")
    lu.assertTrue(reasons.vehicle_destroyed, "ødelæggelse er en selvstændig, konfigurerbar årsag")
    lu.assertNil(reasons.disconnect, "disconnect afslutter ikke sessionen")
end

function TestMigrations.testLookupLogRecordsOwnerAndActor()
    -- Revisionssporet viser både, hvem der loggede ind, og hvem der faktisk slog op. Ingen resultater.
    local _, t = Sql.parseFile("resources/sx-bifrost/sql/migrations/0001_init.sql")
    local log = t.sx_bifrost_lookup_log
    lu.assertTrue(log.columns.session_char_id.notNull)
    lu.assertTrue(log.columns.actor_char_id.notNull)
    lu.assertNil(log.columns.char_id, "tvetydigt: brug session_char_id og actor_char_id")
    lu.assertNotNil(log.keys.ix_lookup_actor)
    lu.assertNotNil(log.keys.ix_lookup_session_char)
    for cname in pairs(log.columns) do
        lu.assertTrue(cname == "result_count" or not cname:find("result", 1, true), cname .. ": resultater gemmes ikke")
    end
    for _, tbl in ipairs({ "sx_bifrost_lookup_sessions", "sx_bifrost_lookup_log" }) do
        for cname in pairs(t[tbl].columns) do
            lu.assertNil(cname:find("password", 1, true), tbl .. "." .. cname .. ": adgangskoder gemmes aldrig")
        end
    end
end

function TestMigrations.testArchivingIsPrepared()
    local _, t = Sql.parseFile("resources/sx-bifrost/sql/migrations/0001_init.sql")
    lu.assertNotNil(t.sx_bifrost_units.keys.ix_units_closed)
    lu.assertNotNil(t.sx_bifrost_tasks.keys.ix_tasks_closed)
    lu.assertNotNil(t.sx_bifrost_emergencies.keys.ix_emergencies_ended)
end

return { TestMigrations = TestMigrations }
