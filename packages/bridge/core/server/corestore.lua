-- Kernens SQL samlet ét sted (ADR-0048): idempotens, revisionsspor, outbox, inbox, driftstilstand,
-- OPSLAG-sessioner ved genstart og oprydning. Bruger databaseadapteren (fase 1.3) og kun parametre.
--
-- Forventede konflikter giver aldrig en fejlet sætning eller transaktion (fase 1.5):
--   * "Indsæt, hvis den ikke findes" er INSERT … SELECT … WHERE NOT EXISTS. En dublet giver 0 rækker,
--     ingen fejl, og oxmysql logger intet. INSERT IGNORE bruges ikke, fordi det også gør reelle fejl
--     (for lang tekst, NULL, fremmednøgle) til advarsler og dermed skjuler dem.
--   * En overtagelse (claim) er en UPDATE med den forventede tilstand i WHERE, der altid ændrer rækken,
--     når den matcher. 0 rækker betyder, at en anden kom først. Det giver samme svar med og uden
--     oxmysqls FOUND_ROWS.
-- Alle andre fejl (forbindelse, timeout, constraint, ægte kapløb) returneres uændret som SxResult-fejl.

local Result = require("packages.bridge.core.server.result")

local Store = {}

-- {p} erstattes af tabelpræfikset (fx sx_bifrost_). Teksterne er faste, så testværktøjet kan genkende dem.
Store.SQL = {
    idemGet = "SELECT action, response FROM {p}idempotency WHERE char_id = ? AND req_id = ? AND expires_at > ?",
    idemInsert = "INSERT INTO {p}idempotency (char_id, req_id, action, response, created_at, expires_at) "
        .. "VALUES (?, ?, ?, ?, ?, ?)",
    idemCleanup = "DELETE FROM {p}idempotency WHERE expires_at <= ? LIMIT ?",

    auditInsert = "INSERT INTO {p}audit (at, actor_type, actor_char_id, actor_resource, action, object_type, "
        .. "object_id, vehicle_uid, data) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
    auditCleanup = "DELETE FROM {p}audit WHERE at < ? LIMIT ?",

    outboxInsert = "INSERT INTO {p}outbox (id, adapter, aggregate_type, aggregate_id, aggregate_version, msg_type, "
        .. "payload, status, attempts, next_attempt_at, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, 'pending', 0, ?, ?)",
    outboxDue = "SELECT id, adapter, aggregate_type, aggregate_id, aggregate_version, msg_type, payload, status, "
        .. "attempts, created_at FROM {p}outbox WHERE adapter = ? AND status IN ('pending', 'failed') "
        .. "AND next_attempt_at <= ? ORDER BY next_attempt_at, id LIMIT ?",
    outboxClaim = "UPDATE {p}outbox SET status = 'sending', attempts = attempts + 1 "
        .. "WHERE id = ? AND status = ? AND attempts = ?",
    outboxSent = "UPDATE {p}outbox SET status = 'sent', sent_at = ?, last_error = NULL "
        .. "WHERE id = ? AND status = 'sending'",
    outboxRetry = "UPDATE {p}outbox SET status = ?, next_attempt_at = ?, last_error = ? "
        .. "WHERE id = ? AND status = 'sending'",
    outboxExpire = "UPDATE {p}outbox SET status = 'expired', last_error = 'ttl' "
        .. "WHERE id = ? AND status = ? AND attempts = ?",
    outboxRecover = "UPDATE {p}outbox SET status = 'failed', next_attempt_at = ?, last_error = 'restart' "
        .. "WHERE status = 'sending'",
    -- Fase 1.9b: kun leverede og administrativt kasserede beskeder slettes. dead og expired bevares, til de håndteres.
    outboxCleanup = "DELETE FROM {p}outbox WHERE ((status = 'sent' AND created_at < ?) "
        .. "OR (status = 'discarded' AND handled_at < ?)) LIMIT ?",
    outboxCount = "SELECT status, COUNT(*) AS n FROM {p}outbox GROUP BY status",
    outboxSummary = "SELECT adapter, status, COUNT(*) AS n, MIN(created_at) AS oldest FROM {p}outbox "
        .. "WHERE status NOT IN ('sent', 'discarded') GROUP BY adapter, status",
    outboxList = "SELECT id, adapter, msg_type, status, attempts, created_at, last_error FROM {p}outbox "
        .. "WHERE status NOT IN ('sent', 'discarded') ORDER BY created_at, id LIMIT ?",
    outboxAdminRetry = "UPDATE {p}outbox SET status = 'failed', attempts = 0, next_attempt_at = ?, "
        .. "last_error = 'admin_retry', handled_at = ?, handled_by = ? "
        .. "WHERE id = ? AND status IN ('pending', 'failed', 'dead') AND created_at > ?",
    outboxAdminRetryAdapter = "UPDATE {p}outbox SET status = 'failed', attempts = 0, next_attempt_at = ?, "
        .. "last_error = 'admin_retry', handled_at = ?, handled_by = ? "
        .. "WHERE adapter = ? AND status IN ('pending', 'failed', 'dead') AND created_at > ?",
    outboxDiscard = "UPDATE {p}outbox SET status = 'discarded', handled_at = ?, handled_by = ? "
        .. "WHERE id = ? AND status IN ('pending', 'failed', 'dead', 'expired')",
    outboxDiscardAdapter = "UPDATE {p}outbox SET status = 'discarded', handled_at = ?, handled_by = ? "
        .. "WHERE adapter = ? AND status IN ('pending', 'failed', 'dead', 'expired')",

    inboxClaim = "INSERT INTO {p}inbox (adapter, msg_id, msg_type, ext_ref, seq, status, received_at) "
        .. "SELECT ?, ?, ?, ?, ?, 'received', ? FROM DUAL "
        .. "WHERE NOT EXISTS (SELECT 1 FROM {p}inbox WHERE adapter = ? AND msg_id = ?)",
    inboxGet = "SELECT status, result, error_code FROM {p}inbox WHERE adapter = ? AND msg_id = ?",
    inboxRetry = "UPDATE {p}inbox SET status = 'received', error_code = NULL, received_at = ? "
        .. "WHERE adapter = ? AND msg_id = ? AND status = 'failed'",
    inboxDone = "UPDATE {p}inbox SET status = ?, result = ?, processed_at = ? "
        .. "WHERE adapter = ? AND msg_id = ? AND status = 'received'",
    inboxFailed = "UPDATE {p}inbox SET status = 'failed', error_code = ?, processed_at = ? "
        .. "WHERE adapter = ? AND msg_id = ? AND status = 'received'",
    inboxCleanup = "DELETE FROM {p}inbox WHERE status IN ('processed', 'ignored', 'failed') "
        .. "AND received_at < ? LIMIT ?",

    stateGet = "SELECT data, updated_at FROM {p}state WHERE name = ?",
    stateSet = "INSERT INTO {p}state (name, data, updated_at) VALUES (?, ?, ?) "
        .. "ON DUPLICATE KEY UPDATE data = ?, updated_at = ?",

    -- Køretøjer med permanent identitet (ADR-0013, ADR-0049). Pladen er kun sidst sete værdi.
    vehicleGet = "SELECT vehicle_uid, registry_adapter, registry_key, model, plate, installed, settings, version, "
        .. "retired_at FROM {p}vehicles WHERE vehicle_uid = ?",
    vehicleByKey = "SELECT vehicle_uid, registry_adapter, registry_key, model, plate, installed, settings, version, "
        .. "retired_at FROM {p}vehicles WHERE registry_adapter = ? AND registry_key = ?",
    vehicleInsert = "INSERT INTO {p}vehicles (vehicle_uid, registry_adapter, registry_key, model, plate, installed, "
        .. "version, created_at, updated_at) VALUES (?, ?, ?, ?, ?, 1, 0, ?, ?)",
    bindingInsert = "INSERT INTO {p}vehicle_bindings (vehicle_uid, method, registry_adapter, registry_key, actor, "
        .. "created_at) VALUES (?, ?, ?, ?, ?, ?)",
    -- Fase 1.8: en manglende plade (NULL) bevarer den kendte. Pladen indgår ikke i nogen unik nøgle.
    vehicleSeen = "UPDATE {p}vehicles SET plate = COALESCE(?, plate), updated_at = ? WHERE vehicle_uid = ?",
    vehicleSettings = "UPDATE {p}vehicles SET settings = ?, version = version + 1, updated_at = ? "
        .. "WHERE vehicle_uid = ? AND version = ?",
    vehicleInstalled = "UPDATE {p}vehicles SET installed = ?, version = version + 1, updated_at = ? "
        .. "WHERE vehicle_uid = ? AND installed <> ?",

    -- Patruljer (ADR-0014, ADR-0036, fase 1.7). Serverens hukommelse er ejeren under kørsel (én kø for alle
    -- patruljer). Rækkerne skrives i samme transaktion som revisionssporet, før ændringen gælder.
    unitInsert = "INSERT INTO {p}units (unit_id, source, ext_adapter, ext_ref, callsign, radio_id, unit_type, "
        .. "status, state, checkin_location, created_by, created_at, updated_at, version) "
        .. "VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?, ?, ?, 0)",
    unitSave = "UPDATE {p}units SET callsign = ?, radio_id = ?, unit_type = ?, status = ?, state = ?, "
        .. "suspended_at = ?, closed_at = ?, close_reason = ?, updated_at = ?, version = version + 1 "
        .. "WHERE unit_id = ?",
    unitsOpen = "SELECT unit_id, source, ext_adapter, ext_ref, callsign, radio_id, unit_type, status, state, "
        .. "checkin_location, created_by, created_at, suspended_at, version FROM {p}units "
        .. "WHERE state <> 'closed' ORDER BY created_at, unit_id",
    memberInsert = "INSERT INTO {p}unit_members (unit_id, char_id, member_role, state, joined_at) "
        .. "VALUES (?, ?, ?, 'active', ?)",
    memberSave = "UPDATE {p}unit_members SET member_role = ?, state = ?, disconnected_at = ?, left_at = ?, "
        .. "left_reason = ? WHERE unit_id = ? AND char_id = ? AND state <> 'left'",
    membersOpen = "SELECT unit_id, char_id, member_role, state, joined_at, disconnected_at FROM {p}unit_members "
        .. "WHERE state <> 'left' ORDER BY joined_at, id",
    unitVehicleLink = "INSERT INTO {p}unit_vehicles (vehicle_uid, unit_id, linked_at, linked_by) "
        .. "VALUES (?, ?, ?, ?)",
    unitVehicleUnlink = "DELETE FROM {p}unit_vehicles WHERE unit_id = ?",
    unitVehiclesAll = "SELECT vehicle_uid, unit_id FROM {p}unit_vehicles",

    -- ADR-0041 punkt 8: genstart afslutter alle aktive OPSLAG-sessioner. Rækkefølgen følger fremmednøglen.
    sessionsActive = "SELECT COUNT(*) FROM {p}lookup_sessions WHERE state = 'active'",
    sessionsClearActive = "DELETE FROM {p}lookup_active",
    sessionsEndRestart = "UPDATE {p}lookup_sessions SET state = 'ended', ended_at = ?, end_reason = 'restart' "
        .. "WHERE state = 'active'",
}

