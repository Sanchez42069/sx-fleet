-- Enhedstests for sx-fleets fundament (F0): produktbeskrivelse, konfiguration, handlingskatalog, net-events,
-- migration og locales. Kører uden build (npm run test:lua). Opstarten af den byggede pakke testes i
-- tools/tests/build/boot_fleet.lua.
local lu = require("luaunit")
local REPO = arg and arg[1] or "."
local BASE = REPO .. "/resources/sx-fleet/"
-- Produktets egne moduler (server.modules.*) som i den byggede pakke.
package.path = BASE .. "?.lua;" .. package.path
local Validate = require("packages.bridge.core.validate")
local Access = require("packages.bridge.core.server.access")

local function read(path)
    local f = assert(io.open(BASE .. path, "rb"))
    local s = f:read("a")
    f:close()
    return s
end

local Product = dofile(BASE .. "shared/product.lua")
local Catalog = dofile(BASE .. "server/modules/actions.lua")
local Events = dofile(BASE .. "shared/events.lua")
local Config = dofile(BASE .. "config/config.lua")

local TestFleetFoundation = {}

function TestFleetFoundation.testProductIsStandalone()
    lu.assertEquals(Product.product, "sx-fleet")
    lu.assertEquals(Product.required, { "onesync", "oxmysql" }, "intet andet SX-produkt er krævet")
    lu.assertEquals(Product.adminAce, "sx-fleet.admin")
    lu.assertEquals(Product.command, "sx-fleet:status")
    lu.assertEquals(Product.migrations.prefix, "sx_fleet_")
    lu.assertEquals(Product.core.prefix, "sx_fleet_")
    lu.assertNil(Product.partners, "ingen partnerkrav i F0 (integrationer kommer i F13)")
    lu.assertNil(Product.core.lookupSessions, "Bifrosts OPSLAG-sessioner bruges ikke")
end

function TestFleetFoundation.testShippedConfigIsValidAndComplete()
    local value, errors, warnings = Validate.check(Product.schema, Config, "Config")
    lu.assertEquals(errors, {})
    lu.assertEquals(warnings, {}, "ingen ukendte felter i den leverede config")
    lu.assertEquals(value.Profile, "balanced")
    lu.assertEquals(value.Patrols.source, "auto")
    lu.assertFalse(value.ExternalLog.enabled, "ekstern logning er slået fra som standard")
    lu.assertFalse(value.Retention.days.audit, "revisionssporet slettes ikke, før standarderne er målt")
    for _, name in ipairs(Product.optional) do lu.assertEquals(value.Integrations[name], "auto") end
end

function TestFleetFoundation.testEmptyConfigGivesDefaults()
    local value, errors = Validate.check(Product.schema, {}, "Config")
    lu.assertEquals(errors, {})
    lu.assertEquals(value.Locale, "da")
    lu.assertEquals(value.UI.Command, "fleet")
    lu.assertEquals(value.Api.Allowed, {}, "ingen resources må kalde de følsomme API'er som standard")
end

