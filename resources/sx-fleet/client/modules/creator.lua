-- Garage Creator i spillet (F5c, ADR-0011, godkendt prototype 2 i reference/simulation-garage-creator).
--
-- Kommandoen /garagecreator (kun administratorer, serveren afgør). Klienten står for kameraet, tegner zonerne i
-- verden og viser gennemsigtige prøvebiler. Panelet (web/creator.js) ejer stationen, valget, fortryd og al
-- redigering. Det får kameraets position, så det selv kan finde punktet under musen, og sender scenen hertil, når
-- den ændres. Prøvebiler og testbilen er lokale entities (ikke netværk) og er aldrig flådekøretøjer.

local Parking = require("shared.parking")

local Creator = {}

local GHOST_ALPHA, GHOST_RANGE, GHOST_MAX = 110, 90.0, 40
local MOVE_SPEED, FAST = 8.0, 3.0

---@param app table
function Creator.start(app)
    local n, res = app.natives, app.resource
    local pending = {}

    local function reqId()
        local t = {}
        for i = 1, 16 do t[i] = math.random(0, 255) end
        t[7] = (t[7] & 0x0F) | 0x40
        t[9] = (t[9] & 0x3F) | 0x80
        return ("%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x"):format(table.unpack(t))
    end
    local function request(name, data, cb)
        local id = reqId()
        pending[id] = cb
        n.TriggerServerEvent(res .. ":sv:" .. name, { v = 1, reqId = id, data = data or {} })
    end
    n.RegisterNetEvent(res .. ":cl:sys:reply", function(reply)
        if type(reply) ~= "table" or type(reply.reqId) ~= "string" then return end
        local cb = pending[reply.reqId]
        if not cb then return end
        pending[reply.reqId] = nil
        cb(reply)
    end)
    local function send(kind, data) n.SendNUIMessage({ type = kind, v = 1, data = data or {} }) end
    local function notify(text, kind)
        if app.notify then app.notify.Show({ text = text, type = kind or "info" }) end
    end
    local function strings()
        local out, loc = {}, app.locale
        for _, source in ipairs({ loc.fallback or {}, loc.strings or {} }) do
            for key in pairs(source) do
                if key:sub(1, 4) == "nui." then out[key] = loc:raw(key) end
            end
        end
        return out
    end

    -- Tilstand -----------------------------------------------------------------------------------------------
    local open, testing = false, nil
    local cam = nil
    local camPos = { x = 0.0, y = 0.0, z = 0.0 } -- kameraets position
    local camRot = { x = 0.0, y = 0.0, z = 0.0 } -- pitch, roll og retning (grader)
    local start = { x = 0.0, y = 0.0, z = 0.0, h = 0.0 } -- spillerens position før editoren
    local input = { keys = {}, look = { x = 0, y = 0 }, dolly = 0 }
    local scene = { items = {}, selected = nil, floorZ = nil }
    local ghosts = {} -- id → { entity, model }


    local function forward(rot)
        local rx, rz = math.rad(rot.x), math.rad(rot.z)
        return -math.sin(rz) * math.cos(rx), math.cos(rz) * math.cos(rx), math.sin(rx)
    end

    local function pose()
        local w, h = 1920, 1080
        if n.GetActiveScreenResolution then w, h = n.GetActiveScreenResolution() end
        return { x = camPos.x, y = camPos.y, z = camPos.z, pitch = camRot.x, yaw = camRot.z,
            fov = n.GetCamFov(cam), aspect = w / h }
    end

    local function groundZ(x, y, z)
        local ok, g = n.GetGroundZFor_3dCoord(x + 0.0, y + 0.0, z + 1.5, false)
        if ok and g then return g end
        return z
    end

    -- Prøvebiler ---------------------------------------------------------------------------------------------
    local function deleteGhost(id)
        local g = ghosts[id]
        if g and n.DoesEntityExist(g.entity) then n.DeleteEntity(g.entity) end
        ghosts[id] = nil
    end
    local function clearGhosts()
        for id in pairs(ghosts) do deleteGhost(id) end
    end

    local function loadModel(hash)
        if not n.IsModelInCdimage(hash) then return false end
        n.RequestModel(hash)
        local t = n.GetGameTimer()
        while not n.HasModelLoaded(hash) and n.GetGameTimer() - t < 3000 do n.Wait(0) end
        return n.HasModelLoaded(hash)
    end

    local function place(entity, it, hash)
        local lo = n.GetModelDimensions(hash)
        n.SetEntityCoordsNoOffset(entity, it.x, it.y, it.z - (lo and lo.z or 0.0), false, false, false)
        n.SetEntityHeading(entity, it.h + 0.0)
    end

    local function syncGhosts()
        local want, count = {}, 0
        for _, it in ipairs(scene.items) do
            if it.type == "space" and not it.occupied and count < GHOST_MAX then
                local dx, dy, dz = it.x - camPos.x, it.y - camPos.y, it.z - camPos.z
                if dx * dx + dy * dy + dz * dz < GHOST_RANGE * GHOST_RANGE then
                    want[it.id] = it
                    count = count + 1
                end
            end
        end
        for id in pairs(ghosts) do
            if not want[id] then deleteGhost(id) end
        end
        for id, it in pairs(want) do
            local g = ghosts[id]
            local hash = n.GetHashKey(it.model or "police")
            if g and g.model ~= hash then
                deleteGhost(id)
                g = nil
            end
            if not g and loadModel(hash) then
                local e = n.CreateVehicle(hash, it.x, it.y, it.z, it.h + 0.0, false, false)
                n.SetEntityAlpha(e, GHOST_ALPHA, false)
                n.SetEntityCollision(e, false, false)
                n.FreezeEntityPosition(e, true)
                n.SetEntityInvincible(e, true)
                n.SetVehicleDoorsLocked(e, 2)
                n.SetModelAsNoLongerNeeded(hash)
                g = { entity = e, model = hash }
                ghosts[id] = g
            end
            if g then place(g.entity, it, hash) end
        end
    end

    -- Tegning i verden ---------------------------------------------------------------------------------------
    local function color(it)
        if it.selected then return 242, 194, 48 end
        if it.clash then return 255, 92, 72 end
        if it.type == "area" then return 77, 140, 230 end
        if it.type == "workshop" then return 243, 170, 70 end
        if it.type == "computer" then return 120, 170, 255 end
        if it.type == "tow" then return 255, 140, 110 end
        if it.type == "cabinet" then return 242, 194, 48 end
        return 80, 200, 140
    end

    local function quad(a, b, c, d, r, g, bl, al)
        n.DrawPoly(a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z, r, g, bl, al)
        n.DrawPoly(c.x, c.y, c.z, b.x, b.y, b.z, a.x, a.y, a.z, r, g, bl, al)
        n.DrawPoly(a.x, a.y, a.z, c.x, c.y, c.z, d.x, d.y, d.z, r, g, bl, al)
        n.DrawPoly(d.x, d.y, d.z, c.x, c.y, c.z, a.x, a.y, a.z, r, g, bl, al)
    end

    local function rect(it)
        local out = {}
        for _, p in ipairs(Parking.corners(it.x, it.y, it.h, it.w, it.l)) do out[#out + 1] = { x = p.x, y = p.y } end
        return out
    end

    local function walls(pts, z, height, r, g, b, alpha)
        for i = 1, #pts do
            local a, c = pts[i], pts[i % #pts + 1]
            quad({ x = a.x, y = a.y, z = z }, { x = c.x, y = c.y, z = z }, { x = c.x, y = c.y, z = z + height },
                { x = a.x, y = a.y, z = z + height }, r, g, b, alpha)
            n.DrawLine(a.x, a.y, z + height, c.x, c.y, z + height, r, g, b, 240)
            n.DrawLine(a.x, a.y, z + 0.03, c.x, c.y, z + 0.03, r, g, b, 240)
        end
    end

    local function text3d(x, y, z, label, r, g, b)
        n.SetDrawOrigin(x, y, z, 0)
        n.SetTextScale(0.0, 0.32)
        n.SetTextFont(4)
        n.SetTextCentre(true)
        n.SetTextOutline()
        n.SetTextColour(r, g, b, 255)
        n.BeginTextCommandDisplayText("STRING")
        n.AddTextComponentSubstringPlayerName(label)
        n.EndTextCommandDisplayText(0.0, 0.0)
        n.ClearDrawOrigin()
    end

    local function gizmo(it)
        local z = it.z + 0.05
        local c, s = math.cos(math.rad(it.h or 0)), math.sin(math.rad(it.h or 0))
        n.DrawLine(it.x, it.y, z, it.x + 2.2 * c, it.y + 2.2 * s, z, 255, 77, 77, 255)
        n.DrawLine(it.x, it.y, z, it.x - 2.2 * s, it.y + 2.2 * c, z, 77, 219, 107, 255)
        n.DrawLine(it.x, it.y, z, it.x, it.y, z + 2.2, 77, 141, 255, 255)
        local prev
        for i = 0, 32 do
            local a = i / 32 * math.pi * 2
            local p = { x = it.x + math.cos(a) * 1.4, y = it.y + math.sin(a) * 1.4 }
            if prev then n.DrawLine(prev.x, prev.y, z, p.x, p.y, z, 242, 194, 48, 230) end
            prev = p
        end
    end

    local function draw()
        for _, it in ipairs(scene.items) do
            local r, g, b = color(it)
            if it.type == "space" then
                local pts = rect(it)
                quad({ x = pts[1].x, y = pts[1].y, z = it.z + 0.02 }, { x = pts[2].x, y = pts[2].y, z = it.z + 0.02 },
                    { x = pts[3].x, y = pts[3].y, z = it.z + 0.02 }, { x = pts[4].x, y = pts[4].y, z = it.z + 0.02 },
                    r, g, b, it.selected and 60 or 36)
                walls(pts, it.z, it.selected and 1.2 or 0.9, r, g, b, it.selected and 50 or 30)
                text3d(it.x, it.y, it.z + 2.4, it.label or "", it.selected and 242 or 255, it.selected and 194 or 255,
                    it.selected and 48 or 255)
            elseif it.type == "area" or it.type == "poly" then
                -- Garageområdet er en polygon. "poly" er et område, der er ved at blive tegnet (åbent).
                local pts = {}
                for i, p in ipairs(it.pts or {}) do pts[i] = { x = p[1], y = p[2] } end
                if it.type == "area" and #pts >= 3 then
                    walls(pts, it.z, 3.0, r, g, b, it.selected and 26 or 14)
                else
                    for i = 1, #pts - 1 do
                        n.DrawLine(pts[i].x, pts[i].y, it.z + 0.05, pts[i + 1].x, pts[i + 1].y, it.z + 0.05, 242, 194,
                            48, 255)
                    end
                    local last = pts[#pts]
                    if last and scene.cursor then
                        n.DrawLine(last.x, last.y, it.z + 0.05, scene.cursor.x, scene.cursor.y, it.z + 0.05, 242, 194,
                            48, 160)
                    end
                end
                if it.selected or it.type == "poly" then
                    for i, p in ipairs(pts) do
                        local big = it.type == "poly" and i == 1
                        n.DrawMarker(28, p.x, p.y, it.z + 0.1, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, big and 0.45 or 0.3,
                            big and 0.45 or 0.3, big and 0.45 or 0.3, 242, 194, 48, 230, false, false, 2, false, nil,
                            nil, false)
                    end
                end
            elseif it.type == "workshop" then
                local pts = {}
                for i = 1, 28 do
                    local a = i / 28 * math.pi * 2
                    pts[i] = { x = it.x + math.cos(a) * it.r, y = it.y + math.sin(a) * it.r }
                end
                walls(pts, it.z, 1.6, r, g, b, it.selected and 40 or 22)
                text3d(it.x, it.y, it.z + 2.0, it.label or "", r, g, b)
            else
                n.DrawMarker(25, it.x, it.y, it.z + 0.03, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.2, 1.2, 1.0, r, g, b, 120,
                    false, false, 2, false, nil, nil, false)
                n.DrawMarker(0, it.x, it.y, it.z + 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.4, 0.4, 0.5, r, g, b, 200,
                    true, true, 2, false, nil, nil, false)
                text3d(it.x, it.y, it.z + 2.6, it.label or "", r, g, b)
            end
            if it.selected and it.type ~= "area" and it.type ~= "poly" then gizmo(it) end
        end
        if scene.cursor then
            local c = scene.cursor
            n.DrawMarker(28, c.x, c.y, c.z + 0.05, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.25, 0.25, 0.25, 242, 194, 48, 200,
                false, false, 2, false, nil, nil, false)
        end
    end

    -- Kamera -------------------------------------------------------------------------------------------------
    local function moveCamera(dt)
        local k = input.keys
        local speed = MOVE_SPEED * (k.shift and FAST or 1.0) * dt
        camRot = { x = math.max(-89.0, math.min(89.0, camRot.x - input.look.y * 0.15)), y = 0.0,
            z = camRot.z - input.look.x * 0.15 }
        input.look = { x = 0, y = 0 }
        local fx, fy, fz = forward(camRot)
        local rx, ry = math.cos(math.rad(camRot.z)), math.sin(math.rad(camRot.z))
        local mx, my, mz = 0.0, 0.0, 0.0
        if k.w then mx, my, mz = mx + fx, my + fy, mz + fz end
        if k.s then mx, my, mz = mx - fx, my - fy, mz - fz end
        if k.d then mx, my = mx + rx, my + ry end
        if k.a then mx, my = mx - rx, my - ry end
        if k.space then mz = mz + 1.0 end
        if k.c then mz = mz - 1.0 end
        local dolly = input.dolly -- hjulet: meter frem eller tilbage
        input.dolly = 0
        local moved = mx ~= 0 or my ~= 0 or mz ~= 0 or dolly ~= 0
        camPos = { x = camPos.x + mx * speed + fx * dolly, y = camPos.y + my * speed + fy * dolly,
            z = camPos.z + mz * speed + fz * dolly }
        n.SetCamCoord(cam, camPos.x, camPos.y, camPos.z)
        n.SetCamRot(cam, camRot.x, camRot.y, camRot.z, 2)
        n.SetFocusPosAndVel(camPos.x, camPos.y, camPos.z, 0.0, 0.0, 0.0)
        return moved
    end

    local function startCamera(at)
        cam = n.CreateCam("DEFAULT_SCRIPTED_CAMERA", true)
        camPos = at
        camRot = { x = -35.0, y = 0.0, z = n.GetEntityHeading(n.PlayerPedId()) }
        n.SetCamCoord(cam, camPos.x, camPos.y, camPos.z)
        n.SetCamRot(cam, camRot.x, camRot.y, camRot.z, 2)
        n.SetCamFov(cam, 60.0)
        n.RenderScriptCams(true, false, 0, true, true)
    end

    local function stopCamera()
        if cam then
            n.RenderScriptCams(false, false, 0, true, true)
            n.DestroyCam(cam, false)
            cam = nil
        end
        n.ClearFocus()
    end

    -- Åbn og luk ---------------------------------------------------------------------------------------------
    local function close()
        if not open then return end
        open = false
        testing = nil
        clearGhosts()
        stopCamera()
        local ped = n.PlayerPedId()
        n.FreezeEntityPosition(ped, false)
        n.SetEntityVisible(ped, true, false)
        n.DisplayRadar(true)
        n.SetNuiFocus(false, false)
        send("gc:close")
    end

    local function loop()
        local last = n.GetGameTimer()
        local lastPose = 0
        while open do
            local now = n.GetGameTimer()
            local dt = math.min(0.05, (now - last) / 1000)
            last = now
            if testing then
                testing.tick()
                draw()
            else
                n.DisableAllControlActions(0)
                local moved = moveCamera(dt)
                if moved or now - lastPose > 250 then
                    send("gc:pose", pose())
                    lastPose = now
                end
                draw()
            end
            n.Wait(0)
        end
    end

    local function openEditor()
        if open then return end
        request("creator:open", {}, function(reply)
            if not reply.ok then
                notify(app:t("nui.gc.denied"), "error")
                return
            end
            open = true
            local ped = n.PlayerPedId()
            local c = n.GetEntityCoords(ped)
            start = { x = c.x, y = c.y, z = c.z, h = n.GetEntityHeading(ped) }
            n.FreezeEntityPosition(ped, true)
            n.DisplayRadar(false)
            startCamera({ x = c.x, y = c.y, z = c.z + 14.0 })
            send("ui:locale", { lang = app.locale.lang, strings = strings() })
            local d = reply.data
            local data = {}
            for k, v in pairs(d) do data[k] = v end
            data.pose = pose()
            data.here = { x = c.x, y = c.y, z = groundZ(c.x, c.y, c.z) }
            send("gc:open", data)
            n.SetNuiFocus(true, true)
            n.CreateThread(loop)
        end)
    end
    n.RegisterCommand("garagecreator", openEditor, false)

    -- Panelet ------------------------------------------------------------------------------------------------
    n.RegisterNUICallback("gc:input", function(body, cb)
        local d = type(body) == "table" and body.data or nil
        if type(d) == "table" then
            if type(d.keys) == "table" then input.keys = d.keys end
            if type(d.look) == "table" then
                input.look = { x = input.look.x + (tonumber(d.look.x) or 0),
                    y = input.look.y + (tonumber(d.look.y) or 0) }
            end
            if tonumber(d.dolly) then input.dolly = input.dolly + tonumber(d.dolly) end
        end
        cb({ v = 1, ok = true })
    end)

    n.RegisterNUICallback("gc:scene", function(body, cb)
        local d = type(body) == "table" and body.data or nil
        if type(d) == "table" and type(d.items) == "table" then
            scene = { items = d.items, cursor = type(d.cursor) == "table" and d.cursor or nil }
            if open and not testing then syncGhosts() end
        end
        cb({ v = 1, ok = true })
    end)

    n.RegisterNUICallback("gc:ground", function(body, cb)
        local d = type(body) == "table" and body.data or nil
        local x, y, z = tonumber(d and d.x), tonumber(d and d.y), tonumber(d and d.z)
        if not x or not y or not z then return cb({ v = 1, ok = false }) end
        cb({ v = 1, ok = true, data = { z = groundZ(x, y, z) } })
    end)

    -- Punktet under musen i verden (vægge, gulve, genstande), så nøgleskab, computer og bjærgningspunkt kan sidde,
    -- hvor man klikker, også på en væg. px og py er brøkdele af skærmen (0-1).
    n.RegisterNUICallback("gc:hit", function(body, cb)
        local d = type(body) == "table" and body.data or nil
        local px, py = tonumber(d and d.px), tonumber(d and d.py)
        if not open or not px or not py then return cb({ v = 1, ok = false }) end
        local w, h = 1920, 1080
        if n.GetActiveScreenResolution then w, h = n.GetActiveScreenResolution() end
        local fx, fy, fz = forward(camRot)
        local rx, ry = math.cos(math.rad(camRot.z)), math.sin(math.rad(camRot.z))
        local ux, uy, uz = ry * fz, -rx * fz, rx * fy - ry * fx
        local tv = math.tan(math.rad(n.GetCamFov(cam) / 2))
        local dx, dy = (2 * px - 1) * tv * (w / h), (1 - 2 * py) * tv
        local dirx, diry, dirz = fx + rx * dx + ux * dy, fy + ry * dx + uy * dy, fz + uz * dy
        local len = math.sqrt(dirx * dirx + diry * diry + dirz * dirz)
        local to = { x = camPos.x + dirx / len * 200.0, y = camPos.y + diry / len * 200.0,
            z = camPos.z + dirz / len * 200.0 }
        local ray = n.StartExpensiveSynchronousShapeTestLosProbe(camPos.x, camPos.y, camPos.z, to.x, to.y, to.z,
            1 + 16, n.PlayerPedId(), 7)
        local _, hit, at, normal = n.GetShapeTestResult(ray)
        if hit ~= 1 and hit ~= true then return cb({ v = 1, ok = false }) end
        cb({ v = 1, ok = true, data = { x = at.x, y = at.y, z = at.z, nx = normal.x, ny = normal.y,
            nz = normal.z } })
    end)

    n.RegisterNUICallback("gc:focus", function(body, cb)
        local d = type(body) == "table" and body.data or nil
        local x, y, z = tonumber(d and d.x), tonumber(d and d.y), tonumber(d and d.z)
        if open and x and y and z then
            camPos = { x = x, y = y - 14.0, z = z + 14.0 }
            camRot = { x = -40.0, y = 0.0, z = 0.0 }
        end
        cb({ v = 1, ok = true })
    end)

    n.RegisterNUICallback("gc:close", function(_, cb)
        close()
        cb({ v = 1, ok = true })
    end)

    -- Gem: stationen sendes som JSON i dele.
    n.RegisterNUICallback("gc:save", function(body, cb)
        local d = type(body) == "table" and body.data or nil
        if type(d) ~= "table" or type(d.text) ~= "string" then return cb({ v = 1, ok = false }) end
        local text, size = d.text, 5000
        local parts = math.max(1, math.ceil(#text / size))
        if parts > 40 then return cb({ v = 1, ok = false, err = { code = "invalid_argument",
            details = { reason = "too_large" } } }) end
        local upload = reqId():gsub("-", ""):sub(1, 24)
        local function part(i)
            request("creator:save", { upload = upload, part = i, parts = parts,
                text = text:sub((i - 1) * size + 1, i * size) }, function(reply)
                if not reply.ok or i == parts then
                    cb({ v = 1, ok = reply.ok == true, data = reply.data, err = reply.err })
                else
                    part(i + 1)
                end
            end)
        end
        part(1)
    end)

    -- Test af parkering før gemning ----------------------------------------------------------------------------
    -- Spilleren kører en lokal testbil. Felterne er dem i panelet (også ugemte), og kontrollen er den samme som
    -- på serveren (shared/parking.lua).
    n.RegisterNUICallback("gc:test", function(body, cb)
        local d = type(body) == "table" and body.data or nil
        cb({ v = 1, ok = true })
        if not open or testing or type(d) ~= "table" then return end
        local fields, rules = {}, type(d.rules) == "table" and d.rules or {}
        for _, f in ipairs(type(d.fields) == "table" and d.fields or {}) do fields[#fields + 1] = f end
        local hash = n.GetHashKey(type(d.model) == "string" and d.model or "police")
        if not loadModel(hash) then return end
        clearGhosts()
        local fx, fy = forward(camRot)
        local x, y = camPos.x + fx * 12.0, camPos.y + fy * 12.0
        local z = groundZ(x, y, (tonumber(d.z) or camPos.z))
        local veh = n.CreateVehicle(hash, x, y, z + 0.5, camRot.z + 0.0, false, false)
        n.SetModelAsNoLongerNeeded(hash)
        local ped = n.PlayerPedId()
        n.FreezeEntityPosition(ped, false)
        n.SetPedIntoVehicle(ped, veh, -1)
        stopCamera()
        n.SetNuiFocus(false, false)
        local lo, hi = n.GetModelDimensions(hash)
        local size = lo and hi and { w = hi.x - lo.x, l = hi.y - lo.y } or { w = 2.0, l = 5.0 }
        local still, lastSend = nil, 0
        local cfg = { Tolerance = tonumber(rules.tolerance) or 0.3, MaxAngle = tonumber(rules.maxAngle) or 15 }
        local wait = (tonumber(rules.seconds) or 5) * 1000
        local function finish()
            if n.DoesEntityExist(veh) then n.DeleteEntity(veh) end
            n.SetEntityCoords(ped, start.x, start.y, start.z, false, false, false, false)
            n.FreezeEntityPosition(ped, true)
            startCamera(camPos)
            testing = nil
            n.SetNuiFocus(true, true)
            send("gc:test:end")
            syncGhosts()
        end
        testing = { tick = function()
            if n.IsControlJustPressed(0, 177) then return finish() end -- Backspace
            local c = n.GetEntityCoords(veh)
            -- Samme mål som på serveren: bilens position og retning.
            local car = { x = c.x, y = c.y, z = c.z, h = n.GetEntityHeading(veh), w = size.w, l = size.l }
            local best, bestOk, bestWhy
            for _, f in ipairs(fields) do
                local ok, why, touched = Parking.check(car, f, cfg)
                if ok then
                    if f.occupied then ok, why = false, "taken" end
                    if ok and f.categories and #f.categories > 0 and d.category then
                        local allowed = false
                        for _, k in ipairs(f.categories) do allowed = allowed or k == d.category end
                        if not allowed then ok, why = false, "category" end
                    end
                end
                if ok or touched then
                    if not best or ok then best, bestOk, bestWhy = f, ok, why end
                    if ok then break end
                end
            end
            local speed = n.GetEntitySpeed(veh)
            local out = n.GetVehiclePedIsIn(ped, false) ~= veh
            local now = n.GetGameTimer()
            if speed < 0.3 and out then
                still = still or now
            else
                still = nil
            end
            if now - lastSend > 200 then
                lastSend = now
                send("gc:test:state", { field = best and best.label or nil, ok = bestOk == true, why = bestWhy,
                    out = out, wait = still and math.max(0, wait - (now - still)) or nil })
            end
        end }
        send("gc:test:start")
    end)

    n.AddEventHandler("onResourceStop", function(name)
        if name ~= res then return end
        if open then close() end
    end)
end

return Creator
