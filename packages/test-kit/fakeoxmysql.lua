-- Falsk oxmysql på SQL-niveau til FiveM-simulatoren (kun udviklingsværktøj). Genkender præcis de sætninger,
-- packages/bridge/core/server/migrate_store.lua sender, og lader packages/test-kit/fakestore.lua holde tilstanden.
-- Viser, at Store, executoren (core/server/sqlexec) og opstarten hænger sammen. Den rigtige SQL afprøves i CI mod
-- MariaDB og MySQL.

local Fake = require("packages.test-kit.fakestore")
local FakeCore = require("packages.test-kit.fakecore")

local FakeSql = {}
FakeSql.__index = FakeSql

function FakeSql.new(clock)
    -- core: kernens tabeller (fase 1.5). failOn(sql) kan give en fejltekst for at efterligne databasefejl.
    return setmetatable({ stores = {}, clock = clock or function() return 0 end, log = {}, ready = true,
        core = FakeCore.new(), failOn = nil }, FakeSql)
end

function FakeSql:store(prefix)
    self.stores[prefix] = self.stores[prefix] or Fake.new(prefix)
    local s = self.stores[prefix]
    s.now = self.clock()
    return s
end

local function prefixOf(sql, params)
    local p = sql:match("(sx_[a-z0-9]+_)") or (params and params[1] and tostring(params[1]):match("^(sx_[a-z0-9]+_)"))
    return p
end

local function rowsFor(store, names, kind)
    local out = {}
    for _, name in ipairs(names) do
        local t = store.tables[name]
        if t then
            if kind == "TABLES" then
                out[#out + 1] = { t = name, e = "InnoDB" }
            elseif kind == "COLUMNS" then
                for cname, c in pairs(t.columns) do
                    local ct = c.type
                    if c.enum then ct = "enum('" .. table.concat(c.enum, "','") .. "')" end
                    if c.length then ct = ("%s(%d)"):format(ct, c.length) end
                    if c.unsigned then ct = ct .. " unsigned" end
                    out[#out + 1] = { t = name, c = cname, dt = c.type, ct = ct, n = c.nullable and "YES" or "NO",
                        len = c.length, coll = c.collation, x = c.generated and "STORED GENERATED" or "" }
                end
            elseif kind == "STATISTICS" then
                for i, col in ipairs(t.primaryKey or {}) do
                    out[#out + 1] = { t = name, i = "PRIMARY", u = 0, s = i, c = col }
                end
                for k, cols in pairs(t.uniques) do
                    for i, col in ipairs(cols) do out[#out + 1] = { t = name, i = k, u = 0, s = i, c = col } end
                end
                for k, cols in pairs(t.indexes) do
                    for i, col in ipairs(cols) do out[#out + 1] = { t = name, i = k, u = 1, s = i, c = col } end
                end
                table.sort(out, function(a, b) return a.i == b.i and a.s < b.s or a.i < b.i end)
            elseif kind == "REFERENTIAL_CONSTRAINTS" then
                for k, fk in pairs(t.foreignKeys) do out[#out + 1] = { t = name, k = k, r = fk.refTable } end
            elseif kind == "TABLE_CONSTRAINTS" then
                for k in pairs(t.checks) do out[#out + 1] = { t = name, k = k } end
            end
        end
    end
    return out
end

---Udfører en sætning. method = "query" | "update". Kaster en fejl som oxmysql ville give.
function FakeSql:run(method, sql, params)
    self.log[#self.log + 1] = sql
    params = params or {}
    if self.failOn then
        local failure = self.failOn(sql, params)
        if failure then error(failure, 0) end
    end
    local coreName, corePrefix = self.core:match(sql)
    if coreName then
        local result = self.core:run(coreName, corePrefix, params)
        if method == "update" or method == "insert" then
            return type(result) == "number" and result or 0
        end
        if type(result) ~= "table" then return {} end
        if method == "single" then return result[1] end
        if method == "scalar" then
            local row = result[1]
            if not row then return nil end
            local _, v = next(row)
            return v
        end
        return result
    end
    local kind = sql:match("FROM information_schema%.(%u[%u_]+)")
    if kind then
        local store = self:store(prefixOf("", params) or "sx_unknown_")
        return rowsFor(store, params, kind)
    end
    local prefix = prefixOf(sql, params)
    local store = self:store(prefix or "sx_unknown_")
    local flat = sql:gsub("%s+", " ")
    if flat:find("^INSERT IGNORE INTO sx_[%w_]+schema_lock") then
        if store.lock then return 0 end
        store.lock = { owner = params[1], holder = params[2], expires = store.now + params[3] }
        return 1
    elseif flat:find("^SELECT owner, holder") then
        local l = store.lock
        if not l then return {} end
        return { { owner = l.owner, holder = l.holder, version = l.version, statement = l.statement,
            expires_at = l.expires, now_ms = store.now } }
    elseif flat:find("^UPDATE sx_[%w_]+schema_lock SET owner") then
        local l = store.lock
        if l and l.owner == params[4] and l.expires < store.now then
            store.lock = { owner = params[1], holder = params[2], expires = store.now + params[3] }
            return 1
        end
        return 0
    elseif flat:find("^UPDATE sx_[%w_]+schema_lock SET expires_at") then
        return store:renew(params[4], params[1], params[2], params[3]) and 1 or 0
    elseif flat:find("^DELETE FROM sx_[%w_]+schema_lock") then
        if store.lock and store.lock.owner == params[1] then store.lock = nil return 1 end
        return 0
    elseif flat:find("^SELECT version, name, checksum") then
        return store:applied()
    elseif flat:find("^INSERT INTO sx_[%w_]+schema_migrations") then
        store:register(params[1], params[2], params[3])
        return 1
    end
    store:exec(sql)
    return method == "update" and 0 or {}
end

---Exports som oxmysql 2.14.4 (query/update med callback(result, error) og isPromise).
function FakeSql:exports()
    local function wrap(method)
        return function(sql, params, cb, _, isPromise)
            local ok, result = pcall(self.run, self, method, sql, params)
            if ok then
                cb(result)
            elseif isPromise then
                cb(nil, "test was unable to execute a query!\n" .. tostring(result))
            end
        end
    end
    local function transaction(queries, _, cb)
        local snap = self.core:snapshot()
        for _, q in ipairs(queries) do
            local ok = pcall(self.run, self, "update", q[1], q[2])
            if not ok then
                self.core:restore(snap)
                cb(false)
                return
            end
        end
        cb(true)
    end
    return { query = wrap("query"), update = wrap("update"), single = wrap("single"), scalar = wrap("scalar"),
        insert = wrap("insert"), transaction = transaction, isReady = function() return self.ready end }
end

return FakeSql
