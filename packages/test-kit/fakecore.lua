-- Falsk udgave af kernens tabeller til FiveM-simulatoren (kun udviklingsværktøj, fase 1.5). Genkender præcis
-- SQL-teksterne i packages/bridge/core/server/corestore.lua (Store.SQL) og efterligner deres virkning i
-- hukommelsen. Den rigtige SQL afprøves mod MariaDB 10.11, MariaDB 11.4 og MySQL 8.4 i CI
-- (tools/db/verify-core.sh) med de samme kontrakttests.

local Store = require("packages.bridge.core.server.corestore")

local FakeCore = {}
FakeCore.__index = FakeCore

local function flat(sql) return (sql:gsub("%s+", " ")) end

function FakeCore.new()
    return setmetatable({ prefixes = {}, data = {} }, FakeCore)
end

function FakeCore:tables(prefix)
    if not self.data[prefix] then
        self.data[prefix] = { idempotency = {}, audit = {}, outbox = {}, inbox = {}, state = {}, sessions = {},
            active = {}, nextAudit = 1, vehicles = {}, bindings = {}, units = {}, members = {}, unitVehicles = {} }
        local byText = {}
        for name, sql in pairs(Store.render(prefix)) do byText[flat(sql)] = name end
        self.prefixes[prefix] = byText
    end
    return self.data[prefix]
end

local SUFFIXES = { "idempotency", "audit", "outbox", "inbox", "state", "lookup_sessions", "lookup_active",
    "vehicles", "vehicle_bindings", "units", "unit_members", "unit_vehicles" }

---Kendes sætningen? Returnerer navnet og præfikset (fx sx_bifrost_ eller sx_test_core_).
function FakeCore:match(sql)
    local text = flat(sql)
    for _, suffix in ipairs(SUFFIXES) do
        local prefix = sql:match("(sx_[%w_]-_)" .. suffix .. "%f[^%w_]")
        if prefix then
            self:tables(prefix)
            local name = self.prefixes[prefix][text]
            if name then return name, prefix end
        end
    end
    return nil
end

local function copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

local OPEN = { pending = true, sending = true, failed = true, dead = true, expired = true }
local INBOX_DONE = { processed = true, ignored = true, failed = true }

