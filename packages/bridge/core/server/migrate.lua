-- Migrationsrunner (fase 1.2, migrationer.md, ADR-0037). Ét produkt ad gangen. sx-bifrost og sx-anpg har hver
-- sin migrationstabel og lås (præfiks), så de migrerer uafhængigt af hinanden.
--
-- Forløb:
--   1. Manifest og filer kontrolleres: rækkefølge, filnavne, SHA-256 og at hver sætning er tilladt og kan
--      køres igen (core/server/sqlparse). Intet køres, hvis en fil afvises.
--   2. Låsetabellen oprettes, og låsen tages (lease med udløb). En udløbet lås fra en afbrudt migration
--      overtages og meldes.
--   3. Migrationstabellen oprettes (sætningen fra migration 1), og dens struktur kontrolleres.
--   4. Kørte versioner sammenlignes med manifestet: ændret checksum, ukendt (nyere) version eller huller
--      stopper runneren, før noget ændres.
--   5. For hver manglende version:
--      a. Tabeller, migrationen opretter, og som allerede findes (fx oprettet manuelt), kontrolleres først.
--         Passer de ikke, stopper runneren uden at køre noget.
--      b. Sætningerne køres én ad gangen. `-- sx:only-if` springer en sætning over, når betingelsen ikke gælder.
--      c. Den samlede struktur kontrolleres mod information_schema. Først derefter registreres versionen.
--   6. Låsen frigives altid.
--
-- DDL i MySQL/MariaDB committer implicit og kan ikke rulles tilbage. Derfor skal hver sætning kunne køres igen
-- (IF NOT EXISTS, INSERT IGNORE eller et sx:only-if-direktiv), og en version registreres først, når strukturen
-- er kontrolleret. En afbrudt migration køres blot igen.
--
-- Meldinger sendes som locale-nøgler med parametre via `notify(level, key, params)`.

local Sql = require("packages.bridge.core.server.sqlparse")
local Check = require("packages.bridge.core.server.schemacheck")
local Sha256 = require("packages.bridge.core.server.sha256")
local Store = require("packages.bridge.core.server.migrate_store")

local Migrate = {}

local Failure = {}
Failure.__index = Failure

local function fail(key, params)
    error(setmetatable({ key = key, params = params or {} }, Failure), 0)
end

-- ----------------------------------------------------------------------------------------------------
-- 1. Manifest og filer
-- ----------------------------------------------------------------------------------------------------

---Indlæser og kontrollerer alle migrationer. Kaster en Failure ved fejl.
---@return table[] migrations { version, name, file, checksum, statements, plans }
local function prepare(opts)
    local manifest = opts.manifest
    if type(manifest) ~= "table" or type(manifest.migrations) ~= "table" then
        fail("migrate.manifest", { problem = "migrations = ?" })
    end
    if manifest.prefix ~= opts.prefix then
        fail("migrate.manifest", { problem = ("prefix %s ~= %s"):format(tostring(manifest.prefix), opts.prefix) })
    end
    local out = {}
    for i, m in ipairs(manifest.migrations) do
        if m.version ~= i then
            fail("migrate.manifest", { problem = ("version %s ~= %d"):format(tostring(m.version), i) })
        end
        if type(m.name) ~= "string" or not m.name:match("^[a-z0-9_]+$")
            or m.file ~= ("%04d_%s.sql"):format(i, m.name) then
            fail("migrate.manifest", { problem = ("file = %s"):format(tostring(m.file)) })
        end
        local text = opts.read(m.file)
        if not text then
            fail("migrate.file_missing", { file = m.file })
            return {}
        end
        local statements, err = Sql.split(text)
        if not statements then
            local e = err or {}
            fail("migrate.refused", { file = m.file, line = e.line, reason = "reason." .. tostring(e.code),
                detail = e.detail or "" })
            return {}
        end
        local entry = { version = i, name = m.name, file = m.file, checksum = Sha256.migration(text),
            statements = statements }
        for _, stmt in ipairs(statements) do
            local info, code, detail = Sql.check(stmt, opts.prefix)
            if not info then
                fail("migrate.refused", { file = m.file, line = stmt.line, reason = "reason." .. code,
                    detail = detail or "" })
            end
            stmt.info = info
        end
        out[i] = entry
    end
    if #out == 0 then fail("migrate.manifest", { problem = "migrations = {}" }) end
    local metaName = opts.prefix .. "schema_migrations"
    for _, stmt in ipairs(out[1].statements) do
        if stmt.info.verb == "create_table" and stmt.info.table == metaName then out.metaStatement = stmt end
    end
    if not out.metaStatement then fail("migrate.no_meta", { file = out[1].file, table = metaName }) end
    return out
end

-- ----------------------------------------------------------------------------------------------------
-- Hjælpere
-- ----------------------------------------------------------------------------------------------------

local function issues(opts, list)
    for _, e in ipairs(list) do
        opts.notify("error", "migrate.issue." .. e.code, { table = e.table, name = e.name or "",
            expected = tostring(e.expected or ""), got = tostring(e.got or "") })
    end
    return #list
