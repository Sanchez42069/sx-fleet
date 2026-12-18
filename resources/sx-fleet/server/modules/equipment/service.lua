-- Katalog, udstyr og materiel (M8, F5). Enkelt med vilje:
--   * Kataloget står i konfigurationen (Equipment, Kit, Models). Modellens udstyrsprofil kopieres til køretøjet,
--     når det oprettes (eller ved første start efter F5 for ældre køretøjer). Senere katalogændringer ændrer
--     aldrig eksisterende køretøjer.
--   * Udstyr er fastmonteret eller kan eftermonteres. Ikke kompatibelt udstyr har ingen række. Fejl på udstyr er
--     kun en bemærkning og blokerer aldrig udlevering (beslutning 14. december 2026), heller ikke påkrævet udstyr.
--   * Løst materiel står i kataloget og på stamkortet. Optælling og genopfyldning er udskudt.
--   * Udstyr ændres (eftermontering, afmontering, reparation) kun på værkstedet, når køretøjet ikke er udleveret
--     (net.lua kontrollerer værkstedsområdet). Fejl meldes ved bilen.
-- Alle ændringer skrives i én transaktion med historikken.

local Result = require("packages.bridge.core.server.result")

local Equipment = {}

local CONFLICTS = { vehicle_issued = true, clarify = true, equipment_requires = true,
    equipment_required_by = true }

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
-- Produktets standardmodeller (F7): en kunde, der skriver sine egne Models, beholder standardprofilen og
-- standardmodellerne. Kundens poster går forud for standarderne med samme navn.
local function productModels()
    local ok, Product = pcall(require, "shared.product")
    local f = ok and Product.schema and Product.schema.fields
    return f and f.Models and f.Models.default or {}
end

---Standardmodellerne flettes med kundens Models. Purchase.DefaultModels = false: kun kundens modeller (og
---standardprofilen "default", som modeller uden egen profil bruger).
function Equipment.models(cfg)
    local out = {}
    local defaults = (cfg.Purchase or {}).DefaultModels ~= false
    for k, v in pairs(productModels()) do
        if defaults or k:lower() == "default" then out[k:lower()] = v end
    end
    for k, v in pairs(cfg.Models or {}) do out[k:lower()] = v end
    return out
end

---Kan modellen vælges i kataloget? Med Purchase.DefaultModels = false kun modeller i kundens Models.
function Equipment.inCatalog(cfg, model)
    if (cfg.Purchase or {}).DefaultModels ~= false then return true end
    local want = type(model) == "string" and model:lower() or ""
    for k in pairs(cfg.Models or {}) do
        if k:lower() == want and want ~= "default" then return true end
    end
    return false
end

function Equipment.profile(cfg, model)
    local models = Equipment.models(cfg)
    local want = type(model) == "string" and model:lower() or ""
    local base = models.default or { equipment = {}, kit = {} }
    for name, p in pairs(models) do
        if name:lower() == want then
            -- En model med kun navn, pris og billede (F7) bruger standardprofilens udstyr og materiel.
            return { label = p.label, price = p.price, image = p.image, extras = p.extras,
                standardExtras = p.standardExtras,
                equipment = next(p.equipment or {}) and p.equipment or base.equipment,
                kit = next(p.kit or {}) and p.kit or base.kit }
        end
    end
    return base
end

---Modellens navn i brugerfladen (F7): label fra Models, ellers spawnnavnet.
function Equipment.label(cfg, model)
    local p = Equipment.profile(cfg, model)
    return (p.label and p.label ~= "") and p.label or tostring(model)
end

