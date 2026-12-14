-- Kører migrationsrunneren én gang mod en rigtig database via mysql-klienten (kun CI og lokal test).
--   lua tools/db/runner_once.lua <repo> <database> <produkt> [lockTimeoutMs] [manifestOverride]
-- Skriver resultatet som én linje: "ok <fra> <til> <anvendte> <overtagne>" eller "fail <nøgle> <params>",
-- og alle meldinger som "notify <niveau> <nøgle>".
local repo, database, product, lockTimeout, manifestPath = arg[1], arg[2], arg[3], tonumber(arg[4]), arg[5]
package.path = table.concat({ repo .. "/?.lua", repo .. "/?/init.lua", package.path }, ";")

local Migrate = require("packages.bridge.core.server.migrate")
local Cli = require("packages.test-kit.mysqlcli")
local Sha256 = require("packages.bridge.core.server.sha256")

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

local function now()
    local p = assert(io.popen("date +%s%3N"))
    local ms = tonumber(p:read("l"))
    p:close()
    return ms
end

local dir = repo .. "/resources/" .. product .. "/sql/migrations/"
local manifest = dofile(manifestPath or (dir .. "manifest.lua"))
local extraDir = manifestPath and manifestPath:match("^(.*/)") or dir
-- Unik pr. proces (os.tmpname giver et nyt filnavn), så to samtidige kørsler har hver sin ejer af låsen.
local owner = Sha256.hex(os.tmpname() .. tostring(now()) .. tostring({})):sub(1, 32)

local ok, result = Migrate.run({
    executor = Cli.new(database),
    prefix = product:gsub("-", "_") .. "_",
    manifest = manifest,
    read = function(file) return readFile(dir .. file) or readFile(extraDir .. file) end,
    holder = ("ci/%s"):format(owner:sub(-8)),
    owner = owner,
    leaseMs = 60000,
    lockTimeoutMs = lockTimeout or 90000,
    sleep = function(ms) os.execute(("sleep %.3f"):format(ms / 1000)) end,
    clock = now,
    notify = function(level, key, params)
        local parts = {}
        for k, v in pairs(params) do parts[#parts + 1] = k .. "=" .. tostring(v) end
        table.sort(parts)
        print(("notify %s %s %s"):format(level, key, table.concat(parts, " ")))
    end,
})
if ok then
    print(("ok %d %d %d %d"):format(result.from, result.to, #result.applied, #result.adopted))
else
    local parts = {}
    for k, v in pairs(result.params) do parts[#parts + 1] = k .. "=" .. tostring(v) end
    table.sort(parts)
    print(("fail %s %s"):format(result.key, table.concat(parts, " ")))
end
