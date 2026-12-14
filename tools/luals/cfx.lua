---@meta
-- LuaLS-typer for den del af CfxLua-runtime, som projektet bruger (ADR-0029).
-- Filen indlæses kun af editoren via .luarc.json og distribueres ikke.
-- Kilde: https://docs.fivem.net/docs/scripting-manual/runtimes/lua/
-- Natives typesættes ikke her. Udvides efter behov, når grænsefladerne fastlægges (fase 0.4).

---@class vector3
---@field x number
---@field y number
---@field z number

---@param x number
---@param y number
---@param z number
---@return vector3
function vector3(x, y, z) end

---@param handler fun()
function CreateThread(handler) end

---@param ms integer
function Wait(ms) end

---@param ms integer
---@param handler fun()
function SetTimeout(ms, handler) end

---@param eventName string
---@param handler? fun(...: any)
function RegisterNetEvent(eventName, handler) end

---@param eventName string
---@param handler fun(...: any)
---@return table eventData
function AddEventHandler(eventName, handler) end

---@param eventData table
function RemoveEventHandler(eventData) end

---@param eventName string
---@param ... any
function TriggerEvent(eventName, ...) end

---@param eventName string
---@param ... any
function TriggerServerEvent(eventName, ...) end

---@param eventName string
---@param playerId integer|string
---@param ... any
function TriggerClientEvent(eventName, playerId, ...) end

---@return string
function GetCurrentResourceName() end

---@param resourceName string
---@return "missing"|"started"|"starting"|"stopped"|"stopping"|"uninitialized"|"unknown"
function GetResourceState(resourceName) end

---@param resourceName string
---@param fileName string
---@return string?
function LoadResourceFile(resourceName, fileName) end

---@param varName string
---@param default string
---@return string
function GetConvar(varName, default) end

---@param varName string
---@param default integer
---@return integer
function GetConvarInt(varName, default) end

--- Spiller-ID for den aktuelle server-event (kun server).
---@type integer|string
source = nil

---Exports: `exports("Navn", fn)` registrerer en export. `exports["resource"]:Navn(...)` kalder en anden resource.
---@class CfxExports: { [string]: table<string, function> }
---@overload fun(name: string, fn: function)
exports = {}

---@class CfxJson
json = {}

---@param value any
---@return string
function json.encode(value) end

---@param text string
---@return any
function json.decode(text) end

---@class StateBag: table<string, any>
local StateBag = {}

---@param key string
---@param value any
---@param replicated boolean
function StateBag:set(key, value, replicated) end

---@type StateBag
GlobalState = StateBag

---@param entity integer
---@return { state: StateBag }
function Entity(entity) end

---@param playerId integer|string
---@return { state: StateBag }
function Player(playerId) end
