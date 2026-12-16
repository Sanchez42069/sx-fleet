-- Databasevagt (F0, godkendelse 14. december 2026): sx-fleet administrerer udelukkende sine egne tabeller, og den
-- genbrugte Bifrost-specifikke SQL i bridgen (core/server/corestore.lua: køretøjer, enheder, OPSLAG-sessioner)
-- køres aldrig. Bridgen ændres ikke (ADR-0002). I stedet:
--   1. Kernens Bifrost-funktioner fjernes fra Fleets store. Et kald er en programfejl og stopper handlingen.
--   2. Hver sætning, Fleets moduler og kernen sender gennem databaseadapteren, kontrolleres: alle tabeller skal
--      være på listen OWN. Andre tabeller (sx_bifrost_*, kundens users/owned_vehicles, Bifrost-navne under
--      Fleets præfiks) afvises, før oxmysql kaldes.
-- Migrationsrunneren bruger sin egen executor og kører kun sx-fleets egne migrationsfiler (testet statisk).
-- Vagten installeres som det første servermodul. Før det kalder kernen kun outbox-genopretningen.

local Result = require("packages.bridge.core.server.result")

local DbGuard = {}

DbGuard.PREFIX = "sx_fleet_"

-- Fleets tabeller. En ny migration tilføjer sine tabeller her (testen kræver, at listen og migrationerne passer).
DbGuard.OWN = { "idempotency", "audit", "outbox", "inbox", "state", "settings", "history", "register",
    "series", "issues", "access_grants", "faults",
    "workorders", "tows", "equipment", "kit", "station_setups", "accounts", "transactions", "payments", "orders",
    "org_members" }

-- Kernens funktioner, der kun hører til Bifrost (køretøjer, enheder, OPSLAG).
DbGuard.BIFROST_STORE = { "vehicleGet", "vehicleByKey", "vehicleCreate", "vehicleSeen", "vehicleSettings",
    "vehicleInstalled", "unitInsert", "unitSave", "memberInsert", "memberSave", "unitVehicleLink",
    "unitVehicleUnlink", "unitsLoad", "endSessionsOnRestart" }

-- Navne, som kernens Bifrost-SQL bruger under præfikset. Fleet opretter aldrig tabeller med disse navne, så
-- Bifrost-SQL heller ikke kan ramme en Fleet-tabel (Fleets register hedder fx ikke "vehicles").
DbGuard.RESERVED = { "vehicles", "vehicle_bindings", "units", "unit_members", "unit_vehicles", "lookup_sessions",
    "lookup_active", "lookup_log" }

-- Pseudotabeller uden data (MySQL/MariaDB).
local PSEUDO = { dual = true }

local allowed = {}
for _, t in ipairs(DbGuard.OWN) do allowed[DbGuard.PREFIX .. t] = true end
for name in pairs(PSEUDO) do allowed[name] = true end

---Tabelnavne i en sætning (efter FROM, JOIN, INTO, UPDATE og TABLE, samt alle sx_-navne).
---@param sql string
---@return string[]
function DbGuard.tables(sql)
    local s = " " .. sql:lower():gsub("`", ""):gsub("%s+", " ") .. " "
    -- Ikke tabelnavne: ON DUPLICATE KEY UPDATE <kolonne>, FOR UPDATE.
    s = s:gsub("on duplicate key update", " "):gsub("for update", " ")
    local out, seen = {}, {}
    local function add(name)
        if name and name ~= "" and not seen[name] then
            seen[name] = true
            out[#out + 1] = name
        end
    end
    for _, kw in ipairs({ "from", "join", "into", "update", "table" }) do
        for name in s:gmatch("[^%w_]" .. kw .. " ([%w_%.]+)") do
            if name ~= "(" and name ~= "if" and name ~= "select" then add(name) end
        end
    end
    for name in s:gmatch("(sx_[%w_]+)") do add(name) end
    return out
end

---@return boolean ok, string? table
function DbGuard.check(sql)
    if type(sql) ~= "string" then return false, "?" end
    for _, name in ipairs(DbGuard.tables(sql)) do
        if not allowed[name] then return false, name end
    end
    return true
end

local function refused(log, name)
    log(name)
    return Result.fail("forbidden", { source = "sx-fleet.dbguard",
        message = "table not managed by sx-fleet: " .. tostring(name), details = { table = name } })
end

---Pakker databaseadapterens funktioner ind (på stedet, så kernens store også er omfattet).
---@param db table
---@param log fun(table: string)
function DbGuard.wrap(db, log)
    if db.__sxFleetGuard then return db end
    for _, method in ipairs({ "Query", "Single", "Scalar", "Insert", "Update" }) do
        local inner = db[method]
        db[method] = function(sql, params)
            local ok, name = DbGuard.check(sql)
            if not ok then return refused(log, name) end
            return inner(sql, params)
        end
    end
    local transaction = db.Transaction
    db.Transaction = function(statements)
        for _, st in ipairs(type(statements) == "table" and statements or {}) do
            local ok, name = DbGuard.check(type(st) == "table" and st[1] or nil)
            if not ok then return refused(log, name) end
        end
        return transaction(statements)
    end
    db.__sxFleetGuard = true
    return db
end

---Fjerner kernens Bifrost-funktioner fra store.
---@param store table
function DbGuard.disableBifrost(store)
    for _, name in ipairs(DbGuard.BIFROST_STORE) do
        store[name] = function() error("sx-fleet: " .. name .. " hører til Bifrost og bruges ikke af sx-fleet", 2) end
    end
    return store
end

---@param app table
function DbGuard.start(app)
    local function log(name) app.log:error(app:t("dbguard.refused", { table = tostring(name) })) end
    DbGuard.wrap(app.db, log)
    DbGuard.disableBifrost(app.core.store)
    app.log:debug(app:t("dbguard.active", { n = #DbGuard.OWN }))
end

return DbGuard
