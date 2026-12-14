---@meta
-- FiveM-natives, som vores kode bruger (docs.fivem.net/natives). Kun til LuaLS-typetjek, ikke kørbar kode.
-- Tilføj en native her, når den tages i brug. Server = OneSync-servernatives, klient = klientnatives.

-- Fælles -----------------------------------------------------------------------------------------------

---@param name string
---@param handler fun(source: integer, args: string[], raw: string)
---@param restricted boolean
function RegisterCommand(name, handler, restricted) end

---@param text string
---@return integer
function GetHashKey(text) end

---@return integer ms siden start
function GetGameTimer() end

---@param entity integer
---@return boolean
function DoesEntityExist(entity) end

---@param entity integer
---@return vector3
function GetEntityCoords(entity) end

-- Server -----------------------------------------------------------------------------------------------

---@return string?
function GetInvokingResource() end

---@param playerSrc integer|string
---@param object string
---@return boolean|integer  Lua-runtimen kan returnere 1 for sand. Brug bridgens Ace.check
function IsPlayerAceAllowed(playerSrc, object) end

---@param resourceName string
---@param fileName string
---@param data string
---@param dataLength integer
---@return boolean
function SaveResourceFile(resourceName, fileName, data, dataLength) end

---@return string[]
function GetPlayers() end

---@param playerSrc integer|string
---@return string
function GetPlayerName(playerSrc) end

---@param playerSrc integer|string
---@return integer
function GetPlayerPed(playerSrc) end

---@param entity integer
---@return number
function GetEntityHeading(entity) end

---@param entity integer
---@return integer
function GetEntityHealth(entity) end

---@param modelHash integer
---@param vehicleType string fx "automobile"
---@param x number
---@param y number
---@param z number
---@param heading number
---@return integer
function CreateVehicleServerSetter(modelHash, vehicleType, x, y, z, heading) end

---@param vehicle integer
---@param plateText string
function SetVehicleNumberPlateText(vehicle, plateText) end

---@param vehicle integer
---@return string
function GetVehicleNumberPlateText(vehicle) end

---@param entity integer
---@return integer
function NetworkGetNetworkIdFromEntity(entity) end

---@param netId integer
---@return integer
function NetworkGetEntityFromNetworkId(netId) end

---@param entity integer
---@return integer playerSrc eller -1
function NetworkGetEntityOwner(entity) end

---@param ped integer
---@param lastVehicle boolean
---@return integer
function GetVehiclePedIsIn(ped, lastVehicle) end

---@param vehicle integer
---@param seatIndex integer
---@return integer
function GetPedInVehicleSeat(vehicle, seatIndex) end

---@param entity integer
function DeleteEntity(entity) end

---@param entity integer
---@param x number
---@param y number
---@param z number
---@param alive boolean
---@param deadFlag boolean
---@param ragdollFlag boolean
---@param clearArea boolean
function SetEntityCoords(entity, x, y, z, alive, deadFlag, ragdollFlag, clearArea) end

-- Klient -----------------------------------------------------------------------------------------------

---@param netId integer
---@return boolean
function NetworkDoesEntityExistWithNetworkId(netId) end

---@param netId integer
---@return integer
function NetToVeh(netId) end

---@param entity integer
---@return boolean
function NetworkRequestControlOfEntity(entity) end

---@param entity integer
---@return boolean
function NetworkHasControlOfEntity(entity) end

---@param vehicle integer
---@param isAudible boolean
---@param isInvisible boolean
---@param p3 boolean
function NetworkExplodeVehicle(vehicle, isAudible, isInvisible, p3) end
