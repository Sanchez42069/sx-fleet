-- luacheck-konfiguration (ADR-0029). Kun udviklingsværktøj – distribueres ikke til kunder.
-- Installation: luarocks install luacheck 1.2.0-1   Kørsel: luacheck .  (eller npm run lint:lua)

std = "lua54"
max_line_length = 120
codes = true

exclude_files = {
    "reference/**",              -- Låste referencer (ADR-0002 i sx-fleet).
    "resources/*/bridge/**",     -- Genereret af build (ADR-0002).
    "packages/test-kit/vendor/**",
    "tools/luals/**",            -- LuaLS-typefiler (---@meta), ikke kørbar kode.
    "node_modules/**",
    ".lua/**",
    ".luarocks/**",
    "lua_modules/**",
    "test-server/data/**",
    "dist/**",
    "dist-test/**",
}

-- CfxLua-runtime (docs.fivem.net/docs/scripting-manual/runtimes/lua/).
-- Vi skriver ren Lua 5.4-syntaks; CfxLua-udvidelser (`backtick`-hashes, +=, ?.) bruges ikke,
-- så koden kan lintes og testes uden for FiveM.
read_globals = {
    "Citizen", "CreateThread", "Wait", "SetTimeout",
    "RegisterNetEvent", "AddEventHandler", "RemoveEventHandler", "TriggerEvent",
    "AddStateBagChangeHandler", "GlobalState", "Entity", "Player",
    "GetCurrentResourceName", "GetResourceState", "LoadResourceFile", "GetConvar", "GetConvarInt",
    "RegisterCommand",
    "exports", "json", "msgpack", "promise",
    "SxModules", -- SX-modulindlæseren, oprettet af packages/bridge/core/bootstrap.lua (ADR-0044)
    "vector2", "vector3", "vector4", "quat", "vec",
}

-- FiveM-natives er tusindvis af globale funktioner i PascalCase. De opregnes ikke;
-- læsning af ukendte globale navne med stort begyndelsesbogstav accepteres.
-- Tildeling af nye globale variabler (111/112) bliver fortsat rapporteret.
ignore = { "113/[A-Z][%w_]*" }

files["**/client/**"] = {
    read_globals = { "TriggerServerEvent", "TriggerLatentServerEvent", "RegisterNUICallback", "SendNUIMessage",
        "SetNuiFocus", "LocalPlayer" },
}

files["**/server/**"] = {
    read_globals = { "source", "TriggerClientEvent", "TriggerLatentClientEvent", "GetPlayers" },
}

-- Det eneste sted, hvor SX-modulindlæserens globale navn sættes (én pr. resource, ADR-0044).
files["packages/bridge/core/bootstrap.lua"] = {
    globals = { "SxModules" },
}

files["**/fxmanifest.lua"] = {
    read_globals = {
        "fx_version", "game", "games", "lua54", "author", "description", "version", "name",
        "shared_script", "shared_scripts", "client_script", "client_scripts", "server_script", "server_scripts",
        "ui_page", "file", "files", "dependency", "dependencies", "provide", "escrow_ignore", "data_file",
    },
}
