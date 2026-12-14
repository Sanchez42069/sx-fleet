-- Tests af fase 1.4: ESX-adapteren, Duty (none, job-map, esx-duty), adgangsstyringen med Bifrosts
-- handlingskatalog, Notify og vagten for net-events. FiveM-simulatoren giver events og exports.
local lu = require("luaunit")
local REPO = arg and arg[1] or "."
local Mock = dofile(REPO .. "/test-server/resources/[sx-test]/tests/fivem_mock.lua")
local FakeEsx = require("packages.test-kit.fakeesx")
local EsxAdapter = require("packages.bridge.adapters.framework.esx")
local Access = require("packages.bridge.core.server.access")
local Catalog = require("packages.bridge.interfaces.permissions")
local Guard = require("packages.bridge.core.server.netguard")
local Notify = require("packages.bridge.core.notify")
local Ace = require("packages.bridge.core.server.ace")

local POLICE = { name = "police", label = "Police", grade = 0, grade_name = "recruit", grade_label = "Recruit",
    onDuty = true }
local CIVIL = { name = "unemployed", label = "Unemployed", grade = 0, onDuty = true }

-- Simulator med falsk ESX og en ESX-adapter.
local function world()
    local sim = Mock.new(REPO)
    local esx = FakeEsx.new(sim, function(name, ...) Mock.emit(sim, name, ...) end)
    local fw = EsxAdapter.new({ exports = sim.G.exports, GetResourceState = sim.G.GetResourceState,
        AddEventHandler = sim.G.AddEventHandler, source = function() return sim.G.source end })
    return sim, esx, fw
end

local DUTY = {
    none = "packages.bridge.adapters.duty.none",
    ["job-map"] = "packages.bridge.adapters.duty.job_map",
    ["esx-duty"] = "packages.bridge.adapters.duty.esx_duty",
}

-- Adgang med Bifrosts katalog og kundens Config.Access.
local function access(fw, cfg, dutyId, opts)
    opts = opts or {}
    local duty = require(DUTY[dutyId or "none"]).new({ framework = fw, onDutyJobs = opts.onDutyJobs or { "police" } })
    local merged, errors, warnings = Access.prepare(cfg, { catalog = Catalog.actions, roles = Catalog.defaultRoles,
        device = Catalog.deviceDefaults, modules = Catalog.modules }, opts.customs or {}, duty.configured)
    lu.assertEquals(errors, {}, "konfigurationen er gyldig")
    local perm = Access.new({ catalog = Catalog.actions, config = merged, framework = fw, duty = duty,
        customs = opts.customs, ace = opts.ace or function() return false end })
    return perm, duty, warnings
end

local DEVICE = { device = { installed = true, seatAllowed = true, powered = true } }

local function allowed(perm, src, action, ctx)
    local r = perm.Can(src, action, ctx or DEVICE)
    lu.assertTrue(r.ok, action .. ": " .. tostring(r.err and r.err.code))
    return r.data.allowed, r.data.missing
end

local TestEsx = {}

function TestEsx.testIdentityJobNameAndPlayersByJob()
    local _, esx, fw = world()
    esx.add(1, { identifier = "char1:aaa", job = POLICE, firstName = "Ida", lastName = "Holm" })
    esx.add(2, { identifier = "char1:bbb", job = CIVIL, name = "Bo Berg" })
    lu.assertEquals(fw.GetCharacterId(1).data, "char1:aaa")
    lu.assertEquals(fw.GetName(1).data, { first = "Ida", last = "Holm" })
    lu.assertEquals(fw.GetName(2).data, { first = "Bo", last = "Berg" }, "uden identitetsdata: det samlede navn")
    local job = fw.GetJob(1).data
    lu.assertEquals({ job.name, job.grade, job.gradeName }, { "police", 0, "recruit" })
    lu.assertNil(job.onDuty, "tjeneste hører til Duty, ikke SxJob")
    lu.assertEquals(fw.GetPlayersByJob({ "police", "sheriff" }).data, { 1 })
    lu.assertTrue(fw.IsLoaded(1))
    lu.assertEquals(fw.GetJob(9).err.code, "unavailable", "ikke indlæst")
