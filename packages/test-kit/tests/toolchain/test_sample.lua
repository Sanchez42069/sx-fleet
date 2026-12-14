-- Røgtest af Lua-værktøjskæden (ADR-0029).
local lu = require("luaunit")
local Sample = require("packages.test-kit.tests.toolchain.sample")

local TestToolchain = {}

function TestToolchain.testRunsOnLua5x()
    lu.assertStrContains(_VERSION, "Lua 5.")
end

function TestToolchain.testClampInsideRange()
    lu.assertEquals(Sample.clamp(5, 0, 10), 5)
end

function TestToolchain.testClampBelowAndAbove()
    lu.assertEquals(Sample.clamp(-1, 0, 10), 0)
    lu.assertEquals(Sample.clamp(11, 0, 10), 10)
end

function TestToolchain.testClampRejectsInvalidRange()
    lu.assertErrorMsgContains("er større end max", Sample.clamp, 1, 10, 0)
end

return { TestToolchain = TestToolchain }
