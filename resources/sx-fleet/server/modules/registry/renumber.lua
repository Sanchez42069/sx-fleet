-- Ønske 49 (rapporten for PR #76–#78, 18. december 2026): gamle vognnumre får det nuværende format, fx
-- "Bravo 11 01" → "Bravo 11-01", og den kreds, stationen hører til nu (fx 12 → 10 efter en rettelse i
-- Districts). Løbenummeret beholdes. Kun ved konsolkommandoen sx-fleet:vehicle renumber apply (ejerens ja).
-- Arkiverede køretøjer ændres ikke. Et nummer, der allerede er brugt, springes over.

local Registry = require("server.modules.registry.service")

local Renumber = {}

---Planen: hvilke køretøjer får hvilket nummer, og hvilke tællere skal mindst op på hvad.
---@param cfg table app.config
---@param vehicles table[] aktive rækker (unit, vehicle_uid, category, station)
---@param used table<string, string> vognnummer → vehicle_uid (alle, også arkiverede)
---@param districtOf fun(stationId: string): table|nil { number }
---@return table { changes = { {uid, from, to} }, skipped = { {unit, reason} }, counters = { [key] = næste } }
function Renumber.plan(cfg, vehicles, used, districtOf)
    local out = { changes = {}, skipped = {}, counters = {} }
    local taken = {}
    for unit, uid in pairs(used) do taken[unit] = uid end
    table.sort(vehicles, function(a, b) return a.unit < b.unit end)
    for _, row in ipairs(vehicles) do
        local cat = cfg.Categories[row.category or ""]
        local n = tonumber(tostring(row.unit):match("(%d+)%s*$"))
        local d = row.station and districtOf(row.station) or nil
        if not cat then
            out.skipped[#out.skipped + 1] = { unit = row.unit, reason = "unknown_category" }
        elseif not n then
            out.skipped[#out.skipped + 1] = { unit = row.unit, reason = "no_number" }
        else
            local to = d and Registry.formatUnit(cfg.Numbering.Format, cat.series, d.number, n, cat.digits)
                or Registry.unit(cat.series, n, cat.digits)
            if to ~= row.unit then
                if taken[to] and taken[to] ~= row.vehicle_uid then
                    out.skipped[#out.skipped + 1] = { unit = row.unit, to = to, reason = "taken" }
                else
                    taken[row.unit], taken[to] = nil, row.vehicle_uid
                    out.changes[#out.changes + 1] = { uid = row.vehicle_uid, from = row.unit, to = to }
                end
            end
            -- Næste nye nummer i serien må ikke ramme et, der findes.
            local key = "unit:" .. (cat.series == "" and ("#" .. row.category) or cat.series)
            if d and cfg.Numbering.PerDistrict then key = key .. ":" .. d.number end
            if (out.counters[key] or 0) < n + 1 then out.counters[key] = n + 1 end
        end
    end
    return out
end

return Renumber
