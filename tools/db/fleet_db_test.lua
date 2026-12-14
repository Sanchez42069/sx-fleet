-- sx-fleets egen SQL (F1: register, serier, historik) mod en rigtig database: MariaDB 10.11, MariaDB 11.4 og
-- MySQL 8.4 i CI. Køres af tools/db/verify-fleet.sh. Bruger kun testdatabasen i SX_ADAPTER_DB.
local lu = require("luaunit")
local REPO = arg[1]
local Mock = dofile(REPO .. "/test-server/resources/[sx-test]/tests/fivem_mock.lua")
local Oxmysql = require("packages.bridge.adapters.database.oxmysql")
local Shim = require("packages.test-kit.oxmysqlcli")
local Cli = require("packages.test-kit.mysqlcli")
local Repo = dofile(REPO .. "/resources/sx-fleet/server/modules/registry/repo.lua")
local DbGuard = dofile(REPO .. "/resources/sx-fleet/server/modules/dbguard.lua")

local DB = assert(os.getenv("SX_ADAPTER_DB"), "SX_ADAPTER_DB mangler")
local cli = Cli.new(DB)

local promise = { new = function()
    local p = {}
    function p.resolve(self, v) self.value = v end
    return p
end }

local function make()
    for _, t in ipairs({ "register", "series", "history" }) do cli.raw("DELETE FROM sx_fleet_" .. t) end
    local refused = {}
    local db = Oxmysql.new({
        exports = { oxmysql = Shim.new(DB) }, promise = promise, Citizen = { Await = function(p) return p.value end },
        SetTimeout = function() end, GetResourceState = function() return "started" end, resource = "sx-ci",
    })
    DbGuard.wrap(db, function(name) refused[#refused + 1] = name end)
    return Repo.new({ db = db, encode = Mock.encode, decode = Mock.decode }), refused
end

local function vehicle(uid, vin, unit, plate, space)
    return { vehicleUid = uid, vin = vin, unit = unit, category = "bravo", model = "police", plate = plate,
        station = "vestby", space = space, createdBy = "ci" }
end

local U1, U2, U3 = "01HZZZZZZZZZZZZZZZZZZZZZZ1", "01HZZZZZZZZZZZZZZZZZZZZZZ2", "01HZZZZZZZZZZZZZZZZZZZZZZ3"

local TestFleetDb = {}

function TestFleetDb.testSeriesStartAtOneAndOnlyGoUp()
    local repo, refused = make()
    lu.assertEquals(repo.seriesNext("vin", 1).data, 1)
    lu.assertEquals(repo.seriesNext("vin", 2).data, 1, "ensure ændrer ikke en eksisterende tæller")
    lu.assertTrue(repo.transaction({ repo.seriesBumpStatement("vin", 1, 3) }).ok)
    lu.assertEquals(repo.seriesNext("vin", 4).data, 2)
    -- En forældet bump (forventet 1) ændrer intet.
    lu.assertTrue(repo.transaction({ repo.seriesBumpStatement("vin", 1, 5) }).ok)
    lu.assertEquals(repo.seriesNext("vin", 6).data, 2)
    lu.assertEquals(refused, {})
end

function TestFleetDb.testInsertListAndUniqueKeys()
    local repo = make()
    local t = repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 01", "FL00001", "p01"),
        10), repo.historyStatement({ id = U1, operationId = U1, at = 10, type = "vehicle.created",
        subjectType = "vehicle", subjectId = U1, data = { unit = "Bravo 01" } }) })
    lu.assertTrue(t.ok, t.err and t.err.message)
    local rows = repo.listActive().data
    lu.assertEquals(#rows, 1)
    lu.assertEquals(rows[1].unit, "Bravo 01")
    lu.assertEquals(rows[1].availability, "ready")
    lu.assertEquals(rows[1].issue_state, "parked")
    lu.assertTrue(repo.plateInUse("FL00001").data)
    lu.assertTrue(repo.spaceInUse("vestby", "p01").data)
    lu.assertFalse(repo.spaceInUse("vestby", "p02").data)
    -- Samme stelnummer, samme vognnummer eller samme plads: hele transaktionen afvises.
    for _, v in ipairs({
        vehicle(U2, "SXQ20260000000001", "Bravo 02", "FL00002", "p02"),
        vehicle(U2, "SXQ20260000000002", "Bravo 01", "FL00002", "p02"),
        vehicle(U2, "SXQ20260000000002", "Bravo 02", "FL00002", "p01"),
    }) do
        local r = repo.transaction({ repo.seriesBumpStatement("vin", 1, 11), repo.insertStatement(v, 11) })
        lu.assertFalse(r.ok)
    end
    lu.assertEquals(#repo.listActive().data, 1)
    -- Samme plade er tilladt i databasen (plader er aldrig nøgler). Registret kontrollerer aktive plader.
    lu.assertTrue(repo.transaction({ repo.insertStatement(vehicle(U3, "SXQ20260000000003", "Bravo 03", "FL00001",
        nil), 12) }).ok)
end

function TestFleetDb.testConditionAndHistory()
    local repo = make()
    repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 01", "FL00001", "p01"), 10) })
    local c = { engine = 712.5, body = 650, tank = 1000, fuel = 41, dirt = 6, tyres = { 1 }, doors = {},
        windows = { 0, 2 } }
    lu.assertTrue(repo.transaction({ repo.saveConditionStatement(U1, c, 20) }).ok)
    local row = repo.get(U1).data
    lu.assertEquals(row.vehicle_condition.body, 650)
    lu.assertEquals(tonumber(row.condition_version), 1)
    local h = repo.historyStatement({ id = U2, operationId = U1, at = 21, type = "garage.unloaded",
        subjectType = "vehicle", subjectId = U1 })
    lu.assertTrue(repo.transaction({ h }).ok)
    local again = repo.historyStatement({ id = U3, operationId = U1, at = 22, type = "garage.unloaded",
        subjectType = "vehicle", subjectId = U1 })
    lu.assertFalse(repo.transaction({ again }).ok, "samme operation registreres aldrig to gange")
end

return { TestFleetDb = TestFleetDb }
