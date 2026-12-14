-- Testkører for rene Lua-tests med LuaUnit (ADR-0029). Kun udviklingsværktøj.
--
-- Brug: lua packages/test-kit/run.lua <repo-rod> <testfil> [<testfil> ...]
-- Normalt startes den via `npm run test:lua`, som finder testfilerne.
--
-- Hver testfil returnerer en tabel med testklasser, fx `return { TestNoget = TestNoget }`.
-- Så skriver testene ikke til globale variabler, og luacheck kan køre uden undtagelser.

local root = assert(arg[1], "Mangler sti til repository-roden")
root = root:gsub("\\", "/"):gsub("/$", "")

package.path = table.concat({
    root .. "/?.lua",
    root .. "/?/init.lua",
    root .. "/packages/test-kit/vendor/?.lua",
    package.path,
}, ";")

if _VERSION ~= "Lua 5.4" then
    io.stderr:write(("Advarsel: %s bruges. FiveM kører Lua 5.4 (CfxLua).\n"):format(_VERSION))
end

local lu = require("luaunit")

local suites = {}
for i = 2, #arg do
    local file = arg[i]
    local chunk = assert(loadfile(file))
    local classes = chunk()
    assert(type(classes) == "table", file .. " skal returnere en tabel med testklasser")

    local names = {}
    for name in pairs(classes) do
        names[#names + 1] = name
    end
    table.sort(names)
    for _, name in ipairs(names) do
        assert(name:match("^Test"), file .. ": testklassens navn skal starte med 'Test': " .. name)
        suites[#suites + 1] = { name, classes[name] }
    end
end

if #suites == 0 then
    io.stderr:write("Ingen Lua-tests fundet.\n")
    os.exit(1)
end

-- Argumenterne gives eksplicit, så LuaUnit ikke tolker filstierne i `arg` som testnavne.
local runner = lu.LuaUnit.new()
runner:runSuiteByInstances(suites, "--output", "text", "--verbose")
os.exit(runner.result.notSuccessCount == 0 and 0 or 1)
