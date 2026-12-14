-- Adgang til skrivende server-exports (fase 1.8, konventioner §8, ADR-0051).
--
-- En skrivende export må kun kaldes af:
--   * resources i Config.Api.Allowed (kundens egne scripts, fx en garage), og
--   * vores egne produkter, når handshaket med dem er gennemført (forbundet og kompatibel).
-- Kalderen findes med GetInvokingResource. Et kald fra produktet selv eller uden kalder afvises.
-- Afvisninger logges højst én gang pr. resource pr. 10 sekunder.

local Result = require("packages.bridge.core.server.result")

local ExportGuard = {}

local LOG_EVERY_MS = 10000

---@param app table
---@param allowedList string[] Config.Api.Allowed
function ExportGuard.new(app, allowedList)
    local n = app.natives
    local allowed = {}
    for _, name in ipairs(allowedList or {}) do allowed[name] = true end
    local lastLog = {}
    local g = {}

    ---Må resourcen skrive? reason: "config", "partner" eller nil.
    function g.allows(res)
        if type(res) ~= "string" or res == "" or res == app.resource then return false end
        if allowed[res] then return true, "config" end
        if app.partners and app.partners.connected(res) then return true, "partner" end
        return false
    end

    ---Kontrollerer kalderen. Returnerer resource-navnet, eller nil og et SxResult (resource_not_allowed).
    ---logKey: locale-nøglen til afvisningen (med {resource}).
    function g.check(logKey)
        local res = n.GetInvokingResource()
        if g.allows(res) then return res end
        local key = tostring(res)
        local now = n.GetGameTimer()
        if not lastLog[key] or now - lastLog[key] >= LOG_EVERY_MS then
            lastLog[key] = now
            app.log:warn(app:t(logKey, { resource = key }))
        end
        return nil, Result.fail("resource_not_allowed", { details = { resource = res } })
    end

    return g
end

return ExportGuard
