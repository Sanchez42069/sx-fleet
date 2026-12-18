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
    local tables = { "register", "series", "history", "issues", "access_grants", "faults", "workorders", "tows",
        "equipment", "kit", "station_setups", "accounts", "transactions", "payments", "settings", "orders",
        "org_members" }
    for _, t in ipairs(tables) do
        cli.raw("DELETE FROM sx_fleet_" .. t)
    end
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

local I1, I2, I3 = "01HZZZZZZZZZZZZZZZZZZZZZY1", "01HZZZZZZZZZZZZZZZZZZZZZY2", "01HZZZZZZZZZZZZZZZZZZZZZY3"

local function issue(id, chain, prev, uid, char)
    return { issueId = id, chainId = chain, previousId = prev, vehicleUid = uid, charId = char, name = char,
        issuedBy = char, at = 100, odometer = 1234, fuel = 41.5 }
end

function TestFleetDb.testOneActiveIssuePerVehicleAndPerOfficerDurably()
    local repo = make()
    repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 01", "FL00001", "p01"), 10),
        repo.insertStatement(vehicle(U2, "SXQ20260000000002", "Bravo 02", "FL00002", "p02"), 10) })
    lu.assertTrue(repo.transaction({ repo.issueInsertStatement(issue(I1, I1, nil, U1, "char1:a")),
        repo.setIssueStateStatement(U1, "issued", 100) }).ok)
    -- Samme køretøj til en anden, eller samme betjent med et andet køretøj: afvist af databasen.
    lu.assertFalse(repo.transaction({ repo.issueInsertStatement(issue(I2, I2, nil, U1, "char1:b")) }).ok)
    lu.assertFalse(repo.transaction({ repo.issueInsertStatement(issue(I2, I2, nil, U2, "char1:a")) }).ok)
    -- Overdragelse: den gamle afsluttes, den nye i samme kæde må oprettes i samme transaktion.
    lu.assertTrue(repo.transaction({
        repo.issueEndStatement({ issueId = I1, state = "transferred", at = 200, by = "char1:a", reason = "transfer",
            odometer = 2000, fuel = 40 }),
        repo.issueInsertStatement(issue(I3, I1, I1, U1, "char1:b")),
    }).ok)
    local active = repo.issuesActive().data
    lu.assertEquals(#active, 1)
    lu.assertEquals(active[1].char_id, "char1:b")
    lu.assertEquals(active[1].chain_id, I1)
    lu.assertEquals(repo.get(U1).data.issue_state, "issued")
    -- Nøgleloggen: udleveringer taget eller afsluttet siden et tidspunkt, og alle, der stadig er ude.
    local since = repo.issuesSince(100)
    lu.assertTrue(since.ok)
    lu.assertEquals(#since.data, 2)
    lu.assertEquals(#repo.issuesSince(200).data, 2, "afsluttet ved 200")
    local later = repo.issuesSince(201).data
    lu.assertEquals(#later, 1, "kun den aktive")
    lu.assertEquals(later[1].issue_id, I3)
end

function TestFleetDb.testNonFinitePositionIsNeverWritten()
    local repo = make()
    repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 01", "FL00001", "p01"), 10) })
    local nan = 0 / 0
    -- NaN fra en usynlig bil må ikke afvise hele gemningen (fund ved F11-testen: conflict_db i Garage Creator).
    lu.assertTrue(repo.transaction({ repo.setPlaceStatement(U1, "space", "vestby", "p01",
        { x = nan, y = 1, z = 2, h = 0 }, 20) }).ok)
    lu.assertNil(repo.get(U1).data.last_position)
    lu.assertTrue(repo.transaction({ repo.saveTripStatement(U1, 10, { x = 1, y = 2, z = 3, h = nan }, 30) }).ok)
    local saved = repo.get(U1).data.last_position
    lu.assertNotNil(saved, "positionen gemmes, retningen sættes til 0")
    lu.assertNotStrContains(string.lower(tostring(saved)), "nan")
    lu.assertFalse(repo.finitePosition({ x = math.huge, y = 0, z = 0 }))
end

function TestFleetDb.testGrantsAreRevokedBySourceNotDeleted()
    local repo = make()
    lu.assertTrue(repo.transaction({
        repo.grantInsertStatement({ grantId = I1, vehicleUid = U1, charId = "char1:a", kind = "issue", sourceId = I3,
            by = "char1:a", at = 1 }),
        repo.grantInsertStatement({ grantId = I2, vehicleUid = U1, charId = "char1:m", kind = "mechanic",
            reason = "værksted", by = "char1:m", at = 1, expiresAt = 3600001 }),
    }).ok)
    lu.assertEquals(#repo.grantsActive().data, 2)
    lu.assertTrue(repo.transaction({ repo.grantRevokeSourceStatement(I3, 5, "char1:a", "returned") }).ok)
    local left = repo.grantsActive().data
    lu.assertEquals(#left, 1)
    lu.assertEquals(left[1].kind, "mechanic")
    lu.assertEquals(tonumber(cli.raw("SELECT COUNT(*) AS n FROM sx_fleet_access_grants")[1].n), 2, "intet slettet")
    lu.assertTrue(repo.transaction({ repo.saveTripStatement(U1, 4321.7, { x = 1, y = 2, z = 3, h = 90 }, 6) }).ok)
end

function TestFleetDb.testFaultsServiceAndPhysical()
    local repo = make()
    repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 01", "FL00001", "p01"), 10) })
    lu.assertTrue(repo.transaction({
        repo.faultInsertStatement({ faultId = I1, vehicleUid = U1, issueId = I2, kind = "blocking", text = "Bremser",
            by = "char1:a", name = "Ida Holm", at = 20 }),
        repo.setAvailabilityStatement(U1, "not_ready", 20),
        repo.setPhysicalStatement(U1, "damaged", 20),
        repo.setServiceDueStatement(U1, 30000000, 20),
    }).ok)
    local row = repo.get(U1).data
    lu.assertEquals(row.availability, "not_ready")
    lu.assertEquals(row.physical, "damaged")
    lu.assertEquals(tonumber(row.service_due_m), 30000000)
    lu.assertEquals(#repo.faultsOpen().data, 1)
    lu.assertTrue(repo.transaction({ repo.faultsClearStatement(U1, 30, "char1:m"),
        repo.setAvailabilityStatement(U1, "ready", 30) }).ok)
    lu.assertEquals(#repo.faultsOpen().data, 0)
    lu.assertEquals(tonumber(cli.raw("SELECT COUNT(*) AS n FROM sx_fleet_faults")[1].n), 1, "lukket, ikke slettet")
    lu.assertFalse(repo.transaction({ repo.setPhysicalStatement(U1, "smashed", 31) }).ok, "kun kendte tilstande")
end

function TestFleetDb.testOneOpenWorkorderPerVehicleAndTows()
    local repo = make()
    local function order(id, state)
        return repo.workorderInsertStatement({ id = id, vehicleUid = U1, state = state or "open", profile = "balanced",
            reason = "test", estimate = 4300, odometer = 12345, condition = { body = 650 }, by = "char1:a",
            name = "Ida Holm", at = 10 })
    end
    lu.assertTrue(repo.transaction({ order(I1),
        repo.towInsertStatement({ id = I3, vehicleUid = U1, issueId = I2, reason = "issued",
            position = { x = 1, y = 2, z = 3 }, fee = 1800, by = "char1:m", name = "Mads", at = 10 }) }).ok)
    lu.assertFalse(repo.transaction({ order(I2) }).ok, "højst én åben ordre pr. køretøj")
    lu.assertTrue(repo.transaction({ repo.workorderRepairedStatement(I1, "char1:m", "Mads", 20),
        repo.workorderReleasedStatement(I1, "char1:m", "Mads", 30) }).ok)
    lu.assertEquals(#repo.workordersOpen().data, 0)
    lu.assertTrue(repo.transaction({ order(I2) }).ok, "ny ordre efter frigivelse")
    local open = repo.workordersOpen().data
    lu.assertEquals(#open, 1)
    lu.assertEquals(tonumber(open[1].estimate), 4300)
    -- Simpel profil: indlevering, reparation og frigivelse i én transaktion.
    lu.assertTrue(repo.transaction({ repo.workorderRepairedStatement(I2, "char1:m", "Mads", 40),
        repo.workorderReleasedStatement(I2, "char1:m", "Mads", 40) }).ok)
    local released = cli.raw("SELECT COUNT(*) AS n FROM sx_fleet_workorders WHERE state = 'released'")[1].n
    lu.assertEquals(tonumber(released), 2)
end

function TestFleetDb.testEquipmentAndKitPerVehicle()
    local repo = make()
    lu.assertTrue(repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 01", "FL00001",
            "p01"), 10),
        repo.equipmentInsertStatement({ vehicleUid = U1, item = "sine", compat = "fixed", required = true,
            installed = true }, 10),
        repo.equipmentInsertStatement({ vehicleUid = U1, item = "anpg", compat = "retrofit", required = false,
            installed = false }, 10),
        repo.kitInsertStatement(U1, "cones", 6, 10),
        repo.setEquipmentAtStatement(U1, 10) }).ok)
    lu.assertFalse(repo.transaction({ repo.kitInsertStatement(U1, "cones", 6, 11) }).ok, "én række pr. type")
    lu.assertTrue(repo.transaction({ repo.equipmentSetStatement(U1, "anpg", true, "fault", "Ingen kamera", 20),
        repo.kitSetStatement(U1, "cones", 4, 1, "Ida Holm", 20) }).ok)
    local eq = {}
    for _, e in ipairs(repo.equipmentOf(U1).data) do eq[e.item] = e end
    lu.assertEquals(tonumber(eq.anpg.installed), 1)
    lu.assertEquals(eq.anpg.func_state, "fault")
    lu.assertEquals(eq.anpg.fault_text, "Ingen kamera")
    lu.assertEquals(tonumber(eq.sine.is_required), 1)
    lu.assertEquals(#repo.equipmentAll().data, 2)
    local kit = repo.kitOf(U1).data[1]
    lu.assertEquals({ tonumber(kit.standard_qty), tonumber(kit.quantity), tonumber(kit.damaged) }, { 6, 4, 1 })
    lu.assertEquals(kit.counted_name, "Ida Holm")
    lu.assertEquals(#repo.kitAll().data, 1)
    lu.assertEquals(tonumber(repo.get(U1).data.equipment_at), 10)
end

function TestFleetDb.testCarPlaceAndKeyHook()
    local repo = make()
    lu.assertTrue(repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 01", "FL00001",
        "p01"), 10) }).ok)
    lu.assertEquals(repo.get(U1).data.car_state, "space")
    lu.assertTrue(repo.transaction({ repo.setPlaceStatement(U1, "away", "vestby", "p01",
        { x = 1, y = 2, z = 3, h = 0 }, 20), repo.setKeyStatement(U1, "vestby", 7, 20) }).ok)
    local row = repo.get(U1).data
    lu.assertEquals(row.car_state, "away")
    lu.assertNotNil(row.last_position)
    lu.assertEquals({ row.cab_station, tonumber(row.cab_hook) }, { "vestby", 7 })
    lu.assertTrue(repo.transaction({ repo.setPlaceStatement(U1, "space", "vestby", "p03", nil, 30) }).ok)
    row = repo.get(U1).data
    lu.assertEquals({ row.car_state, row.space }, { "space", "p03" })
    lu.assertNil(row.last_position)
end

function TestFleetDb.testStationSetupsAreUpsertedWithVersion()
    local repo = make()
    local actor = { charId = "char1:abc", name = "Ejer" }
    lu.assertTrue(repo.transaction({ repo.stationSetupStatement("nordby", { label = "Nordby", spaces = {} }, false,
        actor, 10) }).ok)
    lu.assertTrue(repo.transaction({ repo.stationSetupStatement("nordby", { label = "Nordby Station", spaces = {} },
        false, actor, 20) }).ok)
    lu.assertTrue(repo.transaction({ repo.stationSetupStatement("gammel", {}, true, actor, 30) }).ok)
    local list = repo.stationSetups()
    lu.assertTrue(list.ok)
    lu.assertEquals(list.data.nordby.setup.label, "Nordby Station")
    lu.assertEquals(list.data.nordby.version, 2)
    lu.assertFalse(list.data.nordby.deleted)
    lu.assertTrue(list.data.gammel.deleted)
end

function TestFleetDb.testOrgMembersAndRecentHistory()
    local repo, refused = make()
    lu.assertTrue(repo.orgMemberSave({ char = "char1:a", name = "Eva", level = "district", target = "koebenhavn",
        by = "Admin", at = 10 }).ok)
    lu.assertTrue(repo.orgMemberSave({ char = "char1:a", name = "Eva", level = "station", target = "vestby",
        by = "Admin", at = 20 }).ok)
    local list = repo.orgMembers()
    lu.assertTrue(list.ok)
    lu.assertEquals(#list.data, 1)
    lu.assertEquals({ list.data[1].level, list.data[1].target, tonumber(list.data[1].updated_at) },
        { "station", "vestby", 20 })
    lu.assertTrue(repo.orgMemberRemove("char1:a").ok)
    lu.assertEquals(#repo.orgMembers().data, 0)
    for i = 1, 3 do
        lu.assertTrue(repo.transaction({ repo.historyStatement({ id = "01HIST000000000000000000" .. i .. "0",
            operationId = "01HOPS000000000000000000" .. i .. "0", at = i * 100, type = "vehicle.issued",
            subjectType = "vehicle", subjectId = "v1", actorType = "player", name = "Ida", data = { unit = "B" } }) })
            .ok)
    end
    local h = repo.historyRecent()
    lu.assertTrue(h.ok)
    lu.assertEquals({ tonumber(h.data[1].at), tonumber(h.data[3].at) }, { 300, 100 })
    lu.assertEquals(#repo.historyRecent(200).data, 1)
    lu.assertEquals(refused, {})
end

function TestFleetDb.testEconomyAccountsTransactionsAndPayments()
    local repo, refused = make()
    local d = { id = "district:vestby", level = "district", label = "Vestby", source = "esx",
        society = "society_police", balance = 1000, reserved = 0, active = true }
    local st = { id = "station:vestby", level = "station", label = "Vestby Politistation", parent = d.id,
        source = "fleet", balance = 0, reserved = 0, active = true }
    lu.assertTrue(repo.transaction({ repo.accountStatement(d, 1), repo.accountStatement(st, 1) }).ok)
    d.balance, st.balance, st.reserved = 800, 200, 50
    local op = "01HZZZZZZZZZZZZZZZZZZZZOP1"
    local t = repo.transaction({
        repo.txStatement({ id = "01HZZZZZZZZZZZZZZZZZZZZTX1", no = 1, operationId = op, account = d.id, at = 2,
            type = "alloc_out", amount = -200, balance = 800, counter = st.id, actorType = "player",
            charId = "char1:a", name = "Kim Lund" }),
        repo.txStatement({ id = "01HZZZZZZZZZZZZZZZZZZZZTX2", no = 2, operationId = op, account = st.id, at = 2,
            type = "alloc_in", amount = 200, balance = 200, counter = d.id, text = "Driftsbudget 50%_x",
            actorType = "player" }),
        repo.accountStatement(d, 2), repo.accountStatement(st, 2) })
    lu.assertTrue(t.ok, t.err and t.err.code)
    -- Samme handling på samme konto to gange afvises af databasen.
    t = repo.transaction({ repo.txStatement({ id = "01HZZZZZZZZZZZZZZZZZZZZTX3", no = 3, operationId = op,
        account = d.id, at = 3, type = "alloc_out", amount = -1, balance = 799, actorType = "system" }) })
    lu.assertFalse(t.ok)
    local acc = repo.accounts()
    lu.assertTrue(acc.ok)
    local byId = {}
    for _, a in ipairs(acc.data) do byId[a.account_id] = a end
    lu.assertEquals(tonumber(byId[d.id].balance), 800)
    lu.assertEquals(tonumber(byId[st.id].reserved), 50)
    lu.assertEquals(tonumber(byId[st.id].version), 2)
    lu.assertEquals(repo.txMaxNo().data, 2)
    -- Siden: filtre som NULL, LIKE med escape og nyeste først.
    local p = repo.txPage({})
    lu.assertEquals(#p.data.list, 2)
    lu.assertEquals(tonumber(p.data.list[1].tx_no), 2)
    lu.assertEquals(#repo.txPage({ account = d.id }).data.list, 1)
    lu.assertEquals(#repo.txPage({ typePrefix = "alloc" }).data.list, 2)
    lu.assertEquals(#repo.txPage({ beforeNo = 2 }).data.list, 1)
    lu.assertEquals(#repo.txPage({ search = "50%_" }).data.list, 1)
    lu.assertEquals(#repo.txPage({ search = "60%" }).data.list, 0)
    lu.assertEquals(#repo.txPage({ search = "kim" }).data.list, 1)
    -- Betalinger: pending → unknown → done. En forkert forventet status ændrer intet.
    local pay = { id = "01HZZZZZZZZZZZZZZZZZZZZPA1", operationId = "01HZZZZZZZZZZZZZZZZZZZZOP2", kind = "transfer",
        state = "pending", account = d.id, counter = st.id, amount = 5, intent = { lines = { { amount = -5 } } },
        name = "Kim", at = 4 }
    lu.assertTrue(repo.paymentInsert(pay).ok)
    lu.assertFalse(repo.paymentInsert(pay).ok, "operation_id er unik")
    lu.assertEquals(repo.paymentState(pay.id, "reserved", "done", nil, 5, nil).data, 0)
    lu.assertEquals(repo.paymentState(pay.id, "pending", "unknown", nil, 5, "unknown").data, 1)
    local open = repo.paymentsOpen()
    lu.assertEquals(#open.data, 1)
    lu.assertEquals(open.data[1].intent.lines[1].amount, -5)
    lu.assertTrue(repo.transaction({ repo.paymentStateStatement(pay.id, "unknown", "done", { charId = "c",
        name = "Admin" }, 6, "Afstemt") }).ok)
    lu.assertEquals(#repo.paymentsOpen().data, 0)
    local res = { id = "01HZZZZZZZZZZZZZZZZZZZZPA2", operationId = "01HZZZZZZZZZZZZZZZZZZZZOP3", kind = "purchase",
        state = "reserved", account = st.id, amount = 50, intent = {}, at = 7 }
    lu.assertTrue(repo.paymentInsert(res).ok)
    lu.assertEquals(repo.paymentPending(res.id, { reserved = true }).data, 1)
    lu.assertEquals(repo.paymentPending(res.id, {}).data, 0)
    -- Indstillinger og kontoen, der finansierede et køretøj.
    lu.assertTrue(repo.transaction({ repo.settingStatement("economy", { stationBudgets = true }, nil, 8) }).ok)
    lu.assertTrue(repo.transaction({ repo.settingStatement("economy", { stationBudgets = false }, nil, 9) }).ok)
    lu.assertFalse(repo.setting("economy").data.stationBudgets)
    lu.assertNil(repo.setting("andet").data)
    lu.assertTrue(repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 01", "FL00001",
        "p01"), 10), repo.setFundingStatement(U1, st.id, 11) }).ok)
    lu.assertEquals(repo.get(U1).data.funding_account, st.id)
    lu.assertEquals(refused, {})
end

function TestFleetDb.testPurchaseOrdersRadioArchiveAndSeries()
    local repo, refused = make()
    local o = { id = "01HZZZZZZZZZZZZZZZZZZZZOR1", no = 1, department = "faerdsel", category = "faerdsel",
        model = "police2", station = "vestby", district = "11", equipment = { "anpg" }, price = 470000,
        account = "district:koebenhavns_politi", payment = "01HZZZZZZZZZZZZZZZZZZZZOR1", by = "char1:a",
        name = "Eva Krag", readyAt = 10, at = 1 }
    lu.assertTrue(repo.transaction({ repo.orderInsertStatement(o) }).ok)
    lu.assertFalse(repo.transaction({ repo.orderInsertStatement(o) }).ok, "ordren findes")
    lu.assertEquals(repo.orderMaxNo().data, 1)
    local list = repo.orders(0)
    lu.assertEquals(#list.data, 1)
    lu.assertEquals(list.data[1].equipment, { "anpg" })
    lu.assertEquals(list.data[1].state, "preparing")
    lu.assertEquals(tonumber(list.data[1].batch_no), 1, "bestillingens nummer (F7b)")
    -- Levering: køretøj, Radio ID og ordrens status i én transaktion.
    local t = repo.transaction({ repo.insertStatement(vehicle(U1, "SXQ20260000000001", "Bravo 11 01", "DK48213",
        "p01"), 2), repo.setRadioStatement(U1, "5100001", 2), repo.setFundingStatement(U1, o.account, 2),
        repo.setKeyStatement(U1, "vestby", 1, 2),
        repo.orderStateStatement(o.id, "preparing", "delivered", 2, { vehicleUid = U1, unit = "Bravo 11 01" }) })
    lu.assertTrue(t.ok, t.err and t.err.code)
    lu.assertEquals(repo.get(U1).data.radio_id, "5100001")
    lu.assertEquals(#repo.orders(1).data, 0, "afsluttede ældre end grænsen")
    lu.assertEquals(tonumber(repo.deliveredPrices().data[1].price), 470000)
    -- Radio ID er unikt.
    lu.assertTrue(repo.transaction({ repo.insertStatement(vehicle(U2, "SXQ20260000000002", "Bravo 11 02", "DK48214",
        "p02"), 3) }).ok)
    lu.assertEquals(repo.withoutRadio().data[1].vehicle_uid, U2)
    lu.assertFalse(repo.transaction({ repo.setRadioStatement(U2, "5100001", 3) }).ok)
    -- Tæller pr. bogstavkode og kreds.
    local n = repo.seriesNext("unit:Bravo:11", 4)
    lu.assertTrue(repo.transaction({ repo.seriesBumpStatement("unit:Bravo:11", n.data, 4) }).ok)
    lu.assertEquals(repo.unitSeries().data["unit:Bravo:11"], 2)
    -- Salg: arkiveret, nøglen væk, pladen genbruges aldrig.
    lu.assertTrue(repo.transaction({ repo.archiveStatement(U1, 5) }).ok)
    local r = repo.get(U1).data
    lu.assertNotNil(r.archived_at)
    lu.assertNil(r.cab_hook)
    lu.assertTrue(repo.plateEver("DK48213").data)
    lu.assertFalse(repo.plateInUse("DK48213").data)
    lu.assertNil(repo.paymentGet("01HZZZZZZZZZZZZZZZZZZZZNOP").data)
    lu.assertEquals(refused, {})
end

return { TestFleetDb = TestFleetDb }
