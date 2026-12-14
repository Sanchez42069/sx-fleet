-- Databasedelen af migrationsrunneren (fase 1.2): migrationstabel, lås, information_schema og udførelse.
-- Bygger på en "executor" med tre funktioner, der kaster en fejl (tekst) ved databasefejl:
--   query(sql, params) → rækker (liste af tabeller)
--   update(sql, params) → antal påvirkede rækker
--   exec(sql)          → kør en sætning uden parametre (DDL)
-- På FXServer er executoren core/server/sqlexec (oxmysql). I CI er den mysql-klienten (packages/test-kit/mysqlcli.lua).
--
-- Låsen er en række i <prefix>schema_lock med en lejeperiode (lease). GET_LOCK kan ikke bruges, fordi oxmysql
-- bruger en pulje af forbindelser, og en GET_LOCK-lås hører til én forbindelse. Tiden kommer fra databasen,
-- så servere med forskellige ure ser samme udløb.

local Sql = require("packages.bridge.core.server.sqlparse")

local Store = {}
Store.__index = Store

local NOW_MS = "CAST(FLOOR(UNIX_TIMESTAMP(CURRENT_TIMESTAMP(3)) * 1000) AS UNSIGNED)"

---DDL for låsetabellen. Runneren opretter den selv før migration 1 (migrationer.md §2).
function Store.lockDdl(prefix)
    return ([[CREATE TABLE IF NOT EXISTS %sschema_lock (
    id           TINYINT UNSIGNED NOT NULL,
    owner        CHAR(32)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    holder       VARCHAR(96)      NOT NULL,
    version      INT UNSIGNED     NULL,
    statement    INT UNSIGNED     NULL,
    beat         INT UNSIGNED     NOT NULL DEFAULT 0,
    acquired_at  BIGINT UNSIGNED  NOT NULL,
    expires_at   BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]):format(prefix)
end

---@param executor { query: function, update: function, exec: function }
---@param prefix string
function Store.new(executor, prefix)
    assert(prefix:match("^sx_[a-z0-9]+_$"), "ugyldigt præfiks")
    return setmetatable({ db = executor, prefix = prefix, lockTable = prefix .. "schema_lock",
        migrationsTable = prefix .. "schema_migrations" }, Store)
end

function Store:exec(sql)
    self.db.exec(sql)
end

-- ----------------------------------------------------------------------------------------------------
-- Lås
-- ----------------------------------------------------------------------------------------------------

function Store:ensureLockTable()
    self.db.exec(Store.lockDdl(self.prefix))
end

---Forsøger at tage låsen. Returnerer `{ acquired = true, stale = række? }` eller
---`{ acquired = false, holder, remainingMs, version, statement }`.
function Store:acquire(owner, holder, leaseMs)
    local inserted = self.db.update(("INSERT IGNORE INTO %s (id, owner, holder, version, statement, beat, "
        .. "acquired_at, expires_at) VALUES (1, ?, ?, NULL, NULL, 0, %s, %s + ?)"):format(self.lockTable, NOW_MS,
        NOW_MS), { owner, holder, leaseMs })
    if tonumber(inserted) == 1 then return { acquired = true } end
    local rows = self.db.query(("SELECT owner, holder, version, statement, expires_at, %s AS now_ms FROM %s "
        .. "WHERE id = 1"):format(NOW_MS, self.lockTable), {})
    local row = rows[1]
    if not row then return { acquired = false, holder = "?", remainingMs = 0 } end
    local expires, now = tonumber(row.expires_at), tonumber(row.now_ms)
    if expires < now then
        local taken = self.db.update(("UPDATE %s SET owner = ?, holder = ?, version = NULL, statement = NULL, "
            .. "beat = 0, acquired_at = %s, expires_at = %s + ? WHERE id = 1 AND owner = ? AND expires_at < %s")
            :format(self.lockTable, NOW_MS, NOW_MS, NOW_MS), { owner, holder, leaseMs, row.owner })
        if tonumber(taken) == 1 then
            return { acquired = true, stale = { holder = row.holder, version = tonumber(row.version),
                statement = tonumber(row.statement) } }
        end
        return { acquired = false, holder = row.holder, remainingMs = 0 }
    end
    return { acquired = false, holder = row.holder, remainingMs = expires - now,
        version = tonumber(row.version), statement = tonumber(row.statement) }
end

---Forlænger låsen og gemmer, hvor migrationen er nået til. Returnerer false, hvis låsen er tabt.
function Store:renew(owner, leaseMs, version, statement)
    local n = self.db.update(("UPDATE %s SET expires_at = %s + ?, version = ?, statement = ?, beat = beat + 1 "
        .. "WHERE id = 1 AND owner = ?"):format(self.lockTable, NOW_MS), { leaseMs, version, statement, owner })
    return tonumber(n) == 1
end

function Store:release(owner)
    self.db.update(("DELETE FROM %s WHERE id = 1 AND owner = ?"):format(self.lockTable), { owner })
end

-- ----------------------------------------------------------------------------------------------------
-- Migrationstabel
-- ----------------------------------------------------------------------------------------------------

function Store:applied()
    local rows = self.db.query(("SELECT version, name, checksum FROM %s ORDER BY version")
        :format(self.migrationsTable), {})
    local out = {}
    for i, r in ipairs(rows) do
        out[i] = { version = tonumber(r.version), name = r.name, checksum = r.checksum }
    end
    return out
end

function Store:register(version, name, checksum, durationMs)
    self.db.update(("INSERT INTO %s (version, name, checksum, applied_at, duration_ms) VALUES (?, ?, ?, %s, ?)")
        :format(self.migrationsTable, NOW_MS), { version, name, checksum, durationMs })
end

-- ----------------------------------------------------------------------------------------------------
-- Struktur (information_schema)
-- ----------------------------------------------------------------------------------------------------

local function placeholders(n)
    return ("?"):rep(n, ", ")
end

---Faktisk struktur for de nævnte tabeller. Tabeller, der ikke findes, er fraværende i resultatet.
---@param names string[]
function Store:inspect(names)
    local out = {}
    if #names == 0 then return out end
    local inList = placeholders(#names)
    local function q(sql) return self.db.query(sql:format(inList), names) end
    for _, r in ipairs(q("SELECT TABLE_NAME AS t, ENGINE AS e FROM information_schema.TABLES "
        .. "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (%s)")) do
        out[r.t:lower()] = { engine = r.e and r.e:lower(), columns = {}, uniques = {}, indexes = {},
            foreignKeys = {}, checks = {} }
    end
    for _, r in ipairs(q("SELECT TABLE_NAME AS t, COLUMN_NAME AS c, DATA_TYPE AS dt, COLUMN_TYPE AS ct, "
        .. "IS_NULLABLE AS n, CHARACTER_MAXIMUM_LENGTH AS len, COLLATION_NAME AS coll, EXTRA AS x "
        .. "FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (%s) "
        .. "ORDER BY TABLE_NAME, ORDINAL_POSITION")) do
        local t = out[r.t:lower()]
        if t then
            local parsed = Sql.column(r.c, tostring(r.ct))
            t.columns[r.c:lower()] = {
                type = tostring(r.dt):lower(),
                length = tonumber(r.len),
                unsigned = tostring(r.ct):lower():find("unsigned", 1, true) ~= nil,
                enum = parsed.enum,
                collation = r.coll and tostring(r.coll):lower() or nil,
                nullable = tostring(r.n):upper() == "YES",
                generated = tostring(r.x or ""):lower():find("generated", 1, true) ~= nil,
            }
        end
    end
    for _, r in ipairs(q("SELECT TABLE_NAME AS t, INDEX_NAME AS i, NON_UNIQUE AS u, COLUMN_NAME AS c "
        .. "FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (%s) "
        .. "ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX")) do
        local t = out[r.t:lower()]
        if t then
            local iname = r.i:lower()
            if iname == "primary" then
                t.primaryKey = t.primaryKey or {}
                t.primaryKey[#t.primaryKey + 1] = r.c:lower()
            else
                local kind = tonumber(r.u) == 0 and t.uniques or t.indexes
                kind[iname] = kind[iname] or {}
                kind[iname][#kind[iname] + 1] = r.c:lower()
            end
        end
    end
    for _, r in ipairs(q("SELECT TABLE_NAME AS t, CONSTRAINT_NAME AS k, REFERENCED_TABLE_NAME AS r "
        .. "FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE() "
        .. "AND TABLE_NAME IN (%s)")) do
        local t = out[r.t:lower()]
        if t then t.foreignKeys[r.k:lower()] = { refTable = r.r and r.r:lower() } end
    end
    for _, r in ipairs(q("SELECT TABLE_NAME AS t, CONSTRAINT_NAME AS k FROM information_schema.TABLE_CONSTRAINTS "
        .. "WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_TYPE = 'CHECK' AND TABLE_NAME IN (%s)")) do
        local t = out[r.t:lower()]
        if t then t.checks[r.k:lower()] = true end
    end
    return out
end

return Store