end

local function warnings(opts, list)
    for _, w in ipairs(list) do
        opts.notify("warn", "migrate.warning." .. w.code, { table = w.table, name = w.name })
    end
end

local function guardHolds(store, d)
    local actual = store:inspect({ d.table })[d.table]
    local exists
    if d.cond:find("table$") then
        exists = actual ~= nil
    elseif d.cond:find("column$") then
        exists = actual ~= nil and actual.columns[d.name] ~= nil
    elseif d.cond:find("index$") then
        exists = actual ~= nil and (actual.uniques[d.name] ~= nil or actual.indexes[d.name] ~= nil)
    else
        exists = actual ~= nil and (actual.foreignKeys[d.name] ~= nil or actual.checks[d.name] ~= nil)
    end
    if d.cond:find("^missing") then return not exists end
    return exists
end

local function names(map)
    local out = {}
    for k in pairs(map) do out[#out + 1] = k end
    table.sort(out)
    return out
end

-- ----------------------------------------------------------------------------------------------------
-- 5. Én migration
-- ----------------------------------------------------------------------------------------------------

local function applyOne(opts, store, lock, m)
    local started = opts.clock()
    -- a. Eksisterende tabeller, som migrationen opretter, kontrolleres før kørsel.
    local creates = {}
    for _, stmt in ipairs(m.statements) do
        -- Migrationstabellen er allerede oprettet og kontrolleret af runneren (trin 3).
        if stmt.info.verb == "create_table" and stmt.info.table ~= opts.metaName then
            creates[stmt.info.table] = stmt.info.plan
        end
    end
    local before = store:inspect(names(creates))
    local existing = {}
    for tname in pairs(before) do existing[tname] = creates[tname] end
    local adopted = names(existing)
    if #adopted > 0 then
        local errs, warns = Check.compare(existing, before)
        if #errs > 0 then
            issues(opts, errs)
            fail("migrate.structure_before", { version = m.version, file = m.file, count = #errs })
        end
        warnings(opts, warns)
    end

    -- b. Sætningerne.
    local expected = {}
    for i, stmt in ipairs(m.statements) do
        if lock.lost then fail("migrate.lock_lost", {}) end
        if not store:renew(lock.owner, opts.leaseMs, m.version, i) then
            lock.lost = true
            fail("migrate.lock_lost", {})
        end
        lock.version, lock.statement = m.version, i
        local run = true
        for _, d in ipairs(stmt.directives) do
            if not guardHolds(store, d) then run = false end
        end
        if run then
            local ok, err = pcall(store.exec, store, stmt.sql)
            if not ok then
                fail("migrate.statement_failed", { version = m.version, file = m.file, statement = i,
                    line = stmt.line, error = tostring(err) })
            end
        else
            opts.notify("debug", "migrate.skipped", { file = m.file, statement = i, line = stmt.line })
        end
        if stmt.info.plan then expected[stmt.info.table] = Sql.merge(expected[stmt.info.table], stmt.info.plan) end
    end

    -- c. Strukturen efter kørsel.
    local after = store:inspect(names(expected))
    local errs, warns = Check.compare(expected, after)
    if #errs > 0 then
        issues(opts, errs)
        fail("migrate.structure_after", { version = m.version, file = m.file, count = #errs })
    end
    if #adopted == 0 then warnings(opts, warns) end
    if lock.lost then fail("migrate.lock_lost", {}) end
    store:register(m.version, m.name, m.checksum, math.max(0, opts.clock() - started))
    opts.notify("info", "migrate.applied", { version = m.version, name = m.name, ms = opts.clock() - started })
    if #adopted > 0 then
        opts.notify("info", "migrate.adopted", { version = m.version, count = #adopted })
    end
    return adopted
end

-- ----------------------------------------------------------------------------------------------------
-- Hele forløbet
-- ----------------------------------------------------------------------------------------------------

---Tager låsen. Returnerer en udløbet lås, der blev overtaget (meldes, når de kørte versioner er læst, F7).
local function acquire(opts, store, owner)
    local started = opts.clock()
    local announced = false
    while true do
        local r = store:acquire(owner, opts.holder, opts.leaseMs)
        if r.acquired then return r.stale end
        local waited = opts.clock() - started
        if waited >= opts.lockTimeoutMs then
            fail("migrate.lock_timeout", { holder = r.holder, seconds = opts.lockTimeoutMs // 1000 })
        end
        if not announced then
            opts.notify("info", "migrate.waiting_lock", { holder = r.holder, seconds = opts.lockTimeoutMs // 1000 })
            announced = true
        end
        opts.sleep(math.min(2000, math.max(250, (r.remainingMs or 2000) + 50)))
    end
end

-- F7: en udløbet lås meldes efter, hvad der faktisk skal ske. Kun en uregistreret version køres igen.
local function reportStale(opts, stale, registered)
    local version = tonumber(stale.version)
    local params = { holder = stale.holder, version = version or "-", statement = stale.statement or "-" }
    if version and version > 0 and version > registered then
        opts.notify("warn", "migrate.stale_lock", params)
    elseif version and version > 0 then
        opts.notify("warn", "migrate.stale_lock_done", params)
    else
        opts.notify("warn", "migrate.stale_lock_empty", params)
    end
end

local function run(opts, store, lock, migrations, progress)
    -- 3. Migrationstabellen og dens struktur.
    local meta = migrations.metaStatement
    store:exec(meta.sql)
    local metaName = meta.info.table
    local lockPlan = assert(Sql.classify(Store.lockDdl(opts.prefix), opts.prefix)).plan
    local metaErrs = Check.compare({ [metaName] = meta.info.plan, [store.lockTable] = lockPlan },
        store:inspect({ metaName, store.lockTable }))
    if #metaErrs > 0 then
        issues(opts, metaErrs)
        fail("migrate.meta_structure", { table = metaName })
    end

    -- 4. Kørte versioner.
    local applied = store:applied()
    progress.registered = applied[#applied] and applied[#applied].version or 0
    if progress.stale then reportStale(opts, progress.stale, progress.registered) end
    local latest = 0
    for i, row in ipairs(applied) do
        local m = migrations[row.version]
        if not m then
            fail("migrate.db_newer", { db = applied[#applied].version, resource = #migrations })
        end
        if row.version ~= i then fail("migrate.gap", { version = i }) end
        if row.checksum ~= m.checksum then
            fail("migrate.checksum", { version = row.version, file = m.file, file_checksum = m.checksum:sub(1, 12),
                db_checksum = tostring(row.checksum):sub(1, 12) })
        end
        if row.name ~= m.name then
            opts.notify("warn", "migrate.name", { version = row.version, db = row.name, file = m.name })
        end
        latest = row.version
    end

    -- 5. Manglende versioner.
    local summary = { from = latest, to = latest, applied = {}, adopted = {} }
    for v = latest + 1, #migrations do
        local adopted = applyOne(opts, store, lock, migrations[v])
        summary.applied[#summary.applied + 1] = v
        for _, t in ipairs(adopted) do summary.adopted[#summary.adopted + 1] = t end
        summary.to = v
    end
    return summary
end

---Kører produktets migrationer.
---@class SxMigrateOptions
---@field executor table?            core/server/sqlexec eller packages/test-kit/mysqlcli
---@field store table?               kun tests (falsk database)
---@field prefix string              fx "sx_bifrost_"
---@field manifest table             sql/migrations/manifest.lua
---@field read fun(file: string): (string?)
---@field holder string              vises for andre servere, der venter på låsen
---@field owner string               32 tegn, unik pr. kørsel
---@field leaseMs integer?           standard 60000
---@field lockTimeoutMs integer?     standard 90000
---@field heartbeatMs integer?       standard 15000
---@field sleep fun(ms: integer)
---@field clock fun(): integer
---@field spawn (fun(fn: function))?
---@field notify fun(level: string, key: string, params: table)
---@field metaName string?           sættes af runneren

---@param opts SxMigrateOptions
---@return boolean ok, table result  summary { from, to, applied, adopted, ms } eller fejl { key, params }
function Migrate.run(opts)
    opts.leaseMs = opts.leaseMs or 60000
    opts.lockTimeoutMs = opts.lockTimeoutMs or 90000
    opts.heartbeatMs = opts.heartbeatMs or 15000
    local started = opts.clock()
    opts.metaName = opts.prefix .. "schema_migrations"
    -- `opts.store` bruges kun af tests (falsk database). Ellers bygges Store på executoren.
    local store = opts.store or Store.new(opts.executor, opts.prefix)
    local lock = { owner = opts.owner, version = 0, statement = 0 }
    local held = false
    local progress = {}

    local ok, result = pcall(function()
        local migrations = prepare(opts)
        store:ensureLockTable()
        progress.stale = acquire(opts, store, opts.owner)
        held = true
        if opts.spawn then
            opts.spawn(function()
                while held do
                    opts.sleep(opts.heartbeatMs)
                    if held and not lock.lost then
                        local alive, renewed = pcall(store.renew, store, lock.owner, opts.leaseMs, lock.version,
                            lock.statement)
                        if alive and not renewed then lock.lost = true end
                    end
                end
            end)
        end
        return run(opts, store, lock, migrations, progress)
    end)

    if held then
        held = false
        local released, err = pcall(store.release, store, opts.owner)
        if not released then opts.notify("warn", "migrate.release_failed", { error = tostring(err) }) end
    end

    if ok then
        result.ms = opts.clock() - started
        return true, result
    end
    -- F6: den registrerede version vises i statusrapporten, også når runneren stopper.
    if getmetatable(result) == Failure then
        result.registered = progress.registered
        return false, result
    end
    return false, { key = "migrate.db_error", params = { error = tostring(result) }, registered = progress.registered }
end

return Migrate
