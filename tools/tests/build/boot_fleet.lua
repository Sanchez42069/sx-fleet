-- Opstart af den byggede sx-fleet-pakke i FiveM-simulatoren (F0). Køres af tools/tests/build/boot.test.mjs,
-- som først bygger produktet til en midlertidig mappe og sætter SX_DIST. Viser modulsystemet, versionsloggen,
-- kapabilitetsrapporten, migrationerne, adminrettigheden, portalens adgangskontrol og stop/genstart i den pakke,
-- kunden får. sx-fleet startes alene: ingen andre SX-produkter findes i simulatoren.
local lu = require("luaunit")
local REPO = arg and arg[1] or "."
local DIST = assert(os.getenv("SX_DIST"), "SX_DIST mangler (køres af boot.test.mjs)")
local Mock = dofile(REPO .. "/test-server/resources/[sx-test]/tests/fivem_mock.lua")
local FakeSql = require("packages.test-kit.fakeoxmysql")
local FakeEsx = require("packages.test-kit.fakeesx")

local RES = "sx-fleet"

local function sim(opts)
    opts = opts or {}
    local s = Mock.new(REPO, { roots = { [RES] = DIST .. "/" .. RES } })
    s.convars.onesync = "on"
    s.states.oxmysql = "started"
    s.states.es_extended = opts.esx or "started"
    s.db = FakeSql.new(function() return s.now end)
    s.exports.oxmysql = s.db:exports()
    return s
end

local function out(s) return table.concat(s.output, "\n") end

local function boot(s, ms)
    s.output = {}
    s.env = s.env or {}
    s.env[RES] = Mock.start(s, RES)
    Mock.run(s, ms or 1000)
    lu.assertEquals(s.errors, {}, "SCRIPT ERROR ved start")
    return out(s)
end

local function console(s, line, src) return Mock.command(s, "-", line, 100, src) end

local POLICE = { name = "police", label = "Politi", grade = 0, grade_name = "betjent", onDuty = true }
local CHIEF = { name = "police", label = "Politi", grade = 3, grade_name = "kommissær", onDuty = true }
local CIVIL = { name = "unemployed", label = "Ledig", grade = 0, onDuty = true }

local function withEsx()
    local s = sim()
    s.esx = FakeEsx.new(s, function(name, ...) Mock.emit(s, name, ...) end)
    s.esx.add(1, { identifier = "char1:aaa", job = POLICE, firstName = "Ida", lastName = "Holm" })
    s.esx.add(2, { identifier = "char1:bbb", job = CIVIL, firstName = "Bo", lastName = "Berg" })
    s.esx.add(3, { identifier = "char1:ccc", job = CHIEF, firstName = "Kim", lastName = "Lund" })
    return s
end

local reqCount = 0
local function rid()
    reqCount = reqCount + 1
    return ("01HFXT%020d"):format(reqCount)
end

local function openPortal(s, src)
    local id = rid()
    Mock.takeClientEvents(s)
    Mock.netEvent(s, RES .. ":sv:portal:open", src, { v = 1, reqId = id, data = {} })
    Mock.run(s, 100)
    for _, e in ipairs(Mock.takeClientEvents(s, src)) do
        if e.name == RES .. ":cl:sys:reply" and e.args[1].reqId == id then return e.args[1] end
    end
end

local TestFleetBoot = {}

function TestFleetBoot.testStartsAloneWithVersionLogAndReport()
    local text = boot(sim())
    lu.assertStrContains(text, "sx-fleet 0.1.0 (pre-alpha) · API 0.1 · bridge 0.6.1")
    lu.assertStrContains(text, "Status: klar")
    lu.assertStrContains(text, "es_extended (krævet): kører")
    lu.assertStrContains(text, "oxmysql (krævet): kører")
    for _, name in ipairs({ "sx-bifrost", "sx-anpg", "sx-pacetrack", "omik_polititablet", "ox_lib" }) do
        lu.assertStrContains(text, name .. " (valgfri): findes ikke")
    end
    lu.assertStrContains(text, "Klar efter")
    lu.assertNil(text:find("ERROR", 1, true), text)
    lu.assertNil(text:find("WARN", 1, true), text)
end

