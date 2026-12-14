-- Tests af serverkernen (fase 1.5): ULID, kø pr. nøgle, payload-kontrol, idempotens, outbox, inbox,
-- RPC-pipelinen og kernens SQL mod den falske database (samme kontrakttests som mod rigtige databaser i CI).
local lu = require("luaunit")
local REPO = arg and arg[1] or "."
local Mock = dofile(REPO .. "/test-server/resources/[sx-test]/tests/fivem_mock.lua")
local FakeSql = require("packages.test-kit.fakeoxmysql")
local Oxmysql = require("packages.bridge.adapters.database.oxmysql")
local CoreStore = require("packages.bridge.core.server.corestore")
local Ulid = require("packages.bridge.core.server.ulid")
local Queue = require("packages.bridge.core.server.queue")
local Payload = require("packages.bridge.core.server.payload")
local Idem = require("packages.bridge.core.server.idempotency")
local Outbox = require("packages.bridge.core.server.outbox")
local Inbox = require("packages.bridge.core.server.inbox")
local Rpc = require("packages.bridge.core.server.rpc")
local Result = require("packages.bridge.core.server.result")
local Kernel = require("packages.bridge.core.server.kernel")
local Contract = dofile(REPO .. "/test-server/resources/[sx-test]/sx-test-harness/harness/corestore_contract.lua")

