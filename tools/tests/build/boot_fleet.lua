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
local FleetDb = dofile(REPO .. "/tools/tests/build/fleet_fakedb.lua")
local RepoSql = dofile(REPO .. "/resources/sx-fleet/server/modules/registry/repo.lua")

local RES = "sx-fleet"

local function sim(opts)
    opts = opts or {}
    local s = Mock.new(REPO, { roots = { [RES] = DIST .. "/" .. RES } })
    s.convars.onesync = "on"
    s.states.oxmysql = "started"
    s.states.es_extended = opts.esx or "started"
    s.db = FakeSql.new(function() return s.now end)
    FleetDb.attach(s.db, RepoSql.SQL)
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
    lu.assertStrContains(text, "sx-fleet 0.6.0 (pre-alpha) · API 0.1 · bridge 0.6.1")
    lu.assertStrContains(text, "Status: klar")
    lu.assertStrContains(text, "es_extended (krævet): kører")
    lu.assertStrContains(text, "oxmysql (krævet): kører")
    for _, name in ipairs({ "sx-bifrost", "sx-anpg", "sx-pacetrack", "omik_polititablet", "ox_lib", "ox_target" }) do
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
    lu.assertStrContains(text, "Database: version 6 af 6")
    lu.assertNotNil(s.db.stores.sx_fleet_, "sx-fleet bruger præfikset sx_fleet_")
    for prefix in pairs(s.db.stores) do lu.assertEquals(prefix, "sx_fleet_", "kun egne tabeller") end
    lu.assertIsNil(s.db.stores.sx_fleet_.lock, "låsen frigives")
    Mock.stop(s, RES)
    local again = boot(s)
    lu.assertStrContains(again, "Databasen er opdateret (version 6).")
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

-- Garagemotoren (F1) ----------------------------------------------------------------------------------------
-- Simulatorens verden udvides her (den delte fivem_mock.lua ændres ikke): oprettelse og sletning af
-- køretøjer på serveren, plader, låse og forsinkede entityRemoved-events.

local SPACES = { p01 = { x = 438.4, y = -1018.3, z = 27.7 }, p02 = { x = 441.0, y = -1024.2, z = 28.3 } }
local CENTER = { x = 445.95, y = -1020.25, z = 28.0 }

