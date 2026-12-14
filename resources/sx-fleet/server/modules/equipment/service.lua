-- Katalog, udstyr og materiel (M8, F5). Enkelt med vilje:
--   * Kataloget står i konfigurationen (Equipment, Kit, Models). Modellens udstyrsprofil kopieres til køretøjet,
--     når det oprettes (eller ved første start efter F5 for ældre køretøjer). Senere katalogændringer ændrer
--     aldrig eksisterende køretøjer.
--   * Udstyr er fastmonteret eller kan eftermonteres. Ikke kompatibelt udstyr har ingen række. Kun påkrævet
--     udstyr, der mangler eller fejler, gør køretøjet ikke driftsklart (spærrer udlevering).
--   * Manglende eller beskadiget løst materiel er kun en bemærkning.
--   * Udstyr og materiel ændres (eftermontering, afmontering, reparation, genopfyldning) kun på værkstedet, når
--     køretøjet ikke er udleveret (net.lua kontrollerer værkstedsområdet). Fejl og optælling meldes ved bilen.
-- Alle ændringer skrives i én transaktion med historikken.

local Result = require("packages.bridge.core.server.result")

local Equipment = {}

local CONFLICTS = { vehicle_issued = true, clarify = true }

local function fail(reason, details)
    details = details or {}
    details.reason = reason
    return Result.fail(CONFLICTS[reason] and "conflict" or "invalid_argument", { details = details })
end

local function flag(v) return v == true or v == 1 or v == "1" end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end

---Modellens udstyrsprofil (modelnavnet sammenlignes uden forskel på store og små bogstaver). Modeller uden egen
---profil bruger "default".
function Equipment.profile(cfg, model)
    local models = cfg.Models or {}
    local want = type(model) == "string" and model:lower() or ""
    for name, p in pairs(models) do
        if name:lower() == want then return p end
    end
    return models.default or { equipment = {}, kit = {} }
end

