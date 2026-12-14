-- sx-fleet klient: opstart (F0). Funktionerne kommer i de følgende faser.
-- SX-modulindlæseren (bridge/core/bootstrap.lua), ikke FiveMs globale require (ADR-0044 i sx-police).
local require = SxModules.require
local Startup = require("packages.bridge.core.startup")
local Product = require("shared.product")

-- Alle FiveM-natives (bridgens standardliste dækker kun sx-polices behov). Slås op ved brug.
Product.natives = setmetatable({}, { __index = function(_, name) return _ENV[name] end })

Startup.client(Product)
