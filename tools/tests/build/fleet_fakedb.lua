-- Falsk database for sx-fleets egne sætninger i FiveM-simulatoren (kun test). Lægges oven på den delte falske
-- oxmysql (packages/test-kit/fakeoxmysql.lua, som ikke ændres) og genkender præcis teksterne i
-- resources/sx-fleet/server/modules/registry/repo.lua (Repo.SQL). Unikke nøgler håndhæves som i databasen,
-- og transaktioner rulles tilbage ved fejl. Den rigtige SQL afprøves i CI mod MariaDB og MySQL.
local FleetDb = {}

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

---Historikken nyeste først (højst 300), evt. før et tidspunkt.
function FleetDb.history(list, before)
    local out = {}
    for _, h in ipairs(list) do
        if not before or h.at < before then out[#out + 1] = copy(h) end
    end
    table.sort(out, function(a, b) return a.at > b.at end)
    while #out > 300 do out[#out] = nil end
    return out
end

---@param fake table FakeSql-instans
---@param SQL table Repo.SQL
function FleetDb.attach(fake, SQL)
    local data = { register = {}, series = {}, history = {}, issues = {}, grants = {}, faults = {}, workorders = {},
        tows = {}, equipment = {}, kit = {}, setups = {}, accounts = {}, transactions = {}, payments = {},
        settings = {}, orders = {}, members = {} }
    fake.fleet = data
    local byText = {}
    for name, text in pairs(SQL) do byText[text] = name end

    local function homeKey(r)
        if r.archived_at == nil and r.space ~= nil then return r.station .. "/" .. r.space end
    end
    local function unique(r)
        for uid, o in pairs(data.register) do
            if uid ~= r.vehicle_uid then
                if o.vin == r.vin then error("Duplicate entry for key 'uq_register_vin'", 0) end
                if o.unit == r.unit then error("Duplicate entry for key 'uq_register_unit'", 0) end
                if r.radio_id and o.radio_id == r.radio_id then
                    error("Duplicate entry for key 'uq_register_radio'", 0)
                end
                local h = homeKey(r)
                if h and homeKey(o) == h then error("Duplicate entry for key 'uq_register_home'", 0) end
            end
        end
    end

    -- LIKE med % og \-escape (som MySQL).
    local function like(value, pattern)
        if value == nil then return false end
        local out, i = {}, 1
        while i <= #pattern do
            local c = pattern:sub(i, i)
            if c == "\\" then
                i = i + 1
                out[#out + 1] = "%" .. pattern:sub(i, i)
            elseif c == "%" then
                out[#out + 1] = ".*"
            elseif c == "_" then
                out[#out + 1] = "."
            else
                out[#out + 1] = c:gsub("%p", "%%%0")
            end
            i = i + 1
        end
        return tostring(value):lower():match("^" .. table.concat(out):lower() .. "$") ~= nil
    end

    local handlers = {
        accountsAll = function()
            local out = {}
            for _, a in pairs(data.accounts) do out[#out + 1] = copy(a) end
            return out
        end,
        accountSave = function(p)
            local a = data.accounts[p[1]]
            data.accounts[p[1]] = { account_id = p[1], level = p[2], label = p[3], parent_id = p[4], source = p[5],
                society = p[6], balance = p[7], reserved = p[8], active = p[9], version = a and a.version + 1 or 1,
                created_at = a and a.created_at or p[10], updated_at = p[11] }
            if p[8] < 0 then error("Out of range value for column 'reserved'", 0) end
            return 1
        end,
        txMaxNo = function()
            local m
            for _, x in ipairs(data.transactions) do
                if not m or x.tx_no > m then m = x.tx_no end
            end
            return { { m = m } }
        end,
        txInsert = function(p)
            for _, x in ipairs(data.transactions) do
                if x.tx_no == p[2] then error("Duplicate entry for key 'uq_transactions_no'", 0) end
                if x.operation_id == p[3] and x.account_id == p[4] then
                    error("Duplicate entry for key 'uq_transactions_operation'", 0)
                end
            end
            data.transactions[#data.transactions + 1] = { tx_id = p[1], tx_no = p[2], operation_id = p[3],
                account_id = p[4], at = p[5], tx_type = p[6], amount = p[7], balance_after = p[8], counter_id = p[9],
                text = p[10], actor_type = p[11], actor_char_id = p[12], actor_name = p[13], ref_type = p[14],
                ref_id = p[15] }
            return 1
        end,
        txPage = function(p)
            local list = {}
            for _, x in ipairs(data.transactions) do
                if (p[1] == nil or x.account_id == p[2]) and (p[3] == nil or like(x.tx_type, p[4]))
                    and (p[5] == nil or x.tx_no < p[6])
                    and (p[7] == nil or like(x.text, p[8]) or like(x.actor_name, p[9])) then
                    list[#list + 1] = copy(x)
                end
            end
            table.sort(list, function(a, b) return a.tx_no > b.tx_no end)
            while #list > 51 do list[#list] = nil end
            return list
        end,
        paymentInsert = function(p)
            for _, x in pairs(data.payments) do
                if x.operation_id == p[2] then error("Duplicate entry for key 'uq_payments_operation'", 0) end
            end
            if data.payments[p[1]] then error("Duplicate entry for key 'PRIMARY'", 0) end
            data.payments[p[1]] = { payment_id = p[1], operation_id = p[2], kind = p[3], state = p[4],
                account_id = p[5], counter_id = p[6], amount = p[7], intent = p[8], created_by = p[9],
                created_name = p[10], created_at = p[11] }
            return 1
        end,
        paymentState = function(p)
            local x = data.payments[p[6]]
            if not x or x.state ~= p[7] then return 0 end
            x.state, x.resolved_by, x.resolved_name, x.resolved_at, x.resolution = p[1], p[2], p[3], p[4], p[5]
            return 1
        end,
        paymentGet = function(p)
            local x = data.payments[p[1]]
            return x and { { state = x.state } } or {}
        end,
        paymentPending = function(p)
            local x = data.payments[p[2]]
            if not x or x.state ~= "reserved" then return 0 end
            x.state, x.intent = "pending", p[1]
            return 1
        end,
        paymentsOpen = function()
            local out = {}
            for _, x in pairs(data.payments) do
                if x.state == "reserved" or x.state == "pending" or x.state == "unknown" then
                    out[#out + 1] = copy(x)
                end
            end
            return out
        end,
        settingGet = function(p)
            local v = data.settings[p[1]]
            return v and { { data = v.data, version = v.version } } or {}
        end,
        settingSave = function(p)
            local v = data.settings[p[1]]
            data.settings[p[1]] = { data = p[2], version = v and v.version + 1 or 1, updated_by = p[3],
                updated_at = p[4] }
            return 1
        end,
        plateEver = function(p)
            local n = 0
            for _, r in pairs(data.register) do
                if r.plate == p[1] then n = n + 1 end
            end
            return { { n = n } }
        end,
        setRadio = function(p)
            local r = data.register[p[3]]
            if not r then return 0 end
            local before = r.radio_id
            r.radio_id, r.updated_at = p[1], p[2]
            local ok, err = pcall(unique, r)
            if not ok then
                r.radio_id = before
                error(err, 0)
            end
            return 1
        end,
        withoutRadio = function()
            local list = {}
            for _, r in pairs(data.register) do
                if r.radio_id == nil then
                    list[#list + 1] = { vehicle_uid = r.vehicle_uid, created_at = r.created_at }
                end
            end
            table.sort(list, function(a, b)
                if a.created_at ~= b.created_at then return a.created_at < b.created_at end
                return a.vehicle_uid < b.vehicle_uid
            end)
            return list
        end,
        archive = function(p)
            local r = data.register[p[3]]
            if not r or r.archived_at ~= nil then return 0 end
            r.archived_at, r.cab_station, r.cab_hook, r.updated_at = p[1], nil, nil, p[2]
            return 1
        end,
        unitSeries = function()
            local out = {}
            for k, v in pairs(data.series) do
                if k:sub(1, 5) == "unit:" then out[#out + 1] = { series_key = k, next_value = v.next_value } end
            end
            return out
        end,
        ordersRecent = function(p)
            local out = {}
            for _, o in pairs(data.orders) do
                if o.state == "preparing" or o.state == "waiting" or o.order_no > p[1] then out[#out + 1] = copy(o) end
            end
            table.sort(out, function(a, b) return a.order_no > b.order_no end)
            return out
        end,
        deliveredPrices = function()
            local out = {}
            for _, o in pairs(data.orders) do
                if o.state == "delivered" then out[#out + 1] = { vehicle_uid = o.vehicle_uid, price = o.price } end
            end
            return out
        end,
        orderMaxNo = function()
            local m
            for _, o in pairs(data.orders) do
                if not m or o.order_no > m then m = o.order_no end
            end
            return { { m = m } }
        end,
        orderInsert = function(p)
            if data.orders[p[1]] then error("Duplicate entry for key 'PRIMARY'", 0) end
            for _, o in pairs(data.orders) do
                if o.order_no == p[2] then error("Duplicate entry for key 'uq_orders_no'", 0) end
            end
            data.orders[p[1]] = { order_id = p[1], order_no = p[2], state = "preparing", department = p[3],
                category = p[4], model = p[5], station = p[6], district = p[7], equipment = p[8], price = p[9],
                account_id = p[10], payment_id = p[11], ordered_by = p[12], ordered_name = p[13], ready_at = p[14],
                created_at = p[15], updated_at = p[16], batch_no = p[17] }
            return 1
        end,
        orderState = function(p)
            local o = data.orders[p[6]]
            if not o or o.state ~= p[7] then return 0 end
            o.state, o.wait_reason, o.vehicle_uid, o.unit, o.updated_at = p[1], p[2], p[3] or o.vehicle_uid,
                p[4] or o.unit, p[5]
            return 1
        end,
        setFunding = function(p)
            local r = data.register[p[3]]
            if not r then return 0 end
            r.funding_account, r.updated_at = p[1], p[2]
            return 1
        end,
        orgMembers = function()
            local out = {}
            for _, m in pairs(data.members) do out[#out + 1] = copy(m) end
            return out
        end,
        orgMemberSave = function(p)
            data.members[p[1]] = { char_id = p[1], name = p[2], level = p[3], target = p[4], assigned_by = p[5],
                updated_at = p[6] }
            return 1
        end,
        orgMemberRemove = function(p)
            local had = data.members[p[1]] ~= nil
            data.members[p[1]] = nil
            return had and 1 or 0
        end,
        historyRecent = function() return FleetDb.history(data.history, nil) end,
        historyBefore = function(p) return FleetDb.history(data.history, p[1]) end,
        stationSetups = function()
            local out = {}
            for id, v in pairs(data.setups) do
                out[#out + 1] = { station_id = id, setup = v.setup, deleted = v.deleted, version = v.version }
            end
            return out
        end,
        stationSetupSave = function(p)
            local v = data.setups[p[1]]
            data.setups[p[1]] = { setup = p[2], deleted = p[3], version = v and v.version + 1 or 1,
                updated_by = p[4], updated_name = p[5], updated_at = p[6] }
            return 1
        end,
        allUnits = function()
            local out = {}
            for uid, r in pairs(data.register) do out[#out + 1] = { vehicle_uid = uid, unit = r.unit } end
            return out
        end,
        renumber = function(p)
            local r = data.register[p[3]]
            if not r or r.unit ~= p[4] then return 0 end
            for uid, o in pairs(data.register) do
                if uid ~= p[3] and o.unit == p[1] then error("Duplicate entry for key 'uq_register_unit'", 0) end
            end
            r.unit, r.version, r.updated_at = p[1], (r.version or 0) + 1, p[2]
            return 1
        end,
        seriesRaise = function(p)
            local s = data.series[p[1]]
            if not s then data.series[p[1]] = { next_value = p[2], updated_at = p[3] }
            elseif p[2] > s.next_value then s.next_value, s.updated_at = p[2], p[3] end
            return 1
        end,
        seriesEnsure = function(p)
            if not data.series[p[1]] then data.series[p[1]] = { next_value = 1, updated_at = p[2] } end
            return 1
        end,
        seriesGet = function(p)
            local s = data.series[p[1]]
            return s and { { next_value = s.next_value } } or {}
        end,
        seriesBump = function(p)
            local s = data.series[p[3]]
            if s and s.next_value == p[4] then
                s.next_value, s.updated_at = p[1], p[2]
                return 1
            end
            return 0
        end,
        plateInUse = function(p)
            local n = 0
            for _, r in pairs(data.register) do
                if r.plate == p[1] and r.archived_at == nil then n = n + 1 end
            end
            return { { n = n } }
        end,
        spaceInUse = function(p)
            local n = 0
            for _, r in pairs(data.register) do
                if homeKey(r) == p[1] then n = n + 1 end
            end
            return { { n = n } }
        end,
        insert = function(p)
            if data.register[p[1]] then error("Duplicate entry for key 'PRIMARY'", 0) end
            local r = { vehicle_uid = p[1], vin = p[2], unit = p[3], category = p[4], model = p[5], plate = p[6],
                station = p[7], space = p[8], availability = "ready", physical = "intact", issue_state = "parked",
                condition_version = 0, version = 1, created_by = p[9], created_at = p[10], updated_at = p[11],
                odometer_m = 0, car_state = "space" }
            unique(r)
            data.register[r.vehicle_uid] = r
            return 1
        end,
        listActive = function()
            local out = {}
            for _, r in pairs(data.register) do
                if r.archived_at == nil then out[#out + 1] = copy(r) end
            end
            table.sort(out, function(a, b) return a.vehicle_uid < b.vehicle_uid end)
            return out
        end,
        get = function(p)
            local r = data.register[p[1]]
            return r and { copy(r) } or {}
        end,
        saveCondition = function(p)
            local r = data.register[p[4]]
            if not r then return 0 end
            r.vehicle_condition, r.condition_at, r.updated_at = p[1], p[2], p[3]
            r.condition_version = r.condition_version + 1
            return 1
        end,
        setIssueState = function(p)
            local r = data.register[p[3]]
            if not r then return 0 end
            r.issue_state, r.updated_at, r.version = p[1], p[2], r.version + 1
            return 1
        end,
        setPlace = function(p)
            local r = data.register[p[6]]
            if not r then return 0 end
            local before = { r.car_state, r.station, r.space, r.last_position }
            r.car_state, r.station, r.space, r.last_position = p[1], p[2], p[3], p[4]
            local ok, err = pcall(unique, r)
            if not ok then
                r.car_state, r.station, r.space, r.last_position = before[1], before[2], before[3], before[4]
                error(err, 0)
            end
            r.updated_at, r.version = p[5], r.version + 1
            return 1
        end,
        setKey = function(p)
            local r = data.register[p[4]]
            if not r then return 0 end
            r.cab_station, r.cab_hook, r.updated_at = p[1], p[2], p[3]
            return 1
        end,
        saveTrip = function(p)
            local r = data.register[p[4]]
            if not r then return 0 end
            r.odometer_m, r.last_position, r.updated_at = p[1], p[2], p[3]
            return 1
        end,
        issuesSince = function(p)
            local out = {}
            for _, i in pairs(data.issues) do
                if i.issued_at >= p[1] then out[#out + 1] = copy(i) end
            end
            table.sort(out, function(a, b) return a.issued_at < b.issued_at end)
            return out
        end,
        issuesActive = function()
            local out = {}
            for _, i in pairs(data.issues) do
                if i.state == "active" then out[#out + 1] = copy(i) end
            end
            return out
        end,
        issueInsert = function(p)
            for _, i in pairs(data.issues) do
                if i.state == "active" and i.vehicle_uid == p[4] then
                    error("Duplicate entry for key 'uq_issues_active_vehicle'", 0)
                end
                if i.state == "active" and i.char_id == p[5] then
                    error("Duplicate entry for key 'uq_issues_active_holder'", 0)
                end
            end
            data.issues[p[1]] = { issue_id = p[1], chain_id = p[2], previous_issue_id = p[3], vehicle_uid = p[4],
                char_id = p[5], holder_name = p[6], issued_by = p[7], issued_at = p[8], odometer_start_m = p[9],
                fuel_start = p[10], state = "active" }
            return 1
        end,
        issueEnd = function(p)
            local i = data.issues[p[7]]
            if not i or i.state ~= "active" then return 0 end
            i.state, i.ended_at, i.ended_by, i.ended_reason, i.odometer_end_m, i.fuel_end = p[1], p[2], p[3], p[4],
                p[5], p[6]
            return 1
        end,
        grantsActive = function()
            local out = {}
            for _, gr in pairs(data.grants) do
                if gr.revoked_at == nil then out[#out + 1] = copy(gr) end
            end
            return out
        end,
        grantInsert = function(p)
            data.grants[p[1]] = { grant_id = p[1], vehicle_uid = p[2], char_id = p[3], kind = p[4], source_id = p[5],
                reason = p[6], granted_by = p[7], granted_at = p[8], expires_at = p[9] }
            return 1
        end,
        grantRevokeSource = function(p)
            local n = 0
            for _, gr in pairs(data.grants) do
                if gr.source_id == p[4] and gr.revoked_at == nil then
                    gr.revoked_at, gr.revoked_by, gr.revoked_reason = p[1], p[2], p[3]
                    n = n + 1
                end
            end
            return n
        end,
        setPhysical = function(p)
            local r = data.register[p[3]]
            if not r then return 0 end
            r.physical, r.updated_at = p[1], p[2]
            return 1
        end,
        setAvailability = function(p)
            local r = data.register[p[3]]
            if not r then return 0 end
            r.availability, r.updated_at, r.version = p[1], p[2], r.version + 1
            return 1
        end,
        setServiceDue = function(p)
            local r = data.register[p[3]]
            if not r then return 0 end
            r.service_due_m, r.updated_at = p[1], p[2]
            return 1
        end,
        faultInsert = function(p)
            data.faults[p[1]] = { fault_id = p[1], vehicle_uid = p[2], issue_id = p[3], kind = p[4], text = p[5],
                reported_by = p[6], reporter_name = p[7], reported_at = p[8] }
            return 1
        end,
        faultsOpen = function()
            local out = {}
            for _, f in pairs(data.faults) do
                if f.cleared_at == nil then out[#out + 1] = copy(f) end
            end
            return out
        end,
        faultsClear = function(p)
            local n = 0
            for _, f in pairs(data.faults) do
                if f.vehicle_uid == p[3] and f.cleared_at == nil then
                    f.cleared_at, f.cleared_by = p[1], p[2]
                    n = n + 1
                end
            end
            return n
        end,
        workordersOpen = function()
            local out = {}
            for _, w in pairs(data.workorders) do
                if w.state ~= "released" then out[#out + 1] = copy(w) end
            end
            return out
        end,
        workorderInsert = function(p)
            for _, w in pairs(data.workorders) do
                if w.vehicle_uid == p[2] and w.state ~= "released" then
                    error("Duplicate entry for key 'uq_workorders_open'", 0)
                end
            end
            data.workorders[p[1]] = { workorder_id = p[1], vehicle_uid = p[2], state = p[3], profile = p[4],
                tow_id = p[5], reason = p[6], estimate = p[7], odometer_m = p[8], condition_before = p[9],
                opened_by = p[10], opened_name = p[11], opened_at = p[12] }
            return 1
        end,
        workorderRepaired = function(p)
            local w = data.workorders[p[4]]
            if not w or w.state ~= "open" then return 0 end
            w.state, w.repaired_by, w.repaired_name, w.repaired_at = "repaired", p[1], p[2], p[3]
            return 1
        end,
        workorderReleased = function(p)
            local w = data.workorders[p[4]]
            if not w or w.state ~= "repaired" then return 0 end
            w.state, w.released_by, w.released_name, w.released_at = "released", p[1], p[2], p[3]
            return 1
        end,
        towInsert = function(p)
            data.tows[p[1]] = { tow_id = p[1], vehicle_uid = p[2], issue_id = p[3], reason = p[4], from_position = p[5],
                fee = p[6], towed_by = p[7], towed_name = p[8], towed_at = p[9] }
            return 1
        end,
        equipmentAll = function()
            local out = {}
            for _, e in pairs(data.equipment) do out[#out + 1] = copy(e) end
            return out
        end,
        equipmentOf = function(p)
            local out = {}
            for _, e in pairs(data.equipment) do
                if e.vehicle_uid == p[1] then out[#out + 1] = copy(e) end
            end
            return out
        end,
        equipmentInsert = function(p)
            local key = p[1] .. "/" .. p[2]
            if data.equipment[key] then error("Duplicate entry for key 'PRIMARY'", 0) end
            data.equipment[key] = { vehicle_uid = p[1], item = p[2], compat = p[3], is_required = p[4],
                installed = p[5], func_state = "ok", updated_at = p[6] }
            return 1
        end,
        equipmentSet = function(p)
            local e = data.equipment[p[5] .. "/" .. p[6]]
            if not e then return 0 end
            e.installed, e.func_state, e.fault_text, e.updated_at = p[1], p[2], p[3], p[4]
            return 1
        end,
        kitAll = function()
            local out = {}
            for _, k in pairs(data.kit) do out[#out + 1] = copy(k) end
            return out
        end,
        kitOf = function(p)
            local out = {}
            for _, k in pairs(data.kit) do
                if k.vehicle_uid == p[1] then out[#out + 1] = copy(k) end
            end
            return out
        end,
        kitInsert = function(p)
            local key = p[1] .. "/" .. p[2]
            if data.kit[key] then error("Duplicate entry for key 'PRIMARY'", 0) end
            data.kit[key] = { vehicle_uid = p[1], item = p[2], standard_qty = p[3], quantity = p[4], damaged = 0,
                updated_at = p[5] }
            return 1
        end,
        kitSet = function(p)
            local k = data.kit[p[6] .. "/" .. p[7]]
            if not k then return 0 end
            k.quantity, k.damaged, k.counted_name, k.counted_at, k.updated_at = p[1], p[2], p[3], p[4], p[5]
            return 1
        end,
        setEquipmentAt = function(p)
            local r = data.register[p[3]]
            if not r then return 0 end
            r.equipment_at, r.updated_at = p[1], p[2]
            return 1
        end,
        history = function(p)
            for _, h in ipairs(data.history) do
                if h.operation_id == p[2] and h.event_type == p[4] then
                    error("Duplicate entry for key 'uq_history_operation'", 0)
                end
            end
            data.history[#data.history + 1] = { id = p[1], operation_id = p[2], at = p[3], event_type = p[4],
                subject_type = p[5], subject_id = p[6], actor_type = p[7], actor_char_id = p[8], actor_name = p[9],
                data = p[10] }
            return 1
        end,
    }

    local baseRun = fake.run
    function fake:run(method, sql, params)
        local name = byText[sql]
        if not name then return baseRun(self, method, sql, params) end
        self.log[#self.log + 1] = sql
        if self.failOn then
            local failure = self.failOn(sql, params or {})
            if failure then error(failure, 0) end
        end
        local result = handlers[name](params or {})
        if method == "update" or method == "insert" then return type(result) == "number" and result or 0 end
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

    -- Transaktioner: kernens snapshot udvides med Fleets data.
    local core = fake.core
    local snap, restore = core.snapshot, core.restore
    function core.snapshot(self) return { base = snap(self), fleet = copy(data) } end
    function core.restore(self, s)
        restore(self, s.base)
        for k in pairs(data) do data[k] = s.fleet[k] end
    end
    return data
end

return FleetDb
