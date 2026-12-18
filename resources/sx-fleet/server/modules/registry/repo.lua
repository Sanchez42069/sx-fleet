-- SQL for registret og historikken (F1). Al SQL ligger her og kun her (arkitektur: repo-laget).
-- Teksterne er faste, så testværktøjet kan genkende dem (tools/tests/build/fleet_fakedb.lua).
-- Kun sx-fleets egne tabeller (databasevagten kontrollerer hver sætning).

local Result = require("packages.bridge.core.server.result")

local Repo = {}

local COLUMNS = "vehicle_uid, vin, unit, category, model, plate, station, space, availability, physical, "
    .. "issue_state, vehicle_condition, condition_version, condition_at, last_position, version, created_at, "
    .. "updated_at, archived_at, odometer_m, service_due_m, equipment_at, car_state, cab_station, cab_hook, "
    .. "funding_account, radio_id"

Repo.SQL = {
    seriesEnsure = "INSERT INTO sx_fleet_series (series_key, next_value, updated_at) VALUES (?, 1, ?) "
        .. "ON DUPLICATE KEY UPDATE series_key = series_key",
    seriesGet = "SELECT next_value FROM sx_fleet_series WHERE series_key = ?",
    seriesBump = "UPDATE sx_fleet_series SET next_value = ?, updated_at = ? WHERE series_key = ? AND next_value = ?",
    -- Ønske 49: gamle vognnumre i det nuværende format (sx-fleet:vehicle renumber).
    allUnits = "SELECT vehicle_uid, unit FROM sx_fleet_register",
    renumber = "UPDATE sx_fleet_register SET unit = ?, version = version + 1, updated_at = ? "
        .. "WHERE vehicle_uid = ? AND unit = ?",
    seriesRaise = "INSERT INTO sx_fleet_series (series_key, next_value, updated_at) VALUES (?, ?, ?) "
        .. "ON DUPLICATE KEY UPDATE next_value = GREATEST(next_value, VALUES(next_value)), "
        .. "updated_at = VALUES(updated_at)",
    plateInUse = "SELECT COUNT(*) FROM sx_fleet_register WHERE plate = ? AND archived_at IS NULL",
    plateEver = "SELECT COUNT(*) FROM sx_fleet_register WHERE plate = ?",
    spaceInUse = "SELECT COUNT(*) FROM sx_fleet_register WHERE home_key = ?",
    insert = "INSERT INTO sx_fleet_register (vehicle_uid, vin, unit, category, model, plate, station, space, "
        .. "created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    listActive = "SELECT " .. COLUMNS .. " FROM sx_fleet_register WHERE archived_at IS NULL",
    get = "SELECT " .. COLUMNS .. " FROM sx_fleet_register WHERE vehicle_uid = ?",
    saveCondition = "UPDATE sx_fleet_register SET vehicle_condition = ?, condition_version = condition_version + 1, "
        .. "condition_at = ?, updated_at = ? WHERE vehicle_uid = ?",
    setIssueState = "UPDATE sx_fleet_register SET issue_state = ?, version = version + 1, updated_at = ? "
        .. "WHERE vehicle_uid = ?",
    saveTrip = "UPDATE sx_fleet_register SET odometer_m = ?, last_position = ?, updated_at = ? WHERE vehicle_uid = ?",
    issuesActive = "SELECT issue_id, chain_id, vehicle_uid, char_id, holder_name, issued_at, odometer_start_m "
        .. "FROM sx_fleet_issues WHERE state = 'active'",
    -- Nøgleloggen på skabets låge: dagens udleveringer, ældste først.
    issuesSince = "SELECT issue_id, vehicle_uid, holder_name, issued_at, ended_at, state FROM sx_fleet_issues "
        .. "WHERE issued_at >= ? ORDER BY issued_at LIMIT 500",
    issueInsert = "INSERT INTO sx_fleet_issues (issue_id, chain_id, previous_issue_id, vehicle_uid, char_id, "
        .. "holder_name, issued_by, issued_at, odometer_start_m, fuel_start) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    issueEnd = "UPDATE sx_fleet_issues SET state = ?, ended_at = ?, ended_by = ?, ended_reason = ?, "
        .. "odometer_end_m = ?, fuel_end = ? WHERE issue_id = ? AND state = 'active'",
    grantsActive = "SELECT grant_id, vehicle_uid, char_id, kind, source_id, expires_at FROM sx_fleet_access_grants "
        .. "WHERE revoked_at IS NULL",
    grantInsert = "INSERT INTO sx_fleet_access_grants (grant_id, vehicle_uid, char_id, kind, source_id, reason, "
        .. "granted_by, granted_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
    grantRevokeSource = "UPDATE sx_fleet_access_grants SET revoked_at = ?, revoked_by = ?, revoked_reason = ? "
        .. "WHERE source_id = ? AND revoked_at IS NULL",
    setPhysical = "UPDATE sx_fleet_register SET physical = ?, updated_at = ? WHERE vehicle_uid = ?",
    setAvailability = "UPDATE sx_fleet_register SET availability = ?, version = version + 1, updated_at = ? "
        .. "WHERE vehicle_uid = ?",
    setServiceDue = "UPDATE sx_fleet_register SET service_due_m = ?, updated_at = ? WHERE vehicle_uid = ?",
    faultInsert = "INSERT INTO sx_fleet_faults (fault_id, vehicle_uid, issue_id, kind, text, reported_by, "
        .. "reporter_name, reported_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
    faultsOpen = "SELECT fault_id, vehicle_uid, kind, text, reporter_name, reported_at FROM sx_fleet_faults "
        .. "WHERE cleared_at IS NULL",
    faultsClear = "UPDATE sx_fleet_faults SET cleared_at = ?, cleared_by = ? WHERE vehicle_uid = ? "
        .. "AND cleared_at IS NULL",
    workordersOpen = "SELECT workorder_id, vehicle_uid, state, profile, tow_id, reason, estimate, opened_name, "
        .. "opened_at, repaired_name FROM sx_fleet_workorders WHERE state <> 'released'",
    workorderInsert = "INSERT INTO sx_fleet_workorders (workorder_id, vehicle_uid, state, profile, tow_id, reason, "
        .. "estimate, odometer_m, condition_before, opened_by, opened_name, opened_at) "
        .. "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    workorderRepaired = "UPDATE sx_fleet_workorders SET state = 'repaired', repaired_by = ?, repaired_name = ?, "
        .. "repaired_at = ? WHERE workorder_id = ? AND state = 'open'",
    workorderReleased = "UPDATE sx_fleet_workorders SET state = 'released', released_by = ?, released_name = ?, "
        .. "released_at = ? WHERE workorder_id = ? AND state = 'repaired'",
    towInsert = "INSERT INTO sx_fleet_tows (tow_id, vehicle_uid, issue_id, reason, from_position, fee, towed_by, "
        .. "towed_name, towed_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
    equipmentAll = "SELECT vehicle_uid, item, compat, is_required, installed, func_state, fault_text "
        .. "FROM sx_fleet_equipment",
    equipmentOf = "SELECT vehicle_uid, item, compat, is_required, installed, func_state, fault_text "
        .. "FROM sx_fleet_equipment WHERE vehicle_uid = ?",
    equipmentInsert = "INSERT INTO sx_fleet_equipment (vehicle_uid, item, compat, is_required, installed, "
        .. "updated_at) VALUES (?, ?, ?, ?, ?, ?)",
    equipmentSet = "UPDATE sx_fleet_equipment SET installed = ?, func_state = ?, fault_text = ?, updated_at = ? "
        .. "WHERE vehicle_uid = ? AND item = ?",
    kitAll = "SELECT vehicle_uid, item, standard_qty, quantity, damaged, counted_name, counted_at FROM sx_fleet_kit",
    kitOf = "SELECT vehicle_uid, item, standard_qty, quantity, damaged, counted_name, counted_at FROM sx_fleet_kit "
        .. "WHERE vehicle_uid = ?",
    kitInsert = "INSERT INTO sx_fleet_kit (vehicle_uid, item, standard_qty, quantity, updated_at) "
        .. "VALUES (?, ?, ?, ?, ?)",
    kitSet = "UPDATE sx_fleet_kit SET quantity = ?, damaged = ?, counted_name = ?, counted_at = ?, updated_at = ? "
        .. "WHERE vehicle_uid = ? AND item = ?",
    -- Nøgleskab og automatisk parkering (F5b).
    setPlace = "UPDATE sx_fleet_register SET car_state = ?, station = ?, space = ?, last_position = ?, "
        .. "version = version + 1, updated_at = ? WHERE vehicle_uid = ?",
    setKey = "UPDATE sx_fleet_register SET cab_station = ?, cab_hook = ?, updated_at = ? WHERE vehicle_uid = ?",
    setEquipmentAt = "UPDATE sx_fleet_register SET equipment_at = ?, updated_at = ? WHERE vehicle_uid = ?",
    history = "INSERT INTO sx_fleet_history (id, operation_id, at, event_type, subject_type, subject_id, "
        .. "actor_type, actor_char_id, actor_name, data) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    -- Organisatorisk tilknytning (F11).
    orgMembers = "SELECT char_id, name, level, target, assigned_by, updated_at FROM sx_fleet_org_members",
    orgMemberSave = "INSERT INTO sx_fleet_org_members (char_id, name, level, target, assigned_by, updated_at) "
        .. "VALUES (?, ?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE name = VALUES(name), level = VALUES(level), "
        .. "target = VALUES(target), assigned_by = VALUES(assigned_by), updated_at = VALUES(updated_at)",
    orgMemberRemove = "DELETE FROM sx_fleet_org_members WHERE char_id = ?",
    -- Portalens samlede historik (F11): de seneste hændelser, nyeste først.
    historyRecent = "SELECT id, at, event_type, subject_type, subject_id, actor_name, data FROM sx_fleet_history "
        .. "ORDER BY at DESC LIMIT 300",
    historyBefore = "SELECT id, at, event_type, subject_type, subject_id, actor_name, data FROM sx_fleet_history "
        .. "WHERE at < ? ORDER BY at DESC LIMIT 300",
    -- Garage Creator (F5c): stationer i databasen.
    stationSetups = "SELECT station_id, setup, deleted, version FROM sx_fleet_station_setups",
    stationSetupSave = "INSERT INTO sx_fleet_station_setups (station_id, setup, deleted, version, updated_by, "
        .. "updated_name, updated_at) VALUES (?, ?, ?, 1, ?, ?, ?) ON DUPLICATE KEY UPDATE setup = VALUES(setup), "
        .. "deleted = VALUES(deleted), version = version + 1, updated_by = VALUES(updated_by), "
        .. "updated_name = VALUES(updated_name), updated_at = VALUES(updated_at)",
    -- Økonomi (F6).
    accountsAll = "SELECT account_id, level, label, parent_id, source, society, balance, reserved, active, version "
        .. "FROM sx_fleet_accounts",
    accountSave = "INSERT INTO sx_fleet_accounts (account_id, level, label, parent_id, source, society, balance, "
        .. "reserved, active, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE "
        .. "level = VALUES(level), label = VALUES(label), parent_id = VALUES(parent_id), source = VALUES(source), "
        .. "society = VALUES(society), balance = VALUES(balance), reserved = VALUES(reserved), "
        .. "active = VALUES(active), version = version + 1, updated_at = VALUES(updated_at)",
    txMaxNo = "SELECT MAX(tx_no) FROM sx_fleet_transactions",
    txInsert = "INSERT INTO sx_fleet_transactions (tx_id, tx_no, operation_id, account_id, at, tx_type, amount, "
        .. "balance_after, counter_id, text, actor_type, actor_char_id, actor_name, ref_type, ref_id) "
        .. "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    txPage = "SELECT tx_id, tx_no, account_id, at, tx_type, amount, balance_after, counter_id, text, actor_type, "
        .. "actor_name, ref_type, ref_id FROM sx_fleet_transactions WHERE (? IS NULL OR account_id = ?) "
        .. "AND (? IS NULL OR tx_type LIKE ?) AND (? IS NULL OR tx_no < ?) "
        .. "AND (? IS NULL OR text LIKE ? OR actor_name LIKE ?) ORDER BY tx_no DESC LIMIT 51",
    paymentInsert = "INSERT INTO sx_fleet_payments (payment_id, operation_id, kind, state, account_id, counter_id, "
        .. "amount, intent, created_by, created_name, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    paymentState = "UPDATE sx_fleet_payments SET state = ?, resolved_by = ?, resolved_name = ?, resolved_at = ?, "
        .. "resolution = ? WHERE payment_id = ? AND state = ?",
    paymentGet = "SELECT state FROM sx_fleet_payments WHERE payment_id = ?",
    paymentPending = "UPDATE sx_fleet_payments SET state = 'pending', intent = ? WHERE payment_id = ? "
        .. "AND state = 'reserved'",
    paymentsOpen = "SELECT payment_id, operation_id, kind, state, account_id, counter_id, amount, intent, "
        .. "created_name, created_at FROM sx_fleet_payments WHERE state IN ('reserved', 'pending', 'unknown')",
    settingGet = "SELECT data, version FROM sx_fleet_settings WHERE setting_key = ?",
    settingSave = "INSERT INTO sx_fleet_settings (setting_key, data, version, updated_by, updated_at) "
        .. "VALUES (?, ?, 1, ?, ?) ON DUPLICATE KEY UPDATE data = VALUES(data), version = version + 1, "
        .. "updated_by = VALUES(updated_by), updated_at = VALUES(updated_at)",
    setFunding = "UPDATE sx_fleet_register SET funding_account = ?, updated_at = ? WHERE vehicle_uid = ?",
    -- Køb og salg (F7).
    setRadio = "UPDATE sx_fleet_register SET radio_id = ?, updated_at = ? WHERE vehicle_uid = ?",
    withoutRadio = "SELECT vehicle_uid FROM sx_fleet_register WHERE radio_id IS NULL ORDER BY created_at, vehicle_uid",
    archive = "UPDATE sx_fleet_register SET archived_at = ?, cab_station = NULL, cab_hook = NULL, updated_at = ? "
        .. "WHERE vehicle_uid = ? AND archived_at IS NULL",
    unitSeries = "SELECT series_key, next_value FROM sx_fleet_series WHERE series_key LIKE 'unit:%'",
    ordersRecent = "SELECT order_id, order_no, state, wait_reason, department, category, model, station, district, "
        .. "equipment, price, account_id, payment_id, vehicle_uid, unit, ordered_by, ordered_name, ready_at, "
        .. "created_at, updated_at, batch_no FROM sx_fleet_orders "
        .. "WHERE state IN ('preparing', 'waiting') OR order_no > ? ORDER BY order_no DESC",
    orderMaxNo = "SELECT MAX(order_no) FROM sx_fleet_orders",
    deliveredPrices = "SELECT vehicle_uid, price FROM sx_fleet_orders WHERE state = 'delivered'",
    orderInsert = "INSERT INTO sx_fleet_orders (order_id, order_no, state, department, category, model, station, "
        .. "district, equipment, price, account_id, payment_id, ordered_by, ordered_name, ready_at, created_at, "
        .. "updated_at, batch_no) VALUES (?, ?, 'preparing', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    orderState = "UPDATE sx_fleet_orders SET state = ?, wait_reason = ?, vehicle_uid = ?, unit = ?, updated_at = ? "
        .. "WHERE order_id = ? AND state = ?",
}