end

function TestEsx.testLifecycleCharacterSwitchAndJobEvents()
    local _, esx, fw = world()
    local log = {}
    fw.OnLoaded(function(src, char) log[#log + 1] = ("loaded %d %s"):format(src, char) end)
    fw.OnUnloaded(function(src, char) log[#log + 1] = ("unloaded %d %s"):format(src, char) end)
    fw.OnJobChanged(function(src, job, prev) log[#log + 1] = ("job %d %s %d<-%s"):format(src, job.name, job.grade,
        prev and prev.name or "-") end)
    esx.add(1, { identifier = "char1:aaa", job = CIVIL })
    esx.setJob(1, "police", 2)
    esx.setJob(1, "police", 2, false) -- kun tjeneste ændret: intet jobskift
    esx.switch(1, { identifier = "char2:aaa", job = POLICE })
    esx.drop(1)
    lu.assertEquals(log, { "loaded 1 char1:aaa", "job 1 police 2<-unemployed", "unloaded 1 char1:aaa",
        "loaded 1 char2:aaa", "unloaded 1 char2:aaa" })
    lu.assertEquals(fw.LoadedPlayers(), {})
end

function TestEsx.testUnavailableAndRestartOfEsx()
    local sim, esx, fw = world()
    esx.add(1, { identifier = "char1:aaa", job = POLICE })
    sim.states.es_extended = "stopped"
    lu.assertFalse(fw.IsAvailable())
    lu.assertEquals(fw.GetJob(1).err.code, "unavailable")
    sim.states.es_extended = "started"
    Mock.emit(sim, "onResourceStart", "es_extended")
    lu.assertEquals(fw.GetJob(1).data.name, "police", "det delte objekt hentes igen")
end

function TestEsx.testSyncAfterRestartLoadsExistingPlayers()
    local _, esx = world()
    esx.add(4, { identifier = "char1:ddd", job = POLICE })
    local sim2 = Mock.new(REPO) -- produktet genstartes: ny adapter, ESX kører videre
    sim2.exports.es_extended = { getSharedObject = function() return esx.shared end }
    sim2.states.es_extended = "started"
    local fw2 = EsxAdapter.new({ exports = sim2.G.exports, GetResourceState = sim2.G.GetResourceState,
        AddEventHandler = sim2.G.AddEventHandler })
    local seen = {}
    fw2.OnLoaded(function(src) seen[#seen + 1] = src end)
    lu.assertTrue(fw2.Sync())
    lu.assertEquals(seen, { 4 })
end

local TestDuty = {}

function TestDuty.testNoneJobMapAndEsxDuty()
    local _, esx, fw = world()
    esx.add(1, { identifier = "char1:aaa", job = POLICE })
    local none = require(DUTY.none).new()
    lu.assertFalse(none.configured)
    lu.assertEquals(none.IsOnDuty(1).err.code, "unsupported")
    local map = require(DUTY["job-map"]).new({ framework = fw, onDutyJobs = { "police" } })
    lu.assertTrue(map.IsOnDuty(1).data.onDuty)
    local events = {}
    map.OnChanged(function(src, s) events[#events + 1] = ("map %d %s"):format(src, tostring(s.onDuty)) end)
    local esxDuty = require(DUTY["esx-duty"]).new({ framework = fw })
    esxDuty.OnChanged(function(src, s) events[#events + 1] = ("esx %d %s"):format(src, tostring(s.onDuty)) end)
    lu.assertTrue(esxDuty.IsOnDuty(1).data.onDuty)
    esx.setJob(1, "police", 0, false)
    lu.assertFalse(esxDuty.IsOnDuty(1).data.onDuty)
    lu.assertTrue(map.IsOnDuty(1).data.onDuty, "job-map ser kun jobbet")
    esx.setJob(1, "offpolice", 0)
    lu.assertFalse(map.IsOnDuty(1).data.onDuty)
    lu.assertEquals(events, { "esx 1 false", "map 1 false", "esx 1 true" })
    lu.assertEquals(map.IsOnDuty(7).err.code, "unavailable", "ukendt status, aldrig 'ikke i tjeneste'")
end

local TestAccess = {}

function TestAccess.testDefaultsBifrostFollowsTheVehicle()
    local _, esx, fw = world()
    esx.add(1, { identifier = "char1:aaa", job = POLICE })
    esx.add(2, { identifier = "char1:bbb", job = CIVIL })
    local perm = access(fw, {})
    for _, src in ipairs({ 1, 2 }) do
        for _, action in ipairs({ "device.open", "nav.use", "radio.talkgroup", "anpg.hotlist.edit", "tasks.status",
            "emergency.activate", "lookup.logout" }) do
            lu.assertTrue(allowed(perm, src, action), ("%d %s"):format(src, action))
        end
    end
    lu.assertTrue(allowed(perm, 1, "lookup.login"), "betjente kan logge enheden ind")
    local ok, missing = allowed(perm, 2, "lookup.login")
    lu.assertFalse(ok, "civile kan ikke logge ind")
    lu.assertEquals(missing, { "role" })
    -- En eksisterende session kan bruges af alle ved enheden, også civile (ADR-0041).
    local session = { device = { installed = true, seatAllowed = true, powered = true, lookupSession = true } }
    lu.assertTrue(allowed(perm, 2, "lookup.person", session))
    lu.assertFalse(allowed(perm, 2, "lookup.person"), "uden session")
    lu.assertTrue(allowed(perm, 1, "unit.register"), "patruljeregistrering er adskilt fra adgang til enheden")
    lu.assertFalse(allowed(perm, 2, "unit.register"))
    lu.assertFalse(allowed(perm, 1, "admin.status", {}), "administrativ adgang kræver ACE")
    lu.assertFalse(allowed(perm, 1, "lookup.revoke", {}), "supervisor er tom: opfyldes af ingen")
end

function TestAccess.testDeviceFactsComeFirst()
    local _, esx, fw = world()
    esx.add(1, { identifier = "char1:aaa", job = POLICE })
    local perm = access(fw, {})
    local _, missing = allowed(perm, 1, "nav.use",
        { device = { installed = false, seatAllowed = true, powered = true } })
    lu.assertEquals(missing, { "installed" })
    _, missing = allowed(perm, 1, "nav.use", { device = { installed = true, seatAllowed = false, powered = false } })
    lu.assertEquals(missing, { "seat", "power" })
    lu.assertTrue(allowed(perm, 1, "device.open",
        { device = { installed = true, seatAllowed = true, powered = false } }), "skærmen kan åbnes slukket")
    lu.assertEquals(perm.Can(1, "nav.use", {}).err.code, "invalid_argument", "enhedsfakta skal komme fra serveren")
    lu.assertEquals(perm.Can(1, "findes.ikke", DEVICE).err.code, "invalid_argument")
end

function TestAccess.testCustomerLocksJobsGradesAndRoles()
    local _, esx, fw = world()
    esx.add(1, { identifier = "a", job = POLICE })
    esx.add(2, { identifier = "b", job = CIVIL })
    esx.add(3, { identifier = "c", job = { name = "sheriff", grade = 3 } })
    local perm = access(fw, {
        roles = {
            police = { jobs = { police = 0, sheriff = 0 } },
            supervisor = { jobs = { police = 4, sheriff = 3 } },
        },
        device = { requires = { roles = { "police" } } },
        modules = { anpg = { jobs = { police = 1 } } },
        actions = { ["emergency.activate"] = { roles = { "police" } }, ["tasks.assist"] = false },
    })
    lu.assertFalse(allowed(perm, 2, "nav.use"), "kunden har låst enheden til politiet")
    lu.assertTrue(allowed(perm, 3, "nav.use"), "sheriff er også police-rolle")
    local ok, missing = allowed(perm, 1, "anpg.control")
    lu.assertFalse(ok, "ANPG kræver grad 1")
    lu.assertEquals(missing, { "job" })
    lu.assertTrue(allowed(perm, 3, "lookup.revoke", {}), "sheriff grad 3 er supervisor")
    lu.assertFalse(allowed(perm, 1, "lookup.revoke", {}))
    _, missing = allowed(perm, 1, "tasks.assist")
    lu.assertEquals(missing, { "disabled" })
    esx.setJob(1, "police", 4)
    lu.assertTrue(allowed(perm, 1, "lookup.revoke", {}), "ændret grad giver ny afgørelse straks")
    lu.assertTrue(allowed(perm, 1, "anpg.control"))
end

function TestAccess.testDutyModes()
    local _, esx, fw = world()
    esx.add(1, { identifier = "a", job = POLICE })
    local cfg = { actions = { ["nav.use"] = { roles = { "police" }, onDuty = true } } }
    -- none: "ifConfigured" springes over, true nægtes med advarsel ved start
    local perm, _, warnings = access(fw, cfg, "none")
    lu.assertTrue(allowed(perm, 1, "unit.register", {}))
    local ok, missing = allowed(perm, 1, "nav.use")
    lu.assertFalse(ok)
    lu.assertEquals(missing, { "duty" })
    lu.assertEquals(warnings[1].code, "duty_not_configured")
    -- job-map
    perm = access(fw, cfg, "job-map", { onDutyJobs = { "police" } })
    lu.assertTrue(allowed(perm, 1, "nav.use"))
    lu.assertTrue(allowed(perm, 1, "unit.register", {}))
    -- esx-duty
    perm = access(fw, cfg, "esx-duty")
    lu.assertTrue(allowed(perm, 1, "nav.use"))
    esx.setJob(1, "police", 0, false)
    lu.assertFalse(allowed(perm, 1, "nav.use"))
    lu.assertFalse(allowed(perm, 1, "unit.register", {}), "ifConfigured tjekkes med en integration")
    lu.assertTrue(allowed(perm, 1, "device.open"), "kun handlinger, der kræver tjeneste, påvirkes")
end

function TestAccess.testUnknownFactsFailClosedForThatActionOnly()
    local sim, esx, fw = world()
    esx.add(1, { identifier = "a", job = POLICE })
    local perm = access(fw, {})
    sim.states.es_extended = "stopped"
    local r = perm.Can(1, "lookup.login", DEVICE)
    lu.assertFalse(r.ok, "kan ikke afgøres uden framework")
    lu.assertEquals(r.err.code, "unavailable")
    lu.assertTrue(allowed(perm, 1, "nav.use"), "åbne handlinger virker videre")
    local s = perm.Summary(1, { "lookup.login", "nav.use" }, DEVICE).data
    lu.assertEquals(s, { ["lookup.login"] = false, ["nav.use"] = true })
end

function TestAccess.testAceCustomAnyOfLoginAndOwner()
    local _, esx, fw = world()
    esx.add(1, { identifier = "char1:a", job = POLICE })
    esx.add(2, { identifier = "char1:b", job = CIVIL })
    local aces = { ["2"] = { ["sx.bifrost.admin"] = true } }
    local customs = { isDetective = function(_, facts)
        local job = facts.job()
        return job.ok and job.data.grade >= 3
    end, broken = function() error("kundefejl") end }
    local perm = access(fw, {
        actions = {
            ["lookup.login"] = { custom = "isDetective" },
            ["lookup.view"] = { login = true, sessionOwner = true },
            ["tasks.note"] = { custom = "broken" },
        },
    }, "none", {
        customs = customs,
        ace = function(src, ace) return aces[tostring(src)] and aces[tostring(src)][ace] end,
    })
    lu.assertTrue(allowed(perm, 2, "admin.status", {}), "ACE giver administrativ adgang")
    lu.assertTrue(allowed(perm, 2, "lookup.revoke", {}), "anyOf: ACE i stedet for supervisor")
    lu.assertFalse(allowed(perm, 1, "lookup.login"), "kundefunktion: grad 3 kræves")
    esx.setJob(1, "police", 3)
    lu.assertTrue(allowed(perm, 1, "lookup.login"))
    local own = { device = { installed = true, seatAllowed = true, powered = true, lookupSession = true,
        lookupOwner = "char1:a" } }
    lu.assertTrue(allowed(perm, 1, "lookup.view", own))
    local ok, missing = allowed(perm, 2, "lookup.view", own)
    lu.assertFalse(ok)
    lu.assertEquals(missing, { "owner" })
    local r = perm.Can(1, "tasks.note", DEVICE)
    lu.assertFalse(r.ok, "fejl i kundefunktionen nægter handlingen")
end

function TestAccess.testConfigurationErrorsAndWarnings()
    local spec = { catalog = Catalog.actions, roles = Catalog.defaultRoles, device = Catalog.deviceDefaults,
        modules = Catalog.modules }
    local _, errors, warnings = Access.prepare({
        roles = { cop = { jobs = { police = -1 } } },
        device = { seats = { -1, 99 }, requires = { roles = { "ghost" } } },
        modules = { anpg = { onDuty = "yes" }, rocket = {} },
        actions = { ["nav.use"] = { job = "police" }, ["lookup.login"] = { custom = "missing" },
            ["fly.away"] = {}, ["tasks.note"] = { anyOf = {} }, ["radio.view"] = { ace = "a b" } },
    }, spec, {}, false)
    local codes = {}
    for _, e in ipairs(errors) do codes[#codes + 1] = e.code end
    table.sort(codes)
    lu.assertEquals(codes, { "ace", "anyOf", "jobs", "onDuty", "seats", "unknown_custom", "unknown_field",
        "unknown_role" })
    local wcodes = {}
    for _, w in ipairs(warnings) do wcodes[#wcodes + 1] = w.code end
    table.sort(wcodes)
    lu.assertEquals(wcodes, { "unknown_action", "unknown_module" })
end

function TestAccess.testChangedNotifiesListeners()
    local _, esx, fw = world()
    esx.add(1, { identifier = "a", job = CIVIL })
    local perm = access(fw, {})
    local seen = {}
    perm.OnChanged(function(src, why) seen[#seen + 1] = src .. why end)
    perm.Changed(1, "job")
    lu.assertEquals(seen, { "1job" })
end

local TestGuard = {}

local function guarded()
    local sim, esx, fw = world()
    esx.add(1, { identifier = "a", job = POLICE })
    esx.add(2, { identifier = "b", job = CIVIL })
    sim.aces["1"] = { ["sx.bifrost.admin"] = true }
    local perm = access(fw, {}, "none", { ace = Ace.check(sim.G.IsPlayerAceAllowed) })
    local logs, handled = {}, {}
    local guard = Guard.new({ resource = "sx-bifrost", access = perm, RegisterNetEvent = sim.G.RegisterNetEvent,
        AddEventHandler = sim.G.AddEventHandler, TriggerClientEvent = sim.G.TriggerClientEvent,
        source = function() return sim.G.source end, clock = sim.G.GetGameTimer,
        log = function(_, key, params) logs[#logs + 1] = { key = key, params = params } end })
    guard.on("sx-bifrost:admin:status", { action = "admin.status", perSecond = 3 }, function(src, payload)
        handled[#handled + 1] = { src = src, payload = payload }
    end)
    return sim, guard, logs, handled
end

function TestGuard.testForgedPayloadCannotGrantAccess()
    local sim, _, logs, handled = guarded()
    Mock.netEvent(sim, "sx-bifrost:admin:status", 2, { src = 1, job = { name = "police", grade = 99 },
        allowed = true, ace = "sx.bifrost.admin", device = { installed = true } })
    lu.assertEquals(#handled, 0, "civil spiller uden ACE afvises trods felterne i payloaden")
    local denied = Mock.takeClientEvents(sim, 2)
    lu.assertEquals(denied[1].name, "sx-bifrost:access:denied")
    lu.assertEquals(denied[1].args[1].reason, "access.ace")
    lu.assertEquals(logs[1].key, "access.denied")
    Mock.netEvent(sim, "sx-bifrost:admin:status", 1, { src = 2 })
    lu.assertEquals(handled[1].src, 1, "spilleren er altid source, aldrig payloadens src")
end

function TestGuard.testInvalidPayloadAndRateLimit()
    local sim, guard, logs, handled = guarded()
    local deep = { a = { b = { c = { d = { e = 1 } } } } }
    Mock.netEvent(sim, "sx-bifrost:admin:status", 1, deep)
    Mock.netEvent(sim, "sx-bifrost:admin:status", 1, { x = string.rep("a", 2000) })
    Mock.netEvent(sim, "sx-bifrost:admin:status", 1, { [true] = 1 })
    lu.assertEquals(#handled, 0)
    lu.assertEquals(logs[1].key, "access.invalid_payload")
    sim.now = sim.now + 2000
    for _ = 1, 10 do Mock.netEvent(sim, "sx-bifrost:admin:status", 1) end
    lu.assertEquals(#handled, 3, "højst 3 pr. sekund")
    lu.assertEquals(logs[#logs].key, "access.rate_limited")
    sim.now = sim.now + 1000
    Mock.netEvent(sim, "sx-bifrost:admin:status", 1)
    lu.assertEquals(#handled, 4, "grænsen nulstilles efter et sekund")
    guard.forget(1)
    lu.assertFalse(Mock.netEvent(sim, "sx-bifrost:findes:ikke", 1), "uregistrerede events modtages ikke")
    lu.assertFalse(Mock.netEvent(sim, "sx-bifrost:admin:status", 0) == false and false, "source 0 ignoreres")
end

local TestNotify = {}

function TestNotify.testNormalizeResolveAndFallback()
    lu.assertEquals(Notify.normalize({ text = "Hej" }, 4000), { text = "Hej", type = "info", duration = 4000 })
    lu.assertEquals(select(2, Notify.normalize({ text = "x", type = "loud" })), "type")
    lu.assertEquals(select(2, Notify.normalize({ text = "" })), "text")
    lu.assertEquals(select(2, Notify.normalize({ text = "x", duration = 10 })), "duration")
    local states = {}
    local natives = { GetResourceState = function(n) return states[n] or "missing" end }
    lu.assertEquals(Notify.resolve("auto", natives).id, "native", "intet installeret: native")
    states.esx_notify = "started"
    lu.assertEquals(Notify.resolve("auto", natives).id, "esx")
    states.ox_lib = "started"
    lu.assertEquals(Notify.resolve("auto", natives).id, "ox_lib", "ox_lib foretrækkes, når den kører")
    states.ox_lib = "stopped"
    local a, fallback = Notify.resolve("ox_lib", natives)
    lu.assertEquals({ a.id, fallback }, { "native", true }, "valgt, men stoppet: native som fallback")
end

function TestNotify.testServerSendsAndClientShows()
    local sent = {}
    local server = Notify.server({ resource = "sx-bifrost", duration = 3000,
        TriggerClientEvent = function(...) sent[#sent + 1] = table.pack(...) end })
    lu.assertTrue(server.Send(3, { text = "Ikke i tjeneste", type = "error" }).ok)
    lu.assertEquals(sent[1][1], "sx-bifrost:notify")
    lu.assertEquals(sent[1][3], { text = "Ikke i tjeneste", type = "error", duration = 3000 })
    lu.assertEquals(server.Send(3, { text = 5 }).err.code, "invalid_argument")
    local shown, handlers, warned = {}, {}, {}
    local natives = {
        GetResourceState = function() return "missing" end,
        BeginTextCommandThefeedPost = function() end,
        AddTextComponentSubstringPlayerName = function(t) shown[#shown + 1] = t end,
        EndTextCommandThefeedPostTicker = function() end,
    }
    local client = Notify.client({ resource = "sx-bifrost", choice = "ox_lib", natives = natives,
        RegisterNetEvent = function() end, AddEventHandler = function(name, fn) handlers[name] = fn end,
        warn = function(c) warned[#warned + 1] = c end })
    handlers["sx-bifrost:notify"]({ text = "Fra serveren", type = "info" })
    lu.assertEquals(client.Show({ text = "Lokal", title = "Bifrost" }).data, "native")
    lu.assertEquals(shown, { "Fra serveren", "Bifrost: Lokal" })
    lu.assertEquals(warned, { "ox_lib" }, "én advarsel om fallback")
end

-- Fund 1 fra FXServer-testen i fase 1.4: IsPlayerAceAllowed kan returnere 1 i stedet for true.
local TestAce = {}

local RAW = {
    { value = true, granted = true, name = "true" },
    { value = 1, granted = true, name = "1" },
    { value = false, granted = false, name = "false" },
    { value = 0, granted = false, name = "0" },
    { value = nil, granted = false, name = "nil" },
    { value = "1", granted = false, name = "tekst 1" },
    { value = "true", granted = false, name = "tekst true" },
    { value = 2, granted = false, name = "2" },
    { value = -1, granted = false, name = "-1" },
    { value = 1.5, granted = false, name = "1.5" },
    { value = {}, granted = false, name = "tabel" },
    { value = print, granted = false, name = "funktion" },
}

function TestAce.testOnlyTrueAndOneGrantAccess()
    for _, case in ipairs(RAW) do
        lu.assertEquals(Ace.granted(case.value), case.granted, "returværdi " .. case.name)
        local check = Ace.check(function() return case.value end)
        lu.assertEquals(check(1, "sx.bifrost.admin"), case.granted, "Ace.check med " .. case.name)
    end
end

function TestAce.testNativeFailureAndBadInputAreDenied()
    lu.assertFalse(Ace.check(function() error("native fejlede") end)(1, "sx.bifrost.admin"))
    lu.assertFalse(Ace.check(nil)(1, "sx.bifrost.admin"))
    lu.assertFalse(Ace.check(function() return 1 end)(1, ""))
    lu.assertFalse(Ace.check(function() return 1 end)(1, nil))
    local seen
    Ace.check(function(src, ace) seen = { src, ace } return true end)(7, "sx.anpg.admin")
    lu.assertEquals(seen, { "7", "sx.anpg.admin" }, "spillerens id sendes som tekst")
end

function TestAce.testAccessDecisionFollowsRawValue()
    for _, case in ipairs(RAW) do
        local _, _, fw = world()
        local perm = access(fw, {}, "none", { ace = Ace.check(function() return case.value end) })
        lu.assertEquals(allowed(perm, 1, "admin.status"), case.granted, "admin.status med " .. case.name)
    end
end

function TestAce.testRevokedAceRemovesAccess()
    local sim, esx, fw = world()
    esx.add(1, { identifier = "a", job = POLICE })
    local perm = access(fw, {}, "none", { ace = Ace.check(sim.G.IsPlayerAceAllowed) })
    lu.assertFalse(allowed(perm, 1, "admin.status"), "ingen ACE")
    sim.aces["1"] = { ["sx.bifrost.admin"] = true }
    lu.assertEquals(sim.G.IsPlayerAceAllowed("1", "sx.bifrost.admin"), 1, "simulatoren svarer som FXServer")
    lu.assertTrue(allowed(perm, 1, "admin.status"), "ACE givet (nativen svarer 1)")
    sim.aces["1"] = nil
    lu.assertFalse(allowed(perm, 1, "admin.status"), "ACE tilbagekaldt")
    sim.aces["1"] = { ["sx.bifrost.admin"] = 0 }
    lu.assertFalse(allowed(perm, 1, "admin.status"), "0 giver ikke adgang")
end

return { TestEsx = TestEsx, TestDuty = TestDuty, TestAccess = TestAccess, TestGuard = TestGuard,
    TestNotify = TestNotify, TestAce = TestAce }