function TestFleetBoot.testClientSideLoads()
    local s = sim()
    s.output = {}
    Mock.start(s, RES, "client")
    lu.assertEquals(s.errors, {})
    lu.assertNil(out(s):find("ERROR", 1, true), out(s))
end

function TestFleetBoot.testMissingFrameworkFailsClearly()
    local s = sim({ esx = "missing" })
    local text = boot(s, 2000)
    lu.assertStrContains(text, "es_extended")
    lu.assertNil(text:find("Status: klar", 1, true), text)
end

function TestFleetBoot.testInvalidConfigIsReported()
    local s = sim()
    s.saved[RES .. "/config/config.lua"] = 'return { Profile = "hard", Patrols = { source = "x" } }\n'
    local text = boot(s)
    lu.assertStrContains(text, "Profile")
    lu.assertStrContains(text, "Patrols.source")
    lu.assertNil(text:find("Status: klar", 1, true), text)
end

function TestFleetBoot.testEnglishLocale()
    local s = sim()
    s.saved[RES .. "/config/config.lua"] = 'return { Locale = "en" }\n'
    local text = boot(s)
    lu.assertStrContains(text, "Status: ready")
end

function TestFleetBoot.testStatusCommandIsConsoleOnly()
    local s = sim()
    boot(s)
    lu.assertStrContains(console(s, "sx-fleet:status"), "Status: klar")
    lu.assertEquals(console(s, "sx-fleet:status", 3), "", "spillere får ingen udskrift")
end

function TestFleetBoot.testStopAndRestartLeaveNoDuplicates()
    local s = sim()
    boot(s)
    Mock.stop(s, RES)
    local again = boot(s)
    lu.assertStrContains(again, "Status: klar")
    lu.assertEquals(s.errors, {})
end

local TestFleetMigrations = {}

function TestFleetMigrations.testFreshDatabaseThenUpToDate()
    local s = sim()
    local text = boot(s)
    lu.assertStrContains(text, "Migration 1 (init) gennemført")
    lu.assertStrContains(text, "Database: version 1 af 1")
    lu.assertNotNil(s.db.stores.sx_fleet_, "sx-fleet bruger præfikset sx_fleet_")
    for prefix in pairs(s.db.stores) do lu.assertEquals(prefix, "sx_fleet_", "kun egne tabeller") end
    lu.assertIsNil(s.db.stores.sx_fleet_.lock, "låsen frigives")
    Mock.stop(s, RES)
    local again = boot(s)
    lu.assertStrContains(again, "Databasen er opdateret (version 1).")
    lu.assertNil(again:find("gennemført", 1, true))
end

