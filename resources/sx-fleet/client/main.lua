-- sx-fleet klient: opstart (F0). Funktionerne kommer i de følgende faser.
-- SX-modulindlæseren (bridge/core/bootstrap.lua), ikke FiveMs globale require (ADR-0044 i sx-police).
local require = SxModules.require
local Startup = require("packages.bridge.core.startup")
local Product = require("shared.product")

Startup.client(Product)
