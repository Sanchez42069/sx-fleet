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

---@param fake table FakeSql-instans
---@param SQL table Repo.SQL
function FleetDb.attach(fake, SQL)
    local data = { register = {}, series = {}, history = {} }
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
                local h = homeKey(r)
                if h and homeKey(o) == h then error("Duplicate entry for key 'uq_register_home'", 0) end
            end
        end
    end

    local handlers = {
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
                condition_version = 0, version = 1, created_by = p[9], created_at = p[10], updated_at = p[11] }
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
