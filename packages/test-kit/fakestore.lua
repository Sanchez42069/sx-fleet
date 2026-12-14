-- Falsk database til tests af migrationsrunneren uden MySQL (kun udviklingsværktøj). Samme grænseflade som
-- packages/bridge/core/server/migrate_store.lua. DDL fortolkes med core/server/sqlparse, så tabeller får
-- præcis den struktur, migrationen beskriver. Den rigtige SQL afprøves i CI mod MariaDB 10.11,
-- MariaDB 11.4 og MySQL 8.4.

local Sql = require("packages.bridge.core.server.sqlparse")

local Fake = {}
Fake.__index = Fake

function Fake.new(prefix)
    return setmetatable({
        prefix = prefix,
        lockTable = prefix .. "schema_lock",
        migrationsTable = prefix .. "schema_migrations",
        tables = {},       -- navn → faktisk struktur (som Store:inspect)
        rows = {},         -- version → { version, name, checksum }
        lock = nil,        -- { owner, holder, version, statement, expires }
        now = 0,
        executed = {},     -- alle udførte sætninger
        failAt = nil,      -- function(sql, count) → fejltekst eller nil
    }, Fake)
end

local function toActual(plan)
    local t = { engine = plan.engine or "innodb", columns = {}, uniques = {}, indexes = {}, foreignKeys = {},
        checks = {}, primaryKey = plan.primaryKey }
    for name, c in pairs(plan.columns) do
        t.columns[name] = { type = c.type == "json" and "longtext" or c.type, length = c.length, unsigned = c.unsigned,
            enum = c.enum, collation = c.collation, nullable = c.nullable, generated = c.generated }
    end
    for k, v in pairs(plan.uniques) do t.uniques[k] = v end
    for k, v in pairs(plan.indexes) do t.indexes[k] = v end
    for k, v in pairs(plan.foreignKeys) do
        t.foreignKeys[k] = { refTable = v.refTable }
        local covered = false
        for _, cols in pairs(t.indexes) do if cols[1] == v.columns[1] then covered = true end end
        for _, cols in pairs(t.uniques) do if cols[1] == v.columns[1] then covered = true end end
        if t.primaryKey and t.primaryKey[1] == v.columns[1] then covered = true end
        if not covered then t.indexes[k] = v.columns end
    end
    for k in pairs(plan.checks) do t.checks[k] = true end
    for name, c in pairs(plan.columns) do
        if c.type == "json" then t.checks[name] = true end -- som MariaDB
    end
    return t
end

function Fake:exec(sql)
    self.executed[#self.executed + 1] = sql
    if self.failAt then
        local err = self.failAt(sql, #self.executed)
        if err then error(err, 0) end
    end
    if sql:upper():find("SCHEMA_LOCK") and sql:upper():find("^%s*CREATE") then
        local plan = assert(Sql.classify(sql, self.prefix)).plan
        self.tables[self.lockTable] = self.tables[self.lockTable] or toActual(plan)
        return
    end
    local stmts = assert(Sql.split(sql))
    for _, stmt in ipairs(stmts) do
        local info = assert(Sql.classify(stmt.sql, self.prefix))
        if info.verb == "create_table" then
            if not self.tables[info.table] then self.tables[info.table] = toActual(info.plan) end
        elseif info.verb == "alter_table" or info.verb == "create_index" then
            local t = self.tables[info.table] or error("Table '" .. info.table .. "' doesn't exist", 0)
            local p = info.plan
            for name, c in pairs(p.columns) do
                if t.columns[name] and info.verb == "alter_table" and not stmt.sql:upper():find("MODIFY") then
                    error("Duplicate column name '" .. name .. "'", 0)
                end
                t.columns[name] = toActual({ columns = { [name] = c }, uniques = {}, indexes = {}, foreignKeys = {},
                    checks = {} }).columns[name]
            end
            for k, v in pairs(p.uniques) do
                if t.uniques[k] then error("Duplicate key name '" .. k .. "'", 0) end
                t.uniques[k] = v
            end
            for k, v in pairs(p.indexes) do
                if t.indexes[k] then error("Duplicate key name '" .. k .. "'", 0) end
                t.indexes[k] = v
            end
            for k in pairs(p.dropIndexes) do t.uniques[k], t.indexes[k] = nil, nil end
        end
    end
end

function Fake:ensureLockTable()
    self:exec(require("packages.bridge.core.server.migrate_store").lockDdl(self.prefix))
end

function Fake:acquire(owner, holder, leaseMs)
    local l = self.lock
    if not l then
        self.lock = { owner = owner, holder = holder, expires = self.now + leaseMs }
        return { acquired = true }
    end
    if l.expires < self.now then
        self.lock = { owner = owner, holder = holder, expires = self.now + leaseMs }
        return { acquired = true, stale = { holder = l.holder, version = l.version, statement = l.statement } }
    end
    return { acquired = false, holder = l.holder, remainingMs = l.expires - self.now }
end

function Fake:renew(owner, leaseMs, version, statement)
    local l = self.lock
    if not l or l.owner ~= owner then return false end
    l.expires, l.version, l.statement = self.now + leaseMs, version, statement
    return true
end

function Fake:release(owner)
    if self.lock and self.lock.owner == owner then self.lock = nil end
end

function Fake:applied()
    local out = {}
    for v = 1, 1000 do
        if self.rows[v] then out[#out + 1] = self.rows[v] end
    end
    return out
end

function Fake:register(version, name, checksum)
    if self.rows[version] then error("Duplicate entry '" .. version .. "' for key 'PRIMARY'", 0) end
    self.rows[version] = { version = version, name = name, checksum = checksum }
end

function Fake:inspect(names)
    local out = {}
    for _, n in ipairs(names) do out[n] = self.tables[n] end
    return out
end

return Fake