local function world(opts)
    opts = opts or {}
    local s = withEsx()
    s.coords = s.coords or {}
    s.nextEntity, s.nextNet = 1000, 500
    s.created, s.deleted, s.removedQueue = {}, {}, {}
    local G = s.G
    function G.CreateVehicleServerSetter(hash, vtype, x, y, z, h)
        local e = s.nextEntity
        s.nextEntity = s.nextEntity + 1
        s.nextNet = s.nextNet + 1
        s.vehicles[e] = { model = hash, netId = s.nextNet, seats = {}, type = vtype, heading = h }
        s.coords[e] = { x = x, y = y, z = z }
        s.created[#s.created + 1] = e
        return e
    end
    function G.DeleteEntity(e)
        s.vehicles[e], s.coords[e] = nil, nil
        s.deleted[#s.deleted + 1] = e
        s.removedQueue[#s.removedQueue + 1] = e -- FXServer sender entityRemoved lidt senere
    end
    function G.SetVehicleNumberPlateText(e, p) if s.vehicles[e] then s.vehicles[e].plate = p end end
    function G.SetVehicleDoorsLocked(e, l) if s.vehicles[e] then s.vehicles[e].locked = l end end
    if opts.garage then s.saved[RES .. "/config/garage.lua"] = opts.garage end
    return s
end

local function flushRemoved(s)
    local list = s.removedQueue
    s.removedQueue = {}
    for _, e in ipairs(list) do Mock.emit(s, "entityRemoved", e) end
end

local function at(s, src, c) -- spilleren står ved c (nil = langt væk)
    s.players[src] = s.players[src] or ("Spiller" .. src)
    s.peds[src] = 100 + src
    s.coords[100 + src] = c or { x = 3000.0, y = 3000.0, z = 0.0 }
end

local function engine(s)
    return s.env[RES].SxModules.require("server.modules.garage.init").current.engine
end

local function create(s, args)
    return console(s, "sx-fleet:vehicle create " .. args)
end

local function fleetVehicles(s)
    local list = {}
    for e, v in pairs(s.vehicles) do
        if v.type then list[#list + 1] = e end
    end
    table.sort(list)
    return list
end

local function events(s, name, target)
    local list = {}
    for _, ev in ipairs(Mock.takeClientEvents(s, target)) do
        if ev.name == RES .. ":cl:" .. name then list[#list + 1] = ev.args[1] end
    end
    return list
end

local function historyTypes(s)
    local list = {}
    for _, h in ipairs(s.db.fleet.history) do list[#list + 1] = h.event_type end
    return table.concat(list, ",")
end

local DAMAGED = { engine = 712.5, body = 650.0, tank = 1000.0, fuel = 41.0, dirt = 6.0, tyres = { 1 }, doors = {},
    windows = { 0, 2 } }

-- Én betjent (spiller 1) langt væk, ét køretøj Bravo 01 på p01.
local function oneVehicle(opts)
    local s = world(opts)
    at(s, 1, nil)
    at(s, 2, nil)
    boot(s)
    local text = create(s, "bravo police vestby p01")
    lu.assertStrContains(text, "Oprettet: Bravo 01 · FL00001 · police (bravo) · vestby/p01 · stelnr. SXQ")
    return s
end

local TestFleetGarage = {}

function TestFleetGarage.testIdentitiesSeriesAndValidation()
    local s = oneVehicle()
    local rows = {}
    for _, r in pairs(s.db.fleet.register) do rows[#rows + 1] = r end
    lu.assertEquals(#rows, 1)
    lu.assertStrMatches(rows[1].vin, "SXQ%d%d%d%d0000000001")
    lu.assertEquals(#rows[1].vehicle_uid, 26)
    lu.assertStrContains(create(s, "bravo police2 vestby p02"), "Oprettet: Bravo 02 · FL00002")
    lu.assertStrContains(create(s, "rp riot vestby p03"), "Oprettet: 01 · FL00003")
    lu.assertStrContains(create(s, "bravo police vestby p01"), "space_taken")
    lu.assertStrContains(create(s, "bravo adder vestby p04"), "model_not_allowed")
    lu.assertStrContains(create(s, "zulu police vestby p04"), "unknown_category")
    lu.assertStrContains(create(s, "bravo police vestby p99"), "unknown_space")
    lu.assertStrContains(create(s, "bravo police vestby p04 FL00001"), "plate_in_use")
    lu.assertStrContains(historyTypes(s), "vehicle.created,vehicle.created,vehicle.created")
    lu.assertEquals(#fleetVehicles(s), 0, "ingen spillere i nærheden: intet oprettes i verden")
end

function TestFleetGarage.testDynamicLoadApplyAndSaveBeforeRemoval()
    local s = oneVehicle()
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    local list = fleetVehicles(s)
    lu.assertEquals(#list, 1, "ét køretøj på pladsen")
    local ent = list[1]
    local v = s.vehicles[ent]
    lu.assertEquals(v.model, Mock.joaat("police"))
    lu.assertEquals(v.plate, "FL00001")
    lu.assertEquals(v.locked, 2, "parkerede køretøjer er låst")
    lu.assertEquals(s.coords[ent].x, SPACES.p01.x)
    local apply = events(s, "garage:apply", 1)
    lu.assertEquals(#apply, 1)
    lu.assertNil(apply[1].condition, "nyt køretøj: ingen gemt stand, intet repareres")
    local token = apply[1].token
    Mock.netEvent(s, RES .. ":sv:garage:applied", 1, { netId = v.netId, token = token })
    Mock.netEvent(s, RES .. ":sv:garage:sample", 1, { netId = v.netId, token = token, condition = DAMAGED })
    -- Spilleren går. Efter UnloadDelay bedes ejeren om en måling, standen gemmes, og køretøjet fjernes.
    at(s, 1, nil)
    Mock.run(s, 31000)
    local req = events(s, "garage:sample", 1)
    lu.assertEquals(#req, 1, "ejeren bedes om en frisk måling før fjernelse")
    lu.assertNotNil(s.vehicles[ent], "venter på målingen")
    Mock.netEvent(s, RES .. ":sv:garage:sample", 1, { netId = v.netId, token = token, condition = DAMAGED })
    lu.assertNil(s.vehicles[ent], "fjernet efter målingen")
    local row = select(2, next(s.db.fleet.register))
    lu.assertStrContains(row.vehicle_condition, "650")
    lu.assertStrContains(historyTypes(s), "garage.unloaded")
    flushRemoved(s)
    Mock.run(s, 1000)
    lu.assertNil(historyTypes(s):find("technical_loss", 1, true), "egen sletning er ikke et tab")
    -- Spilleren kommer tilbage: samme stand sættes igen (intet repareret).
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    local again = events(s, "garage:apply", 1)
    lu.assertEquals(#again, 1)
    lu.assertEquals(again[1].condition.body, 650)
    lu.assertEquals(again[1].condition.fuel, 41)
    lu.assertNotEquals(again[1].token, token, "ny binding, nyt token")
end

function TestFleetGarage.testNoOwnerMeansLastSavedConditionIsKept()
    local s = oneVehicle()
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    local ent = fleetVehicles(s)[1]
    s.vehicles[ent].owner = false
    at(s, 1, nil)
    Mock.run(s, 32000)
    lu.assertNil(s.vehicles[ent], "fjernet uden måling")
    local row = select(2, next(s.db.fleet.register))
    lu.assertNil(row.vehicle_condition, "ingen måling: intet ændret, intet repareret")
end

function TestFleetGarage.testNeverMoreThanOneEntityPerVehicle()
    local s = oneVehicle()
    create(s, "bravo police2 vestby p02")
    at(s, 1, CENTER)
    at(s, 2, CENTER)
    for _ = 1, 20 do Mock.run(s, 500) end
    lu.assertEquals(#fleetVehicles(s), 2)
    lu.assertEquals(#s.created, 2, "ingen ekstra oprettelser under gentagne omgange")
end

function TestFleetGarage.testDelayedEntityRemovedDoesNotHitNewVehicle()
    local s = oneVehicle()
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    local old = fleetVehicles(s)[1]
    s.vehicles[old].owner = false
    at(s, 1, nil)
    Mock.run(s, 32000)
    lu.assertNil(s.vehicles[old])
    -- FXServer genbruger entity-nummeret, før det gamle entityRemoved er kommet.
    s.nextEntity = old
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    lu.assertNotNil(s.vehicles[old], "nyt køretøj med samme entity-nummer")
    flushRemoved(s) -- det forsinkede event for den gamle entity
    Mock.run(s, 2000)
    lu.assertNotNil(s.vehicles[old], "den nye binding er urørt")
    lu.assertEquals(engine(s).stats().losses, 0)
    lu.assertEquals(engine(s).stats().loaded, 1)
end

function TestFleetGarage.testClientMessagesNeedOwnerTokenAndMatchingEntity()
    local s = oneVehicle()
    create(s, "bravo police2 vestby p02")
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    local apply = events(s, "garage:apply", 1)
    lu.assertEquals(#apply, 2)
    local a, b = apply[1], apply[2]
    local e = engine(s)
    lu.assertFalse(e.onApplied(2, a.netId, a.token), "kun ejeren")
    lu.assertFalse(e.onApplied(1, a.netId, "forkert"), "kun med token")
    lu.assertFalse(e.onApplied(1, b.netId, a.token), "et andet køretøjs netId med gyldigt token afvises")
    lu.assertTrue(e.onApplied(1, a.netId, a.token))
    lu.assertFalse(e.onSample(1, a.netId, a.token, { engine = 9999 }), "ugyldig måling")
    lu.assertFalse(e.onSample(1, a.netId, a.token, { engine = 1, body = 1, tank = 1, fuel = 1, dirt = 1,
        tyres = {}, doors = {}, windows = {}, teleport = true }), "ukendte felter afvises")
end

function TestFleetGarage.testUnplannedRemovalIsTechnicalLossThenClarify()
    local s = oneVehicle()
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    for i = 1, 3 do
        local ent = fleetVehicles(s)[1]
        lu.assertNotNil(ent, "runde " .. i)
        s.vehicles[ent], s.coords[ent] = nil, nil -- et andet script sletter køretøjet
        Mock.emit(s, "entityRemoved", ent)
        Mock.run(s, 11000)
    end
    lu.assertEquals(engine(s).stats().losses, 3)
    lu.assertEquals(engine(s).stats().clarify, 1, "gentagne tab: afklaring i stedet for nye køretøjer")
    local before = #s.created
    Mock.run(s, 30000)
    lu.assertEquals(#s.created, before, "intet oprettes under afklaring")
    lu.assertStrContains(historyTypes(s), "garage.technical_loss")
    lu.assertStrContains(console(s, "sx-fleet:vehicle clarify Bravo 01 release"), "Bravo 01 er afklaret (release)")
    Mock.run(s, 1500)
    lu.assertEquals(#s.created, before + 1)
end

function TestFleetGarage.testExistingTwinGivesClarificationNotDuplicate()
    local s = world()
    at(s, 1, nil)
    boot(s)
    create(s, "bravo police vestby p01")
    Mock.stop(s, RES)
    -- En efterladt entity med samme model og plade (fx efter et nedbrud) står stadig på pladsen.
    Mock.vehicle(s, 777, "police", 77, {}, "FL00001")
    s.coords[777] = { x = SPACES.p01.x, y = SPACES.p01.y, z = SPACES.p01.z }
    local text = boot(s)
    lu.assertStrContains(text, "kræver afklaring (existing_entity)")
    at(s, 1, CENTER)
    Mock.run(s, 3000)
    lu.assertEquals(#s.created, 0, "ingen dublet")
    lu.assertStrContains(console(s, "sx-fleet:vehicle clarify FL00001 adopt"), "afklaret (adopt)")
    Mock.run(s, 1500)
    lu.assertEquals(#s.created, 0, "den fundne entity er overtaget")
    lu.assertEquals(engine(s).stats().loaded, 1)
end

function TestFleetGarage.testOccupiedAndIssuedVehiclesAreNeverRemoved()
    local s = oneVehicle()
    create(s, "bravo police2 vestby p02")
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    local byUnit = {}
    for _, rt in pairs(engine(s).vehicles) do byUnit[rt.row.unit] = rt end
    local occupiedEnt, issuedEnt = byUnit["Bravo 01"].entity, byUnit["Bravo 02"].entity
    s.vehicles[occupiedEnt].seats[-1] = 102 -- spiller 2 sidder i Bravo 01
    byUnit["Bravo 02"].row.issue_state = "issued"
    s.vehicles[occupiedEnt].owner, s.vehicles[issuedEnt].owner = false, false
    at(s, 1, nil)
    Mock.run(s, 40000)
    lu.assertNotNil(s.vehicles[occupiedEnt], "personer i køretøjet")
    lu.assertNotNil(s.vehicles[issuedEnt], "udleveret")
end

function TestFleetGarage.testRestartOfSxFleetRebindsWithoutNewEntities()
    local s = oneVehicle()
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    local ent = fleetVehicles(s)[1]
    Mock.stop(s, RES)
    local text = boot(s)
    lu.assertStrContains(text, "(1 genkendt efter genstart, 0 til afklaring)")
    Mock.run(s, 3000)
    lu.assertEquals(#s.created, 1, "ingen ny entity")
    lu.assertNotNil(s.vehicles[ent])
end

function TestFleetGarage.testClassicModelKeepsParkedVehiclesInTheDatabase()
    local s = oneVehicle({ garage = 'return { Model = "classic", Stations = { vestby = { label = "Vestby", '
        .. 'spaces = { { id = "p01", coords = { x = 438.4, y = -1018.3, z = 27.7, h = 90.0 } } } } } }' })
    at(s, 1, CENTER)
    Mock.run(s, 5000)
    lu.assertEquals(#s.created, 0)
end

function TestFleetGarage.testPermanentModelNeedsExperimentalFlag()
    local s = world({ garage = 'return { Model = "permanent", Stations = {} }' })
    local text = boot(s)
    lu.assertStrContains(text, "kræver Experimental.Permanent = true")
    lu.assertStrContains(text, "Garagemotoren er ikke startet")
    lu.assertStrContains(text, "Status: klar", "resten af sx-fleet kører")
end

function TestFleetGarage.testSpawnsAreSpreadOverTicks()
    local s = world()
    at(s, 1, nil)
    boot(s)
    for i = 1, 4 do create(s, ("bravo police vestby p0%d"):format(i)) end
    at(s, 1, CENTER)
    Mock.run(s, 500)
    lu.assertTrue(#s.created <= 2, "højst SpawnsPerTick pr. omgang")
    Mock.run(s, 2000)
    lu.assertEquals(#s.created, 4)
end

function TestFleetGarage.testAdminCommandNeedsAce()
    local s = oneVehicle()
    lu.assertStrContains(table.concat({ console(s, "sx-fleet:vehicle list", 1) }), "")
    local ev = events(s, "admin:print", 1)
    lu.assertEquals(ev[1], "Du har ikke adgang til køretøjsadministration.")
    s.aces["1"] = { ["sx-fleet.admin"] = true }
    console(s, "sx-fleet:vehicle list", 1)
    lu.assertStrContains(events(s, "admin:print", 1)[1], "Bravo 01 · FL00001")
end

-- Udlevering, aflevering, overdragelse, nøgler og lås (F2) ---------------------------------------------------
-- Flere spillere: 1 betjent (Ida), 2 civil (Bo), 3 flådeansvarlig (Kim), 4 betjent (Ane), 5 mekaniker (Mads).

local TERMINAL = { x = 441.8, y = -1013.4, z = 28.6 }
local MECHANIC = { name = "mechanic", label = "Mekaniker", grade = 0, onDuty = true }

local function team(opts)
    local s = world(opts)
    s.esx.add(4, { identifier = "char1:ddd", job = POLICE, firstName = "Ane", lastName = "Lind" })
    s.esx.add(5, { identifier = "char1:eee", job = MECHANIC, firstName = "Mads", lastName = "Smed" })
    for src = 1, 5 do at(s, src, TERMINAL) end
    boot(s)
    create(s, "bravo police vestby p01")
    create(s, "bravo police2 vestby p02")
    Mock.run(s, 1500) -- spillerne står ved stationen: begge køretøjer indlæses
    Mock.takeClientEvents(s)
    return s
end

local function rpc(s, src, name, data)
    local id = rid()
    Mock.netEvent(s, RES .. ":sv:" .. name, src, { v = 1, reqId = id, data = data or {} })
    Mock.run(s, 100)
    for _, ev in ipairs(Mock.takeClientEvents(s, src)) do
        if ev.name == RES .. ":cl:sys:reply" and ev.args[1].reqId == id then return ev.args[1] end
    end
    error("intet svar på " .. name)
end

local function rtOf(s, unit)
    for _, rt in pairs(engine(s).vehicles) do
        if rt.row.unit == unit then return rt end
    end
end

local function activeIssues(s)
    local list = {}
    for _, i in pairs(s.db.fleet.issues) do
        if i.state == "active" then list[#list + 1] = i end
    end
    return list
end

local function reason(r) return r.err and r.err.details and r.err.details.reason end

local function lock(s, src, unit)
    local ent = rtOf(s, unit).entity
    local c = s.coords[ent]
    local saved = s.coords[100 + src]
    at(s, src, { x = c.x + 1.5, y = c.y, z = c.z }) -- spilleren går hen til bilen
    local r = rpc(s, src, "vehicle:lock", { netId = s.vehicles[ent].netId })
    s.coords[100 + src] = saved
    return r
end

local TestFleetIssue = {}

function TestFleetIssue.testOfficerSeesAvailableVehiclesAtTerminal()
    local s = team()
    local r = rpc(s, 1, "terminal:open")
    lu.assertTrue(r.ok)
    local v = r.data.view
    lu.assertEquals(v.station.label, "Vestby Station")
    lu.assertEquals(#v.vehicles, 2)
    lu.assertEquals(v.vehicles[1].unit, "Bravo 01")
    lu.assertEquals(v.vehicles[1].status, "available")
    lu.assertTrue(v.can["vehicle.issue"])
    lu.assertNil(v.vehicles[1].vehicleUid, "vehicleUid sendes aldrig til spilleren")
    lu.assertFalse(rpc(s, 2, "terminal:open").ok, "civile har ingen adgang")
    at(s, 1, CENTER)
    local far = rpc(s, 1, "terminal:open")
    lu.assertFalse(far.ok)
    lu.assertEquals(reason(far), "not_at_terminal")
end

function TestFleetIssue.testIssueRegistersOfficerVehicleTimeKmAndFuel()
    local s = team()
    local rt = rtOf(s, "Bravo 01")
    Mock.netEvent(s, RES .. ":sv:garage:applied", 1, { netId = rt.netId, token = rt.token })
    Mock.netEvent(s, RES .. ":sv:garage:sample", 1, { netId = rt.netId, token = rt.token, condition = DAMAGED })
    local r = rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    lu.assertTrue(r.ok, reason(r))
    local list = activeIssues(s)
    lu.assertEquals(#list, 1)
    local i = list[1]
    lu.assertEquals(i.char_id, "char1:aaa")
    lu.assertEquals(i.holder_name, "Ida Holm")
    lu.assertEquals(i.vehicle_uid, rt.row.vehicle_uid)
    lu.assertTrue(i.issued_at > 0)
    lu.assertEquals(i.odometer_start_m, 0)
    lu.assertEquals(i.fuel_start, 41)
    lu.assertEquals(i.chain_id, i.issue_id)
    lu.assertEquals(s.vehicles[rt.entity].locked, 1, "betjenten overtager bilen: låst op")
    lu.assertEquals(rt.row.issue_state, "issued")
    lu.assertStrContains(historyTypes(s), "vehicle.issued")
    local grants = {}
    for _, gr in pairs(s.db.fleet.grants) do grants[#grants + 1] = gr end
    lu.assertEquals(#grants, 1)
    lu.assertEquals(grants[1].kind, "issue")
    lu.assertEquals(grants[1].vehicle_uid, rt.row.vehicle_uid, "nøglen er knyttet til vehicleUid")
    lu.assertEquals(r.data.view.vehicles[1].status, "mine")
    -- Én personlig udlevering pr. betjent og én pr. køretøj.
    lu.assertEquals(reason(rpc(s, 1, "vehicle:issue", { unit = "Bravo 02" })), "holder_has_issue")
    lu.assertEquals(reason(rpc(s, 4, "vehicle:issue", { unit = "Bravo 01" })), "vehicle_issued")
    lu.assertEquals(#activeIssues(s), 1)
end

function TestFleetIssue.testKmCountedWithGuardAndReturnEndsIssue()
    local s = team()
    lu.assertTrue(rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" }).ok)
    local rt = rtOf(s, "Bravo 01")
    local ent = rt.entity
    s.vehicles[ent].seats[-1] = 101 -- Ida kører
    local c = s.coords[ent]
    for _ = 1, 10 do -- 10 × 20 m på 0,5 s = 40 m/s
        c.x = c.x + 20
        Mock.run(s, 500)
    end
    c.x = c.x + 5000 -- teleport: tæller ikke
    Mock.run(s, 500)
    c.x = c.x - 5200 -- tilbage ved stationen (også et spring)
    Mock.run(s, 500)
    s.vehicles[ent].seats[-1] = nil -- Ida stiger ud
    lu.assertFalse(rpc(s, 2, "vehicle:return", { unit = "Bravo 01" }).ok, "civile kan ikke aflevere")
    local r = rpc(s, 1, "vehicle:return", { unit = "Bravo 01" })
    lu.assertTrue(r.ok, reason(r))
    local i = select(2, next(s.db.fleet.issues))
    lu.assertEquals(i.state, "returned")
    lu.assertTrue(i.odometer_end_m >= 190 and i.odometer_end_m <= 210, tostring(i.odometer_end_m))
    lu.assertEquals(rt.row.issue_state, "parked")
    lu.assertEquals(s.db.fleet.register[rt.row.vehicle_uid].issue_state, "parked")
    lu.assertTrue(s.db.fleet.register[rt.row.vehicle_uid].odometer_m >= 190)
    for _, gr in pairs(s.db.fleet.grants) do lu.assertNotNil(gr.revoked_at, "nøglen er tilbagekaldt") end
    lu.assertNil(s.vehicles[ent], "bilen er fjernet og vender tilbage til sin plads")
    lu.assertStrContains(historyTypes(s), "vehicle.returned")
    Mock.run(s, 1500)
    lu.assertNotNil(rtOf(s, "Bravo 01").entity, "indlæst igen på pladsen")
    lu.assertEquals(s.vehicles[rtOf(s, "Bravo 01").entity].locked, 2)
    lu.assertEquals(#activeIssues(s), 0)
end

function TestFleetIssue.testReturnNeedsStationAndEmptyVehicle()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[0] = 104
    lu.assertEquals(reason(rpc(s, 1, "vehicle:return", { unit = "Bravo 01" })), "occupied")
    s.vehicles[rt.entity].seats[0] = nil
    s.coords[rt.entity].x = s.coords[rt.entity].x + 500
    lu.assertEquals(reason(rpc(s, 1, "vehicle:return", { unit = "Bravo 01" })), "not_at_station")
    lu.assertEquals(#activeIssues(s), 1)
end

function TestFleetIssue.testNoTransferInF2()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    lu.assertFalse(Mock.netEvent(s, RES .. ":sv:vehicle:transfer", 1, { v = 1, reqId = rid(), data = {} }),
        "overdragelse findes ikke i F2")
    lu.assertNil(rpc(s, 1, "terminal:open").data.view.officers)
    lu.assertEquals(reason(lock(s, 4, "Bravo 01")), "no_access", "en anden betjent har ingen nøgle")
end

function TestFleetIssue.testReturnClearsLastPositionSoRestartUsesTheSpace()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = 101
    local c = s.coords[rt.entity]
    for _ = 1, 10 do
        c.y = c.y + 15
        Mock.run(s, 500)
    end
    Mock.run(s, 61000) -- positionen gemmes undervejs
    lu.assertNotNil(s.db.fleet.register[rt.row.vehicle_uid].last_position)
    c.y = c.y - 150 -- tilbage ved stationen
    Mock.run(s, 500)
    s.vehicles[rt.entity].seats[-1] = nil
    lu.assertTrue(rpc(s, 1, "vehicle:return", { unit = "Bravo 01" }).ok)
    lu.assertNil(s.db.fleet.register[rt.row.vehicle_uid].last_position, "parkeret: ingen gammel position")
    -- Ny udlevering og genstart før næste gemning: bilen genskabes på sin plads, ikke på den gamle position.
    Mock.run(s, 1500)
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    Mock.stop(s, RES)
    for e in pairs(s.vehicles) do s.vehicles[e], s.coords[e] = nil, nil end
    s.kvp, s.created = {}, {}
    boot(s)
    Mock.run(s, 1500)
    local ent
    for _, e in ipairs(s.created) do
        if s.vehicles[e] and s.vehicles[e].plate == "FL00001" then ent = e end
    end
    lu.assertNotNil(ent, "genskabt")
    lu.assertTrue(math.abs(s.coords[ent].y - SPACES.p01.y) < 1, "på pladsen")
end

function TestFleetIssue.testPatrolMembersMayUseThePatrolVehicle()
    local s = team()
    s.states["sx-bifrost"] = "started"
    s.exports["sx-bifrost"] = { GetUnitForPlayer = function(src)
        if src == 1 or src == 4 then
            return { ok = true, data = { unitId = "U1", members = {
                { charId = "char1:aaa", state = "active" }, { charId = "char1:ddd", state = "active" } } } }
        end
        return { ok = false, err = { code = "not_found" } }
    end }
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local l = lock(s, 4, "Bravo 01")
    lu.assertTrue(l.ok, reason(l))
    lu.assertEquals(l.data.access, "patrol")
    lu.assertEquals(reason(lock(s, 3, "Bravo 01")), "no_access", "ikke i patruljen")
    -- Patruljens medlem kan aflevere patruljens bil.
    lu.assertTrue(rpc(s, 4, "vehicle:return", { unit = "Bravo 01" }).ok)
    lu.assertEquals(#activeIssues(s), 0)
end

function TestFleetIssue.testPatrolAccessCanBeTurnedOff()
    local s = team({ })
    s.saved[RES .. "/config/config.lua"] = 'return { Keys = { PatrolAccess = false } }\n'
    Mock.stop(s, RES)
    boot(s)
    Mock.run(s, 1500)
    s.states["sx-bifrost"] = "started"
    s.exports["sx-bifrost"] = { GetUnitForPlayer = function()
        return { ok = true, data = { members = { { charId = "char1:aaa", state = "active" } } } }
    end }
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    lu.assertEquals(reason(lock(s, 4, "Bravo 01")), "no_access")
end

function TestFleetIssue.testMechanicAndTowAccessAreSeparateAndLogged()
    local s = team()
    lu.assertFalse(rpc(s, 1, "access:grant", { unit = "Bravo 01", kind = "mechanic" }).ok, "betjente kan ikke")
    local r = rpc(s, 5, "access:grant", { unit = "Bravo 01", kind = "mechanic" })
    lu.assertTrue(r.ok, reason(r))
    local t = rpc(s, 5, "access:grant", { unit = "Bravo 02", kind = "tow" })
    lu.assertTrue(t.ok)
    local kinds = {}
    for _, gr in pairs(s.db.fleet.grants) do kinds[#kinds + 1] = gr.kind .. ":" .. tostring(gr.expires_at ~= nil) end
    table.sort(kinds)
    lu.assertEquals(kinds, { "mechanic:true", "tow:true" })
    lu.assertStrContains(historyTypes(s), "access.granted,access.granted")
    local l = lock(s, 5, "Bravo 01")
    lu.assertTrue(l.ok)
    lu.assertEquals(l.data.access, "mechanic")
    local audit = {}
    for _, a in pairs(s.db.core.data.sx_fleet_.audit) do
        if a.action ~= "admin.vehicles" then audit[#audit + 1] = a.action end
    end
    table.sort(audit)
    lu.assertEquals(table.concat(audit, ","), "access.mechanic,access.tow,vehicle.lock")
    -- Adgangen udløber af sig selv.
    Mock.run(s, 61 * 60 * 1000)
    lu.assertEquals(reason(lock(s, 5, "Bravo 01")), "no_access")
end

function TestFleetIssue.testEndingIssueKeepsOtherValidAccess()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    rpc(s, 5, "access:grant", { unit = "Bravo 01", kind = "mechanic" })
    lu.assertTrue(rpc(s, 1, "vehicle:return", { unit = "Bravo 01" }).ok)
    Mock.run(s, 1500)
    lu.assertEquals(reason(lock(s, 1, "Bravo 01")), "no_access", "udleveringens nøgle er væk")
    lu.assertTrue(lock(s, 5, "Bravo 01").ok, "mekanikerens adgang gælder stadig")
end

function TestFleetIssue.testUnauthorisedDriverIsNotFlaggedAsThief()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = rtOf(s, "Bravo 01")
    local before = historyTypes(s)
    s.vehicles[rt.entity].seats[-1] = 102 -- Bo (civil) sætter sig ind og kører
    s.coords[rt.entity].x = s.coords[rt.entity].x + 30
    Mock.run(s, 5000)
    lu.assertEquals(historyTypes(s), before, "ingen tyveri- eller andre hændelser")
    lu.assertEquals(rt.row.availability, "ready")
    lu.assertEquals(rt.state, "loaded")
    lu.assertEquals(#activeIssues(s), 1)
    lu.assertEquals(activeIssues(s)[1].char_id, "char1:aaa")
    -- Uden Fleet-adgang kan han ikke låse, men han registreres ikke som tyv og fjernes ikke fra bilen.
    lu.assertEquals(reason(lock(s, 2, "Bravo 01")), "no_access")
    lu.assertEquals(s.vehicles[rt.entity].seats[-1], 102)
end

function TestFleetIssue.testIssuedVehicleReturnsAfterServerRestart()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = 101
    local c = s.coords[rt.entity]
    for _ = 1, 10 do
        c.y = c.y + 15
        Mock.run(s, 500)
    end
    Mock.run(s, 61000) -- position og km gemmes
    local pos = s.db.fleet.register[rt.row.vehicle_uid].last_position
    lu.assertNotNil(pos)
    -- Servergenstart: alle entities er væk, KVP'en hører til en anden opstart.
    Mock.stop(s, RES)
    for e in pairs(s.vehicles) do s.vehicles[e], s.coords[e] = nil, nil end
    s.kvp = {}
    s.created = {}
    for src = 1, 5 do at(s, src, nil) end
    boot(s)
    Mock.run(s, 1500)
    lu.assertEquals(#s.created, 0)
    at(s, 1, { x = c.x + 10, y = c.y, z = c.z }) -- holderen nærmer sig (ikke oven på pladsen)
    Mock.run(s, 1500)
    lu.assertEquals(#s.created, 1, "genskabt én gang på senest gyldige position")
    local ent = s.created[1]
    lu.assertTrue(math.abs(s.coords[ent].y - c.y) < 1)
    lu.assertEquals(s.vehicles[ent].locked, 2)
    local l = lock(s, 1, "Bravo 01")
    lu.assertTrue(l.ok, reason(l))
    lu.assertFalse(l.data.locked, "holderen kan låse op efter genstart")
end

function TestFleetIssue.testIssuedVehicleLostDuringUseNeedsClarification()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = rtOf(s, "Bravo 01")
    local ent = rt.entity
    s.vehicles[ent], s.coords[ent] = nil, nil
    Mock.emit(s, "entityRemoved", ent)
    local before = #s.created
    Mock.run(s, 30000)
    lu.assertEquals(#s.created, before, "intet automatisk nyt køretøj")
    lu.assertEquals(rt.state, "clarify")
    lu.assertStrContains(console(s, "sx-fleet:vehicle clarify Bravo 01 release"), "afklaret (release)")
    Mock.run(s, 1500)
    lu.assertEquals(#s.created, before + 1)
end

function TestFleetIssue.testAdminCanEndIssueWithoutVehicle()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    lu.assertStrContains(console(s, "sx-fleet:vehicle end Bravo 01"), "Udleveringen af Bravo 01 er afsluttet")
    local i = select(2, next(s.db.fleet.issues))
    lu.assertEquals(i.state, "ended")
    lu.assertEquals(i.ended_reason, "admin")
    lu.assertStrContains(historyTypes(s), "vehicle.ended")
end

-- Stand, fejlmeldinger og service (F3) ----------------------------------------------------------------------

local function sampleFor(s, unit, condition)
    local rt = rtOf(s, unit)
    Mock.netEvent(s, RES .. ":sv:garage:applied", 1, { netId = rt.netId, token = rt.token })
    Mock.netEvent(s, RES .. ":sv:garage:sample", 1, { netId = rt.netId, token = rt.token, condition = condition })
    return rt
end

local WRECK = { engine = -4000, body = 120, tank = 400, fuel = 30, dirt = 9, tyres = { 0, 1 }, doors = { 0 },
    windows = { 0, 1, 2 } }

local function statusOf(view, unit)
    for _, v in ipairs(view.vehicles) do
        if v.unit == unit then return v end
    end
end

local TestFleetCondition = {}

function TestFleetCondition.testPhysicalStateFromOwnerSamplesOnly()
    local s = team()
    local rt = sampleFor(s, "Bravo 01", DAMAGED)
    lu.assertEquals(rt.row.physical, "damaged")
    sampleFor(s, "Bravo 01", WRECK)
    lu.assertEquals(rt.row.physical, "damaged", "én måling er ikke nok til ødelagt")
    sampleFor(s, "Bravo 01", WRECK)
    lu.assertEquals(rt.row.physical, "destroyed")
    lu.assertEquals(s.db.fleet.register[rt.row.vehicle_uid].physical, "destroyed")
    lu.assertStrContains(historyTypes(s), "condition.physical")
    lu.assertEquals(rt.row.availability, "ready", "ødelagt ændrer ikke tilgængelighed, kassation eller tyveri")
    lu.assertEquals(reason(rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })), "destroyed")
    lu.assertEquals(statusOf(rpc(s, 1, "terminal:open").data.view, "Bravo 01").status, "destroyed")
end

function TestFleetCondition.testBlockingFaultOnReturnAndClearing()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    lu.assertEquals(reason(rpc(s, 1, "vehicle:return", { unit = "Bravo 01", faultKind = "blocking", faultText = "" })),
        "fault_text")
    local r = rpc(s, 1, "vehicle:return", { unit = "Bravo 01", faultKind = "blocking", faultText = "Bremser hviner" })
    lu.assertTrue(r.ok, reason(r))
    local rt = rtOf(s, "Bravo 01")
    lu.assertEquals(rt.row.availability, "not_ready")
    local v = statusOf(r.data.view, "Bravo 01")
    lu.assertEquals(v.status, "not_ready")
    lu.assertEquals(v.faults[1].text, "Bremser hviner")
    lu.assertEquals(reason(rpc(s, 4, "vehicle:issue", { unit = "Bravo 01" })), "not_ready")
    lu.assertFalse(rpc(s, 1, "vehicle:clear", { unit = "Bravo 01" }).ok, "betjente kan ikke ophæve")
    local c = rpc(s, 5, "vehicle:clear", { unit = "Bravo 01" })
    lu.assertTrue(c.ok, reason(c))
    lu.assertEquals(rt.row.availability, "ready")
    lu.assertEquals(s.db.fleet.register[rt.row.vehicle_uid].availability, "ready")
    for _, f in pairs(s.db.fleet.faults) do lu.assertNotNil(f.cleared_at, "lukket, ikke slettet") end
    lu.assertStrContains(historyTypes(s), "vehicle.fault_reported")
    lu.assertStrContains(historyTypes(s), "vehicle.faults_cleared")
    lu.assertTrue(rpc(s, 4, "vehicle:issue", { unit = "Bravo 01" }).ok)
end

function TestFleetCondition.testNormalFaultIsOnlyANote()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local r = rpc(s, 1, "vehicle:return", { unit = "Bravo 01", faultKind = "normal", faultText = "Ridse i døren" })
    lu.assertTrue(r.ok)
    lu.assertEquals(rtOf(s, "Bravo 01").row.availability, "ready")
    lu.assertEquals(statusOf(r.data.view, "Bravo 01").faults[1].kind, "normal")
    lu.assertTrue(rpc(s, 4, "vehicle:issue", { unit = "Bravo 01" }).ok)
end

function TestFleetCondition.testServiceReminderInBalancedProfile()
    local s = team()
    local rt = rtOf(s, "Bravo 01")
    rt.row.odometer_m = 15200000 -- 15.200 km
    local v = statusOf(rpc(s, 1, "terminal:open").data.view, "Bravo 01")
    lu.assertEquals(v.serviceMode, "reminder")
    lu.assertTrue(v.serviceKm <= 0)
    lu.assertTrue(rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" }).ok, "påmindelse spærrer ikke")
end

function TestFleetCondition.testServiceBlocksInRealisticProfileUntilDone()
    local s = world()
    s.esx.add(5, { identifier = "char1:eee", job = MECHANIC, firstName = "Mads", lastName = "Smed" })
    s.saved[RES .. "/config/config.lua"] = 'return { Profile = "realistic" }\n'
    for src = 1, 5 do at(s, src, TERMINAL) end
    boot(s)
    create(s, "bravo police vestby p01")
    Mock.run(s, 1500)
    local rt = rtOf(s, "Bravo 01")
    rt.row.odometer_m = 15000000
    lu.assertEquals(reason(rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })), "service_due")
    local d = rpc(s, 5, "vehicle:service", { unit = "Bravo 01" })
    lu.assertTrue(d.ok, reason(d))
    lu.assertEquals(s.db.fleet.register[rt.row.vehicle_uid].service_due_m, 30000000)
    lu.assertStrContains(historyTypes(s), "vehicle.serviced")
    lu.assertTrue(rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" }).ok)
end

function TestFleetCondition.testJumpsAreLoggedNotCounted()
    local s = team()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = 101
    Mock.run(s, 500)
    s.coords[rt.entity].x = s.coords[rt.entity].x + 3000
    Mock.run(s, 1000)
    lu.assertStrContains(historyTypes(s), "odometer.rejected")
    lu.assertTrue((rt.trip and rt.trip.odometer or 0) < 1)
end

-- Værksted og bjærgning (F4) -------------------------------------------------------------------------------

local function teamWith(config)
    local s = world()
    s.esx.add(4, { identifier = "char1:ddd", job = POLICE, firstName = "Ane", lastName = "Lind" })
    s.esx.add(5, { identifier = "char1:eee", job = MECHANIC, firstName = "Mads", lastName = "Smed" })
    if config then s.saved[RES .. "/config/config.lua"] = config end
    for src = 1, 5 do at(s, src, TERMINAL) end
    boot(s)
    create(s, "bravo police vestby p01")
    create(s, "bravo police2 vestby p02")
    Mock.run(s, 1500)
    Mock.takeClientEvents(s)
    return s
end

local function lastApply(s, src)
    local list = events(s, "garage:apply", src or 1)
    return list[#list]
end

local function orders(s)
    local found = {}
    for _, w in pairs(s.db.fleet.workorders) do found[#found + 1] = w end
    return found
end

local TestFleetWorkshop = {}

function TestFleetWorkshop.testCheckInRepairReleaseKeepsIdentityKmAndFuel()
    local s = teamWith()
    local rt = sampleFor(s, "Bravo 01", DAMAGED)
    rt.row.odometer_m = 12345
    local before = { uid = rt.row.vehicle_uid, vin = rt.row.vin, unit = rt.row.unit, plate = rt.row.plate }
    local c = rpc(s, 1, "workshop:checkin", { unit = "Bravo 01" })
    lu.assertTrue(c.ok, reason(c))
    lu.assertEquals(statusOf(c.data.view, "Bravo 01").status, "workshop")
    lu.assertTrue(statusOf(c.data.view, "Bravo 01").workorder.estimate > 0)
    lu.assertEquals(rt.row.availability, "workshop")
    lu.assertNotNil(rt.entity, "værkstedet er på stationen: bilen står på sin plads")
    lu.assertEquals(reason(rpc(s, 4, "vehicle:issue", { unit = "Bravo 01" })), "in_workshop")
    lu.assertFalse(rpc(s, 1, "workshop:repair", { unit = "Bravo 01" }).ok, "betjente reparerer ikke")
    Mock.takeClientEvents(s)
    local r = rpc(s, 5, "workshop:repair", { unit = "Bravo 01" })
    lu.assertTrue(r.ok, reason(r))
    local row = s.db.fleet.register[rt.row.vehicle_uid]
    lu.assertEquals(row.physical, "intact")
    lu.assertStrContains(row.vehicle_condition, '"tyres":[]')
    lu.assertStrContains(row.vehicle_condition, '"fuel":41', "brændstof ændres ikke")
    Mock.run(s, 1000)
    local a = lastApply(s)
    lu.assertTrue(a.fix, "ejeren reparerer entity'en med SetVehicleFixed")
    lu.assertEquals(a.condition.body, 1000)
    -- En gammel måling fra før reparationen overskriver ikke reparationen.
    Mock.netEvent(s, RES .. ":sv:garage:sample", 1, { netId = rt.netId, token = rt.token, condition = DAMAGED })
    lu.assertEquals(rt.sample.body, 1000)
    lu.assertEquals(statusOf(rpc(s, 1, "terminal:open").data.view, "Bravo 01").workorder.state, "repaired")
    local rel = rpc(s, 5, "workshop:release", { unit = "Bravo 01" })
    lu.assertTrue(rel.ok, reason(rel))
    lu.assertEquals(rt.row.availability, "ready")
    lu.assertEquals(rt.row.odometer_m, 12345, "kilometertal uændret")
    lu.assertEquals({ uid = rt.row.vehicle_uid, vin = rt.row.vin, unit = rt.row.unit, plate = rt.row.plate }, before)
    lu.assertEquals(orders(s)[1].state, "released")
    lu.assertStrContains(historyTypes(s), "workshop.checked_in")
    lu.assertStrContains(historyTypes(s), "workshop.repaired")
    lu.assertStrContains(historyTypes(s), "workshop.released")
    lu.assertTrue(rpc(s, 4, "vehicle:issue", { unit = "Bravo 01" }).ok)
end

function TestFleetWorkshop.testOverLimitNeedsApproval()
    local s = teamWith()
    s.esx.add(3, { identifier = "char1:ccc", job = CHIEF, firstName = "Kim", lastName = "Lund" })
    sampleFor(s, "Bravo 01", WRECK)
    rpc(s, 1, "workshop:checkin", { unit = "Bravo 01" })
    local r = rpc(s, 5, "workshop:repair", { unit = "Bravo 01" })
    lu.assertEquals(reason(r), "over_limit")
    lu.assertTrue(rpc(s, 3, "workshop:repair", { unit = "Bravo 01" }).ok, "flådeansvarlig godkender")
end

function TestFleetWorkshop.testRealisticReleaseOnlyByFleetManager()
    local s = teamWith('return { Profile = "realistic" }\n')
    s.esx.add(3, { identifier = "char1:ccc", job = CHIEF, firstName = "Kim", lastName = "Lund" })
    sampleFor(s, "Bravo 01", DAMAGED)
    rpc(s, 1, "workshop:checkin", { unit = "Bravo 01" })
    lu.assertEquals(orders(s)[1].profile, "realistic", "profilen gemmes på ordren")
    lu.assertTrue(rpc(s, 5, "workshop:repair", { unit = "Bravo 01" }).ok)
    lu.assertEquals(reason(rpc(s, 5, "workshop:release", { unit = "Bravo 01" })), "release_strict")
    lu.assertTrue(rpc(s, 3, "workshop:release", { unit = "Bravo 01" }).ok)
end

function TestFleetWorkshop.testSimpleProfileRepairsInOneActiveStep()
    local s = teamWith('return { Profile = "simple" }\n')
    local rt = sampleFor(s, "Bravo 01", DAMAGED)
    lu.assertEquals(rt.row.physical, "damaged")
    local r = rpc(s, 5, "workshop:repair", { unit = "Bravo 01" })
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals(rt.row.physical, "intact")
    lu.assertEquals(rt.row.availability, "ready")
    lu.assertEquals(orders(s)[1].state, "released")
end

function TestFleetWorkshop.testTowIssuedVehicleEndsIssueAndOpensWorkorder()
    local s = teamWith()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = sampleFor(s, "Bravo 01", DAMAGED)
    local ent = rt.entity
    s.vehicles[ent].seats[-1] = 101
    local c = s.coords[ent]
    for _ = 1, 10 do
        c.x = c.x + 20
        Mock.run(s, 500)
    end
    c.x = c.x + 1000 -- efterladt langt væk (springet tæller ikke)
    Mock.run(s, 500)
    s.vehicles[ent].seats[-1] = nil
    lu.assertFalse(rpc(s, 1, "workshop:tow", { unit = "Bravo 01" }).ok, "betjente bjærger ikke")
    local t = rpc(s, 5, "workshop:tow", { unit = "Bravo 01" })
    lu.assertTrue(t.ok, reason(t))
    local issue = select(2, next(s.db.fleet.issues))
    lu.assertEquals(issue.state, "ended")
    lu.assertEquals(issue.ended_reason, "towed")
    lu.assertTrue(issue.odometer_end_m >= 190)
    for _, gr in pairs(s.db.fleet.grants) do lu.assertNotNil(gr.revoked_at) end
    local tow = select(2, next(s.db.fleet.tows))
    lu.assertEquals(tow.fee, 1800)
    lu.assertNotNil(tow.issue_id)
    lu.assertEquals(orders(s)[1].tow_id, tow.tow_id)
    lu.assertNil(s.vehicles[ent], "fjernet, hvor den stod")
    lu.assertEquals(rt.row.availability, "workshop")
    Mock.run(s, 1500)
    local a = lastApply(s)
    lu.assertNotNil(a, "genindlæst på sin plads ved stationen")
    lu.assertEquals(a.condition.body, 650, "skaderne følger med, intet repareret")
    lu.assertFalse(a.fix)
    lu.assertTrue(math.abs(s.coords[rt.entity].x - SPACES.p01.x) < 1)
end

function TestFleetWorkshop.testOccupiedVehicleIsNeverTowed()
    local s = teamWith()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = 101
    lu.assertEquals(reason(rpc(s, 5, "workshop:tow", { unit = "Bravo 01" })), "occupied")
    lu.assertEquals(#activeIssues(s), 1)
end

function TestFleetWorkshop.testTowingALostVehicleResolvesClarification()
    local s = teamWith()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    local rt = rtOf(s, "Bravo 01")
    local ent = rt.entity
    s.vehicles[ent], s.coords[ent] = nil, nil
    Mock.emit(s, "entityRemoved", ent)
    Mock.run(s, 1000)
    lu.assertEquals(rt.state, "clarify")
    lu.assertTrue(rpc(s, 5, "workshop:tow", { unit = "Bravo 01" }).ok)
    Mock.run(s, 1500)
    lu.assertEquals(rt.state, "loaded", "tilbage på pladsen")
    lu.assertEquals(rt.row.availability, "workshop")
    lu.assertEquals(#activeIssues(s), 0)
end

function TestFleetWorkshop.testNoAutomaticRepairOnReturnOrRestart()
    local s = teamWith()
    rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    sampleFor(s, "Bravo 01", DAMAGED)
    lu.assertTrue(rpc(s, 1, "vehicle:return", { unit = "Bravo 01" }).ok)
    Mock.stop(s, RES)
    for e in pairs(s.vehicles) do s.vehicles[e], s.coords[e] = nil, nil end
    s.kvp = {}
    boot(s)
    Mock.run(s, 1500)
    local found
    for _, ev in ipairs(Mock.takeClientEvents(s, 1)) do
        if ev.name == RES .. ":cl:garage:apply" and ev.args[1].plate == "FL00001" then found = ev.args[1] end
    end
    lu.assertNotNil(found)
    lu.assertEquals(found.condition.body, 650)
    lu.assertEquals(found.condition.fuel, 41)
    lu.assertFalse(found.fix)
end

-- Katalog, udstyr og materiel (F5) ---------------------------------------------------------------------------
-- Betjente: "Materiel og udstyr" ved bilen (ox_target). Mekaniker: "Værksted" på bilen i et værkstedsområde.
-- Portalen viser register, stamkort og katalog (kun visning).

local WORKSHOP = { x = 462.6, y = -1014.5, z = 28.1 } -- værkstedsområdet "hal" i config/garage.lua

local function eqOf(v, item)
    for _, e in ipairs(v.equipment or {}) do
        if e.item == item then return e end
    end
end

local function kitOf(v, item)
    for _, k in ipairs(v.kit or {}) do
        if k.item == item then return k end
    end
end

local function view(s, src)
    at(s, src or 1, TERMINAL)
    return rpc(s, src or 1, "terminal:open").data.view
end

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function toWorkshop(s, unit)
    local rt = rtOf(s, unit)
    s.coords[rt.entity] = { x = WORKSHOP.x, y = WORKSHOP.y, z = WORKSHOP.z }
    return rt
end

-- Spilleren går hen til bilen og bruger target-menuen.
local function car(s, src, name, unit, data)
    local rt = rtOf(s, unit)
    local c = s.coords[rt.entity]
    at(s, src, { x = c.x + 2.0, y = c.y, z = c.z })
    data = data or {}
    data.netId = rt.netId
    return rpc(s, src, name, data)
end

local function panelOf(r) return r.data and r.data.panel end

local TestFleetEquipment = {}

function TestFleetEquipment.testModelProfileIsCopiedToTheVehicle()
    local s = teamWith()
    local p = panelOf(car(s, 1, "vehicle:panel", "Bravo 01", { mode = "check" }))
    lu.assertEquals(p.unit, "Bravo 01")
    local sine = eqOf(p, "sine")
    lu.assertEquals({ sine.compat, sine.required, sine.installed, sine.func }, { "fixed", true, true, "ok" })
    local anpg = eqOf(p, "anpg")
    lu.assertEquals({ anpg.compat, anpg.required, anpg.installed }, { "retrofit", false, false })
    lu.assertEquals(anpg.label, "ANPG")
    lu.assertEquals(#p.equipment, 6)
    lu.assertEquals({ kitOf(p, "cones").standard, kitOf(p, "cones").quantity }, { 6, 6 })
    lu.assertEquals(p.kitShort, 0)
    lu.assertEquals(count(s.db.fleet.equipment), 12, "to køretøjer · seks typer udstyr")
    lu.assertNotNil(rtOf(s, "Bravo 01").row.equipment_at)
    lu.assertEquals(s.bags[rtOf(s, "Bravo 01").entity].sxFleet, "Bravo 01", "statebag til target")
end

function TestFleetEquipment.testCatalogChangesNeverChangeExistingVehicles()
    local s = teamWith()
    Mock.stop(s, RES)
    s.saved[RES .. "/config/config.lua"] = 'return { Models = { default = { equipment = { video = '
        .. '{ mode = "fixed", required = true } }, kit = { torch = 1 } } } }\n'
    boot(s)
    for src = 1, 5 do at(s, src, TERMINAL) end
    Mock.run(s, 1500)
    local p = panelOf(car(s, 1, "vehicle:panel", "Bravo 01", { mode = "check" }))
    lu.assertNotNil(eqOf(p, "sine"), "eksisterende køretøj beholder sin profil")
    lu.assertEquals(eqOf(p, "video").installed, false)
    lu.assertEquals(#p.kit, 7)
    at(s, 1, TERMINAL)
    create(s, "bravo police vestby p03")
    Mock.run(s, 1500)
    local new = panelOf(car(s, 1, "vehicle:panel", "Bravo 03", { mode = "check" }))
    lu.assertNil(eqOf(new, "sine"))
    lu.assertEquals({ eqOf(new, "video").compat, eqOf(new, "video").installed }, { "fixed", true })
    lu.assertEquals(#new.kit, 1)
end

function TestFleetEquipment.testRequiredEquipmentFaultMakesVehicleNotOperational()
    local s = teamWith()
    local f = car(s, 1, "equipment:fault", "Bravo 01", { item = "sine", text = "Ingen forbindelse" })
    lu.assertTrue(f.ok, reason(f))
    lu.assertEquals(eqOf(panelOf(f), "sine").text, "Ingen forbindelse")
    lu.assertEquals(panelOf(f).equipmentBlock, "SINE-radio")
    local v = statusOf(view(s), "Bravo 01")
    lu.assertEquals(v.status, "equipment_required")
    lu.assertEquals(v.equipmentBlock, "SINE-radio")
    lu.assertNil(v.equipment, "nøgleskabet/terminalen viser kun tilgængeligheden")
    local i = rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" })
    lu.assertEquals(reason(i), "equipment_required")
    lu.assertEquals(i.err.details.item, "SINE-radio")
    lu.assertEquals(reason(car(s, 4, "equipment:fault", "Bravo 01", { item = "sine" })), "equipment_fault_open")
    lu.assertEquals(car(s, 1, "equipment:repair", "Bravo 01", { item = "sine" }).err.code, "forbidden",
        "betjente reparerer ikke")
    lu.assertEquals(reason(car(s, 5, "equipment:repair", "Bravo 01", { item = "sine" })), "outside_workshop")
    toWorkshop(s, "Bravo 01")
    local r = car(s, 5, "equipment:repair", "Bravo 01", { item = "sine" })
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals(panelOf(r).mode, "workshop")
    lu.assertEquals(statusOf(view(s), "Bravo 01").status, "available")
    lu.assertTrue(rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" }).ok)
    lu.assertStrContains(historyTypes(s), "equipment.fault")
    lu.assertStrContains(historyTypes(s), "equipment.repaired")
end

function TestFleetEquipment.testFaultOnOptionalEquipmentIsOnlyANote()
    local s = teamWith()
    lu.assertTrue(car(s, 1, "equipment:fault", "Bravo 01", { item = "bifrost" }).ok)
    local v = statusOf(view(s), "Bravo 01")
    lu.assertEquals(v.status, "available")
    lu.assertTrue(rpc(s, 1, "vehicle:issue", { unit = "Bravo 01" }).ok)
end

function TestFleetEquipment.testWorkshopWorkOnlyInTheAreaAndNotIssued()
    local s = teamWith()
    toWorkshop(s, "Bravo 01")
    lu.assertEquals(car(s, 1, "equipment:install", "Bravo 01", { item = "anpg" }).err.code, "forbidden",
        "betjente monterer ikke")
    lu.assertEquals(car(s, 1, "vehicle:panel", "Bravo 01", { mode = "workshop" }).err.code, "forbidden")
    local wp = panelOf(car(s, 5, "vehicle:panel", "Bravo 01", { mode = "workshop" }))
    lu.assertEquals({ wp.mode, wp.workshop }, { "workshop", true })
    local i = car(s, 5, "equipment:install", "Bravo 01", { item = "anpg" })
    lu.assertTrue(i.ok, reason(i))
    lu.assertEquals(eqOf(panelOf(i), "anpg").installed, true)
    lu.assertEquals(reason(car(s, 5, "equipment:install", "Bravo 01", { item = "anpg" })), "equipment_installed")
    lu.assertEquals(reason(car(s, 5, "equipment:remove", "Bravo 01", { item = "sine" })), "equipment_fixed")
    Mock.run(s, 3000) -- rate limit: højst tre forsøg i træk
    lu.assertEquals(reason(car(s, 5, "equipment:install", "Bravo 01", { item = "nope" })),
        "equipment_incompatible")
    lu.assertTrue(car(s, 3, "equipment:remove", "Bravo 01", { item = "anpg" }).ok, "flådeansvarlig")
    lu.assertEquals(reason(car(s, 5, "equipment:install", "Bravo 02", { item = "anpg" })), "outside_workshop")
    -- Udleveret: ingen ændring af udstyr, men fejl kan meldes ved bilen.
    at(s, 1, TERMINAL)
    lu.assertTrue(rpc(s, 1, "vehicle:issue", { unit = "Bravo 02" }).ok)
    toWorkshop(s, "Bravo 02")
    Mock.run(s, 3000)
    lu.assertEquals(reason(car(s, 5, "equipment:install", "Bravo 02", { item = "anpg" })), "vehicle_issued")
    lu.assertTrue(car(s, 1, "equipment:fault", "Bravo 02", { item = "bifrost" }).ok)
    local row = s.db.fleet.equipment[rtOf(s, "Bravo 01").row.vehicle_uid .. "/anpg"]
    lu.assertEquals(row.installed, 0)
    lu.assertStrContains(historyTypes(s), "equipment.installed,equipment.removed")
end

function TestFleetEquipment.testPlayerMustStandAtAFleetVehicle()
    local s = teamWith()
    local rt = rtOf(s, "Bravo 01")
    at(s, 1, TERMINAL)
    local far = rpc(s, 1, "vehicle:panel", { netId = rt.netId, mode = "check" })
    lu.assertEquals(reason(far), "too_far")
    lu.assertEquals(reason(rpc(s, 1, "vehicle:panel", { netId = 9999, mode = "check" })), "not_fleet")
    lu.assertFalse(car(s, 2, "vehicle:panel", "Bravo 01", { mode = "check" }).ok, "civile har ingen adgang")
    local info = rpc(s, 5, "target:info")
    lu.assertTrue(info.ok, reason(info))
    lu.assertEquals(#info.data.workshops, 1)
    lu.assertEquals(info.data.workshops[1].radius, 6.0)
    lu.assertTrue(info.data.can["equipment.install"])
    lu.assertFalse(rpc(s, 1, "target:info").data.can["equipment.install"] == true)
end

function TestFleetEquipment.testKitCountAtTheCarAndRefillInTheWorkshop()
    local s = teamWith()
    local c = car(s, 1, "kit:count", "Bravo 01", { counts = { { item = "cones", quantity = 4, damaged = 0 },
        { item = "torch", quantity = 2, damaged = 1 } } })
    lu.assertTrue(c.ok, reason(c))
    lu.assertEquals(panelOf(c).kitShort, 2)
    lu.assertEquals(kitOf(panelOf(c), "cones").quantity, 4)
    lu.assertEquals(statusOf(view(s), "Bravo 01").status, "available", "manglende materiel er kun en bemærkning")
    lu.assertEquals(reason(car(s, 1, "kit:count", "Bravo 01",
        { counts = { { item = "cones", quantity = 1, damaged = 2 } } })), "kit_damaged")
    lu.assertEquals(reason(car(s, 1, "kit:count", "Bravo 01",
        { counts = { { item = "spade", quantity = 1, damaged = 0 } } })), "kit_unknown")
    Mock.run(s, 3000)
    lu.assertFalse(car(s, 1, "kit:count", "Bravo 01",
        { counts = { { item = "cones", quantity = 100, damaged = 0 } } }).ok, "højst 99")
    toWorkshop(s, "Bravo 01")
    lu.assertEquals(car(s, 1, "kit:refill", "Bravo 01").err.code, "forbidden")
    local r = car(s, 5, "kit:refill", "Bravo 01")
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals(panelOf(r).kitShort, 0)
    lu.assertEquals({ kitOf(panelOf(r), "torch").quantity, kitOf(panelOf(r), "torch").damaged }, { 2, 0 })
    lu.assertEquals(reason(car(s, 5, "kit:refill", "Bravo 01")), "kit_nothing")
    lu.assertStrContains(historyTypes(s), "kit.counted")
    lu.assertStrContains(historyTypes(s), "kit.refilled")
end

function TestFleetEquipment.testPortalShowsRegisterRecordAndCatalog()
    local s = teamWith()
    lu.assertTrue(car(s, 1, "equipment:fault", "Bravo 01", { item = "sine" }).ok)
    lu.assertEquals(rpc(s, 1, "portal:vehicles").err.code, "forbidden", "betjente bruger ikke registret")
    local list = rpc(s, 3, "portal:vehicles")
    lu.assertTrue(list.ok, reason(list))
    local v = list.data.vehicles[1]
    lu.assertEquals({ v.unit, v.plate, v.category, v.station, v.status },
        { "Bravo 01", "FL00001", "Almen", "Vestby Station", "equipment_required" })
    lu.assertEquals(#v.equipment, 6)
    lu.assertEquals(#v.kit, 7)
    lu.assertNotNil(v.vin)
    lu.assertTrue(rpc(s, 5, "portal:vehicles").ok, "mekanikeren ser registret")
    local cat = rpc(s, 3, "portal:catalog")
    lu.assertTrue(cat.ok, reason(cat))
    local byModel = {}
    for _, m in ipairs(cat.data.catalog.models) do byModel[m.model] = m end
    lu.assertEquals(byModel.police.profile, "default")
    lu.assertEquals(byModel.police.vehicles, 1)
    lu.assertEquals(byModel.police4.profile, "police4")
    lu.assertEquals(byModel.policet.categories, { "Hundevogn", "Kriminaltekniker", "Kriminaltekniker (Kilo Lima)" })
    lu.assertEquals(#cat.data.catalog.equipment, 6)
    lu.assertEquals(#cat.data.catalog.profiles.default.kit, 7)
    local portal = rpc(s, 3, "portal:open")
    lu.assertTrue(portal.data.actions["fleet.view"])
end

function TestFleetEquipment.testVehiclesFromBeforeF5GetTheProfileOnce()
    local s = teamWith()
    Mock.stop(s, RES)
    for _, r in pairs(s.db.fleet.register) do r.equipment_at = nil end
    s.db.fleet.equipment, s.db.fleet.kit = {}, {}
    local text = boot(s)
    lu.assertStrContains(text, "2 køretøjer fik deres models profil")
    lu.assertEquals(count(s.db.fleet.equipment), 12)
    Mock.stop(s, RES)
    local again = boot(s)
    lu.assertNil(again:find("fik deres models profil", 1, true), "kun én gang")
    lu.assertEquals(count(s.db.fleet.equipment), 12)
    lu.assertStrContains(historyTypes(s), "equipment.initialized")
end

local TestFleetClient = {}

function TestFleetClient.testCommandAsksServerAndOpensOnlyOnYes()
    local s = sim()
    s.output = {}
    Mock.start(s, RES, "client")
    lu.assertNotNil(s.commands.fleet, "kommandoen /fleet findes")
    s.commands.fleet(0, {})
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
    s.commands.fleet(0, {})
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

function TestFleetClient.testVehicleTargetOnlyWithOxTargetAndOnlyOnFleetVehicles()
    local s = sim()
    s.output = {}
    Mock.start(s, RES, "client")
    Mock.run(s, 4000)
    lu.assertNil(s.exports.ox_target, "uden ox_target registreres intet")
    local s2 = sim()
    s2.output = {}
    local options
    s2.states.ox_target = "started"
    s2.exports.ox_target = { addGlobalVehicle = function(o) options = o end, removeGlobalVehicle = function() end }
    Mock.start(s2, RES, "client")
    Mock.run(s2, 4000)
    lu.assertNotNil(options, "ox_target: to valg på køretøjer")
    lu.assertEquals({ options[1].name, options[2].name }, { "sx-fleet:check", "sx-fleet:workshop" })
    lu.assertEquals(options[1].label, "Materiel og udstyr")
    local req
    for _, ev in ipairs(s2.serverEvents) do
        if ev.name == RES .. ":sv:target:info" then req = ev.args[1] end
    end
    lu.assertNotNil(req, "rettigheder og værkstedsområder hentes fra serveren")
    lu.assertFalse(options[1].canInteract(77) and true or false, "ingen rettigheder endnu")
    Mock.netEvent(s2, RES .. ":cl:sys:reply", 0, { v = 1, reqId = req.reqId, ok = true, data = {
        workshops = { { x = 0.0, y = 0.0, z = 0.0, radius = 5.0 } },
        can = { ["equipment.report"] = true, ["kit.count"] = true } } })
    lu.assertFalse(options[1].canInteract(77) and true or false, "ikke en flådebil")
    s2.bags[77] = { sxFleet = "Bravo 01" }
    lu.assertTrue(options[1].canInteract(77) and true or false)
    lu.assertFalse(options[2].canInteract(77) and true or false, "betjenten har ingen værkstedsrettighed")
end

return { TestFleetBoot = TestFleetBoot, TestFleetMigrations = TestFleetMigrations,
    TestFleetAccess = TestFleetAccess, TestFleetClient = TestFleetClient,
    TestFleetGarage = TestFleetGarage, TestFleetIssue = TestFleetIssue,
    TestFleetCondition = TestFleetCondition, TestFleetWorkshop = TestFleetWorkshop,
    TestFleetEquipment = TestFleetEquipment }
