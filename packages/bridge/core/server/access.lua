-- Adgangsstyring (fase 1.4): Permissions-adapteren "config" (interfaces/permissions.lua, docs/api/adgang.md,
-- ADR-0034/0035/0036/0041). Serveren afgør alt. Klienten får kun afgørelser til visning.
--
-- En handling afgøres i trin:
--   1. Enheden (scope = "device"): installeret, tilladt sæde og strøm (undtagen device.open og device.power).
--      Fakta kommer fra Bifrost i ctx.device, aldrig fra klienten. Derefter Config.Access.device.requires.
--   2. Modulets krav (Config.Access.modules[<modul>]).
--   3. Handlingens krav (Config.Access.actions[<handling>], ellers standarden i handlingskataloget).
-- Alle krav skal være opfyldt (OG). anyOf giver ELLER. false = slået fra for alle.
--
-- Et afslag er et gyldigt svar (ok = true, allowed = false, missing = { … }). ok = false betyder, at afgørelsen
-- ikke kunne træffes (fx Framework eller Duty utilgængelig). Så nægtes netop den handling (fail closed).
-- Job, grad og tjeneste er fakta. Bifrost kræver intet bestemt job eller tjenestesystem, medmindre kunden
-- konfigurerer det. Jobnavne og grader står kun i kundens config (U3 er udskudt).

local Result = require("packages.bridge.core.server.result")

local Access = {}

local SOURCE = "permissions:config"
local REQ_FIELDS = { roles = true, jobs = true, onDuty = true, login = true, sessionOwner = true, unitMember = true,
    ace = true, custom = true, anyOf = true }
-- Handlinger, der virker med slukket enhed.
local WITHOUT_POWER = { ["device.open"] = true, ["device.power"] = true }

-- ----------------------------------------------------------------------------------------------------
-- Kontrol af konfigurationen
-- ----------------------------------------------------------------------------------------------------

local function isArrayOfStrings(t)
    if type(t) ~= "table" then return false end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    for i = 1, n do
        if type(t[i]) ~= "string" then return false end
    end
    return true
end

