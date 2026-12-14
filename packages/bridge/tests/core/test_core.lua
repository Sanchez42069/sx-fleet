-- Enhedstests for bridge-kernen (fase 1.1): version, log, locale, validate og kapabiliteter.
local lu = require("luaunit")
local Version = require("packages.bridge.core.version")
local Log = require("packages.bridge.core.log")
local Locale = require("packages.bridge.core.locale")
local Validate = require("packages.bridge.core.validate")
local Capabilities = require("packages.bridge.core.capabilities")

local TestVersion = {}

function TestVersion.testParse()
    lu.assertEquals(Version.parse("1.2.3"), { major = 1, minor = 2, patch = 3 })
    lu.assertEquals(Version.parse("0.1.0-alpha.1").pre, "alpha.1")
    lu.assertNil(Version.parse("1.2"))
    lu.assertNil(Version.parse("v1.2.3"))
    lu.assertNil(Version.parse(nil))
end

function TestVersion.testCompare()
    local p = Version.parse
    lu.assertEquals(Version.compare(p("1.2.3"), p("1.2.3")), 0)
    lu.assertEquals(Version.compare(p("1.2.3"), p("1.10.0")), -1)
    lu.assertEquals(Version.compare(p("2.0.0"), p("1.99.99")), 1)
    lu.assertEquals(Version.compare(p("1.0.0-beta"), p("1.0.0")), -1)
end

function TestVersion.testApi()
    lu.assertEquals(Version.parseApi({ major = 1, minor = 2 }), { major = 1, minor = 2 })
    lu.assertEquals(Version.parseApi({ major = 0.0, minor = 3.0 }), { major = 0, minor = 3 }, "json kan give 0.0")
    lu.assertEquals(Version.parseApi("1.4"), { major = 1, minor = 4 })
    lu.assertNil(Version.parseApi({ major = -1, minor = 0 }))
    lu.assertNil(Version.parseApi({ major = 1.5, minor = 0 }))
    lu.assertTrue(Version.apiCompatible({ major = 1, minor = 3 }, { major = 1, minor = 2 }))
    lu.assertFalse(Version.apiCompatible({ major = 1, minor = 1 }, { major = 1, minor = 2 }))
    lu.assertFalse(Version.apiCompatible({ major = 2, minor = 9 }, { major = 1, minor = 0 }))
    lu.assertEquals(Version.formatApi({ major = 0, minor = 1 }), "0.1")
end

local TestLog = {}

