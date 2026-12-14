-- Enhedstests for sx-fleets fundament (F0): produktbeskrivelse, konfiguration, handlingskatalog, net-events,
-- migration og locales. Kører uden build (npm run test:lua). Opstarten af den byggede pakke testes i
-- tools/tests/build/boot_fleet.lua.
local lu = require("luaunit")
local REPO = arg and arg[1] or "."
local BASE = REPO .. "/resources/sx-fleet/"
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
    lu.assertEquals(value.UI.Command, "flaade")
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
    end
end

return { TestFleetFoundation = TestFleetFoundation }
