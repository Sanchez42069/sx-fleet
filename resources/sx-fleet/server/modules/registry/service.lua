-- Køretøjsregistret (M1, F1): identiteter, vognnummerserier, stelnumre og automatiske plader.
--   * vehicleUid (ULID) er den tekniske nøgle. Stelnummer og vognnummer er unikke og genbruges aldrig.
--   * Oprettelser behandles én ad gangen i kernens kø (nøgle "registry"). Databasens unikke nøgler er den
--     endelige beskyttelse: en kollision afviser hele transaktionen, og intet skrives halvt.
--   * Hver oprettelse skrives i historikken i samme transaktion med sin egen operations-id.

local Result = require("packages.bridge.core.server.result")
local Equipment = require("server.modules.equipment.service")
local RepoModule = require("server.modules.registry.repo")

local Registry = {}

---Formaterer et vognnummer: "Bravo 01", "Kilo Lima 12", "07" (serie uden navn).
function Registry.unit(series, n, digits)
    local num = ("%0" .. tostring(digits or 2) .. "d"):format(n)
    if series == nil or series == "" then return num end
    return series .. " " .. num
end

---Vognnummer efter formatet (F7, ADR-0014): {series}, {district} og {n} (med mindst `digits` cifre). Dobbelte
---mellemrum fjernes, så en serie uden navn giver fx "11 07".
function Registry.formatUnit(format, series, district, n, digits)
    local num = ("%0" .. tostring(digits or 2) .. "d"):format(n)
    local out = format:gsub("{series}", function() return series or "" end)
        :gsub("{district}", function() return district or "" end):gsub("{n}", function() return num end)
    return (out:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

---Kan nummerformatet bruges sikkert? Returnerer nil eller årsagen. Ugyldigt format blokerer kun nye køb.
function Registry.numberingProblem(cfg)
    local nb = cfg.Numbering or {}
    local f = nb.Format or ""
    local rest = f:gsub("{series}", ""):gsub("{district}", ""):gsub("{n}", "")
    if rest:find("[{}]") then return "unknown_token" end
    if not f:find("{n}", 1, true) then return "missing_n" end
    if nb.PerDistrict and not f:find("{district}", 1, true) then return "missing_district" end
    -- Kategorier med samme bogstavkode deler tæller. Uden {series} skal alle kategorier dele én tæller.
    if not f:find("{series}", 1, true) then return "missing_series" end
    for _, c in pairs(cfg.Categories or {}) do
        if #Registry.formatUnit(f, c.series, "0000", 10 ^ (c.digits or 2) * 10, c.digits) > 24 then
            return "too_long"
        end
    end
    return nil
end

-- Danske plader (noter 14. december 2026): to bogstaver uden I og Q og fem cifre 10000–99999, fx AB12345.
local LETTERS = "ABCDEFGHJKLMNOPRSTUVWXYZ"
function Registry.randomPlate(rand, blocked)
    for _ = 1, 50 do
        local a, b = rand(1, #LETTERS), rand(1, #LETTERS)
        local pre = LETTERS:sub(a, a) .. LETTERS:sub(b, b)
        if not (blocked or {})[pre] then return ("%s%05d"):format(pre, rand(10000, 99999)) end
    end
    return nil
end

---Stelnummer: præfiks + år + 10-cifret løbenummer (17 tegn).
function Registry.vin(prefix, year, n)
    return ("%s%04d%010d"):format(prefix, year, n)
end

---Automatisk plade ud fra formatet, fx "FL{n:5}" og 7 → "FL00007". Højst 8 tegn.
function Registry.plate(format, n)
    local out = format:gsub("{n:(%d)}", function(d) return ("%0" .. d .. "d"):format(n) end)
    out = out:gsub("{n}", tostring(n))
    return out:upper()
end

---Normaliserer en plade som GTA viser den (store bogstaver, højst 8 tegn).
function Registry.normalizePlate(plate)
    if type(plate) ~= "string" then return nil end
    local p = plate:upper():gsub("^%s+", ""):gsub("%s+$", "")
    if p == "" or #p > 8 or not p:match("^[%w ]+$") then return nil end
    return p
end

---@param app table
---@param deps { stations: table }
function Registry.new(app, deps)
    local n, core = app.natives, app.core
    local cfg = app.config
    local repo = RepoModule.new({ db = app.db, encode = n.json.encode, decode = n.json.decode })
    local reg = { repo = repo }

    local function year()
        return tonumber(n.os and n.os.date and n.os.date("%Y") or os.date("%Y")) or 2026
    end

    local CONFLICTS = { space_taken = true, plate_in_use = true }
    -- Forretningsfejl som bridgens fejlkoder (invalid_argument eller conflict) med årsagen i details.reason.
    local function fail(reason, details)
        details = details or {}
        details.reason = reason
        return Result.fail(CONFLICTS[reason] and "conflict" or "invalid_argument", { details = details })
    end

    local blockedPlates = {}
    for _, b in ipairs(cfg.Register.PlateBlocked or {}) do blockedPlates[b:upper()] = true end

    ---Opretter et køretøj. a: { category, model, station?, space?, plate?, actor = { type, charId?, name? } }
    ---cb(result) kaldes, når køen har behandlet oprettelsen. data = rækken fra databasen.
    function reg.create(a, cb)
        core.queue.push("registry", function()
            cb(reg.createNow(a))
        end)
    end

    function reg.createNow(a)
        local p = reg.prepare(a)
        if not p.ok then return p end
        local t = repo.transaction(p.data.statements)
        if not t.ok then
            return Result.fail("conflict", { details = { reason = "unique_or_db", code = t.err.code } })
        end
        local row = repo.get(p.data.v.vehicleUid)
        if not row.ok or not row.data then return Result.fail("internal", { details = { reason = "reload" } }) end
        return Result.ok(row.data)
    end

    ---Forbereder en oprettelse uden at skrive (F7): tællere, identiteter og sætninger til én transaktion.
    ---Ekstra felter: district (kredsens nummer: nyt nummerformat), installs (udstyr ved køb), funding (konto),
    ---history (ekstra data i historikken). Returnerer { v, statements }.
    function reg.prepare(a)
        local catCfg = cfg.Categories[a.category or ""]
        if not catCfg then return fail("unknown_category", { category = a.category }) end
        -- Modelnavne sammenlignes uden forskel på store og små bogstaver (GTA's hash er det også). Registret gemmer
        -- navnet, som det står i kategorien.
        local modelOk = false
        for _, m in ipairs(catCfg.models) do
            if type(a.model) == "string" and m:lower() == a.model:lower() then
                modelOk = true
                a.model = m
            end
        end
        if not modelOk then return fail("model_not_allowed", { category = a.category, model = a.model }) end
        local station, space = a.station, a.space
        if station then
            local st = deps.stations.get(station)
            if not st then return fail("unknown_station", { station = station }) end
            if space then
                local sp = st.spaceById[space]
                if not sp then return fail("unknown_space", { station = station, space = space }) end
                if not deps.stations.spaceAllows(sp, a.category) then
                    return fail("space_category", { space = space, category = a.category })
                end
                local used = repo.spaceInUse(station, space)
                if not used.ok then return used end
                if used.data then return fail("space_taken", { station = station, space = space }) end
            end
        elseif space then
            return fail("space_without_station")
        end
        local now = core.clock()
        local plate
        if a.plate then
            plate = Registry.normalizePlate(a.plate)
            if not plate then return fail("invalid_plate", { plate = a.plate }) end
        end
        local statements = {}
        local function nextValue(key)
            local r = repo.seriesNext(key, now)
            if r.ok then statements[#statements + 1] = repo.seriesBumpStatement(key, r.data, now) end
            return r
        end
        local vinN = nextValue("vin")
        if not vinN.ok then return vinN end
        local seriesId = catCfg.series == "" and ("#" .. a.category) or catCfg.series
        local unitKey = "unit:" .. seriesId
        local perDistrict = a.district and cfg.Numbering.PerDistrict
        if perDistrict then unitKey = unitKey .. ":" .. a.district end
        local unitN = nextValue(unitKey)
        if not unitN.ok then return unitN end
        if not plate and cfg.Register.PlateFormat == "random" then
            for _ = 1, 20 do
                local candidate = Registry.randomPlate(math.random, blockedPlates)
                local used = candidate and repo.plateEver(candidate)
                if used and used.ok and not used.data then
                    plate = candidate
                    break
                end
            end
            if not plate then return fail("plate_exhausted") end
        elseif not plate then
            local plateN = nextValue("plate")
            if not plateN.ok then return plateN end
            plate = Registry.plate(cfg.Register.PlateFormat, plateN.data)
        end
        local radio
        if a.radio ~= false then
            local pc = cfg.Purchase or {}
            local radioN = nextValue("radio")
            if not radioN.ok then return radioN end
            local value = (pc.RadioFirst or 5100001) + radioN.data - 1
            if value > (pc.RadioLast or 5199999) then return fail("radio_exhausted") end
            radio = tostring(value)
        end
        local inUse = repo.plateInUse(plate)
        if not inUse.ok then return inUse end
        if inUse.data then return fail("plate_in_use", { plate = plate }) end
        local v = {
            vehicleUid = core.newId(),
            vin = Registry.vin(cfg.Register.VinPrefix, year(), vinN.data),
            unit = a.district and Registry.formatUnit(cfg.Numbering.Format, catCfg.series, a.district, unitN.data,
                catCfg.digits) or Registry.unit(catCfg.series, unitN.data, catCfg.digits),
            category = a.category, model = a.model, plate = plate, station = station, space = space,
            createdBy = a.actor and (a.actor.charId or a.actor.type) or "system",
        }
        statements[#statements + 1] = repo.insertStatement(v, now)
        if radio then statements[#statements + 1] = repo.setRadioStatement(v.vehicleUid, radio, now) end
        if a.funding then statements[#statements + 1] = repo.setFundingStatement(v.vehicleUid, a.funding, now) end
        v.radio = radio
        -- Modellens udstyrsprofil kopieres til køretøjet (F5). Senere katalogændringer ændrer det ikke.
        for _, st in ipairs((Equipment.snapshot(repo, cfg, v.vehicleUid, a.model, now, a.installs))) do
            statements[#statements + 1] = st
        end
        statements[#statements + 1] = repo.historyStatement({ id = core.newId(), operationId = v.vehicleUid,
            at = now, type = "vehicle.created", subjectType = "vehicle", subjectId = v.vehicleUid,
            actorType = a.actor and a.actor.type or "system", charId = a.actor and a.actor.charId,
            name = a.actor and a.actor.name,
            data = { vin = v.vin, unit = v.unit, plate = plate, category = a.category, model = a.model,
                station = station, space = space, radio = radio, order = a.history } })
        return Result.ok({ v = v, statements = statements })
    end

    function reg.listActive() return repo.listActive() end
    function reg.get(uid) return repo.get(uid) end

    ---Gemmer standen og en historikpost i én transaktion.
    function reg.saveCondition(uid, condition, event)
        local now = core.clock()
        local statements = { repo.saveConditionStatement(uid, condition, now) }
        if event then
            statements[#statements + 1] = repo.historyStatement({ id = core.newId(), operationId = core.newId(),
                at = now, type = event.type, subjectType = "vehicle", subjectId = uid,
                actorType = event.actorType or "system", data = event.data })
        end
        return repo.transaction(statements)
    end

    function reg.saveTrip(uid, odometer, position)
        return repo.transaction({ repo.saveTripStatement(uid, odometer, position, core.clock()) })
    end

    ---Fysisk tilstand ud fra målinger (intakt, beskadiget, ødelagt) med historik.
    function reg.setPhysical(uid, physical, from, unit)
        local now = core.clock()
        return repo.transaction({ repo.setPhysicalStatement(uid, physical, now),
            repo.historyStatement({ id = core.newId(), operationId = core.newId(), at = now,
                type = "condition.physical", subjectType = "vehicle", subjectId = uid, actorType = "system",
                data = { unit = unit, from = from, to = physical } }) })
    end

    ---Skriver en historikpost alene (fx teknisk tab, afklaring).
    function reg.history(uid, eventType, data, actor)
        local now = core.clock()
        return repo.transaction({ repo.historyStatement({ id = core.newId(), operationId = core.newId(), at = now,
            type = eventType, subjectType = "vehicle", subjectId = uid,
            actorType = actor and actor.type or "system", charId = actor and actor.charId,
            name = actor and actor.name, data = data }) })
    end

    return reg
end

return Registry
