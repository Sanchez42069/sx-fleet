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

-- De ældre tests (F0-F7b) kender ikke organisationen (F11): uden Org i config kører de med den globale model,
-- så ledelse og flådeansvarlige ser hele flåden som før. Organisationstestene sætter selv Org.
local function globalOrg(s)
    local key = RES .. "/config/config.lua"
    local c = s.saved[key]
    if c and not c:find("Org%s*=") then
        s.saved[key] = c:gsub("^%s*return%s*{", 'return { Org = { Model = "global" },', 1)
    end
end

local function boot(s, ms)
    if not s.boot_noglobal then globalOrg(s) end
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
    lu.assertStrContains(text, "sx-fleet 0.12.0 (pre-alpha) · API 0.1 · bridge 0.6.1")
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
    lu.assertStrContains(text, "Database: version 13 af 13")
    lu.assertNotNil(s.db.stores.sx_fleet_, "sx-fleet bruger præfikset sx_fleet_")
    for prefix in pairs(s.db.stores) do lu.assertEquals(prefix, "sx_fleet_", "kun egne tabeller") end
    lu.assertIsNil(s.db.stores.sx_fleet_.lock, "låsen frigives")
    Mock.stop(s, RES)
    local again = boot(s)
    lu.assertStrContains(again, "Databasen er opdateret (version 13).")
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
    function G.GetEntityHeading(e) return s.vehicles[e] and s.vehicles[e].heading or 0.0 end
    function G.GetVehicleType(e) return s.vehicles[e] and s.vehicles[e].type end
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

local function Garage(s)
    return s.env[RES].SxModules.require("server.modules.garage.init").current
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

function TestFleetGarage.testMovedSpaceMovesAnUnmovedCarAfterRestart()
    local garage = function(x)
        return 'return { Stations = { vestby = { label = "Vestby", spaces = { { id = "p01", coords = { x = '
            .. x .. ', y = -1018.3, z = 27.7, h = 90.0 } } } } } }'
    end
    local s = oneVehicle({ garage = garage("438.4") })
    at(s, 1, CENTER)
    Mock.run(s, 1500)
    local old = fleetVehicles(s)[1]
    Mock.stop(s, RES)
    s.saved[RES .. "/config/garage.lua"] = garage("435.4") -- pladsen er rettet i garage.lua
    boot(s)
    Mock.run(s, 6000)
    lu.assertNil(s.vehicles[old], "den gamle entity er fjernet")
    local new = fleetVehicles(s)[1]
    lu.assertNotNil(new, "skabt igen på det nye felt")
    lu.assertTrue(math.abs(s.coords[new].x - 435.4) < 0.01)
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

-- Tilknytning (F11): en administrator (spiller 2) tilknytter en karakter til en kreds eller station.
local function assign(s, char, level, target)
    local had = s.aces["2"]
    s.aces["2"] = { ["sx-fleet.admin"] = true }
    local r = rpc(s, 2, "org:assign", { char = char, level = level, target = target })
    s.aces["2"] = had
    lu.assertTrue(r.ok, tostring(r.err and (r.err.details and r.err.details.reason or r.err.code)))
    return r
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

-- Nøgleskabet og automatisk parkering (F5b) ----------------------------------------------------------------
-- Skabet står ved den gamle terminal (TERMINAL). En nøgle tages ved at trykke på krogen, og bilen afleveres ved at
-- parkere den på en ledig Fleet-plads og hænge nøglen på en tom krog.

local SPACE3 = { x = 453.5, y = -1022.2, z = 28.0 }
local WORKSHOP = { x = 462.6, y = -1014.5, z = 28.1 } -- værkstedsområdet "hal" i config/garage.lua

local function cabinet(s, src)
    at(s, src, TERMINAL)
    local r = rpc(s, src, "cabinet:open")
    return r.ok and r.data.cabinet or nil, r
end

local function hookOf(s, unit, src)
    local cab = cabinet(s, src or 1)
    for _, k in ipairs(cab and cab.keys or {}) do
        if k.unit == unit then return k.hook, k end
    end
end

local function hasKey(s, unit) return hookOf(s, unit) ~= nil end

---Tag nøglen til bilen i skabet. Hænger nøglen der ikke, svarer den som et afslag med årsagen "no_key_in_cabinet".
local function take(s, src, unit)
    local hook = hookOf(s, unit, src)
    if not hook then return { ok = false, err = { details = { reason = "no_key_in_cabinet" } } } end
    return rpc(s, src, "cabinet:take", { hook = hook })
end

---Hæng sin nøgle på den første tomme krog (eller krogen hook).
local function giveBack(s, src, hook)
    local cab = assert(cabinet(s, src))
    if not hook then
        local used = {}
        for _, k in ipairs(cab.keys) do used[k.hook] = true end
        for h = 1, cab.hooks do
            if not used[h] then
                hook = h
                break
            end
        end
    end
    return rpc(s, src, "cabinet:return", { hook = hook })
end

---Kør bilen hen til punktet, stig ud, og vent på den automatiske parkering.
local function parkAt(s, unit, point, ms)
    local rt = rtOf(s, unit)
    local ent = rt.entity
    s.vehicles[ent].seats[-1] = 101
    s.coords[ent] = { x = point.x, y = point.y, z = point.z }
    if point.h then s.vehicles[ent].heading = point.h end
    Mock.run(s, 1500)
    s.vehicles[ent].seats[-1] = nil
    Mock.run(s, ms or 7000)
    return rt
end

local function driveAway(s, unit, dx)
    local rt = rtOf(s, unit)
    local ent = rt.entity
    s.vehicles[ent].seats[-1] = 101
    local c = s.coords[ent]
    for _ = 1, 5 do
        c.x = c.x + (dx or 20)
        Mock.run(s, 500)
    end
    return rt
end

local TestFleetIssue = {}

