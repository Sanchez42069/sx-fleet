-- Kontrakttests for fejlkataloget (ADR-0030).
local lu = require("luaunit")
local Types = require("packages.bridge.interfaces.types")
local Errors = require("packages.bridge.interfaces.errors")

local TestErrors = {}

function TestErrors.testEveryCodeHasValidCategory()
    local categories = {}
    for _, c in ipairs(Types.categories) do categories[c] = true end
    for code, def in pairs(Errors) do
        lu.assertNotNil(code:match("^[a-z][a-z_]*$"), "format: " .. code)
        lu.assertTrue(categories[def.category], code .. ": kategori " .. tostring(def.category))
        lu.assertIsBoolean(def.retryable, code)
        lu.assertIsString(def.desc, code)
    end
end

function TestErrors.testThreeKeyDistinctionsHaveSeparateCategories()
    lu.assertEquals(Errors.unsupported.category, "capability")
    lu.assertEquals(Errors.not_found.category, "data")
    lu.assertEquals(Errors.unavailable.category, "integration")
    lu.assertEquals(Errors.timeout.category, "integration")
    lu.assertEquals(Errors.integration_error.category, "integration")
end

function TestErrors.testIntegrationFailuresAreRetryableExceptVersion()
    for code, def in pairs(Errors) do
        if def.category == "integration" and code ~= "incompatible_version" then
            lu.assertTrue(def.retryable, code)
        end
    end
    lu.assertFalse(Errors.not_found.retryable)
    lu.assertFalse(Errors.unsupported.retryable)
end

function TestErrors.testGenericErrorsExist()
    for _, code in ipairs(Types.genericErrors) do
        lu.assertNotNil(Errors[code], code)
    end
end

return { TestErrors = TestErrors }