-- opts: db (databaseadapter), encode (tabel → JSON), decode (JSON → tabel)
---@param opts table
function Repo.new(opts)
    local db, encode, decode = opts.db, opts.encode, opts.decode
    local SQL = Repo.SQL
    local r = {}

    local function row(v)
        if type(v) ~= "table" then return nil end
        if type(v.vehicle_condition) == "string" then
            local ok, c = pcall(decode, v.vehicle_condition)
            v.vehicle_condition = ok and c or nil
        end
        if type(v.last_position) == "string" then
            local ok, p = pcall(decode, v.last_position)
            v.last_position = ok and p or nil
        end
        return v
    end

    function r.seriesNext(key, now)
        local e = db.Update(SQL.seriesEnsure, { key, now })
        if not e.ok then return e end
        local g = db.Scalar(SQL.seriesGet, { key })
        if not g.ok then return g end
        return Result.ok(tonumber(g.data) or 1)
    end

    function r.renumberStatement(uid, from, to, now) return { SQL.renumber, { to, now, uid, from } } end
    function r.seriesRaiseStatement(key, value, now) return { SQL.seriesRaise, { key, value, now } } end

    function r.seriesBumpStatement(key, value, now)
        return { SQL.seriesBump, { value + 1, now, key, value } }
    end

    function r.plateInUse(plate)
        local c = db.Scalar(SQL.plateInUse, { plate })
        if not c.ok then return c end
        return Result.ok((tonumber(c.data) or 0) > 0)
    end

    ---Er pladen nogensinde brugt (også af solgte køretøjer)? Tilfældige plader genbruges aldrig.
    function r.plateEver(plate)
        local c = db.Scalar(SQL.plateEver, { plate })
        if not c.ok then return c end
        return Result.ok((tonumber(c.data) or 0) > 0)
    end

    function r.spaceInUse(station, space)
        local c = db.Scalar(SQL.spaceInUse, { station .. "/" .. space })
        if not c.ok then return c end
        return Result.ok((tonumber(c.data) or 0) > 0)
    end

    function r.insertStatement(v, now)
        return { SQL.insert, table.pack(v.vehicleUid, v.vin, v.unit, v.category, v.model, v.plate, v.station,
            v.space, v.createdBy, now, now) }
    end

    function r.listActive()
        local q = db.Query(SQL.listActive, {})
        if not q.ok then return q end
        local out = {}
        for i, v in ipairs(q.data) do out[i] = row(v) end
        return Result.ok(out)
    end

    function r.get(uid)
        local q = db.Single(SQL.get, { uid })
        if not q.ok then return q end
        return Result.ok(row(q.data))
    end

    function r.saveConditionStatement(uid, condition, now)
        return { SQL.saveCondition, { encode(condition), now, now, uid } }
    end

    function r.orgMembers() return db.Query(SQL.orgMembers, {}) end
    function r.orgMemberSave(m)
        return db.Update(SQL.orgMemberSave, { m.char, m.name, m.level, m.target, m.by, m.at })
    end
    function r.orgMemberRemove(char) return db.Update(SQL.orgMemberRemove, { char }) end

    function r.historyRecent(before)
        if before then return db.Query(SQL.historyBefore, { before }) end
        return db.Query(SQL.historyRecent, {})
    end

    ---e: { id, operationId, at, type, subjectType, subjectId, actorType, charId?, name?, data? }
    function r.historyStatement(e)
        return { SQL.history, table.pack(e.id, e.operationId, e.at, e.type, e.subjectType, e.subjectId,
            e.actorType or "system", e.charId, e.name, e.data and encode(e.data) or nil) }
    end

    function r.setIssueStateStatement(uid, state, now)
        return { SQL.setIssueState, { state, now, uid } }
    end

    function r.saveTripStatement(uid, odometer, position, now)
        return { SQL.saveTrip, table.pack(math.floor(odometer), position and encode(position) or nil, now, uid) }
    end

    function r.issuesSince(at) return db.Query(SQL.issuesSince, { at }) end

    function r.issuesActive()
        local q = db.Query(SQL.issuesActive, {})
        if not q.ok then return q end
        return Result.ok(q.data)
    end

    ---i: { issueId, chainId, previousId?, vehicleUid, charId, name?, issuedBy?, at, odometer, fuel? }
    function r.issueInsertStatement(i)
        return { SQL.issueInsert, table.pack(i.issueId, i.chainId, i.previousId, i.vehicleUid, i.charId, i.name,
            i.issuedBy, i.at, math.floor(i.odometer or 0), i.fuel) }
    end

    ---e: { issueId, state, at, by?, reason, odometer, fuel? }
    function r.issueEndStatement(e)
        return { SQL.issueEnd, table.pack(e.state, e.at, e.by, e.reason, math.floor(e.odometer or 0), e.fuel,
            e.issueId) }
    end

    function r.grantsActive()
        local q = db.Query(SQL.grantsActive, {})
        if not q.ok then return q end
        return Result.ok(q.data)
    end

    ---g: { grantId, vehicleUid, charId, kind, sourceId?, reason?, by?, at, expiresAt? }
    function r.grantInsertStatement(g)
        return { SQL.grantInsert, table.pack(g.grantId, g.vehicleUid, g.charId, g.kind, g.sourceId, g.reason, g.by,
            g.at, g.expiresAt) }
    end

    function r.grantRevokeSourceStatement(sourceId, at, by, reason)
        return { SQL.grantRevokeSource, table.pack(at, by, reason, sourceId) }
    end

    function r.setPhysicalStatement(uid, physical, now) return { SQL.setPhysical, { physical, now, uid } } end

    function r.setAvailabilityStatement(uid, availability, now)
        return { SQL.setAvailability, { availability, now, uid } }
    end

    function r.setServiceDueStatement(uid, dueM, now)
        return { SQL.setServiceDue, { math.floor(dueM), now, uid } }
    end

    ---f: { faultId, vehicleUid, issueId?, kind, text, by?, name?, at }
    function r.faultInsertStatement(f)
        return { SQL.faultInsert, table.pack(f.faultId, f.vehicleUid, f.issueId, f.kind, f.text, f.by, f.name, f.at) }
    end

    function r.faultsOpen()
        local q = db.Query(SQL.faultsOpen, {})
        if not q.ok then return q end
        return Result.ok(q.data)
    end

    function r.faultsClearStatement(uid, at, by) return { SQL.faultsClear, table.pack(at, by, uid) } end

    function r.workordersOpen()
        local q = db.Query(SQL.workordersOpen, {})
        if not q.ok then return q end
        return Result.ok(q.data)
    end

    ---w: { id, vehicleUid, state, profile, towId?, reason?, estimate, odometer, condition?, by?, name?, at }
    function r.workorderInsertStatement(w)
        return { SQL.workorderInsert, table.pack(w.id, w.vehicleUid, w.state, w.profile, w.towId, w.reason,
            math.floor(w.estimate or 0), math.floor(w.odometer or 0), w.condition and encode(w.condition) or nil,
            w.by, w.name, w.at) }
    end

    function r.workorderRepairedStatement(id, by, name, at)
        return { SQL.workorderRepaired, table.pack(by, name, at, id) }
    end

    function r.workorderReleasedStatement(id, by, name, at)
        return { SQL.workorderReleased, table.pack(by, name, at, id) }
    end

    ---t: { id, vehicleUid, issueId?, reason, position?, fee, by?, name?, at }
    function r.towInsertStatement(t)
        return { SQL.towInsert, table.pack(t.id, t.vehicleUid, t.issueId, t.reason,
            t.position and encode(t.position) or nil, math.floor(t.fee or 0), t.by, t.name, t.at) }
    end

    -- Udstyr og materiel (F5) ------------------------------------------------------------------------------

    local function rows(sql, params)
        local q = db.Query(sql, params or {})
        if not q.ok then return q end
        return Result.ok(q.data)
    end
    function r.equipmentAll() return rows(SQL.equipmentAll) end
    function r.equipmentOf(uid) return rows(SQL.equipmentOf, { uid }) end
    function r.allUnits() return rows(SQL.allUnits) end
    function r.kitAll() return rows(SQL.kitAll) end
    function r.kitOf(uid) return rows(SQL.kitOf, { uid }) end

    ---e: { vehicleUid, item, compat, required, installed }
    function r.equipmentInsertStatement(e, at)
        return { SQL.equipmentInsert, { e.vehicleUid, e.item, e.compat, e.required and 1 or 0,
            e.installed and 1 or 0, at } }
    end

    function r.equipmentSetStatement(uid, item, installed, func, text, at)
        return { SQL.equipmentSet, table.pack(installed and 1 or 0, func, text, at, uid, item) }
    end

    function r.kitInsertStatement(uid, item, standard, at)
        return { SQL.kitInsert, { uid, item, standard, standard, at } }
    end

    function r.kitSetStatement(uid, item, quantity, damaged, name, at)
        return { SQL.kitSet, table.pack(quantity, damaged, name, at, at, uid, item) }
    end

    ---Hvor bilen står: car_state space (station/space), workshop eller away (position).
    function r.setPlaceStatement(uid, carState, station, space, position, now)
        return { SQL.setPlace, table.pack(carState, station, space, position and encode(position) or nil, now, uid) }
    end

    function r.setKeyStatement(uid, station, hook, now)
        return { SQL.setKey, table.pack(station, hook, now, uid) }
    end

    function r.setEquipmentAtStatement(uid, at) return { SQL.setEquipmentAt, { at, at, uid } } end

    ---Stationer fra Garage Creator: id → { setup, deleted, version }. Kan en opsætning ikke læses, springes den
    ---over.
    function r.stationSetups()
        local q = db.Query(SQL.stationSetups, {})
        if not q.ok then return q end
        local out = {}
        for _, v in ipairs(q.data) do
            local setup = v.setup
            if type(setup) == "string" then
                local ok, t = pcall(decode, setup)
                setup = ok and t or nil
            end
            if type(setup) == "table" then
                out[v.station_id] = { setup = setup, deleted = tonumber(v.deleted) == 1,
                    version = tonumber(v.version) or 1 }
            end
        end
        return Result.ok(out)
    end

    function r.stationSetupStatement(id, setup, deleted, actor, now)
        return { SQL.stationSetupSave, { id, encode(setup), deleted and 1 or 0, actor and actor.charId,
            actor and actor.name, now } }
    end

    -- Økonomi (F6) -------------------------------------------------------------------------------------------

    function r.accounts() return rows(SQL.accountsAll) end

    ---a: { id, level, label, parent, source, society, balance, reserved, active }
    function r.accountStatement(a, now)
        return { SQL.accountSave, table.pack(a.id, a.level, a.label, a.parent, a.source, a.society, a.balance,
            a.reserved, a.active and 1 or 0, now, now) }
    end

    function r.txMaxNo()
        local q = db.Scalar(SQL.txMaxNo, {})
        if not q.ok then return q end
        return Result.ok(tonumber(q.data) or 0)
    end

    ---x: { id, no, operationId, account, at, type, amount, balance, counter?, text?, actorType, charId?, name?,
    ---     refType?, refId? }
    function r.txStatement(x)
        return { SQL.txInsert, table.pack(x.id, x.no, x.operationId, x.account, x.at, x.type, x.amount, x.balance,
            x.counter, x.text, x.actorType or "system", x.charId, x.name, x.refType, x.refId) }
    end

    ---f: { account?, typePrefix?, beforeNo?, search? }. Højst 50 rækker; more = der er flere.
    function r.txPage(f)
        local like = f.search and ("%" .. f.search:gsub("[%%_\\]", "\\%0") .. "%") or nil
        local prefix = f.typePrefix and (f.typePrefix .. "%") or nil
        local q = db.Query(SQL.txPage, table.pack(f.account, f.account, prefix, prefix, f.beforeNo, f.beforeNo,
            like, like, like))
        if not q.ok then return q end
        local list = q.data or {}
        local more = #list > 50
        if more then list[51] = nil end
        return Result.ok({ list = list, more = more })
    end

    ---p: { id, operationId, kind, state, account, counter?, amount, intent, by?, name?, at }
    function r.paymentInsertStatement(p)
        return { SQL.paymentInsert, table.pack(p.id, p.operationId, p.kind, p.state, p.account, p.counter,
            p.amount, encode(p.intent or {}), p.by, p.name, p.at) }
    end
    function r.paymentInsert(p)
        local st = r.paymentInsertStatement(p)
        return db.Insert(st[1], st[2])
    end
    function r.paymentStateStatement(id, from, to, actor, at, note)
        return { SQL.paymentState, table.pack(to, actor and actor.charId, actor and actor.name, at, note, id, from) }
    end
    function r.paymentState(id, from, to, actor, at, note)
        local st = r.paymentStateStatement(id, from, to, actor, at, note)
        return db.Update(st[1], st[2])
    end
    function r.paymentGet(id)
        local q = db.Scalar(SQL.paymentGet, { id })
        if not q.ok then return q end
        return Result.ok(q.data)
    end
    function r.paymentPending(id, intent) return db.Update(SQL.paymentPending, { encode(intent), id }) end
    function r.paymentsOpen()
        local q = db.Query(SQL.paymentsOpen, {})
        if not q.ok then return q end
        for _, v in ipairs(q.data) do
            if type(v.intent) == "string" then
                local ok, t = pcall(decode, v.intent)
                v.intent = ok and t or {}
            end
        end
        return q
    end

    function r.setting(key)
        local q = db.Single(SQL.settingGet, { key })
        if not q.ok then return q end
        local v = q.data and q.data.data
        if type(v) == "string" then
            local ok, t = pcall(decode, v)
            v = ok and t or nil
        end
        return Result.ok(type(v) == "table" and v or nil)
    end
    function r.settingStatement(key, data, actor, now)
        return { SQL.settingSave, { key, encode(data), actor and actor.charId, now } }
    end

    function r.setFundingStatement(uid, account, now) return { SQL.setFunding, { account, now, uid } } end

    -- Køb og salg (F7) ------------------------------------------------------------------------------------------

    function r.setRadioStatement(uid, radio, now) return { SQL.setRadio, { radio, now, uid } } end
    function r.withoutRadio() return rows(SQL.withoutRadio) end
    function r.archiveStatement(uid, now) return { SQL.archive, { now, now, uid } } end
    function r.unitSeries()
        local q = db.Query(SQL.unitSeries, {})
        if not q.ok then return q end
        local out = {}
        for _, v in ipairs(q.data) do out[v.series_key] = tonumber(v.next_value) end
        return Result.ok(out)
    end
    ---Åbne ordrer og de seneste afsluttede (order_no over grænsen).
    function r.orders(sinceNo)
        local q = db.Query(SQL.ordersRecent, { sinceNo or 0 })
        if not q.ok then return q end
        for _, v in ipairs(q.data) do
            if type(v.equipment) == "string" then
                local ok, t = pcall(decode, v.equipment)
                v.equipment = ok and t or {}
            end
        end
        return q
    end
    function r.deliveredPrices() return rows(SQL.deliveredPrices) end
    function r.orderMaxNo()
        local q = db.Scalar(SQL.orderMaxNo, {})
        if not q.ok then return q end
        return Result.ok(tonumber(q.data) or 0)
    end
    ---o: { id, no, department, category, model, station, district, equipment, price, account?, payment?, by?,
    ---     name?, readyAt, at, batch? }
    function r.orderInsertStatement(o)
        return { SQL.orderInsert, table.pack(o.id, o.no, o.department, o.category, o.model, o.station, o.district,
            encode(o.equipment or {}), o.price, o.account, o.payment, o.by, o.name, o.readyAt, o.at, o.at,
            o.batch or o.no) }
    end
    function r.orderStateStatement(id, from, to, now, extra)
        extra = extra or {}
        return { SQL.orderState, table.pack(to, extra.reason, extra.vehicleUid, extra.unit, now, id, from) }
    end

    function r.transaction(statements) return db.Transaction(statements) end

    return r
end

return Repo