function TestLog.testLevelsAndPrefix()
    local lines = {}
    local log = Log.new({ prefix = "sx-bifrost", sink = function(l) lines[#lines + 1] = l end })
    log:debug("skjult")
    log:info("synlig")
    log:error("fejl")
    lu.assertEquals(#lines, 2)
    lu.assertStrContains(lines[1], "[sx-bifrost]")
    lu.assertStrContains(lines[1], "INFO")
    lu.assertStrContains(lines[2], "ERROR")
    lu.assertTrue(log:setLevel("debug"))
    lu.assertFalse(log:setLevel("verbose"), "ukendt niveau ignoreres")
    log:debug("nu synlig")
    lu.assertEquals(#lines, 3)
end

local TestLocale = {}

local files = {
    da = '{"hello":"Hej {name}","full":"${hello}!","only_da":"kun dansk"}',
    en = '{"hello":"Hello {name}","full":"${hello}!"}',
    bad = "{ikke json",
}
local function read(lang) return files[lang] end
local function decode(text)
    -- Lille JSON-læser til testen: kun flade objekter med tekstværdier.
    if not text:match("^%s*{.*}%s*$") then error("ugyldig JSON") end
    local out = {}
    for k, v in text:gmatch('"([^"]+)"%s*:%s*"([^"]*)"') do out[k] = v end
    return out
end

function TestLocale.testReferencesParamsAndFallback()
    local loc, problem = Locale.new({ read = read, decode = decode, reference = "da", lang = "en" })
    lu.assertNil(problem)
    lu.assertEquals(loc.lang, "en")
    lu.assertEquals(loc:t("hello", { name = "Ida" }), "Hello Ida")
    lu.assertEquals(loc:t("full", { name = "Ida" }), "Hello Ida!")
    lu.assertEquals(loc:t("only_da"), "kun dansk", "mangler i en → referencesproget")
    lu.assertEquals(loc:t("missing.key"), "missing.key", "ukendt nøgle vises som nøgle")
    lu.assertEquals(loc:t("hello"), "Hello {name}", "manglende parameter efterlades synlig")
end

function TestLocale.testMissingOrInvalidLanguageFallsBack()
    local loc, problem = Locale.new({ read = read, decode = decode, reference = "da", lang = "sv" })
    lu.assertEquals(problem, "missing")
    lu.assertEquals(loc.lang, "da")
    lu.assertEquals(loc:t("hello", { name = "Bo" }), "Hej Bo")
    local _, invalid = Locale.new({ read = read, decode = decode, reference = "da", lang = "bad" })
    lu.assertEquals(invalid, "invalid")
    local _, traversal = Locale.new({ read = read, decode = decode, reference = "da", lang = "../x" })
    lu.assertEquals(traversal, "invalid", "sprogkoden må ikke være en sti")
end

local TestValidate = {}

local schema = {
    type = "table",
    fields = {
        Locale = { type = "string", default = "da", min = 2, max = 10 },
        LogLevel = { type = "enum", values = { "error", "warn", "info", "debug" }, default = "info" },
        Count = { type = "integer", min = 1, max = 5, default = 2 },
        Flags = { type = "map", of = { type = "enum", values = { "auto", false } }, default = {} },
        List = { type = "array", of = { type = "string" }, optional = true },
    },
}

function TestValidate.testDefaultsAndNormalization()
    local out, errors, warnings = Validate.check(schema, {}, "Config")
    lu.assertEquals(errors, {})
    lu.assertEquals(warnings, {})
    lu.assertEquals(out, { Locale = "da", LogLevel = "info", Count = 2, Flags = {} })
    local again = Validate.check(schema, { Count = 3.0 }, "Config")
    lu.assertEquals(math.type(again.Count), "integer")
end

function TestValidate.testErrorsHavePathsAndCodes()
    local _, errors, warnings = Validate.check(schema, {
        Locale = 5, LogLevel = "loud", Count = 9, Flags = { ox_lib = "yes" }, List = { "a", 2 }, Extra = true,
    }, "Config")
    local byPath = {}
    for _, e in ipairs(errors) do byPath[e.path] = e end
    lu.assertEquals(byPath["Config.Locale"].code, "type")
    lu.assertEquals(byPath["Config.LogLevel"].code, "enum")
    lu.assertEquals(byPath["Config.Count"].code, "max")
    lu.assertEquals(byPath["Config.Flags.ox_lib"].code, "enum")
    lu.assertEquals(byPath["Config.List[2]"].code, "type")
    lu.assertEquals(warnings, { { path = "Config.Extra", code = "unknown" } })
    lu.assertEquals(Validate.describe({ "a", "b" }), "a, b")
end

function TestValidate.testRequiredWithoutDefault()
    local _, errors = Validate.check({ type = "table", fields = { Must = { type = "boolean" } } }, {}, "C")
    lu.assertEquals(errors, { { path = "C.Must", code = "required", expected = "boolean" } })
end

local TestCapabilities = {}

local function natives(states, onesync)
    return {
        GetResourceState = function(name) return states[name] or "missing" end,
        GetResourceMetadata = function(name) return states[name] == "started" and "1.0.0" or "" end,
        GetConvar = function() return onesync or "on" end,
    }
end

function TestCapabilities.testRequiredOptionalAndDisabled()
    local caps = Capabilities.new(natives({ oxmysql = "started", es_extended = "starting", ["pma-voice"] = "started" }))
    caps:add("onesync", "required")
    caps:add("oxmysql", "required")
    caps:add("es_extended", "required")
    caps:add("pma-voice", "optional", "auto")
    caps:add("ox_lib", "optional", "auto")
    caps:add("ox_target", "optional", false)
    lu.assertEquals(caps:get("oxmysql").version, "1.0.0")
    local missing = caps:missingRequired()
    lu.assertEquals(#missing, 1)
    lu.assertEquals(missing[1].name, "es_extended")
    lu.assertEquals(missing[1].status, "starting")
    lu.assertTrue(caps:available("pma-voice"))
    lu.assertFalse(caps:available("ox_lib"))
    lu.assertEquals(caps:get("ox_lib").status, "missing")
    lu.assertEquals(caps:get("ox_target").status, "disabled")
    local rows = caps:rows()
    lu.assertEquals(rows[1].kind, "required")
    lu.assertEquals(rows[#rows].kind, "optional")
    lu.assertFalse(caps:has("radio", "hotMic"), "ukendte kapabiliteter er false")
end

function TestCapabilities.testOneSyncOff()
    local caps = Capabilities.new(natives({}, "off"))
    caps:add("onesync", "required")
    lu.assertEquals(caps:get("onesync").status, "missing")
end

return {
    TestVersion = TestVersion,
    TestLog = TestLog,
    TestLocale = TestLocale,
    TestValidate = TestValidate,
    TestCapabilities = TestCapabilities,
}