---Gengiver SQL-teksterne for et præfiks.
---@param prefix string
---@return table<string, string>
function Store.render(prefix)
    assert(type(prefix) == "string" and prefix:match("^[%w_]+$"), "ugyldigt tabelpræfiks")
    local out = {}
    for name, sql in pairs(Store.SQL) do out[name] = (sql:gsub("{p}", prefix)) end
    return out
end

local BATCH = 500

-- opts: db: SxDatabaseAdapter, prefix: string, encode: fun(v: any): string, decode: fun(s: string): any
---@param opts table
function Store.new(opts)
    local db, sql = opts.db, Store.render(opts.prefix)
    local s = { prefix = opts.prefix, sql = sql }

    local function decode(text)
        if type(text) ~= "string" then return text end
        local ok, value = pcall(opts.decode, text)
        if ok then return value end
        return nil
    end

    ---En sætning til Transaction.
    ---@return SxSqlStatement
    local function stmt(name, ...)
        return { sql[name], table.pack(...) }
    end
    s.stmt = stmt

    function s.transaction(statements)
        return db.Transaction(statements)
    end

    -- Idempotens ------------------------------------------------------------------------------------
    function s.idemGet(charId, reqId, now)
        local r = db.Single(sql.idemGet, { charId, reqId, now })
        if not r.ok or r.data == nil then return r end
        return Result.ok({ action = r.data.action, response = decode(r.data.response) }, r.source)
    end

    function s.idemInsert(charId, reqId, action, response, now, ttlMs)
        return stmt("idemInsert", charId, reqId, action, opts.encode(response), now, now + ttlMs)
    end

    -- Revisionsspor ---------------------------------------------------------------------------------
    ---@param e { at: integer, actorType: string, charId: string?, resource: string?, action: string,
    ---  objectType: string?, objectId: string?, vehicleUid: string?, data: table? }
    function s.auditInsert(e)
        return stmt("auditInsert", e.at, e.actorType, e.charId, e.resource, e.action, e.objectType, e.objectId,
            e.vehicleUid, e.data ~= nil and opts.encode(e.data) or nil)
    end

    function s.auditWrite(e)
        local st = s.auditInsert(e)
        return db.Insert(st[1], st[2])
    end

    -- Outbox ----------------------------------------------------------------------------------------
    function s.outboxInsert(m, now)
        return stmt("outboxInsert", m.id, m.adapter, m.aggregateType, m.aggregateId, m.aggregateVersion or 0,
            m.msgType, opts.encode(m.payload or {}), m.notBefore or now, now)
    end

    function s.outboxDue(adapter, now, limit)
        local r = db.Query(sql.outboxDue, { adapter, now, limit })
        if not r.ok then return r end
        for _, row in ipairs(r.data) do
            row.payload = decode(row.payload)
            row.attempts = tonumber(row.attempts) or 0
            row.created_at = tonumber(row.created_at) or 0
        end
        return r
    end

    ---Overtager en besked. data = true, hvis denne server fik den.
    function s.outboxClaim(id, status, attempts)
        local r = db.Update(sql.outboxClaim, { id, status, attempts })
        if not r.ok then return r end
        return Result.ok(r.data == 1, r.source)
    end

    function s.outboxSent(id, now)
        return db.Update(sql.outboxSent, { now, id })
    end

    function s.outboxRetry(id, status, nextAt, errorText)
        return db.Update(sql.outboxRetry, { status, nextAt, errorText, id })
    end

    function s.outboxExpire(id, status, attempts)
        local r = db.Update(sql.outboxExpire, { id, status, attempts })
        if not r.ok then return r end
        return Result.ok(r.data == 1, r.source)
    end

    function s.outboxRecover(now)
        return db.Update(sql.outboxRecover, { now })
    end

    ---Fase 1.9b: ikke-afsluttede beskeder pr. adapter og status (til status, advarsler og kommandoen).
    function s.outboxSummary()
        local r = db.Query(sql.outboxSummary)
        if not r.ok then return r end
        local rows = {}
        for _, row in ipairs(r.data or {}) do
            rows[#rows + 1] = { adapter = row.adapter, status = row.status, n = tonumber(row.n) or 0,
                oldest = tonumber(row.oldest) }
        end
        return Result.ok(rows, r.source)
    end

    function s.outboxList(limit)
        return db.Query(sql.outboxList, { limit or 20 })
    end

    ---Administrativt nyt forsøg (dead, failed eller pending). Beskeder ældre end notOlderThan (TTL) er forældede
    ---og kan kun kasseres (reglen for forældede hændelser bevares). data = antal rækker.
    function s.outboxAdminRetry(target, byAdapter, now, actor, notOlderThan)
        return db.Update(sql[byAdapter and "outboxAdminRetryAdapter" or "outboxAdminRetry"],
            { now, now, actor, target, notOlderThan })
    end

    ---Administrativ kassering. data = antal rækker.
    function s.outboxDiscard(target, byAdapter, now, actor)
        return db.Update(sql[byAdapter and "outboxDiscardAdapter" or "outboxDiscard"], { now, actor, target })
    end

    function s.outboxCount()
        local r = db.Query(sql.outboxCount)
        if not r.ok then return r end
        local out = {}
        for _, row in ipairs(r.data) do out[row.status] = tonumber(row.n) or 0 end
        return Result.ok(out, r.source)
    end

    -- Inbox -----------------------------------------------------------------------------------------
    ---Registrerer en indgående besked. data = true, hvis den er ny (denne server behandler den).
    function s.inboxClaim(m, now)
        local r = db.Update(sql.inboxClaim, table.pack(m.adapter, m.msgId, m.msgType, m.extRef, m.seq, now,
            m.adapter, m.msgId))
        if not r.ok then return r end
        return Result.ok(r.data == 1, r.source)
    end

    function s.inboxGet(adapter, msgId)
        local r = db.Single(sql.inboxGet, { adapter, msgId })
        if not r.ok or r.data == nil then return r end
        return Result.ok({ status = r.data.status, result = decode(r.data.result), errorCode = r.data.error_code },
            r.source)
    end

    function s.inboxRetry(adapter, msgId, now)
        local r = db.Update(sql.inboxRetry, { now, adapter, msgId })
        if not r.ok then return r end
        return Result.ok(r.data == 1, r.source)
    end

    function s.inboxDone(adapter, msgId, status, result, now)
        return stmt("inboxDone", status, result ~= nil and opts.encode(result) or nil, now, adapter, msgId)
    end

    function s.inboxFailed(adapter, msgId, code, now)
        return db.Update(sql.inboxFailed, { code, now, adapter, msgId })
    end

    -- Driftstilstand --------------------------------------------------------------------------------
    function s.stateGet(name)
        local r = db.Single(sql.stateGet, { name })
        if not r.ok or r.data == nil then return r end
        return Result.ok({ data = decode(r.data.data), updatedAt = tonumber(r.data.updated_at) }, r.source)
    end

    function s.stateSet(name, data, now)
        local text = opts.encode(data)
        return db.Update(sql.stateSet, { name, text, now, text, now })
    end

    -- Køretøjer -------------------------------------------------------------------------------------
    local function vehicleRow(row)
        if not row then return nil end
        return { vehicleUid = row.vehicle_uid, registryAdapter = row.registry_adapter, registryKey = row.registry_key,
            model = row.model, plate = row.plate, installed = tonumber(row.installed) == 1 or row.installed == true,
            settings = decode(row.settings) or {}, version = tonumber(row.version) or 0,
            retired = row.retired_at ~= nil }
    end

    function s.vehicleGet(uid)
        local r = db.Single(sql.vehicleGet, { uid })
        if not r.ok then return r end
        return Result.ok(vehicleRow(r.data), r.source)
    end

    function s.vehicleByKey(adapter, key)
        local r = db.Single(sql.vehicleByKey, { adapter, key })
        if not r.ok then return r end
        return Result.ok(vehicleRow(r.data), r.source)
    end

    ---Opretter et køretøj med permanent identitet og dets binding i én transaktion.
    ---method: "registry" (unik registernøgle) eller "explicit" (API eller administrativ registrering).
    function s.vehicleCreate(v, now)
        return db.Transaction({
            stmt("vehicleInsert", v.vehicleUid, v.registryAdapter, v.registryKey, v.model, v.plate, now, now),
            stmt("bindingInsert", v.vehicleUid, v.method, v.registryAdapter, v.registryKey, v.actor, now),
        })
    end

    function s.vehicleSeen(uid, plate, now)
        return db.Update(sql.vehicleSeen, table.pack(plate, now, uid))
    end

    ---Gemmer indstillingerne med optimistisk låsning. data = true, hvis versionen passede.
    function s.vehicleSettings(uid, settings, version, now)
        local r = db.Update(sql.vehicleSettings, { opts.encode(settings), now, uid, version })
        if not r.ok then return r end
        return Result.ok(r.data == 1, r.source)
    end

    function s.vehicleInstalled(uid, installed, now)
        local v = installed and 1 or 0
        local r = db.Update(sql.vehicleInstalled, { v, now, uid, v })
        if not r.ok then return r end
        return Result.ok(r.data == 1, r.source)
    end

    -- Patruljer -------------------------------------------------------------------------------------
    -- u: { unitId, source, extAdapter?, extRef?, callsign?, radioId?, type?, status, checkinLocation?, createdBy? }
    function s.unitInsert(u, now)
        return stmt("unitInsert", u.unitId, u.source, u.extAdapter, u.extRef, u.callsign, u.radioId, u.type,
            u.status, u.checkinLocation, u.createdBy, now, now)
    end

    -- u: { unitId, callsign?, radioId?, type?, status, state, suspendedAt?, closedAt?, closeReason? }
    function s.unitSave(u, now)
        return stmt("unitSave", u.callsign, u.radioId, u.type, u.status, u.state, u.suspendedAt, u.closedAt,
            u.closeReason, now, u.unitId)
    end

    function s.memberInsert(unitId, charId, role, now)
        return stmt("memberInsert", unitId, charId, role, now)
    end

    -- m: { role, state, disconnectedAt?, leftAt?, leftReason? }
    function s.memberSave(unitId, charId, m)
        return stmt("memberSave", m.role, m.state, m.disconnectedAt, m.leftAt, m.leftReason, unitId, charId)
    end

    function s.unitVehicleLink(vehicleUid, unitId, now, by)
        return stmt("unitVehicleLink", vehicleUid, unitId, now, by)
    end

    function s.unitVehicleUnlink(unitId)
        return stmt("unitVehicleUnlink", unitId)
    end

    ---Åbne patruljer med medlemmer og køretøjer (ved start). data = { units, members, vehicles }.
    function s.unitsLoad()
        local units = db.Query(sql.unitsOpen)
        if not units.ok then return units end
        local members = db.Query(sql.membersOpen)
        if not members.ok then return members end
        local vehicles = db.Query(sql.unitVehiclesAll)
        if not vehicles.ok then return vehicles end
        local out = { units = {}, members = {}, vehicles = {} }
        for _, r in ipairs(units.data) do
            out.units[#out.units + 1] = { unitId = r.unit_id, source = r.source, extAdapter = r.ext_adapter,
                extRef = r.ext_ref, callsign = r.callsign, radioId = r.radio_id, type = r.unit_type,
                status = r.status, state = r.state, checkinLocation = r.checkin_location, createdBy = r.created_by,
                createdAt = tonumber(r.created_at), suspendedAt = tonumber(r.suspended_at),
                version = tonumber(r.version) or 0 }
        end
        for _, r in ipairs(members.data) do
            out.members[#out.members + 1] = { unitId = r.unit_id, charId = r.char_id, role = r.member_role,
                state = r.state, joinedAt = tonumber(r.joined_at), disconnectedAt = tonumber(r.disconnected_at) }
        end
        for _, r in ipairs(vehicles.data) do
            out.vehicles[#out.vehicles + 1] = { vehicleUid = r.vehicle_uid, unitId = r.unit_id }
        end
        return Result.ok(out, units.source)
    end

    -- Genstart --------------------------------------------------------------------------------------
    ---Afslutter alle aktive OPSLAG-sessioner med årsagen restart i én transaktion. data = antal sessioner.
    function s.endSessionsOnRestart(now)
        local count = db.Scalar(sql.sessionsActive)
        if not count.ok then return count end
        local n = tonumber(count.data) or 0
        if n == 0 then return Result.ok(0, count.source) end
        local r = db.Transaction({ stmt("sessionsClearActive"), stmt("sessionsEndRestart", now) })
        if not r.ok then return r end
        return Result.ok(n, r.source)
    end

    -- Oprydning -------------------------------------------------------------------------------------
    ---Sletter højst én batch. data = antal slettede rækker.
    ---@param what "idempotency"|"audit"|"outbox"|"inbox"
    function s.cleanup(what, before, limit)
        local name = ({ idempotency = "idemCleanup", audit = "auditCleanup", outbox = "outboxCleanup",
            inbox = "inboxCleanup" })[what]
        if what == "outbox" then return db.Update(sql[name], { before, before, limit or BATCH }) end
        return db.Update(sql[name], { before, limit or BATCH })
    end

    return s
end

return Store