---Kontrollerer ét krav. Tilføjer fejl og advarsler med sti.
---@param req any
---@param path string
---@param env { roles: table, customs: table, dutyConfigured: boolean }
---@param errors table
---@param warnings table
function Access.checkRequirement(req, path, env, errors, warnings)
    if req == false then return end
    if type(req) ~= "table" then
        errors[#errors + 1] = { path = path, code = "requirement" }
        return
    end
    for key, value in pairs(req) do
        if not REQ_FIELDS[key] then
            errors[#errors + 1] = { path = path .. "." .. tostring(key), code = "unknown_field" }
        elseif key == "roles" then
            if not isArrayOfStrings(value) or #value == 0 then
                errors[#errors + 1] = { path = path .. ".roles", code = "roles" }
            else
                for _, role in ipairs(value) do
                    if not env.roles[role] then
                        errors[#errors + 1] = { path = path .. ".roles", code = "unknown_role", detail = role }
                    end
                end
            end
        elseif key == "jobs" then
            if type(value) ~= "table" or next(value) == nil then
                errors[#errors + 1] = { path = path .. ".jobs", code = "jobs" }
            else
                for job, grade in pairs(value) do
                    if type(job) ~= "string" or math.type(grade) ~= "integer" or grade < 0 then
                        errors[#errors + 1] = { path = path .. ".jobs." .. tostring(job), code = "jobs" }
                    end
                end
            end
        elseif key == "onDuty" then
            if value ~= true and value ~= "ifConfigured" then
                errors[#errors + 1] = { path = path .. ".onDuty", code = "onDuty" }
            elseif value == true and not env.dutyConfigured then
                warnings[#warnings + 1] = { path = path .. ".onDuty", code = "duty_not_configured" }
            end
        elseif key == "login" or key == "sessionOwner" or key == "unitMember" then
            if type(value) ~= "boolean" then errors[#errors + 1] = { path = path .. "." .. key, code = "boolean" } end
        elseif key == "ace" then
            if type(value) ~= "string" or not value:match("^[%w%._%-]+$") then
                errors[#errors + 1] = { path = path .. ".ace", code = "ace" }
            end
        elseif key == "custom" then
            if type(value) ~= "string" or type(env.customs[value]) ~= "function" then
                errors[#errors + 1] = { path = path .. ".custom", code = "unknown_custom", detail = tostring(value) }
            end
        elseif key == "anyOf" then
            if type(value) ~= "table" or #value == 0 then
                errors[#errors + 1] = { path = path .. ".anyOf", code = "anyOf" }
            else
                for i, sub in ipairs(value) do
                    if sub == false then
                        errors[#errors + 1] = { path = ("%s.anyOf[%d]"):format(path, i), code = "requirement" }
                    else
                        Access.checkRequirement(sub, ("%s.anyOf[%d]"):format(path, i), env, errors, warnings)
                    end
                end
            end
        end
    end
end

---Fletter kundens Config.Access med standarderne og kontrollerer resultatet.
---@param cfg table? Config.Access
---@param spec { catalog: table<string, SxActionDef>, roles: table, device: table, modules: string[] }
---@param customs table<string, function>
---@param dutyConfigured boolean
---@return table merged, table errors, table warnings
function Access.prepare(cfg, spec, customs, dutyConfigured)
    cfg = type(cfg) == "table" and cfg or {}
    local errors, warnings = {}, {}
    local merged = { roles = {}, device = {}, modules = {}, actions = {} }

    for name, role in pairs(spec.roles or {}) do merged.roles[name] = role end
    if cfg.roles ~= nil then
        if type(cfg.roles) ~= "table" then
            errors[#errors + 1] = { path = "Config.Access.roles", code = "requirement" }
        else
            for name, role in pairs(cfg.roles) do
                local path = "Config.Access.roles." .. tostring(name)
                if type(name) ~= "string" or type(role) ~= "table" or type(role.jobs) ~= "table" then
                    errors[#errors + 1] = { path = path, code = "role" }
                else
                    for job, grade in pairs(role.jobs) do
                        if type(job) ~= "string" or math.type(grade) ~= "integer" or grade < 0 then
                            errors[#errors + 1] = { path = path .. ".jobs." .. tostring(job), code = "jobs" }
                        end
                    end
                    merged.roles[name] = role
                end
            end
        end
    end

    local env = { roles = merged.roles, customs = customs or {}, dutyConfigured = dutyConfigured }
    local device = type(cfg.device) == "table" and cfg.device or {}
    merged.device.seats = device.seats or spec.device.seats
    merged.device.requires = device.requires or spec.device.requires or {}
    if type(merged.device.seats) ~= "table" or #merged.device.seats == 0 then
        errors[#errors + 1] = { path = "Config.Access.device.seats", code = "seats" }
    else
        for i, seat in ipairs(merged.device.seats) do
            if math.type(seat) ~= "integer" or seat < -1 or seat > 15 then
                errors[#errors + 1] = { path = ("Config.Access.device.seats[%d]"):format(i), code = "seats" }
            end
        end
    end
    Access.checkRequirement(merged.device.requires, "Config.Access.device.requires", env, errors, warnings)

    local known = {}
    for _, m in ipairs(spec.modules or {}) do known[m] = true end
    for name, req in pairs(type(cfg.modules) == "table" and cfg.modules or {}) do
        local path = "Config.Access.modules." .. tostring(name)
        if not known[name] then
            warnings[#warnings + 1] = { path = path, code = "unknown_module" }
        else
            Access.checkRequirement(req, path, env, errors, warnings)
            merged.modules[name] = req
        end
    end

    local custom = type(cfg.actions) == "table" and cfg.actions or {}
    for name in pairs(custom) do
        if not spec.catalog[name] then
            warnings[#warnings + 1] = { path = "Config.Access.actions." .. tostring(name), code = "unknown_action" }
        end
    end
    for name, def in pairs(spec.catalog) do
        local req = def.default
        if custom[name] ~= nil then req = custom[name] end
        Access.checkRequirement(req, ("Config.Access.actions[%q]"):format(name), env, errors, warnings)
        merged.actions[name] = req
    end
    local byPath = function(a, b) return a.path < b.path end
    table.sort(errors, byPath)
    table.sort(warnings, byPath)
    return merged, errors, warnings
end

-- ----------------------------------------------------------------------------------------------------
-- Afgørelser
-- ----------------------------------------------------------------------------------------------------

---@class SxAccessOptions
---@field catalog table<string, SxActionDef>
---@field config table              resultatet af Access.prepare
---@field framework table           Framework-adapteren
---@field duty table                Duty-adapteren (none, job-map, esx-duty)
---@field ace fun(src: integer, ace: string): boolean   IsPlayerAceAllowed
---@field customs table<string, function>?
---@field onError (fun(err: any))?

---@param opts SxAccessOptions
function Access.new(opts)
    local cfg, catalog = opts.config, opts.catalog
    local customs = opts.customs or {}
    local listeners = {}
    local perm = { source = SOURCE, capabilities = { jobGrade = true, duty = opts.duty.configured == true,
        ace = true, customRules = true, changeEvents = true } }

    -- Fakta hentes kun, når et krav har brug for dem, og højst én gang pr. afgørelse.
    local function factsFor(src)
        local cache = {}
        local f = {}
        function f.job()
            if cache.job == nil then cache.job = opts.framework.GetJob(src) end
            return cache.job
        end
        function f.charId()
            if cache.char == nil then cache.char = opts.framework.GetCharacterId(src) end
            return cache.char
        end
        function f.duty()
            if cache.duty == nil then cache.duty = opts.duty.IsOnDuty(src) end
            return cache.duty
        end
        return f
    end

    local function add(missing, fact)
        for _, m in ipairs(missing) do if m == fact then return end end
        missing[#missing + 1] = fact
    end

    local evaluate

    local function jobMatches(jobs, job)
        local min = jobs[job.name]
        return min ~= nil and job.grade >= min
    end

    -- Returnerer true/false og evt. en fejl (SxResult), hvis et faktum ikke kunne afgøres.
    evaluate = function(src, req, facts, ctx, missing)
        if req == false then
            add(missing, "disabled")
            return false
        end
        local ok, failure = true, nil
        local function fail(fact) ok = false add(missing, fact) end
        local function err(r) failure = failure or r end

        if req.roles or req.jobs then
            local job = facts.job()
            if not job.ok then
                err(job)
                if req.roles then add(missing, "role") end
                if req.jobs then add(missing, "job") end
                ok = false
            else
                if req.roles then
                    local any = false
                    for _, roleName in ipairs(req.roles) do
                        local role = cfg.roles[roleName]
                        if role and jobMatches(role.jobs, job.data) then any = true break end
                    end
                    if not any then fail("role") end
                end
                if req.jobs and not jobMatches(req.jobs, job.data) then fail("job") end
            end
        end
        if req.onDuty ~= nil then
            if not opts.duty.configured then
                if req.onDuty == true then fail("duty") end
            else
                local d = facts.duty()
                if not d.ok then
                    err(d)
                    add(missing, "duty")
                    ok = false
                elseif not d.data.onDuty then
                    fail("duty")
                end
            end
        end
        local device = ctx and ctx.device
        if req.login and not (device and device.lookupSession == true) then fail("login") end
        if req.sessionOwner then
            local char = facts.charId()
            if not (device and device.lookupOwner and char.ok and device.lookupOwner == char.data) then
                fail("owner")
                if not char.ok then err(char) end
            end
        end
        if req.unitMember and not (ctx and ctx.unitMember == true) then fail("unit") end
        if req.ace and not opts.ace(src, req.ace) then fail("ace") end
        if req.custom then
            local fn = customs[req.custom]
            local called, allowed = pcall(fn, src, { job = facts.job, charId = facts.charId, duty = facts.duty }, ctx)
            if not called then
                if opts.onError then opts.onError(allowed) end
                err(Result.fail("internal", { source = SOURCE, message = "custom", details = { custom = req.custom } }))
                fail("custom")
            elseif allowed ~= true then
                fail("custom")
            end
        end
        if req.anyOf then
            local anyAllowed, subMissing, subError = false, {}, nil
            for _, sub in ipairs(req.anyOf) do
                local m = {}
                local allowed, e = evaluate(src, sub, facts, ctx, m)
                if allowed then
                    anyAllowed = true
                    break
                end
                subError = subError or e
                for _, fact in ipairs(m) do add(subMissing, fact) end
            end
            if not anyAllowed then
                ok = false
                for _, fact in ipairs(subMissing) do add(missing, fact) end
                err(subError)
            end
        end
        return ok, failure
    end

    local function decide(src, requirements, ctx)
        local facts = factsFor(src)
        local missing, failure = {}, nil
        for _, req in ipairs(requirements) do
            local _, e = evaluate(src, req, facts, ctx, missing)
            failure = failure or e
        end
        if #missing == 0 then return Result.ok({ allowed = true }, SOURCE) end
        -- Et afslag med et manglende faktum er en afgørelse. Kunne et faktum ikke afgøres, og intet andet
        -- manglede, kan afgørelsen ikke træffes (fail closed: handlingen nægtes alligevel).
        if failure then
            local onlyUnknown = true
            for _, fact in ipairs(missing) do
                if fact ~= "role" and fact ~= "job" and fact ~= "duty" and fact ~= "owner" and fact ~= "custom" then
                    onlyUnknown = false
                end
            end
            if onlyUnknown then
                failure.err.details = failure.err.details or {}
                failure.err.details.missing = missing
                return failure
            end
        end
        return Result.ok({ allowed = false, missing = missing, reason = "access." .. missing[1] }, SOURCE)
    end

    function perm.Can(src, action, ctx)
        local def = catalog[action]
        if not def then
            return Result.fail("invalid_argument", { source = SOURCE, message = "unknown_action",
                details = { action = tostring(action) } })
        end
        local requirements = {}
        if def.scope == "device" then
            local device = ctx and ctx.device
            if type(device) ~= "table" then
                return Result.fail("invalid_argument", { source = SOURCE, message = "device_facts",
                    details = { action = action } })
            end
            local missing = {}
            if device.installed ~= true then missing[#missing + 1] = "installed" end
            if device.seatAllowed ~= true then missing[#missing + 1] = "seat" end
            if device.powered ~= true and not WITHOUT_POWER[action] then missing[#missing + 1] = "power" end
            if #missing > 0 then
                return Result.ok({ allowed = false, missing = missing, reason = "access." .. missing[1] }, SOURCE)
            end
            requirements[#requirements + 1] = cfg.device.requires
        end
        local moduleReq = cfg.modules[def.module]
        if moduleReq ~= nil then requirements[#requirements + 1] = moduleReq end
        requirements[#requirements + 1] = cfg.actions[action]
        return decide(src, requirements, ctx)
    end

    function perm.Check(src, requirement, ctx)
        local errors, warnings = {}, {}
        Access.checkRequirement(requirement, "requirement",
            { roles = cfg.roles, customs = customs, dutyConfigured = opts.duty.configured == true }, errors, warnings)
        if #errors > 0 then
            return Result.fail("invalid_argument", { source = SOURCE, message = errors[1].code,
                details = { path = errors[1].path } })
        end
        return decide(src, { requirement }, ctx)
    end

    function perm.Summary(src, actions, ctx)
        local out = {}
        for _, action in ipairs(actions) do
            local d = perm.Can(src, action, ctx)
            out[action] = d.ok and d.data.allowed == true
        end
        return Result.ok(out, SOURCE)
    end

    ---Handlinger med scope = "player" (kan afgøres uden en enhed).
    function perm.PlayerActions()
        local out = {}
        for name, def in pairs(catalog) do
            if def.scope == "player" then out[#out + 1] = name end
        end
        table.sort(out)
        return out
    end

    function perm.OnChanged(cb) listeners[#listeners + 1] = cb end

    ---Meld, at en spillers rettigheder kan være ændret (jobskift, tjeneste, login, patrulje, sæde).
    function perm.Changed(src, why)
        for _, cb in ipairs(listeners) do
            local ok, e = pcall(cb, src, why)
            if not ok and opts.onError then opts.onError(e) end
        end
    end

    perm.config = cfg
    return perm
end

return Access
