-- SQL for registret og historikken (F1). Al SQL ligger her og kun her (arkitektur: repo-laget).
-- Teksterne er faste, så testværktøjet kan genkende dem (tools/tests/build/fleet_fakedb.lua).
-- Kun sx-fleets egne tabeller (databasevagten kontrollerer hver sætning).

local Result = require("packages.bridge.core.server.result")

local Repo = {}

local COLUMNS = "vehicle_uid, vin, unit, category, model, plate, station, space, availability, physical, "
    .. "issue_state, vehicle_condition, condition_version, condition_at, last_position, version, created_at, "
    .. "updated_at, archived_at"

Repo.SQL = {
    seriesEnsure = "INSERT INTO sx_fleet_series (series_key, next_value, updated_at) VALUES (?, 1, ?) "
        .. "ON DUPLICATE KEY UPDATE series_key = series_key",
    seriesGet = "SELECT next_value FROM sx_fleet_series WHERE series_key = ?",
    seriesBump = "UPDATE sx_fleet_series SET next_value = ?, updated_at = ? WHERE series_key = ? AND next_value = ?",
    plateInUse = "SELECT COUNT(*) FROM sx_fleet_register WHERE plate = ? AND archived_at IS NULL",
    spaceInUse = "SELECT COUNT(*) FROM sx_fleet_register WHERE home_key = ?",
    insert = "INSERT INTO sx_fleet_register (vehicle_uid, vin, unit, category, model, plate, station, space, "
        .. "created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    listActive = "SELECT " .. COLUMNS .. " FROM sx_fleet_register WHERE archived_at IS NULL",
    get = "SELECT " .. COLUMNS .. " FROM sx_fleet_register WHERE vehicle_uid = ?",
    saveCondition = "UPDATE sx_fleet_register SET vehicle_condition = ?, condition_version = condition_version + 1, "
        .. "condition_at = ?, updated_at = ? WHERE vehicle_uid = ?",
    history = "INSERT INTO sx_fleet_history (id, operation_id, at, event_type, subject_type, subject_id, "
        .. "actor_type, actor_char_id, actor_name, data) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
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

    function r.seriesBumpStatement(key, value, now)
        return { SQL.seriesBump, { value + 1, now, key, value } }
    end

    function r.plateInUse(plate)
        local c = db.Scalar(SQL.plateInUse, { plate })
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

    ---e: { id, operationId, at, type, subjectType, subjectId, actorType, charId?, name?, data? }
    function r.historyStatement(e)
        return { SQL.history, table.pack(e.id, e.operationId, e.at, e.type, e.subjectType, e.subjectId,
            e.actorType or "system", e.charId, e.name, e.data and encode(e.data) or nil) }
    end

    function r.transaction(statements) return db.Transaction(statements) end

    return r
end

return Repo
