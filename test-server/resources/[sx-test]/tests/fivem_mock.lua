-- Minimal FiveM-simulator til røgtest af test-resources i CI (fase 0.9). Kun udviklingsværktøj.
-- Simulerer: resource-indlæsning (fxmanifest-scripts), LoadResourceFile, convars, exports på tværs af resources,
-- tråde med Wait (falsk tid), kommandoer, events og de natives, røgtesten bruger. Ingen netværk og ingen spillere.

local Mock = {}

---@param opts { roots: table<string, string>? }? roots: resource → mappe (fx en bygget pakke i dist/)
function Mock.new(repo, opts)
    local sim = {
        repo = repo,
        roots = opts and opts.roots or {},
        now = 0,
        threads = {},
        exports = {},
        commands = {},
        handlers = {},
        convars = {},
        states = {},
        saved = {},
        hidden = {},
        aces = {},
        clientEvents = {},
        netEvents = {},
        serverEvents = {},
        feed = {},
        localPlayer = { state = {} },
        vehicles = {}, -- entity → { model, netId, seats = { [seat] = ped } }
        peds = {}, -- spiller → ped
        players = {}, -- spiller → navn (online)
        bags = {}, -- entity → state bag (server-skrevne nøgler)
        localPed = 0,
        kvp = {}, -- resource-KVP (server)
        output = {},
        current = nil,
    }
    local G = {}
    setmetatable(G, { __index = _G })
    sim.G = G

    local function resourcePath(res, path)
        if sim.roots[res] then return sim.roots[res] .. "/" .. path end
        if path:sub(1, 7) == "bridge/" then return repo .. "/packages/bridge/" .. path:sub(8) end
        return repo .. "/test-server/resources/[sx-test]/" .. res .. "/" .. path
    end

    function G.GetCurrentResourceName() return sim.current end
    function G.GetInvokingResource() return sim.invoker end
    function G.GetConvar(name, default) return sim.convars[name] or default end
    function G.GetGameTimer() return sim.now end
    function G.GetResourceState(name) return sim.states[name] or "missing" end
    function G.GetResourceMetadata(res, key)
        local manifest = G.LoadResourceFile(res, "fxmanifest.lua")
        if not manifest then return "" end
        for line in manifest:gmatch("[^\n]+") do
            local k, v = line:match("^([%w_]+)%s+['\"](.-)['\"]%s*$")
            if k == key then return v end
        end
        return ""
    end
    function G.LoadResourceFile(res, path)
        if sim.hidden[res .. "/" .. path] then return nil end
        if sim.saved[res .. "/" .. path] then return sim.saved[res .. "/" .. path] end
        local f = io.open(resourcePath(res, path), "rb")
        if not f then return nil end
        local s = f:read("a")
        f:close()
        return s
    end
    function G.SaveResourceFile(res, path, data)
        sim.saved[res .. "/" .. path] = data
        return true
    end
    function G.print(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
        sim.output[#sim.output + 1] = table.concat(parts, " ")
    end
    -- Som FXServers Lua-runtime: en tilladelse kommer som 1, ikke som true (fund 1, fase 1.4).
    -- Andre værdier end true i sim.aces returneres uændret, så tests kan efterligne 0, nil og uventede svar.
    function G.IsPlayerAceAllowed(src, ace)
        local aces = sim.aces[tostring(src)]
        local value = aces and aces[ace]
        if value == true then return 1 end
        if value == nil then return false end
        return value
    end
    function G.GetPlayers()
        local out = {}
        for src in pairs(sim.players or {}) do out[#out + 1] = tostring(src) end
        table.sort(out)
        return out
    end
    -- Køretøjer, sæder og state bags (fase 1.5). Tests sætter sim.vehicles, sim.peds og sim.players.
    function G.GetPlayerPed(src) return sim.peds[tonumber(src)] or 0 end
    function G.GetPlayerName(src) return sim.players[tonumber(src)] end
    function G.DoesEntityExist(e) return sim.vehicles[e] ~= nil end
    function G.GetEntityModel(e)
        local v = sim.vehicles[e]
        return v and v.model or 0
    end
    function G.GetPedInVehicleSeat(e, seat)
        local v = sim.vehicles[e]
        return v and v.seats[seat] or 0
    end
    function G.GetVehiclePedIsIn(ped)
        for e, v in pairs(sim.vehicles) do
            for _, p in pairs(v.seats) do
                if p == ped and ped ~= 0 then return e end
            end
        end
        return 0
    end
    function G.NetworkGetEntityFromNetworkId(netId)
        for e, v in pairs(sim.vehicles) do
            if v.netId == netId then return e end
        end
        return 0
    end
    function G.NetworkGetNetworkIdFromEntity(e)
        local v = sim.vehicles[e]
        return v and v.netId or 0
    end
    function G.GetHashKey(name) return Mock.joaat(name) end
    function G.GetEntityType(e) return sim.vehicles[e] and 2 or 0 end
    function G.GetVehicleNumberPlateText(e)
        local v = sim.vehicles[e]
        return v and (v.plate or "SXTEST01") or nil
    end
    function G.GetEntityHealth(e)
        local v = sim.vehicles[e]
        return v and (v.health or 1000) or 0
    end
    -- Netværksejer: v.owner (false = ingen ejer, -1). Standard: spiller 1 ejer køretøjet.
    function G.NetworkGetEntityOwner(e)
        local v = sim.vehicles[e]
        if not v or v.owner == false then return -1 end
        return v.owner or 1
    end
    function G.GetVehicleEngineHealth(e)
        local v = sim.vehicles[e]
        return v and (v.engine or 1000.0) or 0.0
    end
    -- Positioner (fase 1.7): sim.coords[entity] = { x, y, z }. Spillerens ped er 100 + spiller-ID.
    function G.GetEntityCoords(e)
        local c = sim.coords and sim.coords[e]
        if not c then return { x = 0.0, y = 0.0, z = 0.0 } end
        return { x = c.x, y = c.y, z = c.z or 0.0 }
    end
    function G.GetAllVehicles()
        local out = {}
        for e in pairs(sim.vehicles) do out[#out + 1] = e end
        table.sort(out)
        return out
    end
    function G.SetResourceKvp(k, v) sim.kvp[k] = v end
    function G.GetResourceKvpString(k) return sim.kvp[k] end
    function G.DeleteResourceKvp(k) sim.kvp[k] = nil end
    function G.Entity(e)
        sim.bags[e] = sim.bags[e] or {}
        local bag = sim.bags[e]
        return { state = setmetatable({ set = function(_, k, v) bag[k] = v end }, { __index = bag }) }
    end
    function G.PlayerPedId() return sim.localPed end

    function G.CreateThread(fn)
        local owner = sim.current or sim.running
        sim.threads[#sim.threads + 1] = { co = coroutine.create(fn), wakeAt = sim.now, owner = owner }
    end
    function G.Wait(ms) coroutine.yield(ms or 0) end
    function G.RegisterCommand(name, handler) sim.commands[name] = handler end
    -- Fase 2: NUI på klienten. Beskeder og fokus gemmes, så tests kan se, hvad NUI fik.
    sim.nui = sim.nui or { messages = {}, callbacks = {}, focus = { false, false }, keymaps = {} }
    function G.SendNUIMessage(msg) sim.nui.messages[#sim.nui.messages + 1] = msg end
    function G.SetNuiFocus(hasFocus, hasCursor) sim.nui.focus = { hasFocus, hasCursor } end
    function G.RegisterNUICallback(name, fn) sim.nui.callbacks[name] = fn end
    function G.RegisterKeyMapping(command, description, mapper, key)
        sim.nui.keymaps[command] = { description = description, mapper = mapper, key = key }
    end
    function G.IsPedDeadOrDying() return sim.dead == true end
    function G.GetIsVehicleEngineRunning() return sim.engineOff ~= true end
    function G.AddEventHandler(name, handler)
        sim.handlers[name] = sim.handlers[name] or {}
        table.insert(sim.handlers[name], { fn = handler, owner = sim.current or sim.running })
    end
    -- Klient-events gemmes, så tests kan se, hvad serveren sendte til hvem.
    function G.TriggerClientEvent(name, target, ...)
        sim.clientEvents[#sim.clientEvents + 1] = { name = name, target = target, args = table.pack(...) }
    end
    -- Klientside: events til serveren gemmes. LocalPlayer.state kan sættes af tests.
    function G.TriggerServerEvent(name, ...)
        sim.serverEvents[#sim.serverEvents + 1] = { name = name, args = table.pack(...) }
    end
    G.LocalPlayer = sim.localPlayer
    function G.BeginTextCommandThefeedPost() end
    function G.AddTextComponentSubstringPlayerName(text) sim.feed[#sim.feed + 1] = text end
    function G.EndTextCommandThefeedPostTicker() end
    function G.RegisterNetEvent(name, handler)
        sim.netEvents[name] = true
        if handler then G.AddEventHandler(name, handler) end
    end

    -- exports("Navn", fn) og exports["resource"]:Navn(...)
    G.exports = setmetatable({}, {
        __call = function(_, name, fn)
            local res = sim.current or sim.running
            sim.exports[res] = sim.exports[res] or {}
            sim.exports[res][name] = fn
        end,
        __index = function(_, res)
            return setmetatable({}, { __index = function(_, name)
                return function(_, ...)
                    local fn = sim.exports[res] and sim.exports[res][name]
                    if not fn then error("ukendt export " .. res .. ":" .. name) end
                    local previous = sim.invoker
                    -- GetInvokingResource: den resource, der kalder (testen kan sætte sim.calling).
                    sim.invoker = sim.calling or sim.running
                    local results = table.pack(fn(...))
                    sim.invoker = previous
                    return table.unpack(results, 1, results.n)
                end
            end })
        end,
    })

    G.json = { encode = function(v) return Mock.encode(v) end, decode = function(v) return Mock.decode(v) end }
    G.TriggerEvent = function(name, ...) Mock.emit(sim, name, ...) end
    -- promise og Citizen.Await som i CfxLua. Simulatorens exports svarer med det samme, så Await venter aldrig.
    G.promise = {
        new = function()
            local p = {}
            function p.resolve(self, v) self.state, self.value = "resolved", v end
            function p.reject(self, e) self.state, self.value = "rejected", e end
            return p
        end,
    }
    G.Citizen = {
        -- Venter som i CfxLua: i en tråd giver Await tiden videre, til promiset er afgjort.
        Await = function(p)
            while not p.state do
                assert(coroutine.isyieldable(), "promise blev ikke afgjort (Await uden for en tråd)")
                coroutine.yield(0)
            end
            if p.state == "rejected" then error(p.value, 0) end
            return p.value
        end,
    }
    function G.SetTimeout(ms, fn)
        G.CreateThread(function()
            G.Wait(ms)
            fn()
        end)
    end
    return sim
end

---Jenkins one-at-a-time som GetHashKey (små bogstaver), 32 bit uden fortegn.
function Mock.joaat(name)
    local h = 0
    for i = 1, #name do
        h = (h + string.byte(name:lower(), i)) & 0xFFFFFFFF
        h = (h + (h << 10)) & 0xFFFFFFFF
        h = h ~ (h >> 6)
    end
    h = (h + (h << 3)) & 0xFFFFFFFF
    h = h ~ (h >> 11)
    h = (h + (h << 15)) & 0xFFFFFFFF
    return h
end

---Opretter et køretøj i simulatoren. seats: { [sæde] = spiller } (spillerens ped = 100 + id).
function Mock.vehicle(sim, entity, model, netId, seats, plate)
    local v = { model = Mock.joaat(model), netId = netId, seats = {}, plate = plate }
    sim.vehicles[entity] = v
    for seat, src in pairs(seats or {}) do Mock.seat(sim, src, entity, seat) end
    return v
end

---Sætter en spiller på et sæde (fjerner spilleren fra andre sæder). entity = nil: stiger ud.
function Mock.seat(sim, src, entity, seat)
    local ped = 100 + src
    sim.peds[src] = ped
    sim.players[src] = sim.players[src] or ("Spiller" .. src)
    for _, v in pairs(sim.vehicles) do
        for k, p in pairs(v.seats) do
            if p == ped then v.seats[k] = nil end
        end
    end
    if entity then sim.vehicles[entity].seats[seat] = ped end
end

-- Simpel JSON-koder (nok til resultatloggen).
function Mock.encode(v)
    local t = type(v)
    if t == "table" then
        if #v > 0 or next(v) == nil then
            local parts = {}
            for _, x in ipairs(v) do parts[#parts + 1] = Mock.encode(x) end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = tostring(k) end
        table.sort(keys)
        local parts = {}
        for _, k in ipairs(keys) do parts[#parts + 1] = ("%q:%s"):format(k, Mock.encode(v[k])) end
        return "{" .. table.concat(parts, ",") .. "}"
    elseif t == "string" then
        local escaped = v:gsub('[%c"\\]', function(ch)
            if ch == '"' or ch == "\\" then return "\\" .. ch end
            return ("\\u%04x"):format(ch:byte())
        end)
        return '"' .. escaped .. '"'
    elseif t == "number" or t == "boolean" then
        return tostring(v)
    end
    return "null"
end

-- JSON-læser (objekter, lister, tekst, tal, boolean og null). Fejler med error() som json.decode i FiveM.
function Mock.decode(text)
    local i = 1
    local value
    local function skip() i = text:find("[^%s]", i) or #text + 1 end
    local function fail(what) error(("ugyldig JSON ved %d: %s"):format(i, what), 0) end
    local escapes = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
    local function str()
        local out, j = {}, i + 1
        while true do
            local c = text:sub(j, j)
            if c == "" then fail("tekst slutter ikke") end
            if c == '"' then break end
            if c == "\\" then
                local e = text:sub(j + 1, j + 1)
                if e == "u" then
                    out[#out + 1] = utf8.char(tonumber(text:sub(j + 2, j + 5), 16))
                    j = j + 6
                else
                    out[#out + 1] = escapes[e] or e
                    j = j + 2
                end
            else
                out[#out + 1] = c
                j = j + 1
            end
        end
        i = j + 1
        return table.concat(out)
    end
    value = function()
        skip()
        local c = text:sub(i, i)
        if c == "{" then
            local obj = {}
            i = i + 1
            skip()
            if text:sub(i, i) == "}" then i = i + 1 return obj end
            while true do
                skip()
                if text:sub(i, i) ~= '"' then fail("forventede nøgle") end
                local key = str()
                skip()
                if text:sub(i, i) ~= ":" then fail("forventede :") end
                i = i + 1
                obj[key] = value()
                skip()
                local d = text:sub(i, i)
                i = i + 1
                if d == "}" then return obj end
                if d ~= "," then fail("forventede , eller }") end
            end
        elseif c == "[" then
            local arr = {}
            i = i + 1
            skip()
            if text:sub(i, i) == "]" then i = i + 1 return arr end
            while true do
                arr[#arr + 1] = value()
                skip()
                local d = text:sub(i, i)
                i = i + 1
                if d == "]" then return arr end
                if d ~= "," then fail("forventede , eller ]") end
            end
        elseif c == '"' then
            return str()
        end
        for word, v in pairs({ ["true"] = true, ["false"] = false, ["null"] = Mock.null }) do
            if text:sub(i, i + #word - 1) == word then
                i = i + #word
                if v == Mock.null then return nil end
                return v
            end
        end
        local num = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
        if not num or num == "" then fail("ukendt værdi") end
        i = i + #num
        return math.tointeger(tonumber(num)) or tonumber(num)
    end
    local result = value()
    skip()
    if i <= #text then fail("tekst efter værdien") end
    return result
end
Mock.null = {}

---FiveMs `require` som konstateret på FXServer 38435 (fase 1.1): den findes som global funktion, men kan ikke
---indlæse filer eller moduler fra resourcen. Der er ingen global `package`.
function Mock.fivemRequire(name)
    error(("module '%s' not found"):format(tostring(name)), 2)
end

-- Navne fra værtens Lua, som CfxLua ikke har som globale (eller som ikke må lække ind i simulatoren).
local HIDDEN = { package = true, require = true, dofile = true, loadfile = true, module = true }

---Indlæser en resource som på FXServer: shared_scripts og derefter server_scripts (eller client_scripts med
---side = "client") i manifestets rækkefølge, i resourcens egen Lua-tilstand (eget miljø).
---Som på FXServer: global `require` uden adgang til resourcens filer, ingen global `package`, og en fejl i ét
---script skrives som SCRIPT ERROR, hvorefter de næste scripts alligevel køres.
function Mock.start(sim, res, side)
    local manifest = assert(sim.G.LoadResourceFile(res, "fxmanifest.lua"), res .. ": fxmanifest.lua mangler")
    local scripts = {}
    for _, key in ipairs({ "shared_scripts", side == "client" and "client_scripts" or "server_scripts" }) do
        local block = manifest:match(key .. "%s*(%b{})")
        if block then
            for script in block:gmatch("['\"]([^'\"]+)['\"]") do scripts[#scripts + 1] = script end
        end
    end
    local env = setmetatable({}, {
        __index = function(_, key)
            if HIDDEN[key] then return nil end
            return sim.G[key]
        end,
    })
    env._G = env
    env.require = Mock.fivemRequire
    sim.errors = sim.errors or {}
    sim.current = res
    sim.states[res] = "starting"
    for _, script in ipairs(scripts) do
        local src = assert(sim.G.LoadResourceFile(res, script), res .. ": mangler " .. script)
        local chunk, err = load(src, "@" .. res .. "/" .. script, "t", env)
        local ok = chunk ~= nil
        if chunk then ok, err = pcall(chunk) end
        if not ok then
            local line = ("SCRIPT ERROR: %s"):format(tostring(err))
            sim.errors[#sim.errors + 1] = line
            sim.output[#sim.output + 1] = line
        end
    end
    sim.states[res] = "started"
    sim.current = nil
    Mock.emit(sim, "onResourceStart", res)
    return env
end

---Et net-event fra en klient: `source` er spilleren, som i FXServer. Kun registrerede net-events modtages.
function Mock.netEvent(sim, name, src, ...)
    if not sim.netEvents[name] then return false end
    local previous = sim.G.source
    sim.G.source = src
    Mock.emit(sim, name, ...)
    sim.G.source = previous
    return true
end

---Klient-events sendt til en spiller (og ryd listen).
function Mock.takeClientEvents(sim, target)
    local out, keep = {}, {}
    for _, e in ipairs(sim.clientEvents) do
        if target == nil or e.target == target then out[#out + 1] = e else keep[#keep + 1] = e end
    end
    sim.clientEvents = keep
    return out
end

---Sender et lokalt event til alle handlere (fx onResourceStart).
function Mock.emit(sim, name, ...)
    for _, h in ipairs(sim.handlers[name] or {}) do
        local previous = sim.running
        sim.running = h.owner
        h.fn(...)
        sim.running = previous
    end
end

---Kører tråde, til `ms` er gået (falsk tid i skridt på 50 ms).
function Mock.run(sim, ms)
    local target = sim.now + ms
    repeat
        for _, th in ipairs(sim.threads) do
            if not th.dead and coroutine.status(th.co) ~= "dead" and th.wakeAt <= sim.now then
                sim.running = th.owner
                local ok, wait = coroutine.resume(th.co)
                sim.running = nil
                if not ok then error(debug.traceback(th.co, wait)) end
                th.wakeAt = sim.now + (wait or 0)
            end
        end
        sim.now = sim.now + 50
    until sim.now >= target
end

---Stopper en resource: kalder onResourceStop-handlere og fjerner dens exports og kommandoer ikke (som FiveM).
function Mock.stop(sim, res)
    sim.states[res] = "stopping"
    Mock.emit(sim, "onResourceStop", res)
    sim.states[res] = "stopped"
    sim.exports[res] = nil
    -- Som FiveM: resourcens egne event-handlere og tråde forsvinder med den.
    for name, list in pairs(sim.handlers) do
        local keep = {}
        for _, h in ipairs(list) do
            if h.owner ~= res then keep[#keep + 1] = h end
        end
        sim.handlers[name] = keep
    end
    for _, th in ipairs(sim.threads) do
        if th.owner == res then th.dead = true end
    end
end

---Kører en kommando fra konsollen (kilde 0) eller fra en spiller (`src`) og lader tiden gå.
function Mock.command(sim, res, line, ms, src)
    local args = {}
    for w in line:gmatch("%S+") do args[#args + 1] = w end
    local name = table.remove(args, 1)
    sim.calling = res
    sim.output = {}
    assert(sim.commands[name], "ukendt kommando " .. name)(src or 0, args, line)
    Mock.run(sim, ms or 1000)
    return table.concat(sim.output, "\n")
end

return Mock
