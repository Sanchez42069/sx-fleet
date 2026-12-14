-- Fejlmeldinger og service (M6, F3). Enkelt med vilje:
--   * Fejlmelding ved aflevering: "normal" er en bemærkning, "blocking" gør køretøjet "ikke klar". En mekaniker
--     eller flådeansvarlig ophæver alle åbne fejl på køretøjet i terminalen. Lukkes, slettes aldrig.
--   * Service: interval i km. Simpel profil: fra. Balanceret: påmindelse. Realistisk: spærring, til service er
--     meldt udført.
--   * Fysisk tilstand "destroyed" spærrer udlevering (sættes af garagemotoren ud fra målinger).

local Result = require("packages.bridge.core.server.result")

local Condition = {}

local BY_PROFILE = { simple = "off", balanced = "reminder", realistic = "block" }

local function fail(reason)
    return Result.fail("invalid_argument", { details = { reason = reason } })
end

---@param app table
---@param g table { registry, engine }
function Condition.new(app, g)
    local core, cfg = app.core, app.config
    local repo = g.registry.repo
    local c = { faults = {} }

    function c.load()
        local r = repo.faultsOpen()
        if not r.ok then return r end
        for _, f in ipairs(r.data) do
            c.faults[f.vehicle_uid] = c.faults[f.vehicle_uid] or {}
            table.insert(c.faults[f.vehicle_uid], f)
        end
        return Result.ok(true)
    end

    function c.serviceMode()
        local m = cfg.Service.Mode
        if m == "auto" then return BY_PROFILE[cfg.Profile] or "reminder" end
        return m
    end

    ---Meter til næste service (negativ = overskredet).
    function c.serviceRemaining(rt)
        local odometer = rt.trip and rt.trip.odometer or tonumber(rt.row.odometer_m) or 0
        local due = tonumber(rt.row.service_due_m) or cfg.Service.IntervalKm * 1000
        return due - odometer
    end

    ---Hvorfor kan køretøjet ikke udleveres (nil = det kan)?
    function c.issueBlock(rt)
        if rt.row.physical == "destroyed" then return "destroyed" end
        if c.serviceMode() == "block" and c.serviceRemaining(rt) <= 0 then return "service_due" end
        return nil
    end

    local function history(rt, eventType, actor, data)
        return repo.historyStatement({ id = core.newId(), operationId = core.newId(), at = core.clock(),
            type = eventType, subjectType = "vehicle", subjectId = rt.row.vehicle_uid, actorType = actor.type,
            charId = actor.charId, name = actor.name, data = data })
    end

    ---Kontrollerer en fejlmelding fra klienten. Returnerer (fejl, årsag).
    function c.cleanFault(kind, text)
        if kind == nil and (text == nil or text == "") then return nil end
        if kind ~= "normal" and kind ~= "blocking" then return nil, "fault_kind" end
        text = type(text) == "string" and text:gsub("^%s+", ""):gsub("%s+$", "") or ""
        if text == "" or #text > 200 then return nil, "fault_text" end
        return { kind = kind, text = text }
    end

    ---Sætninger til afleveringens transaktion og en funktion, der opdaterer hukommelsen efter commit.
    function c.faultStatements(rt, issueId, actor, fault)
        local now = core.clock()
        local row = { fault_id = core.newId(), vehicle_uid = rt.row.vehicle_uid, kind = fault.kind, text = fault.text,
            reporter_name = actor.name, reported_at = now }
        local statements = {
            repo.faultInsertStatement({ faultId = row.fault_id, vehicleUid = rt.row.vehicle_uid, issueId = issueId,
                kind = fault.kind, text = fault.text, by = actor.charId, name = actor.name, at = now }),
            history(rt, "vehicle.fault_reported", actor, { unit = rt.row.unit, kind = fault.kind, text = fault.text }),
        }
        if fault.kind == "blocking" then
            statements[#statements + 1] = repo.setAvailabilityStatement(rt.row.vehicle_uid, "not_ready", now)
        end
        return statements, function()
            c.faults[rt.row.vehicle_uid] = c.faults[rt.row.vehicle_uid] or {}
            table.insert(c.faults[rt.row.vehicle_uid], row)
            if fault.kind == "blocking" then rt.row.availability = "not_ready" end
        end
    end

    ---Ophæver alle åbne fejl på køretøjet. Et "ikke klar"-køretøj bliver klar igen.
    function c.clearFaults(actor, rt)
        local open = c.faults[rt.row.vehicle_uid]
        if not open or #open == 0 then return fail("no_faults") end
        local now = core.clock()
        local statements = { repo.faultsClearStatement(rt.row.vehicle_uid, now, actor.charId),
            history(rt, "vehicle.faults_cleared", actor, { unit = rt.row.unit, count = #open }) }
        local wasNotReady = rt.row.availability == "not_ready"
        if wasNotReady then
            statements[#statements + 1] = repo.setAvailabilityStatement(rt.row.vehicle_uid, "ready", now)
        end
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db") end
        c.faults[rt.row.vehicle_uid] = nil
        if wasNotReady then rt.row.availability = "ready" end
        return Result.ok({ unit = rt.row.unit, count = #open })
    end

    ---Service udført: næste service om IntervalKm fra det nuværende kilometertal.
    function c.serviceDone(actor, rt)
        if c.serviceMode() == "off" then return fail("service_off") end
        local now = core.clock()
        local odometer = rt.trip and rt.trip.odometer or tonumber(rt.row.odometer_m) or 0
        local due = math.floor(odometer + cfg.Service.IntervalKm * 1000)
        local t = repo.transaction({ repo.setServiceDueStatement(rt.row.vehicle_uid, due, now),
            history(rt, "vehicle.serviced", actor, { unit = rt.row.unit, odometer_m = math.floor(odometer),
                next_m = due }) })
        if not t.ok then return fail("conflict_db") end
        rt.row.service_due_m = due
        return Result.ok({ unit = rt.row.unit })
    end

    ---Felter til terminalens oversigt.
    function c.view(rt)
        local faults = {}
        for _, f in ipairs(c.faults[rt.row.vehicle_uid] or {}) do
            faults[#faults + 1] = { kind = f.kind, text = f.text }
        end
        local mode = c.serviceMode()
        return { physical = rt.row.physical, faults = faults, serviceMode = mode,
            serviceKm = mode ~= "off" and math.floor(c.serviceRemaining(rt) / 1000) or nil }
    end

    return c
end

return Condition