function TestFleetFoundation.testInvalidValuesAreRejected()
    local _, errors = Validate.check(Product.schema, { Profile = "hard", Patrols = { source = "mdt" } }, "Config")
    local paths = {}
    for _, e in ipairs(errors) do paths[#paths + 1] = e.path end
    lu.assertEquals(paths, { "Config.Patrols.source", "Config.Profile" })
end

function TestFleetFoundation.testCatalogIsConsistent()
    local modules = {}
    for _, m in ipairs(Catalog.modules) do modules[m] = true end
    for name, def in pairs(Catalog.actions) do
        lu.assertTrue(modules[def.module], name .. ": ukendt modul " .. tostring(def.module))
        lu.assertEquals(def.scope, "player", name .. ": Fleet har ingen enheds-handlinger i F0")
        lu.assertNotNil(def.default, name)
    end
    -- Administration kræver altid ACE i standarden, uafhængigt af job.
    lu.assertEquals(Catalog.actions["admin.status"].default, { ace = "sx-fleet.admin" })
    lu.assertEquals(Catalog.actions["admin.settings"].default, { ace = "sx-fleet.admin" })
    lu.assertTrue(Catalog.actions["admin.settings"].audit)
    -- Rollerne er forslag, som Access.prepare godtager og kunden kan overskrive.
    local merged, errors = Access.prepare({}, { catalog = Catalog.actions, roles = Catalog.defaultRoles,
        device = Catalog.deviceDefaults, modules = Catalog.modules }, {}, false)
    lu.assertEquals(errors or {}, {})
    lu.assertEquals(merged.roles.fleet_manager.jobs, { police = 3 })
    lu.assertEquals(merged.roles.mechanic.jobs, { mechanic = 0 })
end

function TestFleetFoundation.testNetEventsUseKnownPermissions()
    local names = {}
    for _, e in ipairs(Events) do
        lu.assertStrMatches(e.name, "^sx%-fleet:[a-z]+:[a-z]+:[a-z]+$")
        names[e.name] = true
        if e.from == "client" then
            lu.assertNotNil(Catalog.actions[e.permission], e.name .. ": " .. tostring(e.permission))
            lu.assertNotNil(e.rate, e.name .. ": rate limit")
        end
    end
    lu.assertTrue(names["sx-fleet:cl:sys:reply"])
end

function TestFleetFoundation.testMigrationOnlyTouchesOwnTables()
    local sql = read("sql/migrations/0001_init.sql"):gsub("%-%-[^\n]*", "")
    local count = 0
    for stmt in sql:gmatch("CREATE TABLE[^(]+") do
        count = count + 1
        lu.assertStrMatches(stmt, "CREATE TABLE IF NOT EXISTS sx_fleet_[a-z_]+%s*")
    end
    lu.assertTrue(count >= 8)
    for _, word in ipairs({ "DROP ", "DELETE ", "UPDATE ", "TRUNCATE", "owned_vehicles", "users" }) do
        lu.assertNil(sql:find(word, 1, true), "migrationen indeholder " .. word)
    end
    -- Historikken har en varig operationsidentitet, så en gentagelse aldrig giver en dobbelt registrering.
    lu.assertStrContains(sql, "UNIQUE KEY uq_history_operation (operation_id, event_type)")
    local manifest = dofile(BASE .. "sql/migrations/manifest.lua")
    lu.assertEquals(manifest.prefix, "sx_fleet_")
    lu.assertEquals(manifest.migrations[1].file, "0001_init.sql")
end

function TestFleetFoundation.testLocalesHaveSameKeysAndNoOtherProducts()
    local function keys(lang)
        local out = {}
        for k in read("locales/" .. lang .. ".json"):gmatch('\n%s+"([^"]+)":') do out[#out + 1] = k end
        table.sort(out)
        return out
    end
    local da, en = keys("da"), keys("en")
    lu.assertEquals(da, en)
    lu.assertTrue(#da > 200)
    for _, lang in ipairs({ "da", "en" }) do
        local text = read("locales/" .. lang .. ".json")
        lu.assertNil(text:find("Bifrost", 1, true), lang .. ": tekst fra Bifrost")
        lu.assertNil(text:find("sx.anpg", 1, true), lang .. ": tekst fra ANPG")
    end
end

function TestFleetFoundation.testNuiHasNoSimulationOrAuthorityMarks()
    for _, file in ipairs({ "web/index.html", "web/app.js", "web/portal.css", "web/frame.css" }) do
        local text = read(file)
        lu.assertNil(text:find("window.SIM", 1, true), file)
        lu.assertNil(text:find("Testpanel", 1, true), file)
        local code = text:gsub("/%*.-%*/", "")
        lu.assertNil(code:find("light-dark(", 1, true), file .. ": light-dark() kræver Chromium 123")
        lu.assertNil(text:lower():find("politi.dk", 1, true), file)
        lu.assertNil(text:find("fonts.googleapis", 1, true), file .. ": ingen eksterne ressourcer")
        -- Regression (FXServer 14. december 2026): mørkt tema på <html> gjorde spillet mørkt efter lukning.
        lu.assertNil(code:find(":root%[data%-ui"), file .. ": temaet må ikke sidde på <html>")
        lu.assertNil(code:find("documentElement.dataset.ui", 1, true), file .. ": temaet må ikke sidde på <html>")
    end
end

local DbGuard = dofile(BASE .. "server/modules/dbguard.lua")
local CoreStore = require("packages.bridge.core.server.corestore")

local TestFleetDbGuard = {}

local function migrationTables()
    local out = {}
    local manifest = dofile(BASE .. "sql/migrations/manifest.lua")
    for _, m in ipairs(manifest.migrations) do
        local sql = read("sql/migrations/" .. m.file):gsub("%-%-[^\n]*", "")
        for name in sql:gmatch("CREATE TABLE IF NOT EXISTS sx_fleet_([%w_]+)") do
            if name ~= "schema_migrations" then out[#out + 1] = name end
        end
    end
    table.sort(out)
    return out
end

function TestFleetDbGuard.testOwnTablesMatchMigrationsAndAvoidBifrostNames()
    local own = {}
    for i, t in ipairs(DbGuard.OWN) do own[i] = t end
    table.sort(own)
    lu.assertEquals(own, migrationTables(), "DbGuard.OWN skal svare til migrationernes tabeller")
    for _, r in ipairs(DbGuard.RESERVED) do
        for _, t in ipairs(DbGuard.OWN) do lu.assertNotEquals(t, r, "Fleet må ikke bruge Bifrost-navnet " .. r) end
    end
end

function TestFleetDbGuard.testBifrostSqlInTheKernelIsRefused()
    local reserved = {}
    for _, r in ipairs(DbGuard.RESERVED) do reserved["sx_fleet_" .. r] = true end
    local okCount, refusedCount = 0, 0
    for key, text in pairs(CoreStore.SQL) do
        local sql = text:gsub("{p}", "sx_fleet_")
        local bifrost = false
        for _, name in ipairs(DbGuard.tables(sql)) do
            if reserved[name] then bifrost = true end
        end
        local ok = DbGuard.check(sql)
        lu.assertEquals(ok, not bifrost, key)
        if ok then okCount = okCount + 1 else refusedCount = refusedCount + 1 end
    end
    lu.assertTrue(okCount >= 20, "kernens egne sætninger (idempotens, revision, outbox, inbox, tilstand) virker")
    lu.assertTrue(refusedCount >= 15, "Bifrosts sætninger afvises")
end

function TestFleetDbGuard.testForeignTablesAreRefused()
    for _, sql in ipairs({
        "SELECT * FROM owned_vehicles WHERE owner = ?",
        "UPDATE users SET job = ? WHERE identifier = ?",
        "SELECT * FROM sx_bifrost_units",
        "INSERT INTO sx_anpg_hotlists (name) VALUES (?)",
        "SELECT h.id FROM sx_fleet_history h JOIN owned_vehicles o ON o.plate = h.subject_id",
        "DELETE FROM `sx_fleet_vehicles` WHERE vehicle_uid = ?",
        "SELECT * FROM sx_fleet_history WHERE id IN (SELECT id FROM users)",
    }) do
        lu.assertFalse((DbGuard.check(sql)), sql)
    end
    lu.assertTrue((DbGuard.check("SELECT data FROM sx_fleet_settings WHERE setting_key = ? FOR UPDATE")))
    lu.assertTrue((DbGuard.check("INSERT INTO sx_fleet_state (name, data, updated_at) VALUES (?, ?, ?) "
        .. "ON DUPLICATE KEY UPDATE data = VALUES(data)")))
end

function TestFleetDbGuard.testWrappedAdapterNeverForwardsRefusedSql()
    local calls, logged = {}, {}
    local function method(name)
        return function(sql) calls[#calls + 1] = name .. ":" .. sql return { ok = true } end
    end
    local db = { Query = method("Query"), Single = method("Single"), Scalar = method("Scalar"),
        Insert = method("Insert"), Update = method("Update"),
        Transaction = function(st) calls[#calls + 1] = "Transaction:" .. #st return { ok = true } end }
    DbGuard.wrap(db, function(name) logged[#logged + 1] = name end)
    lu.assertTrue(db.Query("SELECT * FROM sx_fleet_history").ok)
    local r = db.Update("UPDATE owned_vehicles SET stored = 0")
    lu.assertFalse(r.ok)
    lu.assertEquals(r.err.code, "forbidden")
    local t = db.Transaction({ { "INSERT INTO sx_fleet_history (id) VALUES (?)", { "a" } },
        { "INSERT INTO sx_fleet_vehicles (vehicle_uid) VALUES (?)", { "b" } } })
    lu.assertFalse(t.ok, "hele transaktionen afvises")
    lu.assertEquals(calls, { "Query:SELECT * FROM sx_fleet_history" })
    lu.assertEquals(logged, { "owned_vehicles", "sx_fleet_vehicles" })
    lu.assertIs(DbGuard.wrap(db, function() end), db, "pakkes kun ind én gang")
end

function TestFleetDbGuard.testBifrostStoreFunctionsAreRemoved()
    local store = { idemGet = function() return "ok" end, vehicleCreate = function() return "ran" end }
    DbGuard.disableBifrost(store)
    lu.assertEquals(store.idemGet(), "ok")
    lu.assertErrorMsgContains("hører til Bifrost", store.vehicleCreate)
    for _, name in ipairs(DbGuard.BIFROST_STORE) do lu.assertIsFunction(store[name]) end
end

local Engine = dofile(BASE .. "server/modules/garage/engine.lua")
local Registry = dofile(BASE .. "server/modules/registry/service.lua")
local Stations = dofile(BASE .. "server/modules/stations.lua")

local TestFleetRegister = {}

function TestFleetRegister.testNumberFormats()
    lu.assertEquals(Registry.unit("Bravo", 1, 2), "Bravo 01")
    lu.assertEquals(Registry.unit("Kilo Lima", 123, 2), "Kilo Lima 123", "fortsætter over 99")
    lu.assertEquals(Registry.unit("", 7, 2), "07", "serie uden navn")
    lu.assertEquals(Registry.vin("SXQ", 2026, 1), "SXQ20260000000001")
    lu.assertEquals(#Registry.vin("SXQ", 2026, 1), 17)
    lu.assertEquals(Registry.plate("FL{n:5}", 42), "FL00042")
    lu.assertEquals(Registry.normalizePlate(" ab 123 "), "AB 123")
    lu.assertNil(Registry.normalizePlate("ALT FOR LANG"))
    lu.assertNil(Registry.normalizePlate("A;B"))
end

function TestFleetRegister.testSampleValidation()
    local ok = { engine = 1000, body = 999.94, tank = 1000, fuel = 64.25, dirt = 0, tyres = { 3, 1 }, doors = {},
        windows = { 7 } }
    local clean = Engine.validSample(ok)
    lu.assertEquals(clean.body, 999.9)
    lu.assertEquals(clean.tyres, { 1, 3 })
    for _, bad in ipairs({
        { engine = 2000, body = 1, tank = 1, fuel = 1, dirt = 1 },
        { engine = 1, body = 1, tank = 1, fuel = 101, dirt = 1 },
        { engine = 1, body = 1, tank = 1, fuel = 1, dirt = 1, tyres = { 9 } },
        { engine = 1, body = 1, tank = 1, fuel = 1, dirt = 1, tyres = { 1, 1 } },
        { engine = 0 / 0, body = 1, tank = 1, fuel = 1, dirt = 1 },
        { engine = 1, body = 1, tank = 1, fuel = 1, dirt = 1, coords = { 1, 2, 3 } },
        "tekst",
    }) do
        lu.assertNil(Engine.validSample(bad))
    end
end

function TestFleetRegister.testShippedGarageConfigIsValid()
    local raw = dofile(BASE .. "config/garage.lua")
    local garage, problems = Stations.prepare(raw)
    lu.assertEquals(problems, {})
    lu.assertEquals(garage.Model, "dynamic")
    lu.assertFalse(garage.Experimental.Permanent)
    lu.assertNotNil(garage.Stations.vestby.center)
    local _, bad = Stations.prepare({ LoadDistance = 200, UnloadDistance = 100, Stations = {
        ["Vest By"] = { label = "x", spaces = { { id = "a", coords = { x = 1, y = 2, z = 3 } },
            { id = "a", coords = { x = 1, y = 2, z = 3 } } } } } })
    lu.assertEquals(#bad, 4)
end

local Fuel = dofile(BASE .. "client/modules/fuel.lua")

local TestFleetFuel = {}

local function natives(started)
    local log, bag = {}, { fuel = 42 }
    local n = {
        GetResourceState = function(r) return started[r] and "started" or "missing" end,
        GetVehicleFuelLevel = function() return 64.0 end,
        SetVehicleFuelLevel = function(_, v) log[#log + 1] = "gta:" .. v end,
        Entity = function()
            local state = { set = function(_, k, v) log[#log + 1] = k .. "=" .. v end }
            return { state = setmetatable(state, { __index = bag }) }
        end,
        exports = { LegacyFuel = setmetatable({}, { __index = function(_, name)
            return function(_, _, v)
                log[#log + 1] = name
                return name == "GetFuel" and 77 or v
            end
        end }) },
    }
    return n, log
end

function TestFleetFuel.testAutoPicksRunningFuelScript()
    local n, log = natives({ ox_fuel = true })
    local f = Fuel.new(n, "auto")
    lu.assertEquals(f.name, "ox_fuel")
    lu.assertEquals(f.get(1), 42)
    f.set(1, 33)
    lu.assertEquals(log, { "gta:33.0", "fuel=33.0" })
    lu.assertEquals(Fuel.new(natives({ LegacyFuel = true }), "auto").name, "LegacyFuel")
    lu.assertEquals(Fuel.new(natives({}), "auto").name, "gta")
end

function TestFleetFuel.testLegacyFuelAndGta()
    local n, log = natives({})
    local legacy = Fuel.new(n, "LegacyFuel")
    lu.assertEquals(legacy.get(1), 77)
    legacy.set(1, 150)
    lu.assertEquals(log, { "GetFuel", "SetFuel" })
    local gta = Fuel.new(n, "gta")
    lu.assertEquals(gta.get(1), 64)
end

function TestFleetRegister.testPhysicalState()
    local c = { DamagedBody = 900, DamagedEngine = 900, DestroyedEngine = -3999 }
    local function s(e, b, t)
        return { engine = e, body = b, tank = 1000, fuel = 1, dirt = 0, tyres = t or {}, doors = {}, windows = {} }
    end
    lu.assertEquals(Engine.physicalOf(s(1000, 1000), c), "intact")
    lu.assertEquals(Engine.physicalOf(s(1000, 850), c), "damaged")
    lu.assertEquals(Engine.physicalOf(s(1000, 1000, { 2 }), c), "damaged")
    lu.assertEquals(Engine.physicalOf(s(-4000, 1000), c), "destroyed")
end

function TestFleetFuel.testMissingWindowsAndDoorsAreNotDamage()
    local Entities = dofile(BASE .. "client/modules/entities.lua")
    -- En bil med fire sideruder, forrude og bagrude, men uden midterruder (4, 5) og uden dør 5.
    local n = {
        DoesVehicleHaveDoor = function(_, i) return i <= 4 end,
        IsVehicleDoorDamaged = function(_, i) return i == 5 end, -- findes ikke: tæller ikke
        GetEntityBoneIndexByName = function(_, bone)
            return (bone == "window_lm" or bone == "window_rm") and -1 or 10
        end,
        IsVehicleWindowIntact = function(_, i) return i ~= 0 and i ~= 4 and i ~= 5 end, -- 0 knust, 4 og 5 findes ikke
    }
    local doors, windows = Entities.broken(n, 1)
    lu.assertEquals(doors, {})
    lu.assertEquals(windows, { 0 })
end

-- Parkeringsfelter (F5b, ADR-0011) ---------------------------------------------------------------------------
local Parking = dofile(BASE .. "shared/parking.lua")
local TestFleetParking = {}
local RULES = { Tolerance = 0.3, MaxAngle = 15 }
local FIELD = { x = 10, y = 20, z = 30, h = 90, w = 2.8, l = 5.6, ht = 1.5 } -- vender mod vest
local function car(dx, dy, h, dz, w, l)
    return { x = 10 + (dx or 0), y = 20 + (dy or 0), z = 30.6 + (dz or 0), h = h or 90, w = w or 2.0, l = l or 5.0 }
end

function TestFleetParking.testStraightCarInTheFieldIsParkedForwardsAndBackwards()
    lu.assertTrue((Parking.check(car(), FIELD, RULES)))
    lu.assertTrue((Parking.check(car(0, 0, 270), FIELD, RULES)), "baglæns")
    lu.assertTrue((Parking.check(car(0.2, -0.1, 100), FIELD, RULES)), "lidt skævt inden for tolerancen")
end

function TestFleetParking.testTheWholeFootprintMustBeInside()
    -- Feltets bredde ligger langs nord-syd (h = 90). Midtpunktet er inde, men bilen står ud over kanten.
    local ok, why, touched = Parking.check(car(0, 1.2), FIELD, RULES)
    lu.assertEquals({ ok, why, touched }, { false, "outside", true })
    ok, why, touched = Parking.check(car(0, 2.0), FIELD, RULES)
    lu.assertEquals({ ok, why, touched }, { false, "outside", true }, "på tværs af to båse")
    ok, why, touched = Parking.check(car(30, 0), FIELD, RULES)
    lu.assertEquals({ ok, why, touched }, { false, "outside", false }, "langt væk: ingen besked")
    lu.assertFalse((Parking.check(car(0, 0, 90, 0, 2.3, 6.3), FIELD, RULES)), "for lang til feltet")
end

function TestFleetParking.testAngleAndFloor()
    local ok, why = Parking.check(car(0, 0, 130, 0, 0.9, 2.2), FIELD, RULES)
    lu.assertEquals({ ok, why }, { false, "angle" }, "en motorcykel på tværs")
    lu.assertFalse((Parking.check(car(0, 0, 112), FIELD, RULES)), "en bil 22 grader skævt")
    local _, why2, touched = Parking.check(car(0, 0, 90, -3.6), FIELD, RULES)
    lu.assertEquals({ why2, touched }, { "floor", false }, "etagen under")
    lu.assertEquals(Parking.angleOff(359, 181), 2)
    lu.assertEquals(Parking.angleOff(10, 100), 90)
end

function TestFleetParking.testFieldDefaults()
    local defaults = { SpaceWidth = 2.8, SpaceLength = 5.6, HeightTolerance = 1.5 }
    local f = Parking.field({ coords = { x = 1, y = 2, z = 3 } }, defaults)
    lu.assertEquals({ f.h, f.w, f.l, f.ht }, { 0, 2.8, 5.6, 1.5 })
    f = Parking.field({ coords = { x = 1, y = 2, z = 3, h = 45 }, size = { w = 3, l = 7 }, heightTolerance = 1 },
        defaults)
    lu.assertEquals({ f.h, f.w, f.l, f.ht }, { 45, 3, 7, 1 })
end

-- Ønske 49: gamle vognnumre i det nuværende format. Kredsen følger stationen, løbenummeret beholdes, og tælleren
-- kommer mindst efter det højeste nummer. Et nummer, der er i brug, springes over.
function TestFleetRegister.testRenumberPlan()
    local Renumber = require("server.modules.registry.renumber")
    local cfg = { Numbering = { Format = "{series} {district}-{n}", PerDistrict = true },
        Categories = { bravo = { series = "Bravo", digits = 2 }, rp = { series = "", digits = 2 } } }
    local districts = { kbh = { number = "11" }, vest = { number = "10" } }
    local function districtOf(st) return districts[st] end
    local rows = {
        { vehicle_uid = "a", unit = "Bravo 11 01", category = "bravo", station = "kbh" },
        { vehicle_uid = "b", unit = "Bravo 12-05", category = "bravo", station = "vest" },
        { vehicle_uid = "c", unit = "Bravo 11-02", category = "bravo", station = "kbh" },
        { vehicle_uid = "d", unit = "Bravo 12 07", category = "bravo", station = "kbh" },
        { vehicle_uid = "e", unit = "Romeo", category = "bravo", station = "kbh" },
        { vehicle_uid = "f", unit = "Lima 01", category = "ukendt", station = "kbh" },
    }
    local used = { ["Bravo 11-07"] = "x" }
    for _, r in ipairs(rows) do used[r.unit] = r.vehicle_uid end
    local plan = Renumber.plan(cfg, rows, used, districtOf)
    local changes = {}
    for _, c in ipairs(plan.changes) do changes[c.from] = c.to end
    lu.assertEquals(changes, { ["Bravo 11 01"] = "Bravo 11-01", ["Bravo 12-05"] = "Bravo 10-05" })
    local skipped = {}
    for _, k in ipairs(plan.skipped) do skipped[k.unit] = k.reason end
    lu.assertEquals(skipped, { ["Bravo 12 07"] = "taken", ["Romeo"] = "no_number", ["Lima 01"] = "unknown_category" })
    lu.assertEquals(plan.counters, { ["unit:Bravo:11"] = 8, ["unit:Bravo:10"] = 6 })
end

return { TestFleetFoundation = TestFleetFoundation, TestFleetDbGuard = TestFleetDbGuard,
    TestFleetRegister = TestFleetRegister, TestFleetFuel = TestFleetFuel, TestFleetParking = TestFleetParking }
