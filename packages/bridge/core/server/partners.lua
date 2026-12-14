-- Handshake mellem vores produkter (fase 1.8, ADR-0003, ADR-0009, ADR-0051).
--
-- En resource, der står som "started" i FiveM, er ikke nødvendigvis klar: produktets egen opstart kan være
-- fejlet (fx konfigurationsfejl) eller stadig i gang. Integrationen afgøres derfor af partnerens GetApiVersion:
--   product, major, minor, build, status (starting | ready | degraded | failed | stopped), capabilities, instance.
--
-- Tilstande pr. partner:
--   disabled      slået fra i config (Integrations[partner] = false)
--   absent        resourcen findes ikke
--   stopped       resourcen er stoppet
--   waiting       resourcen kører, men svarer endnu ikke (ingen GetApiVersion)
--   not_ready     partneren svarer, men er ikke klar (starting eller failed)
--   incompatible  API-versionen passer ikke (major forskellig eller minor under minimum)
--   connected     handshaket er gennemført. Partnerens kapabiliteter er kendt
--
-- Hvornår: ved egen klarmelding, når partneren melder sig klar (server-lokalt pub-event, kun et signal),
-- ved partnerens onResourceStart, med tiltagende pause mens partneren ikke er klar, og hvert minut, mens
-- forbindelsen står (så en partner, der går i degraded eller failed, opdages). Ved partnerens stop er
-- integrationen afbrudt, og den genetableres automatisk, når partneren er klar igen.
-- Produkterne fungerer altid selvstændigt: en manglende eller inkompatibel partner slår kun integrationen fra.

local Partners = {}

local BACKOFF = { 1000, 2000, 5000, 10000, 30000 }
local RECHECK_MS = 60000

