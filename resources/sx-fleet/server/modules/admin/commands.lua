-- Administrative kommandoer (F1). Serverkonsollen, eller spillere med handlingen admin.vehicles
-- (standard: ACE sx-fleet.admin). Svar til spillere skrives i deres F8-konsol.
--
--   sx-fleet:vehicle create <kategori> <model> <station> <plads> [plade]
--   sx-fleet:vehicle list [station]
--   sx-fleet:vehicle info <vognnr. | plade>
--   sx-fleet:vehicle clarify <vognnr. | plade> <adopt | remove | release>
--   sx-fleet:vehicle end <vognnr. | plade>   afslut en udlevering administrativt (fx bil væk)
--   sx-fleet:vehicle renumber [apply]   gamle vognnumre i det nuværende format (ønske 49). Uden apply: kun visning
--   sx-fleet:garage                    garagemotorens status

local Garage = require("server.modules.garage.init")
local Renumber = require("server.modules.registry.renumber")

local Commands = {}

---@param app table
function Commands.start(app)
    local n, res = app.natives, app.resource

    local function reply(src, key, params)
        local text = app:t(key, params or {})
        if src == 0 then app.log:info(text) else n.TriggerClientEvent(res .. ":cl:admin:print", src, text) end
    end

    local function allowed(src)
        if src == 0 then return true end
        local d = app.access.Can(src, "admin.vehicles", {})
        return d.ok and d.data.allowed == true
    end

    local function actor(src)
        if src == 0 then return { type = "system", name = "console" } end
        local char = app.framework.GetCharacterId(src)
        return { type = "player", charId = char.ok and char.data or nil, name = n.GetPlayerName(src) }
    end

    local function describe(rt)
        local r = rt.row
        return { unit = r.unit, plate = r.plate, model = r.model, category = r.category,
            station = r.station or "-", space = r.space or "-", state = app:t("garage.state." .. rt.state),
            availability = r.availability, vin = r.vin }
    end

    local function ready(src)
        local g = Garage.current
        if not g or g.disabled then
            reply(src, "garage.cmd.disabled")
            return nil
        end
        return g
    end

    n.RegisterCommand("sx-fleet:vehicle", function(source, args)
        local src = tonumber(source) or 0
        if not allowed(src) then return reply(src, "garage.cmd.denied") end
        local g = ready(src)
        if not g then return end
        args = args or {}
        local sub = args[1]
        if sub == "create" then
            local a = { category = args[2], model = args[3], station = args[4], space = args[5], plate = args[6],
                actor = actor(src) }
            if not a.category or not a.model or not a.station or not a.space then
                return reply(src, "garage.cmd.usage")
            end
            g.registry.create(a, function(r)
                if not r.ok then
                    local d = r.err.details or {}
                    return reply(src, "garage.cmd.create_failed", { code = d.reason or r.err.code,
                        details = n.json.encode(d) })
                end
                local rt = g.engine.add(r.data)
                app.core.audit({ actorType = src == 0 and "system" or "player", charId = a.actor.charId,
                    resource = src == 0 and "console" or nil, action = "admin.vehicles", objectType = "vehicle",
                    objectId = r.data.vehicle_uid, data = { op = "create", unit = r.data.unit } })
                reply(src, "garage.cmd.created", describe(rt))
            end)
        elseif sub == "list" then
            local list = {}
            for _, rt in pairs(g.engine.vehicles) do
                if not args[2] or rt.row.station == args[2] then list[#list + 1] = rt end
            end
            table.sort(list, function(x, y) return x.row.unit < y.row.unit end)
            if #list == 0 then return reply(src, "garage.cmd.empty") end
            for _, rt in ipairs(list) do reply(src, "garage.cmd.line", describe(rt)) end
        elseif sub == "info" then
            local rt = g.engine.byUnit(table.concat(args, " ", 2))
            if not rt then return reply(src, "garage.cmd.not_found") end
            reply(src, "garage.cmd.info", describe(rt))
            if rt.clarify then reply(src, "garage.cmd.clarify_reason", { reason = rt.clarify.reason }) end
            local issue = g.issue and g.issue.issueOf(rt)
            if issue then reply(src, "garage.cmd.issued_to", { name = issue.holder_name or issue.char_id }) end
        elseif sub == "clarify" then
            local action = args[#args]
            local rt = g.engine.byUnit(table.concat(args, " ", 2, #args - 1))
            if not rt then return reply(src, "garage.cmd.not_found") end
            local ok, why = g.engine.resolveClarify(rt, action, actor(src))
            if not ok then return reply(src, "garage.cmd.clarify_failed", { reason = why }) end
            reply(src, "garage.cmd.clarified", { unit = rt.row.unit, action = action })
        elseif sub == "end" then
            local rt = g.engine.byUnit(table.concat(args, " ", 2))
            if not rt then return reply(src, "garage.cmd.not_found") end
            if not g.issue then return reply(src, "garage.cmd.disabled") end
            local r = g.issue.endIssue(actor(src), rt, "admin")
            if not r.ok then
                return reply(src, "garage.cmd.end_failed", { reason = (r.err.details or {}).reason or r.err.code })
            end
            app.core.audit({ actorType = src == 0 and "system" or "player", resource = src == 0 and "console" or nil,
                action = "admin.vehicles", objectType = "vehicle", objectId = rt.row.vehicle_uid,
                data = { op = "end", unit = rt.row.unit } })
            reply(src, "garage.cmd.ended", { unit = rt.row.unit })
        elseif sub == "renumber" then
            local repo = g.registry.repo
            local cfg = app.config
            local org = require("server.modules.org").current
            local function districtOf(stationId)
                local key = org and org.districtOf(stationId)
                return key and cfg.Districts[key] or nil
            end
            local all = repo.allUnits()
            if not all.ok then return reply(src, "garage.cmd.renumber_failed", { reason = all.err.code }) end
            local used, rows = {}, {}
            for _, r in ipairs(all.data) do used[r.unit] = r.vehicle_uid end
            for _, rt in pairs(g.engine.vehicles) do rows[#rows + 1] = rt.row end
            local plan = Renumber.plan(cfg, rows, used, districtOf)
            for _, c in ipairs(plan.changes) do reply(src, "garage.cmd.renumber_line", c) end
            for _, k in ipairs(plan.skipped) do
                reply(src, "garage.cmd.renumber_skipped", { unit = k.unit, to = k.to or "-", reason = k.reason })
            end
            if #plan.changes == 0 then return reply(src, "garage.cmd.renumber_none") end
            if args[2] ~= "apply" then
                return reply(src, "garage.cmd.renumber_dry", { count = #plan.changes })
            end
            local now, op = app.core.clock(), app.core.newId()
            local a = actor(src)
            local statements = {}
            for _, c in ipairs(plan.changes) do
                statements[#statements + 1] = repo.renumberStatement(c.uid, c.from, c.to, now)
                statements[#statements + 1] = repo.historyStatement({ id = app.core.newId(),
                    operationId = app.core.newId(),
                    at = now, type = "vehicle.renumbered", subjectType = "vehicle", subjectId = c.uid,
                    actorType = a.type, charId = a.charId, name = a.name, data = { from = c.from, unit = c.to } })
            end
            local keys = {}
            for key in pairs(plan.counters) do keys[#keys + 1] = key end
            table.sort(keys)
            for _, key in ipairs(keys) do
                statements[#statements + 1] = repo.seriesRaiseStatement(key, plan.counters[key], now)
            end
            local t = repo.transaction(statements)
            if not t.ok then return reply(src, "garage.cmd.renumber_failed", { reason = t.err.code }) end
            for _, c in ipairs(plan.changes) do
                local rt = g.engine.vehicles[c.uid]
                if rt then
                    rt.row.unit = c.to
                    if rt.entity and n.Entity then
                        pcall(function() n.Entity(rt.entity).state:set("sxFleet", c.to, true) end)
                    end
                end
            end
            app.core.audit({ actorType = src == 0 and "system" or "player", resource = src == 0 and "console" or nil,
                action = "admin.vehicles", objectType = "vehicle", objectId = op,
                data = { op = "renumber", count = #plan.changes } })
            reply(src, "garage.cmd.renumbered", { count = #plan.changes })
        else
            reply(src, "garage.cmd.usage")
        end
    end, false)

    n.RegisterCommand("sx-fleet:garage", function(source)
        local src = tonumber(source) or 0
        if not allowed(src) then return reply(src, "garage.cmd.denied") end
        local g = ready(src)
        if not g then return end
        local s = g.engine.stats()
        s.model = g.garage.Model
        reply(src, "garage.cmd.stats", s)
    end, false)
end

return Commands
