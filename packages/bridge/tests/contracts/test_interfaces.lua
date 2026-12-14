-- Kontrakttests for grænsefladerne (fase 0.4). Tester specifikationerne, ikke implementeringer.
local lu = require("luaunit")
local Types = require("packages.bridge.interfaces.types")
local Errors = require("packages.bridge.interfaces.errors")
local Index = require("packages.bridge.interfaces.init")

local function set(list)
    local s = {}
    for _, v in ipairs(list) do s[v] = true end
    return s
end

local sides = set(Types.sides)
local basis = set(Types.adapterBasis)

local function each(fn)
    local kinds = {}
    for kind in pairs(Index) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do fn(kind, require(Index[kind])) end
end

local TestInterfaces = {}

function TestInterfaces.testAllInterfacesAreListed()
    local expected = { "callsign", "database", "dispatch", "duty", "framework", "interaction", "licenses", "mdt",
        "notify", "patrolRegistry", "permissions", "radio", "sirens", "vehicleRegistry", "vehicleSystems" }
    local actual = {}
    for kind in pairs(Index) do actual[#actual + 1] = kind end
    table.sort(actual)
    lu.assertEquals(actual, expected)
end

function TestInterfaces.testSpecHasRequiredFields()
    each(function(kind, spec)
        local where = kind .. ": "
        lu.assertIsString(spec.name, where .. "name")
        lu.assertIsNumber(spec.contract, where .. "contract")
        lu.assertTrue(sides[spec.side], where .. "side")
        lu.assertIsBoolean(spec.required, where .. "required")
        lu.assertIsString(spec.default, where .. "default")
        lu.assertIsTable(spec.adapters, where .. "adapters")
        lu.assertIsTable(spec.capabilities, where .. "capabilities")
        lu.assertTrue(#spec.functions > 0, where .. "functions")
    end)
end

function TestInterfaces.testAdaptersDeclareBasis()
    each(function(kind, spec)
        for _, a in ipairs(spec.adapters) do
            lu.assertIsString(a.id, kind)
            lu.assertTrue(basis[a.basis], kind .. "/" .. a.id .. ": ukendt grundlag " .. tostring(a.basis))
        end
    end)
end

function TestInterfaces.testFunctionsAreComplete()
    each(function(kind, spec)
        local names = {}
        for _, f in ipairs(spec.functions) do
            local where = kind .. "." .. tostring(f.name) .. ": "
            lu.assertIsString(f.name, where .. "name")
            lu.assertNil(names[f.name], where .. "dublet")
            names[f.name] = true
            lu.assertTrue(sides[f.side], where .. "side")
            lu.assertStrContains(f.sig, f.name .. "(", false, where .. "sig skal starte med navnet")
            lu.assertIsBoolean(f.yields, where .. "yields")
            lu.assertIsTable(f.errors, where .. "errors")
            lu.assertIsString(f.desc, where .. "desc")
            lu.assertTrue(#f.desc > 10, where .. "desc er for kort")
        end
    end)
end

function TestInterfaces.testFunctionSideMatchesInterfaceSide()
    each(function(kind, spec)
        for _, f in ipairs(spec.functions) do
            if spec.side ~= "shared" then
                lu.assertEquals(f.side, spec.side, kind .. "." .. f.name)
            end
        end
    end)
end

function TestInterfaces.testCapabilitiesReferencedExist()
    each(function(kind, spec)
        for _, f in ipairs(spec.functions) do
            if f.capability then
                lu.assertNotNil(spec.capabilities[f.capability],
                    kind .. "." .. f.name .. ": ukendt kapabilitet " .. f.capability)
            end
        end
    end)
end

function TestInterfaces.testErrorCodesExistInCatalog()
    each(function(kind, spec)
        for _, f in ipairs(spec.functions) do
            for _, code in ipairs(f.errors) do
                lu.assertNotNil(Errors[code], kind .. "." .. f.name .. ": ukendt fejlkode " .. code)
            end
        end
    end)
end

function TestInterfaces.testResultFunctionsReturnSxResult()
    -- Funktioner, der kan fejle (har en kapabilitet eller yields), skal returnere SxResult.
    each(function(kind, spec)
        for _, f in ipairs(spec.functions) do
            local isRegistration = f.name:match("^On%u") ~= nil
            if not isRegistration and (f.capability or f.yields) then
                lu.assertStrContains(f.sig, "): SxResult", false, kind .. "." .. f.name)
            end
        end
    end)
end

function TestInterfaces.testRequiredInterfaces()
    local required = {}
    each(function(kind, spec) if spec.required then required[#required + 1] = kind end end)
    table.sort(required)
    lu.assertEquals(required, { "database", "framework", "notify", "permissions" })
end

function TestInterfaces.testRadioNeverControlsMicrophone()
    local radio = require(Index.radio)
    for _, f in ipairs(radio.functions) do
        local n = f.name:lower()
        lu.assertNil(n:find("mic"), "Radio må ikke have mikrofon-funktioner: " .. f.name)
        lu.assertNil(n:find("talk"), "Radio må ikke styre tale: " .. f.name)
    end
end

function TestInterfaces.testSirensSetStateRequiresControl()
    local sirens = require(Index.sirens)
    for _, f in ipairs(sirens.functions) do
        if f.name == "SetState" then lu.assertEquals(f.capability, "control") end
    end
end

local modules = set({ "device", "nav", "radio", "lights", "anpg", "tasks", "emergency", "lookup", "unit",
    "dispatch", "admin" })

local function isOpen(req)
    return type(req) == "table" and next(req) == nil
end

function TestInterfaces.testActionCatalogIsWellFormed()
    local perms = require(Index.permissions)
    for name, a in pairs(perms.actions) do
        lu.assertNotNil(name:match("^[a-z]+%.[a-z.]+$"), "format: " .. name)
        lu.assertTrue(modules[a.module], name .. ": modul")
        lu.assertTrue(a.scope == "device" or a.scope == "player", name .. ": scope")
        lu.assertIsBoolean(a.sensitive, name)
        lu.assertTrue(a.default == false or type(a.default) == "table", name .. ": default")
        lu.assertIsString(a.desc, name)
    end
end

function TestInterfaces.testUserNamedModulesHaveActions()
    -- RADIO, NAVIGATION, BLÅ BLINK, ANPG, OPGAVER, NØD og OPSLAG skal kunne konfigureres hver for sig.
    local perms = require(Index.permissions)
    local seen = {}
    for _, a in pairs(perms.actions) do seen[a.module] = true end
    for _, m in ipairs({ "radio", "nav", "lights", "anpg", "tasks", "emergency", "lookup" }) do
        lu.assertTrue(seen[m], "modul uden handlinger: " .. m)
    end
end

function TestInterfaces.testDecidedOpenDefaults()
    -- Besluttet: åbne for alle i et køretøj med Bifrost (beslutning 4. december 2026).
    local A = require(Index.permissions).actions
    for _, name in ipairs({ "device.open", "device.power", "device.volume", "nav.use", "lights.control",
        "radio.view", "radio.talkgroup", "anpg.control", "anpg.hits", "anpg.hotlist.edit",
        "tasks.view", "tasks.status", "tasks.assist", "tasks.note", "emergency.activate" }) do
        lu.assertNotNil(A[name], name)
        lu.assertTrue(isOpen(A[name].default), name .. " skal være åben som standard")
        lu.assertEquals(A[name].scope, "device", name .. " er knyttet til enheden")
    end
end

function TestInterfaces.testLookupRequiresDeviceSession()
    -- ADR-0041: sessionen følger enheden. Login er beskyttet, brugen kræver en aktiv session på enheden.
    local A = require(Index.permissions).actions
    lu.assertFalse(isOpen(A["lookup.login"].default), "lookup.login må ikke være åben")
    lu.assertEquals(A["lookup.login"].scope, "device")
    for _, name in ipairs({ "lookup.view", "lookup.person", "lookup.vehicle" }) do
        lu.assertNotNil(A[name], name)
        lu.assertEquals(A[name].scope, "device", name .. " er knyttet til enheden")
        lu.assertTrue(A[name].default.login, name .. " skal kræve enhedens OPSLAG-session")
        lu.assertNil(A[name].default.sessionOwner, name .. ": sessionOwner er en valgfri ekstra lås, ikke standard")
    end
    lu.assertTrue(A["lookup.person"].audit and A["lookup.vehicle"].audit, "opslag skal logges")
end

function TestInterfaces.testAccessLostCannotBeDisabledAndIgnoresDuty()
    -- ADR-0041: tab af lookup.login afslutter altid ejerens sessioner. Tjenestestatus tæller ikke.
    local perms = require(Index.permissions)
    local rules = table.concat(perms.rules, " ")
    lu.assertNil(rules:find("EndSessionsOnAccessLost", 1, true), "tab af rettighed må ikke kunne slås fra")
    lu.assertStrContains(rules, "Det kan ikke slås fra")
    lu.assertStrContains(rules, "tjenestestatus afslutter aldrig en session")
    lu.assertStrContains(rules, "Enhedens session fortsætter")
    -- lookup.login må ikke kræve tjeneste som standard, ellers ville tjenesteskift afslutte sessioner.
    lu.assertNotEquals(perms.actions["lookup.login"].default.onDuty, true)
end

function TestInterfaces.testLookupLogoutBelongsToDevice()
    -- Alle ved enheden kan logge den ud. Det er en handling ved skærmen, ikke en personlig handling.
    local A = require(Index.permissions).actions
    lu.assertEquals(A["lookup.logout"].scope, "device")
    lu.assertTrue(isOpen(A["lookup.logout"].default))
    lu.assertTrue(A["lookup.logout"].audit)
end

function TestInterfaces.testLookupAdministrationIsNotOpen()
    local A = require(Index.permissions).actions
    for _, name in ipairs({ "lookup.revoke", "lookup.audit" }) do
        lu.assertNotNil(A[name], name)
        lu.assertFalse(isOpen(A[name].default), name .. " må ikke være åben")
        lu.assertEquals(A[name].scope, "player", name .. " er administrativ og ikke knyttet til en enhed")
        lu.assertTrue(A[name].audit, name)
    end
    -- Personlig historik (ADR-0018) er erstattet af enhedens sessionshistorik og revisionssporet.
    lu.assertNil(A["lookup.history.own"])
    lu.assertNil(A["lookup.history.all"])
end

function TestInterfaces.testDispatchCentralIsNotOpenFromVehicle()
    local A = require(Index.permissions).actions
    for _, name in ipairs({ "tasks.create", "dispatch.manage", "unit.manage", "emergency.end.any",
        "admin.config", "vehicle.register" }) do
        lu.assertFalse(isOpen(A[name].default), name .. " må ikke være åben")
    end
end

function TestInterfaces.testOpenSensitiveActionsAreAudited()
    for name, a in pairs(require(Index.permissions).actions) do
        lu.assertIsBoolean(a.audit, name)
        if a.sensitive and isOpen(a.default) and name ~= "anpg.hits" and name ~= "tasks.view" then
            lu.assertTrue(a.audit, name .. " er følsom og åben og skal logges")
        end
    end
end

function TestInterfaces.testRegistrationModesHaveOneOwner()
    local reg = require(Index.patrolRegistry)
    lu.assertEquals(reg.default, "none")
    lu.assertFalse(reg.required)
    lu.assertNotNil(reg.inbound["unit.created"])
    lu.assertNotNil(reg.inbound["unit.closed"])
    for t, m in pairs(reg.inbound) do lu.assertNotNil(reg.capabilities[m.capability], t) end
    for t, m in pairs(reg.outbound) do lu.assertNotNil(reg.capabilities[m.capability], t) end
end

function TestInterfaces.testInteractionDoesNotRequireOxTarget()
    local it = require(Index.interaction)
    lu.assertEquals(it.default, "native")
    lu.assertFalse(it.required)
end

function TestInterfaces.testNoDefaultRequiresDutyIntegration()
    -- Tjeneste er valgfri: ingen standard må kræve en tjenesteintegration (kun "ifConfigured").
    local perms = require(Index.permissions)
    local function check(name, req)
        if type(req) ~= "table" then return end
        lu.assertNotEquals(req.onDuty, true, name)
        for _, sub in ipairs(req.anyOf or {}) do check(name, sub) end
    end
    for name, a in pairs(perms.actions) do check(name, a.default) end
end

function TestInterfaces.testDefaultRolesExist()
    local perms = require(Index.permissions)
    local function check(name, req)
        if type(req) ~= "table" then return end
        for _, role in ipairs(req.roles or {}) do
            lu.assertNotNil(perms.defaultRoles[role], name .. ": ukendt rolle " .. role)
        end
        for _, sub in ipairs(req.anyOf or {}) do check(name, sub) end
    end
    for name, a in pairs(perms.actions) do check(name, a.default) end
end

function TestInterfaces.testDutyIsOptionalAndReadOnly()
    local duty = require(Index.duty)
    lu.assertFalse(duty.required)
    lu.assertEquals(duty.default, "none")
    for _, f in ipairs(duty.functions) do
        lu.assertNil(f.name:match("^Set"), "Bifrost må ikke sætte tjenestestatus: " .. f.name)
    end
end

return { TestInterfaces = TestInterfaces }
