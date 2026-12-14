-- Modulindlæser for én resource (ADR-0044). Indlæses som det første script i både server og klient.
--
-- FiveMs Lua-runtime har en global `require`, men ingen global `package`, og dens `require` kan ikke
-- indlæse filer fra resourcen (konstateret på FXServer 38435 i fase 1.1). Derfor bruger produkterne en
-- selvstændig indlæser og rører hverken FiveMs `require` eller `package`.
--
-- Build pakker hvert modul ind som
--   SxModules.define('navn', function(require, ...) <filens indhold> end)
-- og lister filerne som scripts i fxmanifest. FXServer kører filerne (også krypterede, escrow), så
-- modulerne er registreret, før indgangen (server/main.lua, client/main.lua) kører. Parameteren `require`
-- er SxModules.require, så `require("packages.bridge.…")` inde i et modul finder de andre moduler uden at
-- ændre kildeteksten. Hver resource har sin egen Lua-tilstand, så navnet SxModules deles ikke mellem resources.

local definitions = {}
local cache = {}
local LOADING = {}

local Modules = {}

---Registrerer et modul. Funktionen køres først, når modulet kræves første gang.
---@param name string
---@param fn fun(require: fun(name: string): any, ...): any
function Modules.define(name, fn)
    if type(name) ~= "string" or type(fn) ~= "function" then
        error("SxModules.define: forventede navn og funktion", 2)
    end
    if definitions[name] then error(("SxModules: modulet '%s' er registreret to gange"):format(name), 2) end
    definitions[name] = fn
end

---Returnerer modulet (fra cache efter første indlæsning).
---@param name string
---@return any
function Modules.require(name)
    local cached = cache[name]
    if cached == LOADING then error(("SxModules: cirkulær afhængighed ved '%s'"):format(name), 2) end
    if cached ~= nil then return cached end
    local fn = definitions[name]
    if not fn then
        error(("SxModules: modulet '%s' findes ikke i %s"):format(tostring(name), GetCurrentResourceName()), 2)
    end
    cache[name] = LOADING
    local ok, result = pcall(fn, Modules.require, name)
    if not ok then
        cache[name] = nil
        error(result, 0)
    end
    if result == nil then result = true end
    cache[name] = result
    return result
end

---Findes et modul (registreret, men ikke nødvendigvis indlæst)?
function Modules.has(name)
    return definitions[name] ~= nil
end

SxModules = Modules