---Kopierer modellens profil til køretøjet. Returnerer (sætninger, udstyrsrækker, materielrækker).
function Equipment.snapshot(repo, cfg, uid, model, now)
    local p = Equipment.profile(cfg, model)
    local statements, eq, kit = {}, {}, {}
    for _, id in ipairs(sortedKeys(p.equipment)) do
        local fit = p.equipment[id]
        if fit.mode ~= "none" and (cfg.Equipment or {})[id] then
            local row = { vehicle_uid = uid, item = id, compat = fit.mode, is_required = fit.required and 1 or 0,
                installed = fit.mode == "fixed" and 1 or 0, func_state = "ok" }
            statements[#statements + 1] = repo.equipmentInsertStatement({ vehicleUid = uid, item = id,
                compat = fit.mode, required = fit.required, installed = fit.mode == "fixed" }, now)
            eq[id] = row
        end
    end
    for _, id in ipairs(sortedKeys(p.kit)) do
        local n = math.floor(tonumber(p.kit[id]) or 0)
        if n > 0 and (cfg.Kit or {})[id] then
            statements[#statements + 1] = repo.kitInsertStatement(uid, id, n, now)
            kit[id] = { vehicle_uid = uid, item = id, standard_qty = n, quantity = n, damaged = 0 }
        end
    end
    statements[#statements + 1] = repo.setEquipmentAtStatement(uid, now)
    return statements, eq, kit
end

---@param app table
---@param g table { registry, engine, issue? }
function Equipment.new(app, g)
    local core, cfg = app.core, app.config
    local repo, engine = g.registry.repo, g.engine
    local e = { eq = {}, kit = {} }

    local function put(map, row)
        map[row.vehicle_uid] = map[row.vehicle_uid] or {}
        map[row.vehicle_uid][row.item] = row
    end

    local function history(rt, eventType, actor, data)
        data.unit = rt.row.unit
        return repo.historyStatement({ id = core.newId(), operationId = core.newId(), at = core.clock(),
            type = eventType, subjectType = "vehicle", subjectId = rt.row.vehicle_uid,
            actorType = actor and actor.type or "system", charId = actor and actor.charId,
            name = actor and actor.name, data = data })
    end

    ---Køretøjer fra før F5 får deres models profil én gang (historik "equipment.initialized").
    local function initialize(rt)
        local now = core.clock()
        local statements, eq, kit = Equipment.snapshot(repo, cfg, rt.row.vehicle_uid, rt.row.model, now)
        statements[#statements + 1] = history(rt, "equipment.initialized", nil,
            { model = rt.row.model, equipment = sortedKeys(eq), kit = sortedKeys(kit) })
        local t = repo.transaction(statements)
        if not t.ok then return t end
        e.eq[rt.row.vehicle_uid], e.kit[rt.row.vehicle_uid] = eq, kit
        rt.row.equipment_at = now
        return Result.ok(true)
    end

    function e.load()
        for _, q in ipairs({ { repo.equipmentAll(), e.eq }, { repo.kitAll(), e.kit } }) do
            if not q[1].ok then return q[1] end
            for _, row in ipairs(q[1].data) do put(q[2], row) end
        end
        local count = 0
        for _, rt in pairs(engine.vehicles) do
            if rt.row.equipment_at == nil and rt.row.archived_at == nil then
                local r = initialize(rt)
                if not r.ok then return r end
                count = count + 1
            end
        end
        return Result.ok(count)
    end

    ---Udstyr og materiel for køretøjet. Et køretøj oprettet efter start hentes fra databasen første gang.
    local function ensure(rt)
        local uid = rt.row.vehicle_uid
        if e.eq[uid] or e.kit[uid] then return end
        if rt.row.equipment_at == nil then
            initialize(rt)
            return
        end
        e.eq[uid], e.kit[uid] = {}, {}
        local a, b = repo.equipmentOf(uid), repo.kitOf(uid)
        for _, row in ipairs(a.ok and a.data or {}) do put(e.eq, row) end
        for _, row in ipairs(b.ok and b.data or {}) do put(e.kit, row) end
    end

    local function labelOf(kind, id)
        local entry = (cfg[kind] or {})[id]
        return entry and entry.label or id
    end

    ---Hvorfor er køretøjet ikke driftsklart på grund af udstyr (nil = det er det)? Returnerer også udstyrets navn.
    function e.issueBlock(rt)
        ensure(rt)
        for _, id in ipairs(sortedKeys(e.eq[rt.row.vehicle_uid])) do
            local row = e.eq[rt.row.vehicle_uid][id]
            if flag(row.is_required) and (not flag(row.installed) or row.func_state == "fault") then
                return "equipment_required", labelOf("Equipment", id)
            end
        end
        return nil
    end

    -- Udstyr og materiel ændres kun på stationen eller værkstedet, når køretøjet ikke er udleveret.
    local function canChange(rt)
        if g.issue and g.issue.active[rt.row.vehicle_uid] then return fail("vehicle_issued") end
        if rt.state == "clarify" then return fail("clarify") end
        return nil
    end

    local function itemOf(rt, id)
        ensure(rt)
        local row = (e.eq[rt.row.vehicle_uid] or {})[id]
        if not row then return nil, fail("equipment_incompatible") end
        return row
    end

    local function setEquipment(actor, rt, row, installed, func, text, eventType)
        local now = core.clock()
        local t = repo.transaction({
            repo.equipmentSetStatement(rt.row.vehicle_uid, row.item, installed, func, text, now),
            history(rt, eventType, actor, { item = row.item, label = labelOf("Equipment", row.item), text = text }),
        })
        if not t.ok then return fail("conflict_db") end
        row.installed, row.func_state, row.fault_text = installed and 1 or 0, func, text
        return Result.ok({ unit = rt.row.unit, item = labelOf("Equipment", row.item) })
    end

    function e.install(actor, rt, id)
        local row, err = itemOf(rt, id)
        if not row then return err end
        local blocked = canChange(rt)
        if blocked then return blocked end
        if row.compat ~= "retrofit" then return fail("equipment_fixed") end
        if flag(row.installed) then return fail("equipment_installed") end
        return setEquipment(actor, rt, row, true, "ok", nil, "equipment.installed")
    end

    function e.remove(actor, rt, id)
        local row, err = itemOf(rt, id)
        if not row then return err end
        local blocked = canChange(rt)
        if blocked then return blocked end
        if row.compat == "fixed" then return fail("equipment_fixed") end
        if not flag(row.installed) then return fail("equipment_not_installed") end
        return setEquipment(actor, rt, row, false, "ok", nil, "equipment.removed")
    end

    ---Fejl på installeret udstyr kan meldes når som helst (også af betjenten under udleveringen).
    function e.report(actor, rt, id, text)
        local row, err = itemOf(rt, id)
        if not row then return err end
        if not flag(row.installed) then return fail("equipment_not_installed") end
        if row.func_state == "fault" then return fail("equipment_fault_open") end
        text = type(text) == "string" and text:gsub("^%s+", ""):gsub("%s+$", "") or ""
        if #text > 200 then return fail("fault_text") end
        return setEquipment(actor, rt, row, true, "fault", text ~= "" and text or nil, "equipment.fault")
    end

    function e.repair(actor, rt, id)
        local row, err = itemOf(rt, id)
        if not row then return err end
        local blocked = canChange(rt)
        if blocked then return blocked end
        if row.func_state ~= "fault" then return fail("equipment_no_fault") end
        return setEquipment(actor, rt, row, true, "ok", nil, "equipment.repaired")
    end

    ---Optælling: counts = { { item, quantity, damaged }, ... }. Kun materiel, køretøjet har.
    function e.count(actor, rt, counts)
        ensure(rt)
        local kit = e.kit[rt.row.vehicle_uid] or {}
        if #counts == 0 then return fail("kit_empty") end
        local now, statements, changes = core.clock(), {}, {}
        for _, c in ipairs(counts) do
            local row = kit[c.item]
            if not row then return fail("kit_unknown", { item = c.item }) end
            if c.damaged > c.quantity then return fail("kit_damaged") end
            statements[#statements + 1] = repo.kitSetStatement(rt.row.vehicle_uid, c.item, c.quantity, c.damaged,
                actor.name, now)
            changes[#changes + 1] = { row = row, quantity = c.quantity, damaged = c.damaged }
        end
        local short = {}
        for _, ch in ipairs(changes) do
            local std = tonumber(ch.row.standard_qty) or 0
            if ch.quantity - ch.damaged < std then short[#short + 1] = ch.row.item end
        end
        statements[#statements + 1] = history(rt, "kit.counted", actor, { items = #changes, short = short })
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db") end
        for _, ch in ipairs(changes) do
            ch.row.quantity, ch.row.damaged, ch.row.counted_name, ch.row.counted_at =
                ch.quantity, ch.damaged, actor.name, now
        end
        return Result.ok({ unit = rt.row.unit })
    end

    ---Genopfyldning: manglende og beskadiget materiel erstattes, så antallet svarer til standarden.
    function e.refill(actor, rt)
        ensure(rt)
        local blocked = canChange(rt)
        if blocked then return blocked end
        local now, statements, rows = core.clock(), {}, {}
        for _, id in ipairs(sortedKeys(e.kit[rt.row.vehicle_uid])) do
            local row = e.kit[rt.row.vehicle_uid][id]
            local std = tonumber(row.standard_qty) or 0
            if (tonumber(row.quantity) or 0) ~= std or (tonumber(row.damaged) or 0) > 0 then
                statements[#statements + 1] = repo.kitSetStatement(rt.row.vehicle_uid, id, std, 0, actor.name, now)
                rows[#rows + 1] = row
            end
        end
        if #rows == 0 then return fail("kit_nothing") end
        local items = {}
        for _, row in ipairs(rows) do items[#items + 1] = row.item end
        statements[#statements + 1] = history(rt, "kit.refilled", actor, { items = items })
        local t = repo.transaction(statements)
        if not t.ok then return fail("conflict_db") end
        for _, row in ipairs(rows) do
            row.quantity, row.damaged, row.counted_name, row.counted_at = row.standard_qty, 0, actor.name, now
        end
        return Result.ok({ unit = rt.row.unit })
    end

    ---Felter til terminalens oversigt.
    function e.view(rt)
        ensure(rt)
        local uid = rt.row.vehicle_uid
        local equipment, kit, short = {}, {}, 0
        for _, id in ipairs(sortedKeys(e.eq[uid])) do
            local row = e.eq[uid][id]
            equipment[#equipment + 1] = { item = id, label = labelOf("Equipment", id), compat = row.compat,
                required = flag(row.is_required), installed = flag(row.installed), func = row.func_state,
                text = row.fault_text }
        end
        for _, id in ipairs(sortedKeys(e.kit[uid])) do
            local row = e.kit[uid][id]
            local item = { item = id, label = labelOf("Kit", id), standard = tonumber(row.standard_qty) or 0,
                quantity = tonumber(row.quantity) or 0, damaged = tonumber(row.damaged) or 0 }
            if item.quantity - item.damaged < item.standard then short = short + 1 end
            kit[#kit + 1] = item
        end
        table.sort(equipment, function(a, b) return a.label < b.label end)
        table.sort(kit, function(a, b) return a.label < b.label end)
        local _, blockLabel = e.issueBlock(rt)
        return { equipment = equipment, kit = kit, kitShort = short, equipmentBlock = blockLabel }
    end

    return e
end

return Equipment