-- Databaseadapteren oven på den falske database. Svarer med det samme (ingen tråd nødvendig).
local function database(fake)
    local raw = fake:exports()
    local ox = setmetatable({}, { __index = function(_, k) return function(_, ...) return raw[k](...) end end })
    local notes = {}
    local db = Oxmysql.new({
        exports = { oxmysql = ox }, GetResourceState = function() return "started" end, resource = "sx-test",
        promise = { new = function()
            local p = {}
            function p.resolve(self, v) self.value = v end
            return p
        end },
        Citizen = { Await = function(p) return p.value end }, SetTimeout = function() end,
        notify = function(level, key, params) notes[#notes + 1] = { level = level, key = key, params = params } end,
    })
    return db, notes
end

local function store(prefix)
    local fake = FakeSql.new()
    local db, notes = database(fake)
    return CoreStore.new({ db = db, prefix = prefix or "sx_bifrost_", encode = Mock.encode, decode = Mock.decode }),
        fake, notes
end

-- Kontrakttests mod den falske database ----------------------------------------------------------------
local TestCoreStoreFake = Contract(lu, {
    make = function()
        local s, fake, notes = store("sx_test_core_")
        local t = fake.core:tables("sx_test_core_")
        return {
            store = s, notes = notes,
            seedSession = function(id, vehicleUid)
                t.sessions[id] = { session_id = id, vehicle_uid = vehicleUid, state = "active" }
                if vehicleUid then t.active[vehicleUid] = id end
            end,
            sessionState = function(id)
                local row = t.sessions[id]
                return ("%s:%s:%s"):format(row.state, tostring(row.end_reason), tostring(row.ended_at))
            end,
            activeCount = function()
                local n = 0
                for _ in pairs(t.active) do n = n + 1 end
                return n
            end,
            bindingCount = function() return #t.bindings end,
        }
    end,
})

-- ULID og kø ------------------------------------------------------------------------------------------
local TestPrimitives = {}

function TestPrimitives.testUlidIsValidSortableAndUnique()
    local now = 1733400000000
    local gen = Ulid.generator({ now = function() return now end, random = math.random })
    local seen, last = {}, ""
    for i = 1, 2000 do
        if i % 500 == 0 then now = now + 1 end
        local id = gen()
        lu.assertTrue(Ulid.valid(id), id)
        lu.assertNil(seen[id], "unik")
        lu.assertTrue(id > last, "sorterer i dannelsesrækkefølge")
        seen[id], last = true, id
    end
    lu.assertFalse(Ulid.valid("01HZZZZ"))
    lu.assertFalse(Ulid.valid("01HZZZZZZZZZZZZZZZZZZZZZZI"), "I er ikke Crockford")
end

function TestPrimitives.testQueueSerializesPerKeyAndKeepsKeysApart()
    local sim = Mock.new(REPO)
    local q = Queue.new({ spawn = sim.G.CreateThread, maxPending = 3 })
    local log = {}
    local function task(key, name, wait)
        return q.push(key, function()
            log[#log + 1] = name .. ":start"
            sim.G.Wait(wait)
            log[#log + 1] = name .. ":end"
        end)
    end
    lu.assertTrue(task("A", "a1", 100))
    lu.assertTrue(task("A", "a2", 10))
    lu.assertTrue(task("B", "b1", 10))
    Mock.run(sim, 500)
    local function index(name)
        for i, v in ipairs(log) do
            if v == name then return i end
        end
    end
    lu.assertTrue(index("a1:end") < index("a2:start"), "samme nøgle: én ad gangen i rækkefølge")
    lu.assertTrue(index("b1:end") < index("a1:end"), "andre nøgler venter ikke")
    lu.assertEquals(q.size(), 0, "tomme køer fjernes")
    -- Fuld kø afviser.
    for i = 1, 3 do lu.assertTrue(task("C", "c" .. i, 10)) end
    lu.assertFalse(task("C", "c4", 10), "maxPending = 3")
    Mock.run(sim, 500)
    lu.assertEquals(q.stats().rejected, 1)
end

function TestPrimitives.testQueueSurvivesFailingTask()
    local sim = Mock.new(REPO)
    local errors = {}
    local q = Queue.new({ spawn = sim.G.CreateThread, onError = function(_, e) errors[#errors + 1] = e end })
    local ran = false
    q.push("A", function() error("boom") end)
    q.push("A", function() ran = true end)
    Mock.run(sim, 100)
    lu.assertTrue(ran, "næste opgave kører alligevel")
    lu.assertEquals(#errors, 1)
end

function TestPrimitives.testPayloadShapeAndSchema()
    local spec = { name = "x", data = {
        netId = { type = "integer", min = 1 },
        view = { type = "object", fields = { module = { type = "enum", values = { "home", "nav" } },
            page = { type = "string", max = 4, optional = true } } },
        seq = { type = "integer", min = 0 },
    } }
    lu.assertNil(Payload.data(spec, { netId = 1, view = { module = "home" }, seq = 0 }))
    lu.assertNil(Payload.data(spec, { netId = 1, view = { module = "nav", page = "abcd" }, seq = 3.0 }))
    lu.assertEquals(Payload.data(spec, { netId = 1, view = { module = "evil" }, seq = 0 }), "data.view.module")
    lu.assertEquals(Payload.data(spec, { netId = 1, view = { module = "home" }, seq = 0, admin = true }), "data.admin")
    lu.assertEquals(Payload.data(spec, { netId = 1, view = { module = "home", page = "abcde" }, seq = 0 }),
        "data.view.page")
    lu.assertEquals(Payload.data(spec, { netId = 0, view = { module = "home" }, seq = 0 }), "data.netId")
    lu.assertEquals(Payload.data(spec, { netId = 1, view = { module = "home" } }), "data.seq")
    lu.assertEquals(Payload.data({ data = { x = { type = "any" } } }, { x = 1 }), "data.x", "any afvises")
    lu.assertTrue(Payload.shape({ a = { b = { c = 1 } } }))
    lu.assertFalse(Payload.shape({ a = { b = { c = { d = { e = 1 } } } } }))
    lu.assertFalse(Payload.shape({ x = string.rep("a", 9000) }))
    lu.assertFalse(Payload.shape({ f = print }))
    lu.assertTrue(Payload.reqId("3f1c1d4e-9a2b-4c3d-8e4f-5a6b7c8d9e0f"))
    lu.assertTrue(Payload.reqId("01HZX5Y0000000000000000000"))
    lu.assertFalse(Payload.reqId("3f1c1d4e-9a2b-1c3d-8e4f-5a6b7c8d9e0f"), "kun UUID v4")
    lu.assertFalse(Payload.reqId(42))
end

-- Idempotens ------------------------------------------------------------------------------------------
local TestIdempotency = {}

function TestIdempotency.testDuplicateGetsSameReplyWithoutRerun()
    local now = 0
    local s = store()
    local idem = Idem.new({ clock = function() return now end, store = s, ttlMs = 1000 })
    lu.assertEquals(idem.begin("c1", "r1", "ev", "state").data.state, "new")
    lu.assertEquals(idem.begin("c1", "r1", "ev", "state").err.code, "conflict", "i gang")
    idem.finish("c1", "r1", { ok = true, data = { seq = 4 } })
    local again = idem.begin("c1", "r1", "ev", "state")
    lu.assertEquals(again.data.state, "done")
    lu.assertEquals(again.data.reply.data.seq, 4)
    lu.assertEquals(idem.begin("c1", "r1", "other", "state").err.code, "conflict", "reqId genbrugt til andet")
    lu.assertEquals(idem.begin("c2", "r1", "ev", "state").data.state, "new", "andre karakterer er adskilt")
    now = 1001
    idem.finish("c2", "r1", { ok = true })
    lu.assertEquals(idem.begin("c1", "r1", "ev", "state").data.state, "new", "glemt efter TTL")
end

function TestIdempotency.testRetryableFailuresAreNotRemembered()
    local idem = Idem.new({ clock = function() return 0 end })
    idem.begin("c", "r", "ev")
    idem.finish("c", "r", { ok = false, err = { code = "unavailable", retryable = true } })
    lu.assertEquals(idem.begin("c", "r", "ev").data.state, "new", "nyt forsøg behandles")
    idem.finish("c", "r", { ok = false, err = { code = "stale", retryable = false } })
    lu.assertEquals(idem.begin("c", "r", "ev").data.reply.err.code, "stale", "endelige fejl huskes")
end

function TestIdempotency.testStoreModeSurvivesRestart()
    local s = store()
    local first = Idem.new({ clock = function() return 10 end, store = s })
    first.begin("c", "r", "ev", "store")
    lu.assertTrue(s.transaction({ first.statement("c", "r", "ev", { ok = true, data = { id = "X" } }) }).ok)
    first.finish("c", "r", { ok = true, data = { id = "X" } })
    -- Ny server (tom hukommelse), samme database.
    local second = Idem.new({ clock = function() return 20 end, store = s })
    local r = second.begin("c", "r", "ev", "store")
    lu.assertEquals(r.data.state, "done")
    lu.assertEquals(r.data.reply.data.id, "X")
end

function TestIdempotency.testDatabaseDownDoesNotRunBlind()
    local s, fake = store()
    fake.failOn = function() return "connect ECONNREFUSED 127.0.0.1:3306" end
    local idem = Idem.new({ clock = function() return 0 end, store = s })
    local r = idem.begin("c", "r", "ev", "store")
    lu.assertEquals(r.err.code, "unavailable")
    fake.failOn = nil
    lu.assertEquals(idem.begin("c", "r", "ev", "store").data.state, "new", "ikke låst efter fejlen")
end

-- Outbox og inbox -------------------------------------------------------------------------------------
local TestMessaging = {}

local function ids()
    local n = 0
    return function()
        n = n + 1
        return ("01HMSG%020d"):format(n)
    end
end

function TestMessaging.testOutboxDeliversRetriesAndGivesUp()
    local now = 1000
    local s = store()
    local ob = Outbox.new({ store = s, clock = function() return now end, newId = ids(), maxAttempts = 3,
        backoffMs = 100 })
    ob.configure("fakecad", true)
    local st = ob.message({ adapter = "fakecad", aggregateType = "task", aggregateId = "01HTASK0000000000000000001",
        msgType = "task.status", payload = { status = "ack" } })
    lu.assertTrue(s.transaction({ st }).ok)
    local calls = 0
    ob.register("fakecad", function(msg)
        calls = calls + 1
        lu.assertEquals(msg.payload.status, "ack")
        return Result.fail("timeout")
    end)
    lu.assertNil(ob.tick())
    lu.assertEquals(calls, 1)
    lu.assertNil(ob.tick(), "venter på backoff")
    lu.assertEquals(calls, 1)
    now = now + 100
    ob.tick()
    now = now + 200
    ob.tick()
    lu.assertEquals(calls, 3)
    lu.assertEquals(s.outboxCount().data.dead, 1, "opgivet efter maxAttempts")
    now = now + 100000
    ob.tick()
    lu.assertEquals(calls, 3, "døde beskeder leveres ikke igen")
end

function TestMessaging.testOutboxNonRetryableIsDeadAndOkIsSent()
    local s = store()
    local ob = Outbox.new({ store = s, clock = function() return 0 end, newId = ids() })
    ob.configure("a", true)
    ob.configure("b", true)
    local task = "01HTASK0000000000000000001"
    lu.assertTrue(s.transaction({
        (ob.message({ adapter = "a", aggregateType = "task", aggregateId = task, msgType = "x" })),
        (ob.message({ adapter = "b", aggregateType = "task", aggregateId = task, msgType = "x" })),
    }).ok)
    ob.register("a", function() return Result.ok(true) end)
    ob.register("b", function() return Result.fail("invalid_payload") end)
    ob.tick()
    local c = s.outboxCount().data
    lu.assertEquals(c.sent, 1)
    lu.assertEquals(c.dead, 1)
end

-- Fase 1.9b: kun konfigurerede adaptere får beskeder. Beskeder til en adapter, der ikke længere er konfigureret,
-- og dead/expired meldes af attention(). Intet slettes.
function TestMessaging.testOutboxOnlyForConfiguredAdaptersAndAttention()
    local s = store()
    local now = 0
    local ob = Outbox.new({ store = s, clock = function() return now end, newId = ids(), ttlMs = 1000 })
    local st = ob.message({ adapter = "patrol", aggregateType = "unit", aggregateId = "01HTASK0000000000000000001",
        msgType = "unit.status" })
    lu.assertNil(st, "ikke konfigureret: ingen besked")
    ob.configure("patrol", true)
    ob.configure("cad", true)
    lu.assertTrue(s.transaction({
        (ob.message({ adapter = "patrol", aggregateType = "unit", aggregateId = "01HTASK0000000000000000001",
            msgType = "unit.status" })),
        (ob.message({ adapter = "cad", aggregateType = "unit", aggregateId = "01HTASK0000000000000000001",
            msgType = "unit.status" })),
    }).ok)
    lu.assertEquals(#ob.attention().data, 0, "ventende til konfigurerede adaptere kræver intet")
    -- Midlertidigt utilgængelig (ingen modtager registreret): bevares som pending.
    ob.tick()
    lu.assertEquals(s.outboxCount().data.pending, 2)
    -- Permanent deaktiveret: patrol er ikke længere konfigureret. Beskeden bevares og meldes.
    ob.configure("patrol", false)
    local a = ob.attention().data
    lu.assertEquals(#a, 1)
    lu.assertEquals(a[1].adapter, "patrol")
    lu.assertTrue(a[1].unconfigured)
    -- cad udløber (TTL): expired meldes og slettes ikke af oprydningen.
    ob.register("cad", function() return Result.ok(true) end)
    now = 2000
    ob.tick()
    lu.assertEquals(s.outboxCount().data.expired, 1)
    lu.assertEquals(s.cleanup("outbox", 10 ^ 12).data, 0, "pending og expired bevares")
    lu.assertEquals(#ob.attention().data, 2)
    lu.assertEquals(ob.retry("cad", true, "console").data, 0, "forældet: kan kun kasseres")
    lu.assertEquals(ob.discard("patrol", true, "console").data, 1)
    lu.assertEquals(ob.discard("cad", true, "console").data, 1)
    lu.assertEquals(#ob.attention().data, 0)
end

function TestMessaging.testOutboxSurvivesRestartMidDelivery()
    local s, fake = store()
    local ob = Outbox.new({ store = s, clock = function() return 0 end, newId = ids() })
    ob.configure("a", true)
    lu.assertTrue(s.transaction({ (ob.message({ adapter = "a", aggregateType = "alert",
        aggregateId = "01HTASK0000000000000000001", msgType = "x" })) }).ok)
    -- Serveren dør, mens beskeden er i sending.
    local due = s.outboxDue("a", 0, 10).data[1]
    s.outboxClaim(due.id, due.status, due.attempts)
    local _ = fake
    local after = Outbox.new({ store = s, clock = function() return 10 end, newId = ids() })
    lu.assertEquals(after.recover().data, 1)
    local delivered = {}
    after.register("a", function(msg)
        delivered[#delivered + 1] = msg
        return Result.ok(true)
    end)
    after.tick()
    lu.assertEquals(#delivered, 1, "leveres igen (mindst én gang)")
    lu.assertEquals(delivered[1].id, due.id, "samme id, så modtageren kan genkende dubletten")
    lu.assertEquals(delivered[1].attempt, 2)
end

function TestMessaging.testInboxProcessesOnceAndRepeatsAnswer()
    local s = store()
    local inbox = Inbox.new({ store = s, clock = function() return 0 end })
    local runs = 0
    local m = { adapter = "fakecad", msgId = "ext-9", msgType = "task.created" }
    local process = function()
        runs = runs + 1
        return Result.ok({ statements = { s.stmt("stateSet", "seen", '{"n":1}', 0, '{"n":1}', 0) },
            result = { taskId = "T9" } })
    end
    local first = inbox.receive(m, process)
    lu.assertTrue(first.ok)
    lu.assertFalse(first.data.duplicate)
    local second = inbox.receive(m, process)
    lu.assertTrue(second.data.duplicate)
    lu.assertEquals(second.data.result.taskId, "T9")
    lu.assertEquals(runs, 1, "ingen ny effekt")
end

function TestMessaging.testInboxFailedTransactionCanBeRetried()
    local s, fake = store()
    local inbox = Inbox.new({ store = s, clock = function() return 0 end })
    local m = { adapter = "fakecad", msgId = "ext-10", msgType = "x" }
    local ok = function() return Result.ok({ result = { n = 1 } }) end
    fake.failOn = function(sql) if sql:find("SET status = ?, result", 1, true) then return "Deadlock found" end end
    local first = inbox.receive(m, ok)
    lu.assertFalse(first.ok, "transaktionen fejlede og skjules ikke")
    lu.assertEquals(s.inboxGet("fakecad", "ext-10").data.status, "failed")
    fake.failOn = nil
    local second = inbox.receive(m, ok)
    lu.assertTrue(second.ok)
    lu.assertEquals(second.data.status, "processed")
end

-- RPC-pipelinen ---------------------------------------------------------------------------------------
local TestRpc = {}

local SPEC = { name = "sx-test:sv:demo:set", channel = "net", from = "client", to = "server", v = 1,
    data = { value = { type = "integer", min = 0, max = 9 } }, permission = "demo.use",
    rate = { burst = 2, perSecond = 1 }, idempotent = "state", desc = "" }
local STORE_SPEC = { name = "sx-test:sv:demo:store", channel = "net", from = "client", to = "server", v = 1,
    data = {}, permission = "demo.use", rate = { burst = 5, perSecond = 5 }, idempotent = "store", desc = "" }

local function rpcWorld(opts)
    opts = opts or {}
    local sim = Mock.new(REPO)
    local s, fake = store()
    local allowed = opts.allowed or { [1] = true }
    local loaded = opts.loaded or { [1] = "char1:a", [2] = "char1:b" }
    local runs = {}
    local rpc = Rpc.new({
        resource = "sx-test", specs = { SPEC, STORE_SPEC }, store = s,
        access = { Can = function(src) return Result.ok({ allowed = allowed[src] == true,
            missing = allowed[src] and nil or { "role" } }) end },
        framework = { GetCharacterId = function(src)
            return loaded[src] and Result.ok(loaded[src]) or Result.fail("unavailable") end },
        idem = Idem.new({ clock = sim.G.GetGameTimer, store = s }),
        queue = Queue.new({ spawn = sim.G.CreateThread }),
        RegisterNetEvent = sim.G.RegisterNetEvent, AddEventHandler = sim.G.AddEventHandler,
        TriggerClientEvent = sim.G.TriggerClientEvent, source = function() return sim.G.source end,
        clock = sim.G.GetGameTimer,
    })
    rpc.handle("sx-test:sv:demo:set", { context = function() return Result.ok({ key = "dev1" }) end,
        key = function(ctx) return ctx.key end,
        run = function(req)
            runs[#runs + 1] = req.data.value
            return Result.ok({ value = req.data.value })
        end })
    rpc.handle("sx-test:sv:demo:store", { context = function() return Result.ok({ key = "dev1" }) end,
        key = function(ctx) return ctx.key end,
        run = function()
            runs[#runs + 1] = "store"
            local r = Result.ok({ id = "X" })
            r.statements = { s.stmt("stateSet", "demo", '{"v":1}', 0, '{"v":1}', 0) }
            return r
        end })
    return sim, runs, fake, s
end

local function call(sim, src, name, payload)
    Mock.netEvent(sim, name, src, payload)
    Mock.run(sim, 10)
    local replies = {}
    for _, e in ipairs(Mock.takeClientEvents(sim, src)) do
        if e.name == "sx-test:cl:sys:reply" then replies[#replies + 1] = e.args[1] end
    end
    return replies
end

function TestRpc.testExactlyOneReplyForEveryOutcome()
    local sim, runs = rpcWorld()
    local ok = call(sim, 1, SPEC.name, { v = 1, reqId = "01HREQ00000000000000000001", data = { value = 3 } })
    lu.assertEquals(#ok, 1)
    lu.assertTrue(ok[1].ok)
    lu.assertEquals(ok[1].data.value, 3)
    local cases = {
        { { v = 2, reqId = "01HREQ00000000000000000002", data = { value = 3 } }, "unknown_version" },
        { { v = 1, reqId = "01HREQ00000000000000000003", data = { value = 30 } }, "invalid_payload" },
        { { v = 1, reqId = "01HREQ00000000000000000004", data = { value = 3, src = 2 } }, "invalid_payload" },
        { { v = 1, reqId = "01HREQ00000000000000000005", data = { value = 3 }, extra = 1 }, "invalid_payload" },
    }
    for _, c in ipairs(cases) do
        local r = call(sim, 1, SPEC.name, c[1])
        lu.assertEquals(#r, 1)
        lu.assertEquals(r[1].err.code, c[2])
        lu.assertNil(r[1].err.message, "interne fejltekster sendes ikke")
    end
    lu.assertEquals(#call(sim, 1, SPEC.name, { v = 1, data = { value = 3 } }), 0, "uden reqId kan der ikke svares")
    lu.assertEquals(#call(sim, 1, SPEC.name, "x"), 0)
    lu.assertEquals(runs, { 3 }, "kun den gyldige blev udført")
end

function TestRpc.testDeniedNotLoadedAndRateLimited()
    local sim, runs = rpcWorld()
    local denied = call(sim, 2, SPEC.name, { v = 1, reqId = "01HREQ00000000000000000010", data = { value = 1 } })
    lu.assertEquals(denied[1].err.code, "forbidden")
    lu.assertEquals(denied[1].err.details.missing, { "role" })
    local unloaded = call(sim, 3, SPEC.name, { v = 1, reqId = "01HREQ00000000000000000011", data = { value = 1 } })
    lu.assertEquals(unloaded[1].err.code, "forbidden")
    local codes = {}
    for i = 1, 4 do
        local r = call(sim, 1, SPEC.name, { v = 1, reqId = ("01HREQ0000000000000000002%d"):format(i),
            data = { value = i } })
        codes[#codes + 1] = r[1].ok and "ok" or r[1].err.code
    end
    lu.assertEquals(codes, { "ok", "ok", "rate_limited", "rate_limited" }, "burst 2")
    lu.assertEquals(runs, { 1, 2 })
end

function TestRpc.testDuplicateReqIdRepeatsAnswerWithoutRerun()
    local sim, runs = rpcWorld()
    local p = { v = 1, reqId = "01HREQ00000000000000000030", data = { value = 5 } }
    local a = call(sim, 1, SPEC.name, p)
    Mock.run(sim, 2000)
    local b = call(sim, 1, SPEC.name, p)
    lu.assertEquals(a[1], b[1])
    lu.assertEquals(runs, { 5 })
end

function TestRpc.testStoreModeCommitsChangeAndAnswerTogether()
    local sim, runs, fake, s = rpcWorld()
    local p = { v = 1, reqId = "01HREQ00000000000000000040", data = {} }
    lu.assertTrue(call(sim, 1, STORE_SPEC.name, p)[1].ok)
    lu.assertEquals(s.stateGet("demo").data.data.v, 1)
    lu.assertEquals(s.idemGet("char1:a", p.reqId, 0).data.response.data.id, "X", "svaret er gemt")
    -- Databasen fejler midt i: intet gemmes, svaret kan prøves igen, og handlingen gentages ikke blindt.
    fake.failOn = function(sql)
        if sql:find("INTO sx_bifrost_idempotency", 1, true) then return "Lock wait timeout" end
    end
    local q = { v = 1, reqId = "01HREQ00000000000000000041", data = {} }
    local failed = call(sim, 1, STORE_SPEC.name, q)
    lu.assertFalse(failed[1].ok)
    lu.assertTrue(failed[1].err.retryable)
    fake.failOn = nil
    Mock.run(sim, 1000)
    lu.assertTrue(call(sim, 1, STORE_SPEC.name, q)[1].ok, "nyt forsøg med samme reqId lykkes")
    lu.assertEquals(#runs, 3)
end

-- Revisionsspor ---------------------------------------------------------------------------------------
local TestAuditData = {}

function TestAuditData.testOnlyFlatShortValues()
    local d = assert(Kernel.auditData({ key = "radio.tg", value = string.rep("x", 100), nested = { a = 1 }, n = 2,
        flag = true, [1] = "array" }))
    lu.assertEquals(#d.value, 64)
    lu.assertNil(d.nested)
    lu.assertNil(d[1])
    lu.assertEquals(d.n, 2)
end

return { TestCoreStoreFake = TestCoreStoreFake, TestPrimitives = TestPrimitives,
    TestIdempotency = TestIdempotency, TestMessaging = TestMessaging, TestRpc = TestRpc,
    TestAuditData = TestAuditData }