function TestFleetMigrations.testOnlyOwnTablesAreTouchedAndNoBifrostSql()
    local s = withEsx()
    boot(s)
    lu.assertTrue(openPortal(s, 1).ok)
    Mock.run(s, 16 * 60 * 1000) -- outbox-levering og oprydning har kørt
    lu.assertEquals(s.errors, {})
    lu.assertTrue(#s.db.log > 10)
    for _, sql in ipairs(s.db.log) do
        local low = sql:lower()
        for name in low:gmatch("(sx_[%w_]+)") do
            lu.assertEquals(name:sub(1, 9), "sx_fleet_", sql)
            for _, r in ipairs({ "vehicles", "vehicle_bindings", "units", "unit_members", "unit_vehicles",
                "lookup_sessions", "lookup_active", "lookup_log" }) do
                lu.assertNotEquals(name, "sx_fleet_" .. r, "Bifrost-SQL: " .. sql)
            end
        end
        for _, foreign in ipairs({ "owned_vehicles", " users", "sx_bifrost_", "sx_anpg_" }) do
            lu.assertNil(low:find(foreign, 1, true), sql)
        end
    end
end

local TestFleetAccess = {}

function TestFleetAccess.testRolesAreEditableDefaultsAndAdminIsAce()
    local s = withEsx()
    boot(s)
    local police = console(s, "sx-fleet:access 1")
    lu.assertStrContains(police, "portal.open")
    lu.assertNotNil(police:find("portal.open%s+ja"), police)
    lu.assertNotNil(police:find("admin.status%s+nej %(mangler: ace%)"), police)
    lu.assertNotNil(police:find("admin.settings%s+nej %(mangler: ace%)"), police)
    local civil = console(s, "sx-fleet:access 2")
    lu.assertNotNil(civil:find("portal.open%s+nej"), civil)
    -- Adminrettigheden er uafhængig af politijobbet.
    s.aces["2"] = { ["sx-fleet.admin"] = true }
    local admin = console(s, "sx-fleet:access 2")
    lu.assertNotNil(admin:find("portal.open%s+ja"), admin)
    lu.assertNotNil(admin:find("admin.settings%s+ja"), admin)
end

function TestFleetAccess.testPortalOpensOnlyAfterServerCheck()
    local s = withEsx()
    boot(s)
    local ok = openPortal(s, 1)
    lu.assertNotNil(ok, "betjenten får et svar")
    lu.assertTrue(ok.ok)
    lu.assertTrue(ok.data.actions["portal.open"])
    lu.assertFalse(ok.data.actions["admin.settings"])
    local denied = openPortal(s, 2)
    lu.assertNotNil(denied, "den civile får også et svar")
    lu.assertFalse(denied.ok)
    lu.assertEquals(denied.err.code, "forbidden")
end

function TestFleetAccess.testCustomerRoleMapOverridesDefault()
    local s = withEsx()
    s.saved[RES .. "/config/config.lua"] =
        'return { Access = { roles = { officer = { jobs = { sheriff = 0 } } } } }\n'
    boot(s)
    lu.assertFalse(openPortal(s, 1).ok, "police grad 0 er ikke længere Betjent")
    lu.assertTrue(openPortal(s, 3).ok, "police grad 3 er stadig Flådeansvarlig")
end

function TestFleetAccess.testMalformedRequestsGetNoEffect()
    local s = withEsx()
    boot(s)
    Mock.takeClientEvents(s)
    Mock.netEvent(s, RES .. ":sv:portal:open", 1, { v = 1, reqId = rid(), data = { admin = true } })
    Mock.run(s, 100)
    local ev = Mock.takeClientEvents(s, 1)
    lu.assertEquals(#ev, 1)
    lu.assertFalse(ev[1].args[1].ok)
    lu.assertEquals(ev[1].args[1].err.code, "invalid_payload")
end

local TestFleetClient = {}

function TestFleetClient.testCommandAsksServerAndOpensOnlyOnYes()
    local s = sim()
    s.output = {}
    Mock.start(s, RES, "client")
    lu.assertNotNil(s.commands.flaade, "kommandoen /flaade findes")
    s.commands.flaade(0, {})
    lu.assertEquals(#s.serverEvents, 1)
    local req = s.serverEvents[1]
    lu.assertEquals(req.name, RES .. ":sv:portal:open")
    lu.assertNotNil(req.args[1].reqId:match("^%x+%-%x+%-4%x+%-%x+%-%x+$"), "reqId er en UUID, som serveren godtager")
    lu.assertFalse(s.nui.focus[1], "intet åbnes før serverens svar")
    -- Afslag: ingen brugerflade.
    Mock.netEvent(s, RES .. ":cl:sys:reply", 0, { v = 1, reqId = req.args[1].reqId, ok = false,
        err = { code = "forbidden" } })
    lu.assertFalse(s.nui.focus[1])
    -- Ja: brugerfladen åbner med fokus, og ui:close frigiver fokus.
    s.commands.flaade(0, {})
    local req2 = s.serverEvents[2]
    Mock.netEvent(s, RES .. ":cl:sys:reply", 0, { v = 1, reqId = req2.args[1].reqId, ok = true,
        data = { actions = { ["portal.open"] = true } } })
    lu.assertTrue(s.nui.focus[1])
    local kinds = {}
    for _, m in ipairs(s.nui.messages) do kinds[#kinds + 1] = m.type end
    lu.assertStrContains(table.concat(kinds, ","), "ui:locale,ui:open")
    s.nui.callbacks["ui:close"]({}, function() end)
    lu.assertFalse(s.nui.focus[1])
end

return { TestFleetBoot = TestFleetBoot, TestFleetMigrations = TestFleetMigrations,
    TestFleetAccess = TestFleetAccess, TestFleetClient = TestFleetClient }
