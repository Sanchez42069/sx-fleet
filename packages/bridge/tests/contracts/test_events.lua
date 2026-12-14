-- Kontrakttests for event-skemaerne (ADR-0031, ADR-0033).
local lu = require("luaunit")
local Schema = require("packages.bridge.interfaces.events.schema")
local Errors = require("packages.bridge.interfaces.errors")
local Index = require("packages.bridge.interfaces.events.init")
local Permissions = require("packages.bridge.interfaces.permissions")
local Dispatch = require("packages.bridge.interfaces.dispatch")

local function set(list)
    local s = {}
    for _, v in ipairs(list) do s[v] = true end
    return s
end

local fieldTypes = set(Schema.fieldTypes)
local channels = set(Schema.channels)
local actions = Permissions.actions

local function allEvents()
    local out = {}
    local names = {}
    for name in pairs(Index.catalogs) do names[#names + 1] = name end
    table.sort(names)
    for _, catalog in ipairs(names) do
        for _, e in ipairs(require(Index.catalogs[catalog])) do
            out[#out + 1] = { catalog = catalog, e = e }
        end
    end
    return out
end

local function isIncoming(e)
    return (e.channel == "net" and e.from == "client") or e.channel == "nuicb"
end

local function checkField(where, name, f, incoming)
    lu.assertTrue(fieldTypes[f.type], where .. name .. ": ukendt type " .. tostring(f.type))
    if incoming then
        lu.assertNotEquals(f.type, "any", where .. name .. ": 'any' er ikke tilladt i indgående payloads")
    end
    if f.type == "string" then lu.assertIsNumber(f.max, where .. name .. ": string kræver max") end
    if f.type == "array" then
        lu.assertIsNumber(f.max, where .. name .. ": array kræver max")
        lu.assertIsTable(f.items, where .. name .. ": array kræver items")
        checkField(where, name .. "[]", f.items, incoming)
    end
    if f.type == "enum" then lu.assertTrue(#f.values > 0, where .. name .. ": enum kræver values") end
    if f.fields then
        for k, sub in pairs(f.fields) do checkField(where, name .. "." .. k, sub, incoming) end
    end
end

local TestEvents = {}

function TestEvents.testNamesFollowConventions()
    for _, item in ipairs(allEvents()) do
        local e = item.e
        local where = item.catalog .. "/" .. tostring(e.name) .. ": "
        lu.assertTrue(channels[e.channel], where .. "kanal")
        local pattern = Schema.namePatterns[e.channel]
        lu.assertNotNil(e.name:match(pattern), where .. "navnet følger ikke reglen " .. pattern)
        if e.channel == "net" then
            local scope = e.name:match("^sx%-[a-z]+:([a-z][a-z]):")
            lu.assertNotNil(Schema.netScopes[scope], where .. "ukendt retning " .. tostring(scope))
            lu.assertEquals(Schema.netScopes[scope], e.to, where .. "retning passer ikke med 'to'")
        end
        if e.channel == "pub" or e.channel == "clpub" then
            lu.assertEquals(e.name:match("^(sx%-[a-z]+):"), e.from, where .. "præfiks skal være afsenderen")
        end
    end
end

function TestEvents.testNamesAreUniquePerChannel()
    local seen = {}
    for _, item in ipairs(allEvents()) do
        local key = item.e.channel .. "|" .. item.e.name .. "|" .. tostring(item.e.to)
        lu.assertNil(seen[key], "dublet: " .. key)
        seen[key] = true
    end
end

function TestEvents.testSpecsAreComplete()
    for _, item in ipairs(allEvents()) do
        local e = item.e
        local where = item.catalog .. "/" .. e.name .. ": "
        lu.assertIsNumber(e.v, where .. "v")
        lu.assertIsString(e.from, where .. "from")
        lu.assertIsString(e.to, where .. "to")
        lu.assertIsTable(e.data, where .. "data")
        lu.assertIsString(e.desc, where .. "desc")
        local incoming = isIncoming(e)
        for name, f in pairs(e.data) do checkField(where, name, f, incoming) end
        for name, f in pairs(e.reply or {}) do checkField(where .. "reply.", name, f, false) end
        for _, code in ipairs(e.errors or {}) do
            lu.assertNotNil(Errors[code], where .. "ukendt fejlkode " .. code)
        end
    end
end

function TestEvents.testClientToServerEventsAreProtected()
    local count = 0
    for _, item in ipairs(allEvents()) do
        local e = item.e
        if e.channel == "net" and e.from == "client" then
            count = count + 1
            local where = e.name .. ": "
            lu.assertNotNil(actions[e.permission], where .. "permission skal være en kendt handling")
            for key, action in pairs(e.permissionByKey or {}) do
                lu.assertNotNil(actions[action], where .. "permissionByKey." .. key .. ": ukendt handling")
            end
            for _, check in ipairs(e.checks or {}) do
                lu.assertNotEquals(check, "onDuty", where .. "tjeneste må kun kræves via handlingens krav")
            end
            lu.assertIsTable(e.rate, where .. "rate limit mangler")
            lu.assertIsNumber(e.rate.burst, where .. "rate.burst")
            lu.assertIsNumber(e.rate.perSecond, where .. "rate.perSecond")
            lu.assertIsTable(e.reply, where .. "anmodninger skal have et svar")
        end
    end
    lu.assertTrue(count >= 10)
end

function TestEvents.testNuiRelaysPointToExistingNetEvents()
    local net = {}
    for _, e in ipairs(require(Index.catalogs.bifrostNet)) do net[e.name] = e end
    for _, e in ipairs(require(Index.catalogs.bifrostNui)) do
        if e.relay then
            local target = net[e.relay]
            lu.assertNotNil(target, e.name .. ": relay findes ikke: " .. e.relay)
            lu.assertEquals(target.from, "client", e.name)
            for field in pairs(e.data) do
                lu.assertNotNil(target.data[field], e.name .. ": feltet " .. field .. " findes ikke i " .. e.relay)
            end
        end
    end
end

function TestEvents.testDispatchCoversOneWayAndTwoWay()
    -- Envejs: alert. Tovejs: oprettelse, tildeling, kvittering/status, afslutning og gensynkronisering.
    lu.assertNotNil(Dispatch.outbound["alert"])
    for _, t in ipairs({ "incident.create", "incident.update", "incident.close", "unit.assign",
        "unit.unassign", "unit.status" }) do
        lu.assertNotNil(Dispatch.inbound[t], "inbound mangler " .. t)
    end
    for _, t in ipairs({ "unit.status", "backup.request", "panic", "panic.clear" }) do
        lu.assertNotNil(Dispatch.outbound[t], "outbound mangler " .. t)
    end
    local hasResync = false
    for _, f in ipairs(Dispatch.functions) do hasResync = hasResync or f.name == "Resync" end
    lu.assertTrue(hasResync)
end

function TestEvents.testDispatchMessageCapabilitiesExist()
    for dir, list in pairs({ inbound = Dispatch.inbound, outbound = Dispatch.outbound }) do
        for t, m in pairs(list) do
            lu.assertNotNil(Dispatch.capabilities[m.capability], dir .. "/" .. t)
        end
    end
    for level, caps in pairs(Dispatch.levels) do
        for _, c in ipairs(caps) do lu.assertNotNil(Dispatch.capabilities[c], "niveau " .. level .. ": " .. c) end
    end
end

function TestEvents.testVehicleControlKeysAllHaveAnAction()
    for _, e in ipairs(require(Index.catalogs.bifrostNet)) do
        if e.permissionByKey then
            for _, key in ipairs(e.data.key.values) do
                lu.assertNotNil(e.permissionByKey[key], e.name .. ": nøglen " .. key .. " mangler en handling")
            end
        end
    end
end

function TestEvents.testPatrolRegistrationIsSeparateFromDeviceAccess()
    local net = {}
    for _, e in ipairs(require(Index.catalogs.bifrostNet)) do net[e.name] = e end
    lu.assertEquals(net["sx-bifrost:sv:sys:sync"].permission, "device.open")
    for _, name in ipairs({ "sx-bifrost:sv:unit:checkin", "sx-bifrost:sv:unit:create", "sx-bifrost:sv:unit:join" }) do
        lu.assertEquals(net[name].permission, "unit.register", name)
    end
    -- Ingen enheds-handling må registrere en patrulje.
    for name, e in pairs(net) do
        if e.permission and Permissions.actions[e.permission].module ~= "unit" then
            lu.assertNil(name:match(":unit:"), name)
        end
    end
end

local function byName(catalog)
    local out = {}
    for _, e in ipairs(require(Index.catalogs[catalog])) do out[e.name] = e end
    return out
end

function TestEvents.testScreenNavigationIsSharedViaDeviceView()
    -- ADR-0041: modulskift sker med device:view, ikke med en menu-nøgle i vehicle:control.
    local net = byName("bifrostNet")
    local control = net["sx-bifrost:sv:vehicle:control"]
    for _, key in ipairs(control.data.key.values) do lu.assertNotEquals(key, "menu") end
    lu.assertNil(control.permissionByKey.menu)

    local view = net["sx-bifrost:sv:device:view"]
    lu.assertNotNil(view)
    lu.assertEquals(view.permission, "device.open")
    lu.assertEquals(view.data.view.type, "object")
    lu.assertEquals(view.data.view.fields.module.type, "enum")
    lu.assertNotNil(view.data.seq, "device:view kræver seq (sidste gyldige seq vinder)")
    for _, err in ipairs({ "stale", "wrong_seat", "power_off" }) do
        local found = false
        for _, e in ipairs(view.errors) do found = found or e == err end
        lu.assertTrue(found, "device:view mangler fejlkoden " .. err)
    end
    local targeted = { "sx-bifrost:cl:device:view", "sx-bifrost:cl:device:detach", "sx-bifrost:cl:lookup:state" }
    for _, name in ipairs(targeted) do
        lu.assertNotNil(net[name], name)
    end
end

function TestEvents.testDeviceSettingsAreSharedState()
    -- Tænd/sluk, lydstyrke, radio, udrykning og destination er enhedens fælles tilstand (vehicle:control).
    local control = byName("bifrostNet")["sx-bifrost:sv:vehicle:control"]
    local keys = {}
    for _, k in ipairs(control.data.key.values) do keys[k] = true end
    for _, k in ipairs({ "power", "volume", "brightness", "radio.tg", "radio.net", "lights.blue", "lights.siren",
        "nav.dest" }) do
        lu.assertTrue(keys[k], "vehicle:control mangler " .. k)
    end
    lu.assertEquals(control.permissionByKey.volume, "device.volume")
    lu.assertStrContains(control.desc, "power_off")
end

function TestEvents.testLosingAccessClearsLocalDataButKeepsTheSession()
    local detach = byName("bifrostNet")["sx-bifrost:cl:device:detach"]
    local reasons = {}
    for _, r in ipairs(detach.data.reason.values) do reasons[r] = true end
    for _, r in ipairs({ "seat", "left_vehicle", "access_lost", "vehicle_removed", "vehicle_destroyed",
        "power_off" }) do
        lu.assertTrue(reasons[r], "detach mangler " .. r)
    end
    lu.assertStrContains(detach.desc, "rydder lokale registeroplysninger")
    lu.assertStrContains(detach.desc, "Afslutter ikke i sig selv enhedens session")
end

function TestEvents.testRegisterDataIsOnlySentToTheDevice()
    -- Resultater og skærm sendes pr. spiller til dem ved enheden. Aldrig -1, aldrig i state bags.
    local net = byName("bifrostNet")
    for _, name in ipairs({ "sx-bifrost:cl:lookup:state", "sx-bifrost:cl:device:view" }) do
        local e = assert(net[name], name)
        lu.assertEquals(e.from, "server")
        lu.assertNotNil(e.desc:find("pr. spiller", 1, true), name .. ": skal sendes pr. spiller")
    end
    lu.assertStrContains(net["sx-bifrost:cl:device:view"].desc, "aldrig -1")
    lu.assertStrContains(net["sx-bifrost:cl:lookup:state"].desc, "Aldrig i state bags")
    local data = net["sx-bifrost:cl:lookup:state"].data
    lu.assertNil(data.sessionId, "session-id sendes ikke til klienter")
    lu.assertNil(data.sessionCharId, "sessionens ejer sendes ikke til klienter")
end

function TestEvents.testLookupHistoryIsNotPerOfficer()
    -- Den personlige historik-anmodning (ADR-0018) er erstattet af enhedens sessionshistorik i lookup:state.
    lu.assertNil(byName("bifrostNet")["sx-bifrost:sv:lookup:history"])
    for _, e in ipairs(require(Index.catalogs.bifrostNui)) do
        lu.assertNotEquals(e.name, "lookup:history")
    end
end

function TestEvents.testLookupUsesTheDeviceSession()
    local net = byName("bifrostNet")
    for _, name in ipairs({ "sx-bifrost:sv:lookup:person", "sx-bifrost:sv:lookup:vehicle" }) do
        local found = false
        for _, c in ipairs(net[name].checks) do found = found or c == "deviceSession" end
        lu.assertTrue(found, name .. ": serveren skal validere enhedens session")
        lu.assertNil(net[name].reply.result, name .. ": resultatet sendes til alle ved enheden via lookup:state")
    end
end

function TestEvents.testCredentialsOnlyTravelInTheLoginRequest()
    -- Brugernavn og adgangskode er valgfri, afgrænsede felter i login-anmodningen og sendes aldrig fra serveren.
    local net = byName("bifrostNet")
    local login = net["sx-bifrost:sv:lookup:login"]
    for _, f in ipairs({ "username", "password" }) do
        lu.assertEquals(login.data[f].type, "string", f)
        lu.assertTrue(login.data[f].optional, f .. " er valgfri, indtil U8 er afgjort")
        lu.assertIsNumber(login.data[f].max, f)
    end
    for _, item in ipairs(allEvents()) do
        local e = item.e
        local function scan(fields, where)
            for name, f in pairs(fields or {}) do
                if name == "password" then
                    lu.assertTrue(e.name == "sx-bifrost:sv:lookup:login" or e.name == "lookup:login",
                        where .. ": adgangskoden må kun sendes i login-anmodningen")
                end
                scan(f.fields, where .. "." .. name)
            end
        end
        scan(e.data, e.name)
        scan(e.reply, e.name .. " (svar)")
    end
end

function TestEvents.testNuiCanClearLocalData()
    local nui = {}
    for _, e in ipairs(require(Index.catalogs.bifrostNui)) do nui[e.channel .. "|" .. e.name] = e end
    lu.assertNotNil(nui["nui|ui:clear"], "NUI skal kunne rydde lokale registeroplysninger (ADR-0041)")
    lu.assertNotNil(nui["nui|device:view"])
    lu.assertNotNil(nui["nui|lookup:state"])
    lu.assertEquals(nui["nuicb|device:view"].relay, "sx-bifrost:sv:device:view")
end

function TestEvents.testReplyEnvelopeCarriesErrorCategory()
    local err = Schema.envelopes.reply.err
    lu.assertNotNil(err.fields.code)
    lu.assertNotNil(err.fields.category)
    lu.assertNotNil(err.fields.retryable)
end

return { TestEvents = TestEvents }