---@param app table
---@param specs table<string, { major: integer, minMinor: integer }>
---@param settings table<string, any> Config.Integrations (false = slået fra)
function Partners.new(app, specs, settings)
    local n = app.natives
    local p = { list = {}, order = {}, listeners = {} }

    for name, expect in pairs(specs) do
        p.order[#p.order + 1] = name
        local rs = n.GetResourceState(name)
        local initial = settings[name] == false and "disabled" or rs == "started" and "waiting"
            or (rs == "stopped" or rs == "stopping" or rs == "starting") and "stopped" or "absent"
        p.list[name] = { name = name, expect = expect, state = initial,
            capabilities = {}, capabilityList = {}, attempts = 0, nextAt = nil, announced = nil }
    end
    table.sort(p.order)

    local function t(key, params) return app:t(key, params) end
    local function expected(rec) return ("%d.%d"):format(rec.expect.major, rec.expect.minMinor) end

    local function notify(rec, before)
        for _, fn in ipairs(p.listeners) do
            local ok, err = pcall(fn, rec.name, rec.state, before)
            if not ok then app.log:error(t("partner.listener_failed", { name = rec.name, error = tostring(err) })) end
        end
    end

    -- Skifter tilstand og logger kun ved en reel ændring (samme tilstand og instans logges ikke igen).
    local function set(rec, state, info)
        local before, beforeKey = rec.state, rec.announced
        rec.state = state
        if info then
            rec.api = (math.type(info.major) == "integer" and math.type(info.minor) == "integer")
                and ("%d.%d"):format(info.major, info.minor) or rec.api
            rec.build = type(info.build) == "string" and info.build:sub(1, 32) or rec.build
            rec.partnerStatus = type(info.status) == "string" and info.status:sub(1, 16) or nil
            rec.instance = type(info.instance) == "string" and info.instance:sub(1, 64) or nil
        end
        if state ~= "connected" then rec.capabilities = {} end
        local key = state .. "|" .. tostring(rec.instance) .. "|" .. tostring(rec.api) .. "|"
            .. tostring(rec.partnerStatus)
        if key == beforeKey then return end
        rec.announced = key
        local params = { name = rec.name, product = app.resource, api = rec.api or "-", build = rec.build or "-",
            expected = expected(rec), status = rec.partnerStatus or "-", caps = #rec.capabilityList > 0
                and table.concat(rec.capabilityList, ", ") or "-" }
        if state == "connected" and before == "connected" then
            app.log:info(t("partner.status_changed", params))
        elseif state == "connected" then
            app.log:info(t(rec.everConnected and "partner.restored" or "partner.connected", params))
            rec.everConnected = true
        elseif state == "incompatible" then
            app.log:warn(t("partner.incompatible", params))
        elseif state == "not_ready" and rec.partnerStatus == "failed" then
            app.log:warn(t("partner.failed", params))
        elseif before == "connected" then
            app.log:info(t("partner.lost", params))
        end
        if before ~= state then notify(rec, before) end
    end

    local function schedule(rec, ms)
        rec.nextAt = n.GetGameTimer() + ms
    end

    local function backoff(rec)
        rec.attempts = rec.attempts + 1
        schedule(rec, BACKOFF[math.min(rec.attempts, #BACKOFF)])
    end

    ---Spørger partneren (GetApiVersion) og afgør integrationens tilstand.
    function p.handshake(name)
        local rec = p.list[name]
        if not rec or rec.state == "disabled" then return end
        local state = n.GetResourceState(name)
        if state ~= "started" then
            rec.nextAt = nil
            rec.attempts = 0
            set(rec, (state == "missing" or state == "unknown" or state == nil) and "absent" or "stopped")
            return
        end
        local ok, info = pcall(function() return n.exports[name]:GetApiVersion() end)
        if not ok or type(info) ~= "table" or info.product ~= name then
            set(rec, "waiting")
            backoff(rec)
            return
        end
        if info.status ~= "ready" and info.status ~= "degraded" then
            set(rec, "not_ready", info)
            backoff(rec)
            return
        end
        if math.type(info.major) ~= "integer" or math.type(info.minor) ~= "integer"
            or info.major ~= rec.expect.major or info.minor < rec.expect.minMinor then
            rec.capabilityList = {}
            set(rec, "incompatible", info)
            rec.attempts = 0
            schedule(rec, RECHECK_MS)
            return
        end
        local caps, list = {}, {}
        if type(info.capabilities) == "table" then
            for _, c in ipairs(info.capabilities) do
                if type(c) == "string" and #c <= 64 and not caps[c] then
                    caps[c] = true
                    list[#list + 1] = c
                end
            end
        end
        table.sort(list)
        rec.capabilityList = list
        set(rec, "connected", info)
        rec.capabilities = caps
        rec.attempts = 0
        schedule(rec, RECHECK_MS)
    end

    function p.connected(name)
        local rec = p.list[name]
        return rec ~= nil and rec.state == "connected"
    end

    ---Har partneren erklæret kapabiliteten (kun når forbindelsen står)?
    function p.has(name, capability)
        local rec = p.list[name]
        return rec ~= nil and rec.state == "connected" and rec.capabilities[capability] == true
    end

    function p.info(name)
        local rec = p.list[name]
        if not rec then return nil end
        return { name = rec.name, state = rec.state, api = rec.api, build = rec.build, status = rec.partnerStatus,
            expected = expected(rec), capabilities = rec.capabilityList or {} }
    end

    ---fn(name, state, before) ved hver ændring af tilstand (fx for at slå en funktion til eller fra).
    function p.onChange(fn)
        p.listeners[#p.listeners + 1] = fn
    end

    ---Tekst til statusrapporten.
    function p.describe(name)
        local rec = p.list[name]
        local params = { api = rec.api or "-", build = rec.build or "-", expected = expected(rec),
            status = rec.partnerStatus or "-", caps = #rec.capabilityList > 0
                and table.concat(rec.capabilityList, ", ") or "-" }
        return t("partner.state." .. rec.state, params)
    end

    local started = false
    ---Starter handshakes (kaldes, når produktet selv er klar).
    function p.start()
        if started then return end
        started = true
        for _, name in ipairs(p.order) do
            -- Partneren melder sig klar (server-lokalt, kan ikke udløses af en klient). Kun et signal:
            -- tilstanden afgøres altid af GetApiVersion.
            n.AddEventHandler(name .. ":pub:product:ready", function() p.handshake(name) end)
            n.AddEventHandler(name .. ":pub:product:stopping", function()
                local rec = p.list[name]
                if rec and rec.state ~= "disabled" then
                    set(rec, "stopped")
                    rec.nextAt = nil
                end
            end)
            p.handshake(name)
        end
        n.AddEventHandler("onResourceStart", function(name)
            local rec = p.list[name]
            if not rec or rec.state == "disabled" then return end
            set(rec, "waiting")
            rec.attempts = 0
            schedule(rec, 250)
        end)
        n.AddEventHandler("onResourceStop", function(name)
            local rec = p.list[name]
            if not rec or rec.state == "disabled" then return end
            set(rec, "stopped")
            rec.nextAt = nil
        end)
        n.CreateThread(function()
            while true do
                n.Wait(250)
                local now = n.GetGameTimer()
                for _, name in ipairs(p.order) do
                    local rec = p.list[name]
                    if rec.nextAt and now >= rec.nextAt then
                        rec.nextAt = nil
                        local ok, err = pcall(p.handshake, name)
                        if not ok then
                            app.log:error(t("partner.listener_failed", { name = name, error = tostring(err) }))
                        end
                    end
                end
            end
        end)
    end

    return p
end

return Partners