---Udfører en kendt sætning. Returnerer (rækker eller antal ændrede rækker).
function FakeCore:run(name, prefix, p)
    local t = self:tables(prefix)
    if name == "idemGet" then
        local row = t.idempotency[p[1] .. "\0" .. p[2]]
        if row and row.expires_at > p[3] then return { { action = row.action, response = row.response } } end
        return {}
    elseif name == "idemInsert" then
        local k = p[1] .. "\0" .. p[2]
        if t.idempotency[k] then error("Duplicate entry '…' for key 'PRIMARY'") end
        t.idempotency[k] = { char_id = p[1], req_id = p[2], action = p[3], response = p[4], created_at = p[5],
            expires_at = p[6] }
        return 1
    elseif name == "idemCleanup" then
        local n = 0
        for k, row in pairs(t.idempotency) do
            if row.expires_at <= p[1] and n < p[2] then
                t.idempotency[k] = nil
                n = n + 1
            end
        end
        return n
    elseif name == "auditInsert" then
        local id = t.nextAudit
        t.nextAudit = id + 1
        t.audit[id] = { id = id, at = p[1], actor_type = p[2], actor_char_id = p[3], actor_resource = p[4],
            action = p[5], object_type = p[6], object_id = p[7], vehicle_uid = p[8], data = p[9] }
        return id
    elseif name == "auditCleanup" then
        local n = 0
        for id, row in pairs(t.audit) do
            if row.at < p[1] and n < p[2] then
                t.audit[id] = nil
                n = n + 1
            end
        end
        return n
    elseif name == "outboxInsert" then
        if t.outbox[p[1]] then error("Duplicate entry '…' for key 'PRIMARY'") end
        t.outbox[p[1]] = { id = p[1], adapter = p[2], aggregate_type = p[3], aggregate_id = p[4],
            aggregate_version = p[5], msg_type = p[6], payload = p[7], status = "pending", attempts = 0,
            next_attempt_at = p[8], created_at = p[9] }
        return 1
    elseif name == "outboxDue" then
        local rows = {}
        for _, row in pairs(t.outbox) do
            if row.adapter == p[1] and (row.status == "pending" or row.status == "failed")
                and row.next_attempt_at <= p[2] then rows[#rows + 1] = copy(row) end
        end
        table.sort(rows, function(a, b)
            if a.next_attempt_at ~= b.next_attempt_at then return a.next_attempt_at < b.next_attempt_at end
            return a.id < b.id
        end)
        while #rows > p[3] do rows[#rows] = nil end
        return rows
    elseif name == "outboxClaim" then
        local row = t.outbox[p[1]]
        if row and row.status == p[2] and row.attempts == p[3] then
            row.status, row.attempts = "sending", row.attempts + 1
            return 1
        end
        return 0
    elseif name == "outboxSent" then
        local row = t.outbox[p[2]]
        if row and row.status == "sending" then
            row.status, row.sent_at, row.last_error = "sent", p[1], nil
            return 1
        end
        return 0
    elseif name == "outboxRetry" then
        local row = t.outbox[p[4]]
        if row and row.status == "sending" then
            row.status, row.next_attempt_at, row.last_error = p[1], p[2], p[3]
            return 1
        end
        return 0
    elseif name == "outboxExpire" then
        local row = t.outbox[p[1]]
        if row and row.status == p[2] and row.attempts == p[3] then
            row.status, row.last_error = "expired", "ttl"
            return 1
        end
        return 0
    elseif name == "outboxRecover" then
        local n = 0
        for _, row in pairs(t.outbox) do
            if row.status == "sending" then
                row.status, row.next_attempt_at, row.last_error = "failed", p[1], "restart"
                n = n + 1
            end
        end
        return n
    elseif name == "outboxCleanup" then
        local n = 0
        for id, row in pairs(t.outbox) do
            local old = (row.status == "sent" and row.created_at < p[1])
                or (row.status == "discarded" and (row.handled_at or 0) < p[2])
            if old and n < p[3] then
                t.outbox[id] = nil
                n = n + 1
            end
        end
        return n
    elseif name == "outboxSummary" then
        local groups, rows = {}, {}
        for _, row in pairs(t.outbox) do
            if OPEN[row.status] then
                local k = row.adapter .. "\0" .. row.status
                local g = groups[k]
                if not g then
                    g = { adapter = row.adapter, status = row.status, n = 0, oldest = row.created_at }
                    groups[k] = g
                    rows[#rows + 1] = g
                end
                g.n = g.n + 1
                if row.created_at < g.oldest then g.oldest = row.created_at end
            end
        end
        return rows
    elseif name == "outboxList" then
        local rows = {}
        for _, row in pairs(t.outbox) do if OPEN[row.status] then rows[#rows + 1] = copy(row) end end
        table.sort(rows, function(a, b)
            if a.created_at ~= b.created_at then return a.created_at < b.created_at end
            return a.id < b.id
        end)
        while #rows > p[1] do rows[#rows] = nil end
        return rows
    elseif name == "outboxAdminRetry" or name == "outboxAdminRetryAdapter" then
        local n = 0
        for _, row in pairs(t.outbox) do
            local match = (name == "outboxAdminRetry" and row.id == p[4]) or (name ~= "outboxAdminRetry"
                and row.adapter == p[4])
            local s = row.status
            if match and (s == "pending" or s == "failed" or s == "dead") and row.created_at > p[5] then
                row.status, row.attempts, row.next_attempt_at, row.last_error = "failed", 0, p[1], "admin_retry"
                row.handled_at, row.handled_by = p[2], p[3]
                n = n + 1
            end
        end
        return n
    elseif name == "outboxDiscard" or name == "outboxDiscardAdapter" then
        local n = 0
        for _, row in pairs(t.outbox) do
            local match = (name == "outboxDiscard" and row.id == p[3]) or (name ~= "outboxDiscard"
                and row.adapter == p[3])
            local s = row.status
            if match and (s == "pending" or s == "failed" or s == "dead" or s == "expired") then
                row.status, row.handled_at, row.handled_by = "discarded", p[1], p[2]
                n = n + 1
            end
        end
        return n
    elseif name == "outboxCount" then
        local counts = {}
        for _, row in pairs(t.outbox) do counts[row.status] = (counts[row.status] or 0) + 1 end
        local rows = {}
        for status, n in pairs(counts) do rows[#rows + 1] = { status = status, n = n } end
        return rows
    elseif name == "inboxClaim" then
        local k = p[1] .. "\0" .. p[2]
        if t.inbox[k] then return 0 end
        t.inbox[k] = { adapter = p[1], msg_id = p[2], msg_type = p[3], ext_ref = p[4], seq = p[5],
            status = "received", received_at = p[6] }
        return 1
    elseif name == "inboxGet" then
        local row = t.inbox[p[1] .. "\0" .. p[2]]
        if not row then return {} end
        return { { status = row.status, result = row.result, error_code = row.error_code } }
    elseif name == "inboxRetry" then
        local row = t.inbox[p[2] .. "\0" .. p[3]]
        if row and row.status == "failed" then
            row.status, row.error_code, row.received_at = "received", nil, p[1]
            return 1
        end
        return 0
    elseif name == "inboxDone" then
        local row = t.inbox[p[4] .. "\0" .. p[5]]
        if row and row.status == "received" then
            row.status, row.result, row.processed_at = p[1], p[2], p[3]
            return 1
        end
        return 0
    elseif name == "inboxFailed" then
        local row = t.inbox[p[3] .. "\0" .. p[4]]
        if row and row.status == "received" then
            row.status, row.error_code, row.processed_at = "failed", p[1], p[2]
            return 1
        end
        return 0
    elseif name == "inboxCleanup" then
        local n = 0
        for k, row in pairs(t.inbox) do
            if INBOX_DONE[row.status] and row.received_at < p[1] and n < p[2] then
                t.inbox[k] = nil
                n = n + 1
            end
        end
        return n
    elseif name == "stateGet" then
        local row = t.state[p[1]]
        return row and { { data = row.data, updated_at = row.updated_at } } or {}
    elseif name == "stateSet" then
        local existed = t.state[p[1]] ~= nil
        t.state[p[1]] = { data = p[2], updated_at = p[3] }
        return existed and 2 or 1
    elseif name == "sessionsActive" then
        local n = 0
        for _, s in pairs(t.sessions) do
            if s.state == "active" then n = n + 1 end
        end
        return { { ["COUNT(*)"] = n } }
    elseif name == "sessionsClearActive" then
        local n = 0
        for k in pairs(t.active) do
            t.active[k] = nil
            n = n + 1
        end
        return n
    elseif name == "sessionsEndRestart" then
        local n = 0
        for _, s in pairs(t.sessions) do
            if s.state == "active" then
                s.state, s.ended_at, s.end_reason = "ended", p[1], "restart"
                n = n + 1
            end
        end
        return n
    end
    if name == "vehicleGet" or name == "vehicleByKey" then
        for _, v in pairs(t.vehicles) do
            if (name == "vehicleGet" and v.vehicle_uid == p[1])
                or (name == "vehicleByKey" and v.registry_adapter == p[1] and v.registry_key == p[2]) then
                return { copy(v) }
            end
        end
        return {}
    elseif name == "vehicleInsert" then
        if t.vehicles[p[1]] then error("Duplicate entry '…' for key 'PRIMARY'") end
        if p[2] ~= nil and p[3] ~= nil then
            for _, v in pairs(t.vehicles) do
                if v.registry_adapter == p[2] and v.registry_key == p[3] then
                    error("Duplicate entry '…' for key 'uq_vehicles_registry'")
                end
            end
        end
        if (p[2] == nil) ~= (p[3] == nil) then error("CONSTRAINT `ck_vehicles_registry` failed") end
        t.vehicles[p[1]] = { vehicle_uid = p[1], registry_adapter = p[2], registry_key = p[3], model = p[4],
            plate = p[5], installed = 1, version = 0, created_at = p[6], updated_at = p[7] }
        return 1
    elseif name == "bindingInsert" then
        if not t.vehicles[p[1]] then error("Cannot add or update a child row: a foreign key constraint fails") end
        t.bindings[#t.bindings + 1] = { vehicle_uid = p[1], method = p[2], registry_adapter = p[3],
            registry_key = p[4], actor = p[5], created_at = p[6] }
        return 1
    elseif name == "vehicleSeen" then
        local v = t.vehicles[p[3]]
        if not v then return 0 end
        if p[1] ~= nil then v.plate = p[1] end -- COALESCE(?, plate)
        v.updated_at = p[2]
        return 1
    elseif name == "vehicleSettings" then
        local v = t.vehicles[p[3]]
        if not v or v.version ~= p[4] then return 0 end
        v.settings, v.version, v.updated_at = p[1], v.version + 1, p[2]
        return 1
    elseif name == "vehicleInstalled" then
        local v = t.vehicles[p[3]]
        if not v or v.installed == p[4] then return 0 end
        v.installed, v.version, v.updated_at = p[1], v.version + 1, p[2]
        return 1
    end
    -- Patruljer (fase 1.7) med tabellernes nøgler og CHECK-regler.
    if name == "unitInsert" then
        if t.units[p[1]] then error("Duplicate entry '…' for key 'PRIMARY'") end
        if (p[2] == "external") ~= (p[4] ~= nil) then error("CONSTRAINT `ck_units_external` failed") end
        if p[3] ~= nil and p[4] ~= nil then
            for _, u in pairs(t.units) do
                if u.ext_adapter == p[3] and u.ext_ref == p[4] then
                    error("Duplicate entry '…' for key 'uq_units_external'")
                end
            end
        end
        t.units[p[1]] = { unit_id = p[1], source = p[2], ext_adapter = p[3], ext_ref = p[4], callsign = p[5],
            radio_id = p[6], unit_type = p[7], status = p[8], state = "active", checkin_location = p[9],
            created_by = p[10], created_at = p[11], updated_at = p[12], version = 0 }
        return 1
    elseif name == "unitSave" then
        local u = t.units[p[10]]
        if not u then return 0 end
        if (p[5] == "closed") ~= (p[7] ~= nil) then error("CONSTRAINT `ck_units_closed` failed") end
        u.callsign, u.radio_id, u.unit_type, u.status, u.state = p[1], p[2], p[3], p[4], p[5]
        u.suspended_at, u.closed_at, u.close_reason, u.updated_at = p[6], p[7], p[8], p[9]
        u.version = u.version + 1
        return 1
    elseif name == "unitsOpen" then
        local rows = {}
        for _, u in pairs(t.units) do
            if u.state ~= "closed" then rows[#rows + 1] = copy(u) end
        end
        table.sort(rows, function(a, b)
            if a.created_at ~= b.created_at then return a.created_at < b.created_at end
            return a.unit_id < b.unit_id
        end)
        return rows
    elseif name == "memberInsert" then
        if not t.units[p[1]] then error("Cannot add or update a child row: a foreign key constraint fails") end
        for _, m in ipairs(t.members) do
            if m.char_id == p[2] and m.state ~= "left" then
                error("Duplicate entry '…' for key 'uq_members_active_char'")
            end
        end
        t.members[#t.members + 1] = { id = #t.members + 1, unit_id = p[1], char_id = p[2], member_role = p[3],
            state = "active", joined_at = p[4] }
        return 1
    elseif name == "memberSave" then
        local n = 0
        for _, m in ipairs(t.members) do
            if m.unit_id == p[6] and m.char_id == p[7] and m.state ~= "left" then
                if (p[2] == "left") ~= (p[4] ~= nil) then error("CONSTRAINT `ck_members_left` failed") end
                m.member_role, m.state, m.disconnected_at, m.left_at, m.left_reason = p[1], p[2], p[3], p[4], p[5]
                n = n + 1
            end
        end
        return n
    elseif name == "membersOpen" then
        local rows = {}
        for _, m in ipairs(t.members) do
            if m.state ~= "left" then rows[#rows + 1] = copy(m) end
        end
        table.sort(rows, function(a, b)
            if a.joined_at ~= b.joined_at then return a.joined_at < b.joined_at end
            return a.id < b.id
        end)
        return rows
    elseif name == "unitVehicleLink" then
        if not t.vehicles[p[1]] or not t.units[p[2]] then
            error("Cannot add or update a child row: a foreign key constraint fails")
        end
        if t.unitVehicles[p[1]] then error("Duplicate entry '…' for key 'PRIMARY'") end
        for _, row in pairs(t.unitVehicles) do
            if row.unit_id == p[2] then error("Duplicate entry '…' for key 'uq_unit_vehicles_unit'") end
        end
        t.unitVehicles[p[1]] = { vehicle_uid = p[1], unit_id = p[2], linked_at = p[3], linked_by = p[4] }
        return 1
    elseif name == "unitVehicleUnlink" then
        local n = 0
        for k, row in pairs(t.unitVehicles) do
            if row.unit_id == p[1] then
                t.unitVehicles[k] = nil
                n = n + 1
            end
        end
        return n
    elseif name == "unitVehiclesAll" then
        local rows = {}
        for _, row in pairs(t.unitVehicles) do
            rows[#rows + 1] = { vehicle_uid = row.vehicle_uid, unit_id = row.unit_id }
        end
        table.sort(rows, function(a, b) return a.vehicle_uid < b.vehicle_uid end)
        return rows
    end
    error("fakecore: ukendt sætning " .. name)
end

---Øjebliksbillede og gendannelse til transaktioner.
function FakeCore:snapshot()
    local function deep(v)
        if type(v) ~= "table" then return v end
        local out = {}
        for k, x in pairs(v) do out[k] = deep(x) end
        return out
    end
    return deep(self.data)
end

function FakeCore:restore(snap)
    self.data = snap
end

return FakeCore