---Kopierer modellens profil til køretøjet. Returnerer (sætninger, udstyrsrækker, materielrækker).
---installs (F7): udstyr, der monteres ved køb (standard og valgte tilvalg). Fastmonteret er altid monteret.
function Equipment.snapshot(repo, cfg, uid, model, now, installs)
    local p = Equipment.profile(cfg, model)
    installs = installs or {}
    local statements, eq, kit = {}, {}, {}
    for _, id in ipairs(sortedKeys(p.equipment)) do
        local fit = p.equipment[id]
        if fit.mode ~= "none" and (cfg.Equipment or {})[id] then
            local on = fit.mode == "fixed" or installs[id] == true
            local row = { vehicle_uid = uid, item = id, compat = fit.mode, is_required = fit.required and 1 or 0,
                installed = on and 1 or 0, func_state = "ok" }
            statements[#statements + 1] = repo.equipmentInsertStatement({ vehicleUid = uid, item = id,
                compat = fit.mode, required = fit.required, installed = on }, now)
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
---Det monterede udstyr som { id = true } (statebaggen sxFleetEquip). rows: udstyrsrækker for ét køretøj.
function Equipment.mounted(rows)
    local out = {}
    for _, row in pairs(rows or {}) do
        if row.installed == true or tonumber(row.installed) == 1 then out[row.item] = true end
    end
    return out
end

---Sætter det monterede udstyr på bilen i spillet (ejeren 18. december 2026): sx-bifrost og sx-anpg læser
---statebaggen sxFleetEquip, fx { bifrost = true, anpg = true }, og afgør derefter, om bilen har Bifrost og ANPG.
function Equipment.publish(n, entity, rows)
    if not entity or not n.Entity then return end
    local eq = Equipment.mounted(rows)
    pcall(function() n.Entity(entity).state:set("sxFleetEquip", eq, true) end)
end

function Equipment.new(app, g)
    local core, cfg = app.core, app.config
    local repo, engine = g.registry.repo, g.engine
    local e = { eq = {}, kit = {} }

    local function publish(rt)
        if rt.entity then Equipment.publish(app.natives, rt.entity, e.eq[rt.row.vehicle_uid]) end
    end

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
            publish(rt) -- køretøjer, der blev indlæst, før udstyret var læst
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

    ---Påkrævet udstyr, der mangler eller fejler (navnet), ellers nil. Kun til visning: det blokerer ikke udlevering.
    function e.requiredFault(rt)
        ensure(rt)
        for _, id in ipairs(sortedKeys(e.eq[rt.row.vehicle_uid])) do
            local row = e.eq[rt.row.vehicle_uid][id]
            if flag(row.is_required) and (not flag(row.installed) or row.func_state == "fault") then
                return labelOf("Equipment", id)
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
        publish(rt)
        return Result.ok({ unit = rt.row.unit, item = labelOf("Equipment", row.item) })
    end

    function e.install(actor, rt, id)
        local row, err = itemOf(rt, id)
        if not row then return err end
        local blocked = canChange(rt)
        if blocked then return blocked end
        if row.compat ~= "retrofit" then return fail("equipment_fixed") end
        if flag(row.installed) then return fail("equipment_installed") end
        -- Udstyr med requires (fx ANPG kræver Bifrost) monteres kun, når det andet udstyr er monteret.
        local mine = e.eq[rt.row.vehicle_uid] or {}
        for _, need in ipairs((cfg.Equipment[id] or {}).requires or {}) do
            if not (mine[need] and flag(mine[need].installed)) then
                return fail("equipment_requires", { item = (cfg.Equipment[id] or {}).label or id,
                    needs = (cfg.Equipment[need] or {}).label or need })
            end
        end
        return setEquipment(actor, rt, row, true, "ok", nil, "equipment.installed")
    end

    function e.remove(actor, rt, id)
        local row, err = itemOf(rt, id)
        if not row then return err end
        local blocked = canChange(rt)
        if blocked then return blocked end
        if row.compat == "fixed" then return fail("equipment_fixed") end
        if not flag(row.installed) then return fail("equipment_not_installed") end
        -- Bifrost afmonteres ikke, mens ANPG (eller andet udstyr, der kræver det) er monteret.
        for other, x in pairs(e.eq[rt.row.vehicle_uid] or {}) do
            if flag(x.installed) then
                for _, need in ipairs((cfg.Equipment[other] or {}).requires or {}) do
                    if need == id then
                        return fail("equipment_required_by", { item = (cfg.Equipment[id] or {}).label or id,
                            by = (cfg.Equipment[other] or {}).label or other })
                    end
                end
            end
        end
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
        return { equipment = equipment, kit = kit, kitShort = short, requiredFault = e.requiredFault(rt) }
    end

    return e
end

return Equipment