function TestFleetIssue.testCabinetShowsKeysOfAvailableVehicles()
    local s = team()
    local cab, r = cabinet(s, 1)
    lu.assertTrue(r.ok, reason(r))
    assert(cab)
    lu.assertEquals(cab.station.label, "Vestby Station")
    lu.assertEquals(cab.hooks, 20)
    lu.assertEquals(#cab.keys, 2)
    lu.assertEquals({ cab.keys[1].unit, cab.keys[1].hook, cab.keys[1].plate, cab.keys[1].space },
        { "Bravo 01", 1, "FL00001", "p01" })
    lu.assertEquals(cab.keys[1].model, "police")
    lu.assertNil(cab.keys[1].vehicleUid, "vehicleUid sendes aldrig til spilleren")
    lu.assertNil(cab.keys[1].holder, "skabet viser ingen navne")
    lu.assertFalse(rpc(s, 2, "cabinet:open").ok, "civile har ingen adgang")
    at(s, 1, CENTER)
    lu.assertEquals(reason(rpc(s, 1, "cabinet:open")), "not_at_cabinet")
end

function TestFleetIssue.testTakingAKeyIssuesTheExistingVehicle()
    local s = team()
    local rt = rtOf(s, "Bravo 01")
    local ent = rt.entity
    Mock.netEvent(s, RES .. ":sv:garage:applied", 1, { netId = rt.netId, token = rt.token })
    Mock.netEvent(s, RES .. ":sv:garage:sample", 1, { netId = rt.netId, token = rt.token, condition = DAMAGED })
    local r = take(s, 1, "Bravo 01")
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals(rt.entity, ent, "ingen ny bil: betjenten går ud til den eksisterende")
    local list = activeIssues(s)
    lu.assertEquals(#list, 1)
    lu.assertEquals(list[1].holder_name, "Ida Holm")
    lu.assertEquals(list[1].fuel_start, 41)
    lu.assertEquals(s.vehicles[ent].locked, 1, "låst op")
    lu.assertEquals(r.data.cabinet.holding, "Bravo 01")
    lu.assertEquals(#r.data.cabinet.keys, 1, "nøglen er væk fra krogen")
    -- Nøgleloggen på lågen skriver udleveringen af sig selv.
    local log = r.data.cabinet.log
    lu.assertEquals(#log, 1)
    lu.assertEquals({ log[1].unit, log[1].name }, { "Bravo 01", "Ida Holm" })
    lu.assertNotNil(log[1].out)
    lu.assertNil(log[1].back, "nøglen er stadig ude")
    lu.assertStrContains(historyTypes(s), "vehicle.issued")
    -- Én nøgle pr. betjent, og en anden betjent ser ikke nøglen.
    lu.assertEquals(reason(take(s, 1, "Bravo 02")), "holder_has_issue")
    lu.assertFalse(hasKey(s, "Bravo 01"))
    lu.assertEquals(reason(rpc(s, 4, "cabinet:take", { hook = 1 })), "hook_empty")
end

function TestFleetIssue.testParkingOnAFreeSpaceAndKeyReturnAreSeparate()
    local s = team()
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    local rt = driveAway(s, "Bravo 01")
    Mock.run(s, 1500)
    lu.assertEquals(rt.row.car_state, "away")
    -- At køre gennem en plads registrerer intet.
    s.coords[rt.entity] = { x = SPACE3.x, y = SPACE3.y, z = SPACE3.z }
    Mock.run(s, 3000)
    s.coords[rt.entity].x = SPACE3.x + 40
    Mock.run(s, 6000)
    lu.assertEquals(rt.row.car_state, "away")
    parkAt(s, "Bravo 01", SPACE3)
    lu.assertEquals(rt.row.car_state, "space")
    lu.assertEquals(rt.row.space, "p03", "den nye plads er bilens plads")
    local row = s.db.fleet.register[rt.row.vehicle_uid]
    lu.assertEquals({ row.car_state, row.space }, { "space", "p03" })
    lu.assertStrContains(historyTypes(s), "vehicle.parked")
    lu.assertEquals(#activeIssues(s), 1, "betjenten har stadig nøglen")
    lu.assertFalse(hasKey(s, "Bravo 01"))
    local g = giveBack(s, 1, 7)
    lu.assertTrue(g.ok, reason(g))
    lu.assertEquals(#activeIssues(s), 0)
    lu.assertNotNil(rt.entity, "bilen bliver stående")
    lu.assertEquals(s.vehicles[rt.entity].locked, 2)
    local hook, key = hookOf(s, "Bravo 01")
    lu.assertEquals({ hook, key.space }, { 7, "p03" }, "nøglen hænger, hvor den blev hængt")
    lu.assertEquals(s.db.fleet.register[rt.row.vehicle_uid].cab_hook, 7)
    lu.assertStrContains(historyTypes(s), "vehicle.returned")
    local log = g.data.cabinet.log
    lu.assertEquals(#log, 1, "samme linje i nøgleloggen")
    lu.assertNotNil(log[1].back, "indleveringen er skrevet på")
    for _, gr in pairs(s.db.fleet.grants) do lu.assertNotNil(gr.revoked_at, "nøglen er tilbagekaldt") end
end

function TestFleetIssue.testParkingNeedsTheWholeCarStraightInTheFieldAndKeepsItsPosition()
    local s = team()
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    local rt = driveAway(s, "Bravo 01")
    Mock.run(s, 1500)
    events(s, "issue:hint", 1)
    -- Skævt (40 grader): ikke parkeret, føreren får besked.
    parkAt(s, "Bravo 01", { x = SPACE3.x, y = SPACE3.y, z = SPACE3.z, h = 130.0 })
    lu.assertEquals(rt.row.car_state, "away", "skævt parkeret tæller ikke")
    local hints = events(s, "issue:hint", 1)
    lu.assertEquals(#hints, 1, "Ret parkeringen")
    lu.assertEquals(hints[1].key, "park_fix")
    -- Midtpunktet i feltet, men bilen står ud over kanten (p03 vender mod vest, så feltets bredde er nord-syd).
    parkAt(s, "Bravo 01", { x = SPACE3.x, y = SPACE3.y + 1.2, z = SPACE3.z, h = 90.0 })
    lu.assertEquals(rt.row.car_state, "away", "midtpunktet er ikke nok")
    lu.assertEquals(#events(s, "issue:hint", 1), 1)
    -- Forkert etage (fx kælderen under feltet): ikke parkeret og ingen besked.
    parkAt(s, "Bravo 01", { x = SPACE3.x, y = SPACE3.y, z = SPACE3.z - 4.0, h = 90.0 })
    lu.assertEquals(rt.row.car_state, "away")
    lu.assertEquals(#events(s, "issue:hint", 1), 0)
    -- Baglæns og lidt skævt inden for tolerancen: parkeret, og bilen bliver stående præcis hvor den er.
    local spot = { x = SPACE3.x + 0.2, y = SPACE3.y - 0.1, z = SPACE3.z, h = 275.0 }
    parkAt(s, "Bravo 01", spot)
    lu.assertEquals({ rt.row.car_state, rt.row.space }, { "space", "p03" })
    lu.assertEquals({ s.coords[rt.entity].x, s.coords[rt.entity].y }, { spot.x, spot.y }, "ingen teleport")
    local p = rt.row.last_position
    lu.assertEquals({ p.x, p.y, p.h }, { spot.x, spot.y, 275.0 }, "faktisk position og retning gemmes")
    lu.assertTrue(giveBack(s, 1).ok)
    lu.assertEquals(rt.row.last_position.h, 275.0, "positionen bevares, når nøglen afleveres")
    local anchor = assert(engine(s).anchor(rt))
    lu.assertEquals(anchor.coords.x, spot.x, "genskabes, hvor den blev parkeret")
end

function TestFleetIssue.testParkingInATakenSpaceDoesNotCount()
    local s = team()
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    local rt = driveAway(s, "Bravo 01")
    Mock.run(s, 1500)
    -- p02 er Bravo 02's plads, og Bravo 02 står der.
    parkAt(s, "Bravo 01", { x = SPACES.p02.x, y = SPACES.p02.y, z = SPACES.p02.z, h = 90.0 })
    lu.assertEquals(rt.row.car_state, "away", "optaget plads")
end

function TestFleetIssue.testSpacesBelongToTheStationAndCarsNeverSwap()
    local s = team()
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    local rt = driveAway(s, "Bravo 01")
    Mock.run(s, 1500)
    lu.assertEquals({ rt.row.car_state, rt.row.space }, { "away", nil }, "ude: ingen aktuel plads")
    -- Bravo 02 er på værksted, men står stadig registreret på p02: den reserverer ikke pladsen.
    local other = rtOf(s, "Bravo 02")
    other.row.availability = "workshop"
    parkAt(s, "Bravo 01", { x = SPACES.p02.x, y = SPACES.p02.y, z = SPACES.p02.z, h = 90.0 })
    lu.assertEquals({ rt.row.car_state, rt.row.space }, { "space", "p02" })
    lu.assertEquals({ other.row.car_state, other.row.space }, { "workshop", nil }, "ingen bytte")
    lu.assertNil(s.db.fleet.register[other.row.vehicle_uid].space)
end

function TestFleetIssue.testKeyCanBeReturnedUnusedAndCarAwayHidesTheKey()
    local s = team()
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    lu.assertTrue(giveBack(s, 1).ok, "nøglen kan afleveres, selv om bilen ikke er brugt")
    lu.assertTrue(hasKey(s, "Bravo 01"))
    local again = take(s, 1, "Bravo 01")
    lu.assertTrue(again.ok, tostring(reason(again)) .. " " .. tostring(again.err and again.err.code))
    driveAway(s, "Bravo 01")
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = nil
    Mock.run(s, 8000)
    lu.assertEquals(rt.row.car_state, "away", "ude i byen: ikke parkeret")
    local r = giveBack(s, 1)
    lu.assertEquals(reason(r), "park_first", "nøglen afleveres først, når bilen er parkeret")
    lu.assertEquals(rt.row.issue_state, "issued")
    lu.assertFalse(hasKey(s, "Bravo 01"))
    lu.assertNotNil(s.db.fleet.register[rt.row.vehicle_uid].last_position)
end

-- En glemt nøgle tilbagekaldes, mens bilen står ude: nøglen hænger, og bilen kan hentes og parkeres.
local function revoke(s, unit)
    s.aces["3"] = { ["sx-fleet.admin"] = true }
    local r = rpc(s, 3, "portal:revoke", { unit = unit })
    lu.assertTrue(r.ok, tostring(reason(r)))
end

function TestFleetIssue.testKeysCanBeMovedBetweenHooks()
    local s = team()
    lu.assertTrue(rpc(s, 1, "cabinet:move", { from = 1, to = 5 }).ok)
    lu.assertEquals(hookOf(s, "Bravo 01"), 5)
    local r = rpc(s, 1, "cabinet:move", { from = 2, to = 5 })
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals({ hookOf(s, "Bravo 02"), (hookOf(s, "Bravo 01")) }, { 5, 2 },
        "byttet plads " .. tostring(r.data.cabinet.keys[1].hook) .. r.data.cabinet.keys[1].unit)
    lu.assertEquals(reason(rpc(s, 1, "cabinet:move", { from = 9, to = 10 })), "hook_empty")
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    lu.assertEquals(reason(rpc(s, 1, "cabinet:return", { hook = 5 })), "hook_taken")
end

function TestFleetIssue.testForgottenKeyIsRevokedInThePortal()
    local s = team()
    s.esx.add(3, { identifier = "char1:ccc", job = CHIEF, firstName = "Kim", lastName = "Lund" })
    lu.assertEquals(rpc(s, 3, "portal:revoke", { unit = "Bravo 01" }).err.details.reason, "out_of_scope",
        "en flådeansvarlig uden tilknytning ser ingen stationer (F11)")
    assign(s, "char1:ccc", "station", "vestby")
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    lu.assertEquals(rpc(s, 1, "portal:revoke", { unit = "Bravo 01" }).err.code, "forbidden")
    local r = rpc(s, 3, "portal:revoke", { unit = "Bravo 01" })
    lu.assertTrue(r.ok, reason(r))
    local i = select(2, next(s.db.fleet.issues))
    lu.assertEquals({ i.state, i.ended_reason }, { "ended", "revoked" })
    lu.assertTrue(hasKey(s, "Bravo 01"), "nøglen hænger igen i skabet")
    lu.assertTrue(rpc(s, 3, "portal:open").data.actions["issue.revoke"])
end

function TestFleetIssue.testNoTransferInF2()
    local s = team()
    take(s, 1, "Bravo 01")
    lu.assertFalse(Mock.netEvent(s, RES .. ":sv:vehicle:transfer", 1, { v = 1, reqId = rid(), data = {} }),
        "overdragelse findes ikke")
    lu.assertFalse(Mock.netEvent(s, RES .. ":sv:terminal:open", 1, { v = 1, reqId = rid(), data = {} }),
        "terminalen er erstattet af nøgleskabet")
    lu.assertEquals(reason(lock(s, 4, "Bravo 01")), "no_access", "en anden betjent har ingen nøgle")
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
    take(s, 1, "Bravo 01")
    local l = lock(s, 4, "Bravo 01")
    lu.assertTrue(l.ok, reason(l))
    lu.assertEquals(l.data.access, "patrol")
    lu.assertEquals(reason(lock(s, 3, "Bravo 01")), "no_access", "ikke i patruljen")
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
    take(s, 1, "Bravo 01")
    lu.assertEquals(reason(lock(s, 4, "Bravo 01")), "no_access")
end

function TestFleetIssue.testUnauthorisedDriverIsNotFlaggedAsThief()
    local s = team()
    take(s, 1, "Bravo 01")
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = 102 -- Bo (civil) sætter sig ind og kører
    s.coords[rt.entity].x = s.coords[rt.entity].x + 30
    Mock.run(s, 5000)
    lu.assertNil(historyTypes(s):find("theft", 1, true), "ingen tyverihændelse")
    lu.assertEquals(rt.row.availability, "ready")
    lu.assertEquals(#activeIssues(s), 1)
    lu.assertEquals(reason(lock(s, 2, "Bravo 01")), "no_access")
    lu.assertEquals(s.vehicles[rt.entity].seats[-1], 102)
end

function TestFleetIssue.testIssuedVehicleReturnsAfterServerRestart()
    local s = team()
    take(s, 1, "Bravo 01")
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = 101
    local c = s.coords[rt.entity]
    for _ = 1, 10 do
        c.y = c.y + 15
        Mock.run(s, 500)
    end
    Mock.run(s, 61000) -- position og km gemmes
    lu.assertNotNil(s.db.fleet.register[rt.row.vehicle_uid].last_position)
    Mock.stop(s, RES)
    for e in pairs(s.vehicles) do s.vehicles[e], s.coords[e] = nil, nil end
    s.kvp = {}
    s.created = {}
    for src = 1, 5 do at(s, src, nil) end
    boot(s)
    Mock.run(s, 1500)
    lu.assertEquals(#s.created, 0)
    at(s, 1, { x = c.x + 10, y = c.y, z = c.z })
    Mock.run(s, 1500)
    lu.assertEquals(#s.created, 1, "genskabt én gang på senest gyldige position")
    lu.assertTrue(math.abs(s.coords[s.created[1]].y - c.y) < 1)
    local l = lock(s, 1, "Bravo 01")
    lu.assertTrue(l.ok, reason(l))
end

function TestFleetIssue.testCarParkedAwayStaysWhereItIsAfterRestart()
    local s = team()
    take(s, 1, "Bravo 01")
    local rt = driveAway(s, "Bravo 01", 30)
    s.vehicles[rt.entity].seats[-1] = nil
    Mock.run(s, 8000)
    revoke(s, "Bravo 01")
    lu.assertTrue(hasKey(s, "Bravo 01"), "nøglen hænger, og bilen kan hentes")
    local where = { x = s.coords[rt.entity].x, y = s.coords[rt.entity].y }
    Mock.stop(s, RES)
    for e in pairs(s.vehicles) do s.vehicles[e], s.coords[e] = nil, nil end
    s.kvp, s.created = {}, {}
    boot(s)
    at(s, 1, { x = where.x + 10, y = where.y, z = 28 })
    Mock.run(s, 1500)
    local ent
    for _, e in ipairs(s.created) do
        if s.vehicles[e] and s.vehicles[e].plate == "FL00001" then ent = e end
    end
    lu.assertNotNil(ent)
    lu.assertTrue(math.abs(s.coords[ent].x - where.x) < 1, "ikke tilbage på pladsen")
end

function TestFleetIssue.testIssuedVehicleLostDuringUseNeedsClarification()
    local s = team()
    take(s, 1, "Bravo 01")
    local rt = rtOf(s, "Bravo 01")
    local ent = rt.entity
    s.vehicles[ent], s.coords[ent] = nil, nil
    Mock.emit(s, "entityRemoved", ent)
    local before = #s.created
    Mock.run(s, 30000)
    lu.assertEquals(#s.created, before, "intet automatisk nyt køretøj")
    lu.assertEquals(rt.state, "clarify")
    lu.assertStrContains(console(s, "sx-fleet:vehicle clarify Bravo 01 release"), "afklaret (release)")
end

function TestFleetIssue.testAdminCanEndIssueWithoutVehicle()
    local s = team()
    take(s, 1, "Bravo 01")
    lu.assertStrContains(console(s, "sx-fleet:vehicle end Bravo 01"), "Udleveringen af Bravo 01 er afsluttet")
    local i = select(2, next(s.db.fleet.issues))
    lu.assertEquals({ i.state, i.ended_reason }, { "ended", "admin" })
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

local function toWorkshop(s, unit)
    local rt = rtOf(s, unit)
    s.coords[rt.entity] = { x = WORKSHOP.x, y = WORKSHOP.y, z = WORKSHOP.z }
    return rt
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
    lu.assertStrContains(historyTypes(s), "condition.physical")
    lu.assertEquals(rt.row.availability, "ready", "ødelagt ændrer ikke tilgængelighed")
    lu.assertFalse(hasKey(s, "Bravo 01"), "en ødelagt bil har ingen nøgle i skabet")
end

function TestFleetCondition.testBlockingFaultAtTheCarAndClearingInTheWorkshop()
    local s = team()
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    local r = car(s, 1, "vehicle:fault", "Bravo 01", { blocking = true })
    lu.assertTrue(r.ok, reason(r))
    local rt = rtOf(s, "Bravo 01")
    lu.assertEquals(rt.row.availability, "not_ready")
    lu.assertEquals(panelOf(r).faults[1].kind, "blocking")
    lu.assertTrue(giveBack(s, 1).ok)
    lu.assertFalse(hasKey(s, "Bravo 01"), "kan ikke køre: nøglen er væk fra skabet")
    toWorkshop(s, "Bravo 01")
    lu.assertEquals(car(s, 1, "vehicle:clear", "Bravo 01").err.code, "forbidden", "betjente kan ikke ophæve")
    local c = car(s, 5, "vehicle:clear", "Bravo 01")
    lu.assertTrue(c.ok, reason(c))
    lu.assertEquals(rt.row.availability, "ready")
    for _, f in pairs(s.db.fleet.faults) do lu.assertNotNil(f.cleared_at, "lukket, ikke slettet") end
    lu.assertStrContains(historyTypes(s), "vehicle.fault_reported")
    lu.assertStrContains(historyTypes(s), "vehicle.faults_cleared")
end

function TestFleetCondition.testNormalFaultIsOnlyANote()
    local s = team()
    local r = car(s, 1, "vehicle:fault", "Bravo 01", { blocking = false })
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals(rtOf(s, "Bravo 01").row.availability, "ready")
    lu.assertEquals(panelOf(r).faults[1].kind, "normal")
    lu.assertTrue(hasKey(s, "Bravo 01"))
    lu.assertFalse(car(s, 2, "vehicle:fault", "Bravo 01", { blocking = false }).ok, "civile melder ikke fejl")
end

function TestFleetCondition.testServiceReminderInBalancedProfile()
    local s = team()
    local rt = rtOf(s, "Bravo 01")
    rt.row.odometer_m = 15200000 -- 15.200 km
    toWorkshop(s, "Bravo 01")
    local p = panelOf(car(s, 5, "vehicle:panel", "Bravo 01", { mode = "workshop" }))
    lu.assertEquals(p.serviceMode, "reminder")
    lu.assertTrue(p.serviceKm <= 0)
    lu.assertTrue(hasKey(s, "Bravo 01"), "påmindelse spærrer ikke")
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
    lu.assertFalse(hasKey(s, "Bravo 01"), "service overskredet: ingen nøgle")
    toWorkshop(s, "Bravo 01")
    local d = car(s, 5, "vehicle:service", "Bravo 01")
    lu.assertTrue(d.ok, reason(d))
    lu.assertEquals(s.db.fleet.register[rt.row.vehicle_uid].service_due_m, 30000000)
    lu.assertStrContains(historyTypes(s), "vehicle.serviced")
    lu.assertTrue(hasKey(s, "Bravo 01"))
end

function TestFleetCondition.testJumpsAreLoggedNotCounted()
    local s = team()
    take(s, 1, "Bravo 01")
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = 101
    Mock.run(s, 500)
    s.coords[rt.entity].x = s.coords[rt.entity].x + 3000
    Mock.run(s, 1000)
    lu.assertStrContains(historyTypes(s), "odometer.rejected")
    lu.assertTrue((rt.trip and rt.trip.odometer or 0) < 1)
end

-- Værksted og bjærgning (F4, F5b: target i værkstedsområdet) -------------------------------------------------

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


local function orders(s)
    local found = {}
    for _, w in pairs(s.db.fleet.workorders) do found[#found + 1] = w end
    return found
end

---Betjenten kører bilen ind i værkstedsområdet, stiger ud og hænger nøglen på plads.
local function deliver(s, unit)
    lu.assertTrue(take(s, 1, unit).ok)
    driveAway(s, unit)
    Mock.run(s, 1000)
    parkAt(s, unit, WORKSHOP)
    lu.assertTrue(giveBack(s, 1).ok)
    return rtOf(s, unit)
end

local TestFleetWorkshop = {}

function TestFleetWorkshop.testParkingInTheAreaChecksInAndRepairReleaseKeepIdentityKmAndFuel()
    local s = teamWith()
    sampleFor(s, "Bravo 01", DAMAGED)
    local rt = deliver(s, "Bravo 01")
    lu.assertEquals(rt.row.car_state, "workshop")
    lu.assertEquals(rt.row.availability, "workshop")
    lu.assertEquals(orders(s)[1].reason, "parked")
    lu.assertStrContains(historyTypes(s), "workshop.checked_in")
    lu.assertFalse(hasKey(s, "Bravo 01"), "på værksted: ingen nøgle i skabet")
    local km = rt.row.odometer_m
    local before = { uid = rt.row.vehicle_uid, vin = rt.row.vin, unit = rt.row.unit, plate = rt.row.plate }
    lu.assertEquals(car(s, 1, "workshop:repair", "Bravo 01").err.code, "forbidden", "betjente reparerer ikke")
    Mock.takeClientEvents(s)
    local r = car(s, 5, "workshop:repair", "Bravo 01")
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals(panelOf(r).workorder.state, "repaired")
    local row = s.db.fleet.register[rt.row.vehicle_uid]
    lu.assertEquals(row.physical, "intact")
    lu.assertStrContains(row.vehicle_condition, '"fuel":41', "brændstof ændres ikke")
    lu.assertTrue(rt.fixNext, "ejeren reparerer entity'en med SetVehicleFixed")
    local rel = car(s, 5, "workshop:release", "Bravo 01")
    lu.assertTrue(rel.ok, reason(rel))
    lu.assertEquals(rt.row.availability, "ready")
    lu.assertEquals(rt.row.odometer_m, km, "kilometertal uændret")
    lu.assertEquals({ uid = rt.row.vehicle_uid, vin = rt.row.vin, unit = rt.row.unit, plate = rt.row.plate }, before)
    local _, key = hookOf(s, "Bravo 01")
    lu.assertNotNil(key, "frigivet: nøglen hænger i skabet")
    lu.assertEquals(key.place, "workshop", "bilen står i værkstedsområdet")
    local t4 = take(s, 4, "Bravo 01")
    lu.assertTrue(t4.ok, tostring(reason(t4)) .. tostring(t4.err and t4.err.code))
end

function TestFleetWorkshop.testWorkshopActionsOnlyInTheArea()
    local s = teamWith()
    lu.assertEquals(reason(car(s, 5, "workshop:repair", "Bravo 01")), "outside_workshop")
    lu.assertEquals(reason(car(s, 5, "vehicle:panel", "Bravo 01", { mode = "workshop" })), "outside_workshop")
    local p = panelOf(car(s, 1, "vehicle:panel", "Bravo 01", { mode = "check" }))
    lu.assertEquals(p.mode, "check")
    lu.assertNil(p.equipment, "udstyr er slået fra")
end

function TestFleetWorkshop.testOverLimitNeedsApproval()
    local s = teamWith()
    s.esx.add(3, { identifier = "char1:ccc", job = CHIEF, firstName = "Kim", lastName = "Lund" })
    sampleFor(s, "Bravo 01", WRECK)
    sampleFor(s, "Bravo 01", WRECK)
    rtOf(s, "Bravo 01").row.physical = "damaged" -- kan stadig køres ind
    deliver(s, "Bravo 01")
    lu.assertEquals(reason(car(s, 5, "workshop:repair", "Bravo 01")), "over_limit")
    lu.assertTrue(car(s, 3, "workshop:repair", "Bravo 01").ok, "flådeansvarlig godkender")
end

function TestFleetWorkshop.testRealisticReleaseOnlyByFleetManager()
    local s = teamWith('return { Profile = "realistic" }\n')
    s.esx.add(3, { identifier = "char1:ccc", job = CHIEF, firstName = "Kim", lastName = "Lund" })
    sampleFor(s, "Bravo 01", DAMAGED)
    deliver(s, "Bravo 01")
    lu.assertEquals(orders(s)[1].profile, "realistic", "profilen gemmes på ordren")
    lu.assertTrue(car(s, 5, "workshop:repair", "Bravo 01").ok)
    lu.assertEquals(reason(car(s, 5, "workshop:release", "Bravo 01")), "release_strict")
    lu.assertTrue(car(s, 3, "workshop:release", "Bravo 01").ok)
end

function TestFleetWorkshop.testSimpleProfileRepairsInOneActiveStep()
    local s = teamWith('return { Profile = "simple" }\n')
    local rt = sampleFor(s, "Bravo 01", DAMAGED)
    toWorkshop(s, "Bravo 01")
    local r = car(s, 5, "workshop:repair", "Bravo 01")
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals(rt.row.physical, "intact")
    lu.assertEquals(rt.row.availability, "ready")
    lu.assertEquals(orders(s)[1].state, "released")
end

function TestFleetWorkshop.testTowFromTheCarEndsIssueAndBringsItToTheWorkshopArea()
    local s = teamWith()
    take(s, 1, "Bravo 01")
    sampleFor(s, "Bravo 01", DAMAGED)
    local rt = driveAway(s, "Bravo 01")
    local ent = rt.entity
    s.coords[ent].x = s.coords[ent].x + 1000 -- efterladt langt væk
    Mock.run(s, 500)
    s.vehicles[ent].seats[-1] = nil
    lu.assertEquals(car(s, 1, "vehicle:tow", "Bravo 01").err.code, "forbidden", "betjente bjærger ikke")
    local t = car(s, 5, "vehicle:tow", "Bravo 01")
    lu.assertTrue(t.ok, reason(t))
    local issue = select(2, next(s.db.fleet.issues))
    lu.assertEquals({ issue.state, issue.ended_reason }, { "ended", "towed" })
    local tow = select(2, next(s.db.fleet.tows))
    lu.assertEquals(tow.fee, 1800)
    lu.assertEquals(orders(s)[1].tow_id, tow.tow_id)
    lu.assertNil(s.vehicles[ent], "fjernet, hvor den stod")
    lu.assertEquals({ rt.row.availability, rt.row.car_state }, { "workshop", "workshop" })
    at(s, 1, { x = WORKSHOP.x + 12, y = WORKSHOP.y, z = WORKSHOP.z })
    Mock.run(s, 1500)
    lu.assertNotNil(rt.entity, "genskabt i værkstedsområdet")
    lu.assertTrue(math.abs(s.coords[rt.entity].x - WORKSHOP.x) < 1)
    lu.assertEquals(rt.engine and 0 or (rt.sample or rt.row.vehicle_condition or {}).body, 650,
        "skaderne følger med, intet repareret")
    lu.assertNotEquals(rt.fixNext, true)
end

function TestFleetWorkshop.testOccupiedVehicleIsNeverTowed()
    local s = teamWith()
    take(s, 1, "Bravo 01")
    local rt = rtOf(s, "Bravo 01")
    s.vehicles[rt.entity].seats[-1] = 101
    lu.assertEquals(reason(car(s, 5, "vehicle:tow", "Bravo 01")), "occupied")
    lu.assertEquals(#activeIssues(s), 1)
end

function TestFleetWorkshop.testCarLeftInTownWithKeyReturnedCanBeTowed()
    local s = teamWith()
    take(s, 1, "Bravo 01")
    local rt = driveAway(s, "Bravo 01", 30)
    s.vehicles[rt.entity].seats[-1] = nil
    Mock.run(s, 8000)
    s.aces["3"] = { ["sx-fleet.admin"] = true }
    lu.assertTrue(rpc(s, 3, "portal:revoke", { unit = "Bravo 01" }).ok)
    lu.assertEquals(rt.row.car_state, "away")
    local t = car(s, 5, "vehicle:tow", "Bravo 01")
    lu.assertTrue(t.ok, reason(t))
    lu.assertEquals(rt.row.car_state, "workshop")
end

function TestFleetWorkshop.testNoAutomaticRepairOnParkingOrRestart()
    local s = teamWith()
    take(s, 1, "Bravo 01")
    sampleFor(s, "Bravo 01", DAMAGED)
    driveAway(s, "Bravo 01")
    parkAt(s, "Bravo 01", SPACE3)
    lu.assertTrue(giveBack(s, 1).ok)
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

-- Katalog og udstyr (F5, valgfrit modul) -------------------------------------------------------------------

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

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local EQ_ON = 'return { Modules = { Equipment = true } }\n'

local TestFleetEquipment = {}

function TestFleetEquipment.testEquipmentIsOffByDefault()
    local s = teamWith()
    local p = panelOf(car(s, 1, "vehicle:panel", "Bravo 01", { mode = "check" }))
    lu.assertNil(p.equipment, "ved bilen: kun fejl på bilen")
    lu.assertEquals(reason(car(s, 1, "equipment:fault", "Bravo 01", { item = "sine" })), nil)
    local info = rpc(s, 5, "target:info")
    lu.assertFalse(info.data.equipment)
    lu.assertEquals(rpc(s, 3, "portal:catalog").err.code, "unavailable")
    local open = rpc(s, 3, "portal:open")
    lu.assertFalse(open.data.equipment)
    assign(s, "char1:ccc", "station", "vestby")
    lu.assertNil(rpc(s, 3, "portal:vehicles").data.vehicles[1].equipment, "stamkortet uden udstyr")
    lu.assertEquals(count(s.db.fleet.equipment), 12, "profilen kopieres stadig ved oprettelsen")
end

function TestFleetEquipment.testModelProfileIsCopiedToTheVehicle()
    local s = teamWith(EQ_ON)
    local p = panelOf(car(s, 1, "vehicle:panel", "Bravo 01", { mode = "check" }))
    lu.assertEquals(p.unit, "Bravo 01")
    local sine = eqOf(p, "sine")
    lu.assertEquals({ sine.compat, sine.required, sine.installed, sine.func }, { "fixed", true, true, "ok" })
    local anpg = eqOf(p, "anpg")
    lu.assertEquals({ anpg.compat, anpg.required, anpg.installed }, { "retrofit", false, false })
    lu.assertEquals(#p.equipment, 6)
    lu.assertEquals(kitOf(p, "cones").standard, 6)
    lu.assertNotNil(rtOf(s, "Bravo 01").row.equipment_at)
    lu.assertEquals(s.bags[rtOf(s, "Bravo 01").entity].sxFleet, "Bravo 01", "statebag til target")
    -- Det monterede udstyr til sx-bifrost og sx-anpg (ejeren 18. december 2026).
    local equip = s.bags[rtOf(s, "Bravo 01").entity].sxFleetEquip
    lu.assertEquals(type(equip), "table")
    lu.assertTrue(equip.sine)
    lu.assertNil(equip.anpg)
    lu.assertTrue(rpc(s, 5, "target:info").data.equipment)
end

function TestFleetEquipment.testCatalogChangesNeverChangeExistingVehicles()
    local s = teamWith(EQ_ON)
    Mock.stop(s, RES)
    s.saved[RES .. "/config/config.lua"] = 'return { Modules = { Equipment = true }, Models = { default = { '
        .. 'equipment = { video = { mode = "fixed", required = true } }, kit = { torch = 1 } } } }\n'
    boot(s)
    for src = 1, 5 do at(s, src, TERMINAL) end
    Mock.run(s, 1500)
    local p = panelOf(car(s, 1, "vehicle:panel", "Bravo 01", { mode = "check" }))
    lu.assertNotNil(eqOf(p, "sine"), "eksisterende køretøj beholder sin profil")
    lu.assertEquals(#p.kit, 7)
    at(s, 1, TERMINAL)
    create(s, "bravo police vestby p03")
    Mock.run(s, 1500)
    local new = panelOf(car(s, 1, "vehicle:panel", "Bravo 03", { mode = "check" }))
    lu.assertNil(eqOf(new, "sine"))
    lu.assertEquals({ eqOf(new, "video").compat, eqOf(new, "video").installed }, { "fixed", true })
    lu.assertEquals(#new.kit, 1)
end

function TestFleetEquipment.testFaultIsOnlyANoteEvenOnRequiredEquipment()
    local s = teamWith(EQ_ON)
    local f = car(s, 1, "equipment:fault", "Bravo 01", { item = "sine" })
    lu.assertTrue(f.ok, reason(f))
    lu.assertEquals(eqOf(panelOf(f), "sine").func, "fault")
    lu.assertEquals(panelOf(f).requiredFault, "SINE-radio")
    lu.assertTrue(hasKey(s, "Bravo 01"), "udstyr blokerer aldrig")
    lu.assertTrue(take(s, 1, "Bravo 01").ok)
    lu.assertEquals(reason(car(s, 4, "equipment:fault", "Bravo 01", { item = "sine" })), "equipment_fault_open")
    lu.assertEquals(reason(car(s, 1, "equipment:fault", "Bravo 01", { item = "anpg" })), "equipment_not_installed")
    lu.assertStrContains(historyTypes(s), "equipment.fault")
end

function TestFleetEquipment.testWorkshopWorkOnlyInTheAreaAndNotIssued()
    local s = teamWith(EQ_ON)
    lu.assertTrue(car(s, 1, "equipment:fault", "Bravo 01", { item = "sine" }).ok)
    lu.assertEquals(reason(car(s, 5, "equipment:repair", "Bravo 01", { item = "sine" })), "outside_workshop")
    toWorkshop(s, "Bravo 01")
    lu.assertEquals(car(s, 1, "equipment:repair", "Bravo 01", { item = "sine" }).err.code, "forbidden",
        "betjente reparerer ikke")
    lu.assertEquals(car(s, 1, "vehicle:panel", "Bravo 01", { mode = "workshop" }).err.code, "forbidden")
    local wp = panelOf(car(s, 5, "vehicle:panel", "Bravo 01", { mode = "workshop" }))
    lu.assertEquals({ wp.mode, wp.workshop }, { "workshop", true })
    local r = car(s, 5, "equipment:repair", "Bravo 01", { item = "sine" })
    lu.assertTrue(r.ok, reason(r))
    lu.assertEquals(eqOf(panelOf(r), "sine").func, "ok")
    Mock.run(s, 3000)
    -- ANPG kræver Bifrost (F7b), og Bifrost afmonteres ikke, mens ANPG er monteret.
    lu.assertEquals(reason(car(s, 5, "equipment:install", "Bravo 01", { item = "anpg" })), "equipment_requires")
    Mock.run(s, 1100)
    lu.assertTrue(car(s, 5, "equipment:install", "Bravo 01", { item = "bifrost" }).ok)
    Mock.run(s, 1100)
    local i = car(s, 5, "equipment:install", "Bravo 01", { item = "anpg" })
    lu.assertTrue(i.ok, reason(i))
    Mock.run(s, 1100)
    lu.assertEquals(reason(car(s, 5, "equipment:remove", "Bravo 01", { item = "bifrost" })), "equipment_required_by")
    lu.assertEquals(reason(car(s, 5, "equipment:install", "Bravo 01", { item = "anpg" })), "equipment_installed")
    lu.assertEquals(reason(car(s, 5, "equipment:remove", "Bravo 01", { item = "sine" })), "equipment_fixed")
    local bag = function() return s.bags[rtOf(s, "Bravo 01").entity].sxFleetEquip end
    lu.assertTrue(bag().bifrost and bag().anpg, "monteret: på bilen med det samme")
    lu.assertTrue(car(s, 3, "equipment:remove", "Bravo 01", { item = "anpg" }).ok, "flådeansvarlig")
    lu.assertNil(bag().anpg, "afmonteret")
    lu.assertTrue(bag().bifrost)
    lu.assertTrue(take(s, 1, "Bravo 02").ok)
    toWorkshop(s, "Bravo 02")
    Mock.run(s, 3000)
    lu.assertEquals(reason(car(s, 5, "equipment:install", "Bravo 02", { item = "anpg" })), "vehicle_issued")
    lu.assertTrue(car(s, 1, "equipment:fault", "Bravo 02", { item = "sine" }).ok, "fejl kan altid meldes")
    lu.assertStrContains(historyTypes(s), "equipment.repaired")
end

function TestFleetEquipment.testPlayerMustStandAtAFleetVehicle()
    local s = teamWith(EQ_ON)
    local rt = rtOf(s, "Bravo 01")
    at(s, 1, TERMINAL)
    lu.assertEquals(reason(rpc(s, 1, "vehicle:panel", { netId = rt.netId, mode = "check" })), "too_far")
    lu.assertEquals(reason(rpc(s, 1, "vehicle:panel", { netId = 9999, mode = "check" })), "not_fleet")
    lu.assertFalse(car(s, 2, "vehicle:panel", "Bravo 01", { mode = "check" }).ok, "civile har ingen adgang")
    local info = rpc(s, 5, "target:info")
    lu.assertEquals(#info.data.workshops, 1)
    lu.assertTrue(info.data.can["equipment.install"])
    lu.assertFalse(rpc(s, 1, "target:info").data.can["equipment.install"] == true)
end

function TestFleetEquipment.testPortalShowsRegisterRecordAndCatalog()
    local s = teamWith(EQ_ON)
    lu.assertEquals(rpc(s, 1, "portal:vehicles").err.code, "forbidden", "betjente bruger ikke registret")
    local list = rpc(s, 3, "portal:vehicles")
    lu.assertTrue(list.ok, reason(list))
    local v = list.data.vehicles[1]
    lu.assertEquals({ v.unit, v.category, v.station, v.status },
        { "Bravo 01", "Uniformeret patruljevogn", "Vestby Station", "available" })
    lu.assertNotNil(v.plate:match("^[A-HJ-PR-Z][A-HJ-PR-Z][1-9]%d%d%d%d$"), "dansk plade AB12345")
    lu.assertEquals(#v.equipment, 6)
    lu.assertEquals(#v.kit, 7)
    lu.assertTrue(rpc(s, 3, "portal:open").data.equipment)
    local cat = rpc(s, 3, "portal:catalog")
    lu.assertTrue(cat.ok, reason(cat))
    local byModel = {}
    for _, m in ipairs(cat.data.catalog.models) do byModel[m.model] = m end
    lu.assertEquals(byModel.police.profile, "police")
    lu.assertEquals(byModel.police4.profile, "police4")
    lu.assertEquals(#cat.data.catalog.profiles.default.kit, 7)
end

function TestFleetEquipment.testVehiclesFromBeforeF5GetTheProfileOnce()
    local s = teamWith(EQ_ON)
    Mock.stop(s, RES)
    for _, r in pairs(s.db.fleet.register) do r.equipment_at = nil end
    s.db.fleet.equipment, s.db.fleet.kit = {}, {}
    local text = boot(s)
    lu.assertStrContains(text, "2 køretøjer fik deres models profil")
    lu.assertEquals(count(s.db.fleet.equipment), 12)
    Mock.stop(s, RES)
    local again = boot(s)
    lu.assertNil(again:find("fik deres models profil", 1, true), "kun én gang")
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

function TestFleetClient.testGarageCreatorOpensOnlyForAdminsAndCloses()
    local s = sim()
    s.output = {}
    Mock.start(s, RES, "client")
    lu.assertNotNil(s.commands.garagecreator, "kommandoen /garagecreator findes")
    s.commands.garagecreator(0, {})
    local req = s.serverEvents[#s.serverEvents]
    lu.assertEquals(req.name, RES .. ":sv:creator:open")
    Mock.netEvent(s, RES .. ":cl:sys:reply", 0, { v = 1, reqId = req.args[1].reqId, ok = false,
        err = { code = "forbidden" } })
    lu.assertFalse(s.nui.focus[1], "afslag: intet åbnes")
    -- Kameraet og tegningen findes kun i spillet: enkle erstatninger her.
    local G, calls = s.G, {}
    for _, name in ipairs({ "SetCamCoord", "SetCamRot", "SetCamFov", "RenderScriptCams", "DestroyCam",
        "SetFocusPosAndVel", "ClearFocus", "FreezeEntityPosition", "DisplayRadar", "DisableAllControlActions",
        "SetEntityVisible", "DrawPoly", "DrawLine", "DrawMarker", "SetDrawOrigin", "SetTextScale", "SetTextFont",
        "SetTextCentre", "SetTextOutline", "SetTextColour", "BeginTextCommandDisplayText",
        "AddTextComponentSubstringPlayerName", "EndTextCommandDisplayText", "ClearDrawOrigin" }) do
        G[name] = function() calls[name] = (calls[name] or 0) + 1 end
    end
    G.CreateCam = function() return 7 end
    G.GetEntityHeading = function() return 90.0 end
    G.GetCamFov = function() return 60.0 end
    G.GetActiveScreenResolution = function() return 1920, 1080 end
    G.GetGroundZFor_3dCoord = function() return true, 27.5 end
    s.commands.garagecreator(0, {})
    req = s.serverEvents[#s.serverEvents]
    Mock.netEvent(s, RES .. ":cl:sys:reply", 0, { v = 1, reqId = req.args[1].reqId, ok = true,
        data = { stations = {}, models = { "police" }, categories = {}, rules = {}, occupied = {} } })
    lu.assertTrue(s.nui.focus[1], "panelet har fokus")
    local open
    for _, m in ipairs(s.nui.messages) do
        if m.type == "gc:open" then open = m.data end
    end
    lu.assertNotNil(open, "panelet får stationerne")
    assert(open)
    lu.assertEquals(open.here.z, 27.5, "jordhøjden, hvor spilleren står")
    lu.assertEquals(open.pose.fov, 60.0)
    Mock.run(s, 100)
    lu.assertTrue((calls.SetCamCoord or 0) > 0, "kameraet styres")
    s.nui.callbacks["gc:close"]({ v = 1, data = {} }, function() end)
    Mock.run(s, 100)
    lu.assertFalse(s.nui.focus[1], "lukket")
    lu.assertTrue((calls.DestroyCam or 0) > 0)
end

function TestFleetClient.testTargetOptionsCabinetAndOnlyOnFleetVehicles()
    local s0 = sim()
    s0.output = {}
    Mock.start(s0, RES, "client")
    Mock.run(s0, 6000)
    lu.assertNil(s0.exports.ox_target, "uden ox_target registreres intet")
    local s = sim()
    s.output = {}
    local options, zones = nil, {}
    s.states.ox_target = "started"
    s.exports.ox_target = { addGlobalVehicle = function(o) options = o end, removeGlobalVehicle = function() end,
        addSphereZone = function(z)
            zones[#zones + 1] = z
            return #zones
        end, removeZone = function() end }
    Mock.start(s, RES, "client")
    Mock.run(s, 3500)
    local req
    for _, ev in ipairs(s.serverEvents) do
        if ev.name == RES .. ":sv:target:info" then req = ev.args[1] end
    end
    lu.assertNotNil(req, "skabe, værkstedsområder og rettigheder hentes fra serveren")
    Mock.netEvent(s, RES .. ":cl:sys:reply", 0, { v = 1, reqId = req.reqId, ok = true, data = {
        equipment = false, workshops = { { x = 0.0, y = 0.0, z = 0.0, radius = 5.0 } },
        cabinets = { { x = 441.8, y = -1013.4, z = 28.6 } }, can = { ["vehicle.fault.report"] = true } } })
    Mock.run(s, 2500)
    lu.assertNotNil(options, "ox_target: valg på køretøjer")
    assert(options)
    assert(zones)
    lu.assertEquals({ options[1].name, options[2].name, options[3].name },
        { "sx-fleet:check", "sx-fleet:workshop", "sx-fleet:tow" })
    lu.assertEquals(options[1].label, "Meld fejl")
    lu.assertEquals(#zones, 1, "nøgleskabet")
    lu.assertEquals(zones[1].options[1].label, "Åbn nøgleskab")
    lu.assertFalse(options[1].canInteract(77) and true or false, "ikke en flådebil")
    s.bags[77] = { sxFleet = "Bravo 01" }
    lu.assertTrue(options[1].canInteract(77) and true or false)
    lu.assertFalse(options[2].canInteract(77) and true or false, "betjenten har ingen værkstedsrettighed")
    lu.assertFalse(options[3].canInteract(77) and true or false, "betjenten bjærger ikke")
end


-- Garage Creator (F5c) --------------------------------------------------------------------------------------
local TestFleetCreator = {}

-- Samme upload-id for alle dele.
local function save(s, src, doc)
    local text = Mock.encode(doc)
    local parts = math.max(1, math.ceil(#text / 500))
    local up, r = "upload" .. tostring(rid()):sub(1, 12), nil
    for i = 1, parts do
        r = rpc(s, src, "creator:save", { upload = up, part = i, parts = parts, text = text:sub((i - 1) * 500 + 1,
            i * 500) })
        if i < parts then lu.assertTrue(r.ok, "del " .. i) end
    end
    return r
end

local NORD = { label = "Nordby Station", district = "Nordby Politikreds",
    cabinet = { x = 100.0, y = 200.0, z = 30.0, h = 90.0, hooks = 12 },
    computers = { { x = 102.0, y = 200.0, z = 30.0, h = 90.0 } },
    tows = { { x = 120.0, y = 190.0, z = 30.0, h = 0.0 } },
    area = { z = 30.0, points = { { x = 95.0, y = 185.0 }, { x = 125.0, y = 185.0 }, { x = 125.0, y = 205.0 },
        { x = 100.0, y = 210.0 }, { x = 95.0, y = 200.0 } } },
    floors = { { id = 0, label = "Gade", z = 30.0 }, { id = -1, label = "Kælder -1", z = 26.4 } },
    spaces = {
        { id = "n01", coords = { x = 105.0, y = 190.0, z = 30.0, h = 0.0 }, size = { w = 2.8, l = 5.6 }, floor = 0 },
        { id = "n02", coords = { x = 107.8, y = 190.0, z = 30.0, h = 0.0 }, size = { w = 2.8, l = 5.6 }, floor = 0,
            categories = { "patrol" } },
        { id = "k01", coords = { x = 105.0, y = 190.0, z = 26.4, h = 180.0 }, heightTolerance = 1.2, floor = -1 },
    } }

function TestFleetCreator.testOnlyAdminsMayOpen()
    local s = team()
    local r = rpc(s, 1, "creator:open")
    lu.assertFalse(r.ok)
    lu.assertEquals(r.err.code, "forbidden")
    s.aces["1"] = { ["sx-fleet.admin"] = true }
    r = rpc(s, 1, "creator:open")
    lu.assertTrue(r.ok)
    local ids = {}
    for _, st in ipairs(r.data.stations) do ids[#ids + 1] = st.id .. ":" .. st.source end
    lu.assertEquals(ids, { "vestby:config" })
    lu.assertEquals(r.data.occupied.vestby, { p01 = "Bravo 01", p02 = "Bravo 02" })
    lu.assertEquals(r.data.rules.tolerance, 0.3)
end

function TestFleetCreator.testNewStationWorksImmediatelyAndAfterRestart()
    local s = team()
    s.aces["1"] = { ["sx-fleet.admin"] = true }
    local r = save(s, 1, { id = "nordby", setup = NORD })
    lu.assertTrue(r.ok, tostring(reason(r)))
    local st = Garage(s).stations.get("nordby")
    lu.assertNotNil(st, "gælder uden genstart")
    lu.assertEquals(#st.spaces, 3)
    lu.assertEquals(Garage(s).stations.cabinet("nordby").hooks, 12)
    lu.assertEquals(#st.area.points, 5, "garageområdet er en polygon")
    lu.assertTrue(math.abs(st.center.x - 108.0) < 0.01, "midten af hjørnerne")
    lu.assertEquals(#events(s, "stations:changed", -1), 1, "alle klienter får besked")
    lu.assertEquals(s.db.fleet.setups.nordby.version, 1)
    -- Efter genstart læses stationen fra databasen.
    Mock.stop(s, RES)
    boot(s)
    lu.assertNotNil(Garage(s).stations.get("nordby"))
    lu.assertEquals(Garage(s).stations.space("nordby", "k01").heightTolerance, 1.2)
end

function TestFleetCreator.testInvalidStationIsRejectedWithProblems()
    local s = team()
    s.aces["1"] = { ["sx-fleet.admin"] = true }
    local bad = { label = "X", spaces = { { id = "a", coords = { x = 1, y = 2, z = 3 } },
        { id = "a", coords = { x = 4, y = 5, z = 6 } } } }
    local r = save(s, 1, { id = "x", setup = bad })
    lu.assertFalse(r.ok)
    lu.assertEquals(reason(r), "invalid")
    lu.assertStrContains(r.err.details.problems[1], "findes allerede")
    local open = { label = "Y", area = { z = 1.0, points = { { x = 0, y = 0 }, { x = 1, y = 1 } } } }
    lu.assertStrContains(save(s, 1, { id = "y", setup = open }).err.details.problems[1], "3 til 64 hjørner")
    lu.assertNil(Garage(s).stations.get("x"))
    lu.assertEquals(reason(save(s, 1, { id = "Ikke Gyldig", setup = NORD })), "station_id")
end

function TestFleetCreator.testParkedCarsAreNeverLost()
    local s = team()
    s.aces["1"] = { ["sx-fleet.admin"] = true }
    local open = rpc(s, 1, "creator:open")
    local vestby = open.data.stations[1].setup
    -- Pladsen p01 slettes, mens Bravo 01 står der: afvises.
    local without = {}
    for k, v in pairs(vestby) do without[k] = v end
    without.spaces = {}
    for _, sp in ipairs(vestby.spaces) do
        if sp.id ~= "p01" then without.spaces[#without.spaces + 1] = sp end
    end
    local r = save(s, 1, { id = "vestby", setup = without })
    lu.assertFalse(r.ok)
    lu.assertEquals(reason(r), "space_in_use")
    lu.assertEquals(r.err.details.units, { "Bravo 01 (p01)" })
    -- Pladsen p01 flyttes 3 m: bilen bliver stående, hvor den er.
    local rt = rtOf(s, "Bravo 01")
    local before = { x = s.coords[rt.entity].x, y = s.coords[rt.entity].y }
    for _, sp in ipairs(vestby.spaces) do
        if sp.id == "p01" then sp.coords.x = sp.coords.x + 3.0 end
    end
    r = save(s, 1, { id = "vestby", setup = vestby })
    lu.assertTrue(r.ok, tostring(reason(r)))
    lu.assertEquals({ rt.row.last_position.x, rt.row.last_position.y }, { before.x, before.y })
    Mock.run(s, 2000)
    lu.assertEquals({ s.coords[rt.entity].x, s.coords[rt.entity].y }, { before.x, before.y }, "ikke flyttet")
    -- En station med køretøjer kan ikke slettes.
    r = save(s, 1, { id = "vestby", deleted = true })
    lu.assertEquals(reason(r), "station_in_use")
    lu.assertNotNil(Garage(s).stations.get("vestby"))
end


-- Økonomi (F6) ----------------------------------------------------------------------------------------------

local TestFleetEconomy = {}

local KBH_ECO = "district:koebenhavns_politi"

local MANAGER = { name = "police", label = "Politi", grade = 4, grade_name = "politiinspektør", onDuty = true }

-- Falsk esx_addonaccount: én society-konto. down = svarer ikke, glitch = saldoen ændres med et forkert beløb.
local function society(s, money)
    s.states.esx_addonaccount = "started"
    s.society = { money = money }
    s.handlers["esx_addonaccount:getSharedAccount"] = { { owner = "esx_addonaccount", fn = function(name, cb)
        if name ~= "society_police" or s.society.down then return cb(nil) end
        local acc = s.society
        cb({ money = acc.money,
            addMoney = function(m) acc.money = acc.money + m end,
            removeMoney = function(m) acc.money = acc.money - m - (acc.glitch and 1 or 0) end })
    end } }
end

local function ecoWorld(config, money)
    local s = world()
    s.esx.add(6, { identifier = "char1:fff", job = MANAGER, firstName = "Eva", lastName = "Krag" })
    if money then society(s, money) end
    if config then s.saved[RES .. "/config/config.lua"] = config end
    boot(s)
    s.aces["9"] = nil
    return s
end

local function admin(s, src) s.aces[tostring(src)] = { ["sx-fleet.admin"] = true } end

local function eco(s) return s.env[RES].SxModules.require("server.modules.economy.net").current end

local function view(s, src)
    local r = rpc(s, src, "economy:view")
    lu.assertTrue(r.ok, tostring(r.err and r.err.code))
    return r.data.economy
end

local function accountIn(v, id)
    for _, a in ipairs(v.accounts) do
        if a.id == id then return a end
    end
end

local function txTypes(s, account)
    local list = {}
    for _, x in ipairs(s.db.fleet.transactions) do
        if not account or x.account_id == account then list[#list + 1] = x.tx_type .. ":" .. x.amount end
    end
    return list
end

local STATIONS = 'return { Economy = { StationBudgets = true } }\n'

function TestFleetEconomy.testOneDistrictAccountByDefaultAndRights()
    local s = ecoWorld()
    lu.assertFalse(rpc(s, 1, "economy:view").ok, "en betjent ser ikke økonomien")
    lu.assertEquals(#view(s, 3).accounts, 0, "uden tilknytning ser den flådeansvarlige ingen konti (F11)")
    assign(s, "char1:ccc", "station", "vestby")
    local v = view(s, 3) -- flådeansvarlig: kun visning
    lu.assertTrue(v.enabled)
    lu.assertFalse(v.stationBudgets)
    lu.assertEquals(#v.accounts, 1)
    lu.assertEquals(v.accounts[1].id, KBH_ECO)
    lu.assertEquals(v.accounts[1].source, "fleet")
    lu.assertTrue(v.rights["economy.view"])
    lu.assertFalse(v.rights["economy.transfer"])
    lu.assertFalse(v.rights["economy.adjust"])
    lu.assertEquals(rpc(s, 3, "economy:adjust", { account = KBH_ECO, amount = 5, text = "x" }).err.code,
        "forbidden")
    v = view(s, 6) -- ledelse: flytte penge, ikke justere
    lu.assertTrue(v.rights["economy.transfer"])
    lu.assertFalse(v.rights["economy.adjust"])
    admin(s, 6)
    v = view(s, 6)
    lu.assertTrue(v.rights["economy.adjust"])
    lu.assertTrue(v.rights["economy.settings"])
end

function TestFleetEconomy.testAdjustAllocateTransferAndNeverBelowZero()
    local s = ecoWorld(STATIONS)
    admin(s, 3)
    local r = rpc(s, 3, "economy:adjust", { account = KBH_ECO, amount = 500000, text = "Årsbudget" })
    lu.assertTrue(r.ok, tostring(reason(r)))
    r = rpc(s, 3, "economy:adjust", { account = KBH_ECO, amount = 100, text = "   " })
    lu.assertEquals(reason(r), "text_required")
    -- Ledelsen tildeler budget: ingen tekst kræves.
    r = rpc(s, 6, "economy:transfer", { from = KBH_ECO, to = "station:vestby", amount = 200000, text = "" })
    lu.assertTrue(r.ok, tostring(reason(r)))
    local v = r.data.economy
    lu.assertEquals(accountIn(v, KBH_ECO).balance, 300000)
    lu.assertEquals(accountIn(v, "station:vestby").balance, 200000)
    lu.assertEquals(txTypes(s), { "deposit:500000", "alloc_out:-200000", "alloc_in:200000" })
    -- Ingen konto går i minus.
    r = rpc(s, 6, "economy:transfer", { from = "station:vestby", to = KBH_ECO, amount = 200001, text = "" })
    lu.assertEquals(reason(r), "insufficient_funds")
    r = rpc(s, 3, "economy:adjust", { account = "station:vestby", amount = -200001, text = "Fejl" })
    lu.assertEquals(reason(r), "insufficient_funds")
    -- Tilbageførsel.
    r = rpc(s, 6, "economy:transfer", { from = "station:vestby", to = KBH_ECO, amount = 50000, text = "" })
    lu.assertTrue(r.ok)
    lu.assertEquals(#s.db.fleet.transactions, 5)
    -- Historikken, nyeste først, med filter.
    local page = rpc(s, 3, "economy:tx", {})
    lu.assertEquals(#page.data.tx, 5)
    lu.assertEquals(page.data.tx[1].type, "back_in")
    lu.assertTrue(page.data.tx[1].no > page.data.tx[5].no)
    lu.assertEquals(#rpc(s, 3, "economy:tx", { type = "alloc" }).data.tx, 2)
    lu.assertEquals(#rpc(s, 3, "economy:tx", { account = "station:vestby" }).data.tx, 2)
    lu.assertEquals(#rpc(s, 3, "economy:tx", { search = "Årsbudget" }).data.tx, 1)
    lu.assertEquals(rpc(s, 3, "economy:tx", { before = page.data.tx[2].no }).data.tx[1].no, page.data.tx[3].no)
    -- Samme anmodning to gange bogføres én gang.
    local id = rid()
    for _ = 1, 2 do
        Mock.netEvent(s, RES .. ":sv:economy:transfer", 6, { v = 1, reqId = id,
            data = { from = KBH_ECO, to = "station:vestby", amount = 1000, text = "" } })
        Mock.run(s, 100)
    end
    lu.assertEquals(#s.db.fleet.transactions, 7)
    -- Saldierne overlever en genstart.
    Mock.stop(s, RES)
    boot(s)
    local a = eco(s).account("station:vestby")
    lu.assertEquals(a.balance, 151000)
    lu.assertEquals(eco(s).nextNo, s.db.fleet.transactions[#s.db.fleet.transactions].tx_no + 1)
end

function TestFleetEconomy.testServerEconomyMirrorsTheSocietyAccount()
    local s = ecoWorld('return { Economy = { Source = "esx", StationBudgets = true } }\n', 1000000)
    admin(s, 3)
    local v = view(s, 3)
    local d = accountIn(v, KBH_ECO)
    lu.assertEquals(d.source, "esx")
    lu.assertEquals(d.society, "society_police")
    lu.assertEquals(d.balance, 1000000)
    lu.assertEquals(txTypes(s, KBH_ECO), { "opening:1000000" })
    -- Chefmenuen bruger penge: Fleet bogfører en ekstern ændring uden at gætte årsag og afsender.
    s.society.money = 900000
    v = view(s, 3)
    lu.assertEquals(accountIn(v, KBH_ECO).balance, 900000)
    local x = s.db.fleet.transactions[#s.db.fleet.transactions]
    lu.assertEquals({ x.tx_type, x.amount, x.actor_type, x.text, x.actor_name }, { "external", -100000, "external" })
    -- Tildeling til stationen trækker pengene fra society-kontoen.
    local r = rpc(s, 6, "economy:transfer", { from = KBH_ECO, to = "station:vestby", amount = 200000,
        text = "" })
    lu.assertTrue(r.ok, tostring(reason(r)))
    lu.assertEquals(s.society.money, 700000)
    lu.assertEquals(accountIn(r.data.economy, KBH_ECO).balance, 700000)
    lu.assertEquals(accountIn(r.data.economy, "station:vestby").balance, 200000)
    -- Mere end der står i serverens økonomi.
    r = rpc(s, 3, "economy:adjust", { account = KBH_ECO, amount = -800000, text = "Fejl" })
    lu.assertEquals(reason(r), "insufficient_funds")
    lu.assertEquals(s.society.money, 700000)
    -- Serverens økonomi svarer ikke: intet bogføres, og Fleet skifter ikke til intern økonomi.
    s.society.down = true
    local before = #s.db.fleet.transactions
    r = rpc(s, 6, "economy:transfer", { from = "station:vestby", to = KBH_ECO, amount = 1000, text = "" })
    lu.assertEquals(reason(r), "economy_unavailable")
    lu.assertEquals(#s.db.fleet.transactions, before)
    v = view(s, 3)
    lu.assertFalse(accountIn(v, KBH_ECO).online)
    lu.assertEquals(accountIn(v, KBH_ECO).source, "esx")
    -- Stationens penge i Fleet kan stadig flyttes mellem interne konti (ingen her), og intet er tabt.
    lu.assertEquals(accountIn(v, "station:vestby").balance, 200000)
end

function TestFleetEconomy.testUnknownResultIsNeverRetriedAndIsReconciled()
    local s = ecoWorld('return { Economy = { Source = "esx", StationBudgets = true } }\n', 500000)
    admin(s, 3)
    view(s, 3)
    s.society.glitch = true
    local r = rpc(s, 6, "economy:transfer", { from = KBH_ECO, to = "station:vestby", amount = 100000,
        text = "" })
    lu.assertEquals(reason(r), "economy_unknown")
    lu.assertEquals(s.society.money, 399999, "kun ét forsøg")
    local v = view(s, 3)
    lu.assertEquals(#v.open, 1)
    lu.assertEquals(v.open[1].amount, 100000)
    lu.assertEquals(accountIn(v, "station:vestby").balance, 0, "intet bogført")
    lu.assertTrue(accountIn(v, KBH_ECO).waiting)
    lu.assertEquals(accountIn(v, KBH_ECO).balance, 500000, "ingen ekstern ændring under afstemning")
    s.society.glitch = false
    r = rpc(s, 6, "economy:transfer", { from = KBH_ECO, to = "station:vestby", amount = 1, text = "" })
    lu.assertEquals(reason(r), "awaiting_reconciliation")
    -- Ventende betalinger overlever en genstart som ukendte.
    Mock.stop(s, RES)
    boot(s)
    v = view(s, 3)
    lu.assertEquals(#v.open, 1)
    lu.assertEquals(v.open[1].state, "unknown")
    -- Ledelsen må ikke afstemme.
    lu.assertEquals(rpc(s, 6, "economy:reconcile", { payment = v.open[1].id, outcome = "done", note = "x" }).err.code,
        "forbidden")
    r = rpc(s, 3, "economy:reconcile", { payment = v.open[1].id, outcome = "done", note = "Set i chefmenuen" })
    lu.assertTrue(r.ok, tostring(reason(r)))
    v = r.data.economy
    lu.assertEquals(#v.open, 0)
    lu.assertEquals(accountIn(v, "station:vestby").balance, 100000)
    lu.assertEquals(accountIn(v, KBH_ECO).balance, 399999, "resten bogføres som ekstern ændring")
    lu.assertEquals(txTypes(s, KBH_ECO), { "opening:500000", "alloc_out:-100000", "external:-1" })
    lu.assertEquals(s.db.fleet.payments[v.open[1] and v.open[1].id or next(s.db.fleet.payments)].state, "done")
end

function TestFleetEconomy.testDeclinedOrFailedReconciliationBooksNothing()
    local s = ecoWorld('return { Economy = { Source = "esx", StationBudgets = true } }\n', 300000)
    admin(s, 3)
    view(s, 3)
    s.society.glitch = true
    rpc(s, 6, "economy:transfer", { from = KBH_ECO, to = "station:vestby", amount = 1000, text = "" })
    s.society.glitch = false
    local v = view(s, 3)
    local r = rpc(s, 3, "economy:reconcile", { payment = v.open[1].id, outcome = "failed", note = "Ikke trukket" })
    lu.assertTrue(r.ok)
    lu.assertEquals(accountIn(r.data.economy, "station:vestby").balance, 0)
    -- Den rigtige saldo i serverens økonomi bogføres som ekstern ændring.
    lu.assertEquals(accountIn(r.data.economy, KBH_ECO).balance, 298999)
end

function TestFleetEconomy.testSettingsFromThePortal()
    local s = ecoWorld(nil, 250000)
    admin(s, 3)
    lu.assertEquals(rpc(s, 6, "economy:settings", { enabled = true, stationBudgets = true, districts = {} }).err.code,
        "forbidden")
    local r = rpc(s, 3, "economy:settings", { enabled = true, stationBudgets = true, districts = {} })
    lu.assertTrue(r.ok)
    lu.assertNotNil(accountIn(r.data.economy, "station:vestby"))
    rpc(s, 3, "economy:adjust", { account = KBH_ECO, amount = 100, text = "Test" })
    -- Fleet → serverens økonomi kræver en intern saldo på 0.
    r = rpc(s, 3, "economy:settings", { enabled = true, stationBudgets = true,
        districts = { { id = "koebenhavns_politi", source = "esx", society = "society_police" } } })
    lu.assertEquals(reason(r), "balance_not_zero")
    rpc(s, 3, "economy:transfer", { from = KBH_ECO, to = "station:vestby", amount = 100, text = "" })
    -- Stationsbudgetter kan ikke slås fra, mens stationerne har penge.
    r = rpc(s, 3, "economy:settings", { enabled = true, stationBudgets = false, districts = {} })
    lu.assertEquals(reason(r), "stations_have_money")
    Mock.run(s, 4000) -- rate limit: tre gemninger ad gangen
    r = rpc(s, 3, "economy:settings", { enabled = true, stationBudgets = true,
        districts = { { id = "koebenhavns_politi", source = "esx", society = "society_police" } } })
    lu.assertTrue(r.ok, tostring(reason(r)))
    local d = accountIn(r.data.economy, KBH_ECO)
    lu.assertEquals({ d.source, d.balance }, { "esx", 250000 })
    lu.assertEquals(txTypes(s, KBH_ECO), { "deposit:100", "alloc_out:-100", "source:250000" })
    -- Ugyldigt society-navn.
    Mock.run(s, 4000)
    r = rpc(s, 3, "economy:settings", { enabled = true, stationBudgets = true,
        districts = { { id = "koebenhavns_politi", source = "esx", society = "x; DROP" } } })
    lu.assertEquals(reason(r), "society")
    -- Indstillingerne gælder efter genstart.
    Mock.stop(s, RES)
    boot(s)
    local v = view(s, 3)
    lu.assertTrue(v.stationBudgets)
    lu.assertEquals(accountIn(v, KBH_ECO).source, "esx")
    -- Økonomien slået fra: intet kan flyttes.
    Mock.run(s, 4000)
    rpc(s, 3, "economy:settings", { enabled = false, stationBudgets = true,
        districts = { { id = "koebenhavns_politi", source = "esx", society = "society_police" } } })
    r = rpc(s, 3, "economy:transfer", { from = "station:vestby", to = KBH_ECO, amount = 1, text = "" })
    lu.assertEquals(reason(r), "economy_off")
end

function TestFleetEconomy.testReservationsPayerAndFundingForF7()
    local s = ecoWorld(STATIONS)
    local e = eco(s)
    local actor = { type = "player", charId = "char1:ccc", name = "Kim Lund" }
    lu.assertEquals(e.payerFor("vestby"), "station:vestby")
    lu.assertTrue(e.adjust(actor, { account = "station:vestby", amount = 300000, text = "Budget" }).ok)
    local res = e.reserve(actor, { account = "station:vestby", amount = 250000, kind = "purchase", text = "Ny bil" })
    lu.assertTrue(res.ok)
    local a = e.account("station:vestby")
    lu.assertEquals({ a.balance, a.reserved, e.disposable(a) }, { 300000, 250000, 50000 })
    lu.assertEquals(reason(e.reserve(actor, { account = "station:vestby", amount = 60000 })), "insufficient_funds")
    -- Betaling af reservationen: den faktiske pris, og kontoen gemmes på køretøjet.
    local Repo = s.env[RES].SxModules.require("server.modules.registry.repo")
    local uid = "01HFXTVEHICLE0000000000001"
    s.db.fleet.register[uid] = { vehicle_uid = uid }
    local repo = Repo.new({ db = s.env[RES].SxModules.require("server.modules.garage.init").current.app.db,
        encode = Mock.encode, decode = Mock.decode })
    local paid = e.capture(actor, res.data.payment, { amount = 240000, extra = {
        repo.setFundingStatement(uid, "station:vestby", 1) } })
    lu.assertTrue(paid.ok, tostring(reason(paid)))
    lu.assertEquals({ a.balance, a.reserved }, { 60000, 0 })
    lu.assertEquals(s.db.fleet.register[uid].funding_account, "station:vestby")
    -- Salget indtægtsføres på kontoen, der betalte.
    lu.assertTrue(e.income(actor, { account = "station:vestby", amount = 90000, type = "sale" }).ok)
    lu.assertEquals(a.balance, 150000)
    -- En reservation kan frigives.
    local r2 = e.reserve(actor, { account = "station:vestby", amount = 1000 })
    lu.assertTrue(e.release(actor, r2.data.payment, "Annulleret").ok)
    lu.assertEquals(a.reserved, 0)
    -- Uden stationsbudgetter betaler kredsen.
    lu.assertEquals(eco(ecoWorld()).payerFor("vestby"), KBH_ECO)
end


-- Køb og salg (F7) ------------------------------------------------------------------------------------------

local TestFleetPurchase = {}

local PUR_GARAGE = 'return { Stations = { '
    .. 'vestby = { label = "Vestby", district = "Københavns Politi", '
    .. 'cabinet = { x = 441.8, y = -1013.4, z = 28.6, hooks = 4 }, spaces = { '
    .. '{ id = "p01", coords = { x = 438.4, y = -1018.3, z = 27.7, h = 90.0 } }, '
    .. '{ id = "p02", coords = { x = 441.0, y = -1024.2, z = 28.3, h = 90.0 } }, '
    .. '{ id = "h01", categories = { "foxtrot" }, coords = { x = 449.0, y = -981.0, z = 43.7, h = 0.0 } } } }, '
    .. 'paleto = { label = "Paleto", district = "Nordsjællands Politi", '
    .. 'cabinet = { x = -448.0, y = 6012.0, z = 31.7, hooks = 2 }, spaces = { '
    .. '{ id = "p01", coords = { x = -455.0, y = 6020.0, z = 31.3, h = 45.0 } } } } } }'
local PUR_NOW = 'return { Purchase = { DeliveryMinutes = 0 } }\n'

local function purWorld(config, garage)
    local s = world({ garage = garage or PUR_GARAGE })
    s.esx.add(6, { identifier = "char1:fff", job = MANAGER, firstName = "Eva", lastName = "Krag" })
    s.saved[RES .. "/config/config.lua"] = config or PUR_NOW
    boot(s)
    s.aces["9"] = nil
    s.aces["3"] = { ["sx-fleet.admin"] = true }
    return s
end

local function fund(s, account, amount)
    local r = rpc(s, 3, "economy:adjust", { account = account, amount = amount, text = "Budget" })
    lu.assertTrue(r.ok, tostring(reason(r)))
    Mock.run(s, 1100)
end

local function buy(s, src, a)
    local r = rpc(s, src or 6, "purchase:buy", { department = a[1], category = a[2], model = a[3], station = a[4],
        options = a[5] or {} })
    Mock.run(s, 1100) -- rate limit
    return r
end

local function byUnit(s, unit)
    for _, r in pairs(s.db.fleet.register) do
        if r.unit == unit then return r end
    end
end

local function units(s)
    local list = {}
    for _, r in pairs(s.db.fleet.register) do
        if r.archived_at == nil then list[#list + 1] = r.unit end
    end
    table.sort(list)
    return list
end

local function installedOf(s, uid)
    local list = {}
    for _, e in pairs(s.db.fleet.equipment) do
        if e.vehicle_uid == uid and e.installed == 1 then list[#list + 1] = e.item end
    end
    table.sort(list)
    return list
end

local KBH = "district:koebenhavns_politi"
local NSJ = "district:nordsjaellands_politi"

function TestFleetPurchase.testBuyPaysRegistersAndPutsTheKeyInTheCabinet()
    local s = purWorld()
    fund(s, KBH, 2000000)
    lu.assertFalse(rpc(s, 1, "purchase:view").ok, "betjente køber ikke")
    local v = rpc(s, 3, "purchase:view").data.purchase
    lu.assertNil(v.problem)
    lu.assertEquals(v.departments[1].id, "beredskab")
    local st
    for _, x in ipairs(v.stations) do
        if x.id == "vestby" then st = x end
    end
    lu.assertEquals(st.district.number, "11")
    lu.assertEquals(st.next.bravo, "Bravo 11-01")
    lu.assertEquals(st.next.faerdsel, "Bravo 11-01", "samme bogstavkode, samme tæller")
    lu.assertEquals(st.account.id, KBH)
    local faerdsel = v.departments[2].categories[1]
    lu.assertEquals(faerdsel.models[1].label, "Bravado Buffalo (politi)", "navn, ikke spawnnavn")
    -- Køb: uniformeret færdselsvogn med ANPG som tilvalg.
    local r = buy(s, 6, { "faerdsel", "faerdsel", "police2", "vestby", { "anpg" } })
    lu.assertTrue(r.ok, tostring(reason(r)))
    local veh = byUnit(s, "Bravo 11-01")
    lu.assertNotNil(veh, "registreret straks (DeliveryMinutes = 0)")
    lu.assertEquals({ veh.station, veh.space, veh.cab_station, veh.cab_hook, veh.funding_account },
        { "vestby", "p01", "vestby", 1, KBH })
    lu.assertEquals(veh.radio_id, "5100001")
    lu.assertNotNil(veh.plate:match("^%u%u%d%d%d%d%d$"))
    lu.assertEquals(installedOf(s, veh.vehicle_uid), { "anpg", "bifrost", "emergency", "sine" })
    local acc = s.db.fleet.accounts[KBH]
    lu.assertEquals({ acc.balance, acc.reserved }, { 2000000 - 470000, 0 })
    local last = s.db.fleet.transactions[#s.db.fleet.transactions]
    lu.assertEquals({ last.tx_type, last.amount, last.text }, { "purchase", -470000, "Bravo 11-01" })
    lu.assertStrContains(historyTypes(s), "vehicle.created")
    -- Beredskabets Bravo deler serie med færdsel i samme kreds. Paleto er en anden kreds.
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    fund(s, NSJ, 1000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "paleto" }).ok)
    lu.assertEquals(units(s), { "Bravo 09-01", "Bravo 11-01", "Bravo 11-02" })
    -- Nøglerne hænger i skabet.
    at(s, 3, { x = 441.8, y = -1013.4, z = 28.6 })
    local cab = rpc(s, 3, "cabinet:open").data.cabinet
    lu.assertEquals(#cab.keys, 2)
end

function TestFleetPurchase.testEquipmentRulesAreCheckedOnTheServer()
    local s = purWorld()
    fund(s, KBH, 5000000)
    lu.assertEquals(reason(buy(s, 6, { "beredskab", "bravo", "police", "vestby", { "anpg" } })),
        "equipment_not_allowed", "Beredskab har ikke ANPG")
    lu.assertEquals(reason(buy(s, 6, { "faerdsel", "mikekilo", "police4", "vestby", { "anpg" } })),
        "equipment_not_allowed", "civile har ikke ANPG")
    lu.assertEquals(reason(buy(s, 6, { "beredskab", "faerdsel", "police2", "vestby" })),
        "category_not_in_department")
    lu.assertEquals(reason(buy(s, 6, { "beredskab", "bravo", "riot", "vestby" })), "model_not_allowed")
    lu.assertTrue(buy(s, 6, { "faerdsel", "mikekilo", "police4", "vestby", { "pacetrack" } }).ok)
    local veh = byUnit(s, "Mike Kilo 11-01")
    lu.assertEquals(installedOf(s, veh.vehicle_uid), { "bifrost", "pacetrack", "sine" })
    lu.assertEquals(#s.db.fleet.transactions, 2, "kun indbetaling og ét køb")
end

function TestFleetPurchase.testWaitsForSpaceAndHelicoptersUsePads()
    local s = purWorld()
    fund(s, NSJ, 25000000)
    fund(s, KBH, 50000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "paleto" }).ok)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "paleto" }).ok, "ordren venter")
    lu.assertEquals(units(s), { "Bravo 09-01" })
    local v = rpc(s, 6, "purchase:view").data.purchase
    lu.assertEquals({ v.orders[1].state, v.orders[1].reason }, { "waiting", "no_space" })
    lu.assertEquals(s.db.fleet.accounts[NSJ].reserved, 395000, "pengene er reserveret, ikke betalt")
    -- Helikopteren lander på helipladsen, bilerne aldrig.
    lu.assertTrue(buy(s, 6, { "luftstoette", "foxtrot", "polmav", "vestby" }).ok)
    lu.assertEquals(byUnit(s, "Foxtrot 11-01").space, "h01")
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    lu.assertNil(byUnit(s, "Bravo 11-03"), "ingen bil på helipladsen")
    lu.assertTrue(buy(s, 6, { "luftstoette", "foxtrot", "polmav", "paleto" }).ok)
    lu.assertNil(byUnit(s, "Foxtrot 09-01"), "Paleto har ingen helikopterplads")
    -- Flyttes Paletos bil væk, leveres den ventende ordre.
    local first = byUnit(s, "Bravo 09-01")
    local m = rpc(s, 6, "vehicle:move", { uid = first.vehicle_uid, station = "vestby" })
    lu.assertEquals(reason(m), "no_space", "Vestby er fuld")
    local sold = rpc(s, 6, "vehicle:sell", { uid = first.vehicle_uid, price = 100000 })
    lu.assertTrue(sold.ok, tostring(reason(sold)))
    Mock.run(s, 6000)
    lu.assertEquals(byUnit(s, "Bravo 09-02").space, "p01")
    lu.assertEquals(s.db.fleet.accounts[NSJ].reserved, 18500000, "kun helikopteren venter")
end

function TestFleetPurchase.testCancelReleasesTheReservationAndUsesNoNumber()
    local s = purWorld('return { Purchase = { DeliveryMinutes = 10 } }\n')
    fund(s, KBH, 1000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    lu.assertEquals(s.db.fleet.accounts[KBH].reserved, 395000)
    local v = rpc(s, 6, "purchase:view").data.purchase
    lu.assertEquals(v.orders[1].state, "preparing")
    s.aces["3"] = nil
    lu.assertEquals(rpc(s, 3, "purchase:cancel", { order = v.orders[1].id }).err.code, "forbidden",
        "flådeansvarlig køber ikke")
    local c = rpc(s, 6, "purchase:cancel", { order = v.orders[1].id })
    lu.assertTrue(c.ok, tostring(reason(c)))
    lu.assertEquals({ s.db.fleet.accounts[KBH].reserved, s.db.fleet.accounts[KBH].balance }, { 0, 1000000 })
    lu.assertEquals(c.data.purchase.stations[2].next.bravo, "Bravo 11-01", "nummeret tildeles først ved levering")
end

function TestFleetPurchase.testDeliveryAfterThePreparationTime()
    local s = purWorld('return { Purchase = { DeliveryMinutes = 1 } }\n')
    fund(s, KBH, 1000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    Mock.run(s, 30000)
    lu.assertEquals(units(s), {})
    Mock.run(s, 35000)
    lu.assertEquals(units(s), { "Bravo 11-01" })
    lu.assertEquals(s.db.fleet.accounts[KBH].balance, 605000)
end

-- Ønske 49 (rapporten for PR #76–#78): gamle vognnumre får det nuværende format (bindestreg og den rigtige kreds)
-- med konsolkommandoen sx-fleet:vehicle renumber. Uden "apply" vises kun, hvad der ville ske.
function TestFleetPurchase.testRenumberGivesOldNumbersTheCurrentFormat()
    local s = purWorld()
    fund(s, KBH, 2000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    Mock.run(s, 70000)
    -- To gamle numre: før PR #13 (mellemrum) og med en forkert kreds (12 i stedet for 11).
    local a, b = byUnit(s, "Bravo 11-01"), byUnit(s, "Bravo 11-02")
    a.unit, b.unit = "Bravo 11 01", "Bravo 12-02"
    for _, rt in pairs(engine(s).vehicles) do rt.row.unit = s.db.fleet.register[rt.row.vehicle_uid].unit end
    console(s, "sx-fleet:vehicle renumber")
    lu.assertStrContains(out(s), "Bravo 11 01 → Bravo 11-01")
    lu.assertStrContains(out(s), "Bravo 12-02 → Bravo 11-02")
    lu.assertEquals(a.unit, "Bravo 11 01", "kun visning uden apply")
    console(s, "sx-fleet:vehicle renumber apply")
    lu.assertNotNil(byUnit(s, "Bravo 11-01"))
    lu.assertNotNil(byUnit(s, "Bravo 11-02"))
    lu.assertNil(byUnit(s, "Bravo 11 01"))
    lu.assertNil(byUnit(s, "Bravo 12-02"))
    local rt = rtOf(s, "Bravo 11-01")
    lu.assertNotNil(rt, "garagemotoren har det nye nummer")
    if rt.entity then lu.assertEquals(s.bags[rt.entity].sxFleet, "Bravo 11-01", "navnet på bilen") end
    lu.assertStrContains(historyTypes(s), "vehicle.renumbered")
    -- Næste køb får et nummer, der ikke er brugt (tælleren står mindst efter det højeste).
    lu.assertTrue(s.db.fleet.series["unit:Bravo:11"].next_value >= 3)
    console(s, "sx-fleet:vehicle renumber")
    lu.assertStrContains(out(s), "Ingen vognnumre at ændre")
end

function TestFleetPurchase.testInvalidNumberFormatBlocksOnlyNewPurchases()
    local s = purWorld('return { Purchase = { DeliveryMinutes = 0 }, Numbering = { Format = "{series} {n}" } }\n')
    lu.assertStrContains(out(s), "Nye køb er blokeret")
    local v = rpc(s, 3, "purchase:view")
    lu.assertTrue(v.ok, "siden virker")
    lu.assertEquals(v.data.purchase.problem, "missing_district")
    lu.assertEquals(reason(buy(s, 6, { "beredskab", "bravo", "police", "vestby" })), "numbering_invalid")
    lu.assertTrue(rpc(s, 3, "economy:view").ok, "resten af Fleet kører")
end

function TestFleetPurchase.testSaleKeepsHistoryAndBooksIncomeToTheFundingAccount()
    local s = purWorld()
    fund(s, KBH, 1000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    local veh = byUnit(s, "Bravo 11-01")
    lu.assertEquals(rpc(s, 1, "vehicle:sell", { uid = veh.vehicle_uid, price = 1 }).err.code, "forbidden")
    lu.assertEquals(rpc(s, 3, "vehicle:sell", { uid = veh.vehicle_uid, price = 1 }).ok, true, "administrator")
    local r = byUnit(s, "Bravo 11-01")
    lu.assertNotNil(r.archived_at)
    lu.assertNil(r.cab_hook, "nøglen er fjernet")
    local last = s.db.fleet.transactions[#s.db.fleet.transactions]
    lu.assertEquals({ last.tx_type, last.amount, last.account_id }, { "sale", 1, KBH })
    lu.assertStrContains(historyTypes(s), "vehicle.sold")
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    lu.assertNotNil(byUnit(s, "Bravo 11-02"), "vognnummeret genbruges ikke")
    local list = rpc(s, 3, "portal:vehicles").data.vehicles
    lu.assertEquals(#list, 1)
    lu.assertEquals({ list[1].unit, list[1].radio, list[1].price, list[1].district },
        { "Bravo 11-02", "5100002", 395000, "Københavns Politi" })
end

function TestFleetPurchase.testMoveBetweenStationsKeepsTheUnitNumber()
    local s = purWorld()
    fund(s, KBH, 1000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    local veh = byUnit(s, "Bravo 11-01")
    lu.assertEquals(rpc(s, 1, "vehicle:move", { uid = veh.vehicle_uid, station = "paleto" }).err.code, "forbidden")
    local m = rpc(s, 3, "vehicle:move", { uid = veh.vehicle_uid, station = "paleto" })
    lu.assertTrue(m.ok, tostring(reason(m)))
    local r = byUnit(s, "Bravo 11-01")
    lu.assertEquals({ r.station, r.space, r.cab_station, r.cab_hook }, { "paleto", "p01", "paleto", 1 })
    lu.assertStrContains(historyTypes(s), "vehicle.moved")
end

function TestFleetPurchase.testExistingVehiclesKeepTheirNumbersAndGetARadioId()
    local s = purWorld()
    create(s, "bravo police vestby p02")
    lu.assertEquals(byUnit(s, "Bravo 01").radio_id, "5100001")
    Mock.stop(s, RES)
    for _, r in pairs(s.db.fleet.register) do r.radio_id = nil end
    s.db.fleet.series.radio = nil
    local text = boot(s)
    lu.assertStrContains(text, "1 køretøjer fik et Radio ID")
    lu.assertEquals(byUnit(s, "Bravo 01").radio_id, "5100001", "vognnummeret er uændret")
    fund(s, KBH, 1000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    lu.assertEquals(byUnit(s, "Bravo 11-01").radio_id, "5100002")
end

function TestFleetPurchase.testExtrasFollowInstalledEquipmentAndTheTypeIsMeasured()
    local s = purWorld('return { Purchase = { DeliveryMinutes = 0 }, Models = { police2 = { label = "Buffalo", '
        .. 'price = 425000, extras = { anpg = 12 }, standardExtras = { 3 } } } }\n')
    fund(s, KBH, 2000000)
    lu.assertTrue(buy(s, 6, { "faerdsel", "faerdsel", "police2", "vestby", { "anpg" } }).ok)
    Mock.takeClientEvents(s, 6)
    at(s, 6, { x = 455.0, y = -1005.0, z = 28.6 }) -- på stationen, ikke på pladsen
    Mock.run(s, 1500)
    local apply = events(s, "garage:apply", nil) -- ejeren af entity'en
    lu.assertEquals(#apply, 1)
    lu.assertEquals(apply[1].extras, { all = true, on = { 3, 12 }, ids = { 3, 12 } },
        "alle extras fra, undtagen ANPG og modellens standard")
    -- Klienten måler typen. En entity skabt med en anden type fjernes og skabes igen med den rigtige.
    Mock.run(s, 31000)
    local asked = events(s, "garage:types", nil)
    lu.assertTrue(#asked >= 1)
    lu.assertEquals(asked[#asked].models, { "police2" })
    local before = fleetVehicles(s)[1]
    lu.assertEquals(s.vehicles[before].type, "automobile")
    Mock.netEvent(s, RES .. ":sv:garage:types", 6, { types = { police2 = "bike" } })
    lu.assertStrContains(out(s), "skabes igen")
    flushRemoved(s)
    Mock.run(s, 3000)
    local after = fleetVehicles(s)
    lu.assertEquals(#after, 1)
    lu.assertEquals(s.vehicles[after[1]].type, "bike")
    lu.assertStrContains(s.kvp["sx-fleet:garage:types"], '"police2":"bike"', "typen huskes efter genstart")
end

function TestFleetPurchase.testOwnModelsKeepTheDefaultsAndAPriceIsRequired()
    local s = purWorld('return { Purchase = { DeliveryMinutes = 0 }, Models = { police = { label = "Uden pris" } } }\n')
    lu.assertStrContains(out(s), "har ingen pris")
    fund(s, KBH, 2000000)
    lu.assertEquals(reason(buy(s, 6, { "beredskab", "bravo", "police", "vestby" })), "model_without_price")
    local v = rpc(s, 6, "purchase:view").data.purchase
    local bravo = v.departments[1].categories[1]
    lu.assertEquals({ bravo.models[1].label, bravo.models[2].label }, { "Uden pris", "Bravado Buffalo (politi)" },
        "standardmodellerne er bevaret")
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police2", "vestby" }).ok)
end

function TestFleetPurchase.testOnlyOwnModelsWhenTheDefaultsAreOff()
    local s = purWorld('return { Purchase = { DeliveryMinutes = 0, DefaultModels = false }, Categories = { bravo = { '
        .. 'label = "Patrulje", series = "Bravo", models = { "police", "polvic" } } }, Models = { polvic = { '
        .. 'label = "Egen bil", price = 300000 } } }\n')
    fund(s, KBH, 2000000)
    local v = rpc(s, 6, "purchase:view").data.purchase
    local bravo
    for _, d in ipairs(v.departments) do
        for _, c in ipairs(d.categories) do if c.id == "bravo" then bravo = c end end
    end
    lu.assertEquals(#bravo.models, 1)
    lu.assertEquals(bravo.models[1].label, "Egen bil")
    lu.assertEquals(reason(buy(s, 6, { "beredskab", "bravo", "police", "vestby" })), "model_not_allowed")
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "polvic", "vestby" }).ok)
end

function TestFleetPurchase.testATypeMismatchNeverRemovesAnIssuedVehicle()
    local s = purWorld()
    fund(s, KBH, 1000000)
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    at(s, 6, { x = 455.0, y = -1005.0, z = 28.6 })
    Mock.run(s, 1500)
    local ent = fleetVehicles(s)[1]
    local veh = byUnit(s, "Bravo 11-01")
    veh.issue_state = "issued"
    engine(s).vehicles[veh.vehicle_uid].row.issue_state = "issued"
    Mock.netEvent(s, RES .. ":sv:garage:types", 6, { types = { police = "bike" } })
    lu.assertStrContains(out(s), "er i brug")
    lu.assertNotNil(s.vehicles[ent], "entity'en er urørt")
    lu.assertEquals(s.deleted, {})
end

-- Samlede bestillinger (F7b) ----------------------------------------------------------------------------------

local function order(s, lines)
    local r = rpc(s, 6, "purchase:buy", { lines = lines })
    Mock.run(s, 1100)
    return r
end

local function line(dep, cat, model, station, qty, options)
    return { department = dep, category = cat, model = model, station = station, qty = qty,
        options = options and table.concat(options, ",") or nil }
end

function TestFleetPurchase.testABatchReservesEachVehicleAndDeliversThemOneByOne()
    local s = purWorld()
    fund(s, KBH, 5000000)
    fund(s, NSJ, 1000000)
    local r = order(s, { line("beredskab", "bravo", "police", "vestby", 3),
        line("beredskab", "bravo", "police2", "paleto", 1) })
    lu.assertTrue(r.ok, tostring(reason(r)))
    lu.assertEquals(r.data.count, 4)
    lu.assertStrContains(out(s), "bestilling 1 – 4 køretøjer")
    lu.assertEquals(units(s), { "Bravo 09-01", "Bravo 11-01", "Bravo 11-02" }, "Vestby har to pladser til biler")
    lu.assertEquals(s.db.fleet.accounts[KBH].reserved, 395000, "kun den ventende bils reservation står tilbage")
    lu.assertEquals(s.db.fleet.accounts[NSJ].reserved, 0)
    local v = rpc(s, 6, "purchase:view").data.purchase
    local waiting = 0
    for _, o in ipairs(v.orders) do
        lu.assertEquals(o.batch, 1)
        if o.state == "waiting" then waiting = waiting + 1 end
    end
    lu.assertEquals(waiting, 1)
    -- Annullering af resten frigiver kun den ventende bils reservation. De leverede biler er urørte.
    local c = rpc(s, 6, "purchase:cancel", { batch = 1 })
    lu.assertTrue(c.ok, tostring(reason(c)))
    lu.assertEquals({ c.data.cancelled, c.data.skipped }, { 1, 0 })
    lu.assertEquals(s.db.fleet.accounts[KBH].reserved, 0)
    lu.assertEquals(s.db.fleet.accounts[KBH].balance, 5000000 - 2 * 395000)
    lu.assertEquals(units(s), { "Bravo 09-01", "Bravo 11-01", "Bravo 11-02" })
end

function TestFleetPurchase.testTheWholeBatchIsCheckedFirst()
    local s = purWorld()
    fund(s, KBH, 1000000)
    lu.assertEquals(reason(order(s, { line("beredskab", "bravo", "police", "vestby", 3) })), "insufficient_funds")
    local bad = order(s, { line("beredskab", "bravo", "police", "vestby", 1),
        line("beredskab", "bravo", "riot", "vestby", 1) })
    lu.assertEquals(reason(bad), "model_not_allowed")
    lu.assertEquals(bad.err.details.line, 2)
    lu.assertEquals(reason(order(s, { line("beredskab", "bravo", "police", "vestby", 6) })), "order_too_large")
    lu.assertEquals(s.db.fleet.accounts[KBH].reserved, 0, "intet er reserveret")
    lu.assertEquals(units(s), {})
    local n = 0
    for _ in pairs(s.db.fleet.orders) do n = n + 1 end
    lu.assertEquals(n, 0, "ingen ordrer")
end

function TestFleetPurchase.testOrdersSurviveARestart()
    local s = purWorld('return { Purchase = { DeliveryMinutes = 1 } }\n')
    fund(s, KBH, 5000000)
    lu.assertTrue(order(s, { line("beredskab", "bravo", "police", "vestby", 2) }).ok)
    Mock.stop(s, RES)
    boot(s)
    lu.assertEquals(#rpc(s, 6, "purchase:view").data.purchase.orders, 2)
    Mock.run(s, 70000)
    lu.assertEquals(units(s), { "Bravo 11-01", "Bravo 11-02" })
    lu.assertEquals(s.db.fleet.accounts[KBH].reserved, 0)
    lu.assertEquals(s.db.fleet.accounts[KBH].balance, 5000000 - 2 * 395000, "hvert køretøj er betalt én gang")
end

function TestFleetPurchase.testAnpgNeedsBifrost()
    local s = purWorld('return { Purchase = { DeliveryMinutes = 0 }, Categories = { faerdsel = { '
        .. 'label = "Færdsel", series = "Bravo", models = { "police2" }, equipment = { bifrost = "option", '
        .. 'anpg = "option" } } }, Departments = { faerdsel = { label = "Færdsel", '
        .. 'categories = { "faerdsel" } } } }\n')
    fund(s, KBH, 5000000)
    lu.assertEquals(reason(buy(s, 6, { "faerdsel", "faerdsel", "police2", "vestby", { "anpg" } })),
        "equipment_requires")
    lu.assertEquals(reason(order(s, { line("faerdsel", "faerdsel", "police2", "vestby", 1, { "anpg" }) })),
        "equipment_requires")
    local r = order(s, { line("faerdsel", "faerdsel", "police2", "vestby", 1, { "anpg", "bifrost" }) })
    lu.assertTrue(r.ok, tostring(reason(r)))
    lu.assertEquals(installedOf(s, byUnit(s, "Bravo 11-01").vehicle_uid), { "anpg", "bifrost", "emergency", "sine" })
end

-- Organisation og stationer (F11) ----------------------------------------------------------------------------

local TestFleetOrg = {}
local CHIEF_RP = { name = "police", label = "Politi", grade = 6, grade_name = "rigspolitichef", onDuty = true }
local ORG = 'return { Purchase = { DeliveryMinutes = 0 } }\n' -- uden Org: organisationsmodellen (standard)

local function orgWorld(config)
    local s = world({ garage = PUR_GARAGE })
    s.esx.add(6, { identifier = "char1:fff", job = MANAGER, firstName = "Eva", lastName = "Krag" })
    s.esx.add(7, { identifier = "char1:ggg", job = CHIEF_RP, firstName = "Lene", lastName = "Vind" })
    s.saved[RES .. "/config/config.lua"] = config or ORG
    s.boot_noglobal = true
    boot(s)
    s.aces["9"] = nil
    s.aces["3"] = { ["sx-fleet.admin"] = true }
    return s
end

local function ids(list)
    local list2 = {}
    for _, x in ipairs(list) do list2[#list2 + 1] = x.id end
    table.sort(list2)
    return list2
end

function TestFleetOrg.testRoleDecidesWhatAndAssignmentDecidesWhere()
    local s = orgWorld()
    fund(s, KBH, 2000000)
    fund(s, NSJ, 2000000)
    -- Politidirektør uden tilknytning: ingen stationer, ingen konti, intet køb.
    local o = rpc(s, 6, "org:view").data.org
    lu.assertEquals({ o.role, o.level, o.roleLabel }, { "management", "district", "Politidirektør" })
    lu.assertEquals(o.tree, {})
    lu.assertEquals(rpc(s, 6, "portal:stations").data.stations, {})
    lu.assertEquals(#rpc(s, 6, "economy:view").data.economy.accounts, 0)
    lu.assertEquals(reason(buy(s, 6, { "beredskab", "bravo", "police", "vestby" })), "out_of_scope")
    lu.assertEquals(rpc(s, 6, "org:assign", { char = "char1:fff", level = "district", target = "koebenhavn" })
        .err.code, "forbidden", "kun administrator tilknytter")
    -- Tilknyttet Københavns Politi: kun Vestby.
    assign(s, "char1:fff", "district", "koebenhavn")
    lu.assertEquals(ids(rpc(s, 6, "portal:stations").data.stations), { "vestby" })
    lu.assertEquals(ids(rpc(s, 6, "purchase:view").data.purchase.stations), { "vestby" })
    local acc = rpc(s, 6, "economy:view").data.economy.accounts
    lu.assertEquals(#acc, 1)
    lu.assertEquals(acc[1].id, KBH)
    lu.assertEquals(reason(buy(s, 6, { "beredskab", "bravo", "police", "paleto" })), "out_of_scope")
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    local t = rpc(s, 6, "economy:transfer", { from = KBH, to = NSJ, amount = 1000, text = "x" })
    lu.assertEquals(t.err.details.reason, "out_of_scope", "ikke til en anden kreds")
    -- Rigspolitichefen ser hele organisationen, men er ikke administrator.
    local c = rpc(s, 7, "org:view").data.org
    lu.assertEquals({ c.role, c.level, c.all }, { "chief", "all", true })
    lu.assertNil(c.admin)
    lu.assertEquals(ids(rpc(s, 7, "portal:stations").data.stations), { "paleto", "vestby" })
    -- Administrator får personer og roller.
    local a = rpc(s, 3, "org:view").data.org
    lu.assertEquals(a.role, "admin")
    local found
    for _, p in ipairs(a.admin.people) do if p.charId == "char1:fff" then found = p end end
    lu.assertEquals({ found.at, found.atLevel }, { "koebenhavn", "district" })
    -- Fjernes tilknytningen, ser direktøren intet igen.
    assign(s, "char1:fff", "none")
    lu.assertEquals(rpc(s, 6, "portal:stations").data.stations, {})
    lu.assertEquals(count(s.db.fleet.members), 0)
end

function TestFleetOrg.testTheSimpleModelShowsEverything()
    local s = orgWorld('return { Purchase = { DeliveryMinutes = 0 }, Org = { Model = "global" } }\n')
    lu.assertEquals(ids(rpc(s, 6, "portal:stations").data.stations), { "paleto", "vestby" })
    lu.assertEquals(rpc(s, 1, "portal:stations").err.code, "forbidden", "en betjent har ingen portal")
end

function TestFleetOrg.testStationShowsSpacesKeysAndCapacity()
    local s = orgWorld()
    fund(s, KBH, 2000000)
    assign(s, "char1:fff", "station", "vestby") -- forkert niveau for en direktør: ingen adgang
    lu.assertEquals(rpc(s, 6, "portal:stations").data.stations, {})
    assign(s, "char1:fff", "district", "koebenhavn")
    lu.assertTrue(buy(s, 6, { "beredskab", "bravo", "police", "vestby" }).ok)
    local list = rpc(s, 6, "portal:stations").data.stations
    local cap = list[1].cap
    lu.assertEquals({ cap.spaces, cap.occupied, cap.vehicles, cap.hooks, cap.hooksFree }, { 3, 1, 1, 4, 3 })
    lu.assertEquals(list[1].district, "Københavns Politi")
    local d = rpc(s, 6, "portal:station", { id = "vestby" }).data.station
    lu.assertEquals(#d.spaces, 3)
    local p01
    for _, sp in ipairs(d.spaces) do if sp.id == "p01" then p01 = sp end end
    lu.assertEquals({ p01.state, p01.unit, p01.h, p01.kind }, { "occupied", "Bravo 11-01", 90.0, "automobile" })
    local h01
    for _, sp in ipairs(d.spaces) do if sp.id == "h01" then h01 = sp end end
    lu.assertEquals({ h01.state, h01.kind }, { "free", "heli" })
    lu.assertEquals(#d.keys, 1)
    lu.assertEquals({ d.keys[1].unit, d.keys[1].out }, { "Bravo 11-01", false })
    local cars, heli
    for _, t in ipairs(d.cap.types) do
        if t.kind == "automobile" then cars = t elseif t.kind == "heli" then heli = t end
    end
    lu.assertEquals({ cars.spaces, cars.assigned, cars.room }, { 2, 1, 1 })
    lu.assertEquals({ heli.spaces, heli.room }, { 1, 1 })
    lu.assertEquals(rpc(s, 6, "portal:station", { id = "paleto" }).err.code, "not_found", "uden for området")
    -- Historikken viser købet og leveringen i området.
    local h = rpc(s, 6, "portal:history").data.history
    lu.assertTrue(#h >= 1)
    local seen = false
    for _, e in ipairs(h) do if e.unit == "Bravo 11-01" then seen = true end end
    lu.assertTrue(seen)
end

return { TestFleetBoot = TestFleetBoot, TestFleetMigrations = TestFleetMigrations,
    TestFleetAccess = TestFleetAccess, TestFleetClient = TestFleetClient,
    TestFleetGarage = TestFleetGarage, TestFleetIssue = TestFleetIssue, TestFleetCreator = TestFleetCreator,
    TestFleetCondition = TestFleetCondition, TestFleetWorkshop = TestFleetWorkshop,
    TestFleetEquipment = TestFleetEquipment, TestFleetEconomy = TestFleetEconomy,
    TestFleetPurchase = TestFleetPurchase, TestFleetOrg = TestFleetOrg }
