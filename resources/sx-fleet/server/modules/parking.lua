-- Parkeringsfelter (F5b, ADR-0011). Et felt er et roteret rektangel: midtpunkt (x, y, z), heading h (GTA: grader
-- mod uret, 0 = nord), bredde w, længde l og højdetolerance ht. Rene funktioner uden natives, så de kan testes.
--
-- En bil er parkeret korrekt i et felt, når
--   * alle fire hjørner af dens grundflade ligger i feltet (med tolerance), ikke kun midtpunktet,
--   * retningen afviger højst MaxAngle fra feltets, forlæns eller baglæns,
--   * højden er inden for feltets højdetolerance (rigtig etage).
-- Ledig plads, køretøjstype, stilstand og at bilen er forladt kontrolleres af kalderen.

local Parking = {}

local function cs(h)
    local a = math.rad(tonumber(h) or 0)
    return math.cos(a), math.sin(a)
end

---Punktet i feltets lokale koordinater (x til højre, y fremad).
function Parking.toLocal(f, px, py)
    local c, s = cs(f.h)
    local dx, dy = px - f.x, py - f.y
    return dx * c + dy * s, -dx * s + dy * c
end

---Grundfladens fire hjørner i verden.
function Parking.corners(x, y, h, w, l)
    local c, s = cs(h)
    local out = {}
    for _, k in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        local lx, ly = k[1] * w / 2, k[2] * l / 2
        out[#out + 1] = { x = x + lx * c - ly * s, y = y + lx * s + ly * c }
    end
    return out
end

---Ligger punktet i feltet (tolerance i meter på alle sider)?
function Parking.inside(f, px, py, tol)
    local lx, ly = Parking.toLocal(f, px, py)
    tol = tol or 0
    return math.abs(lx) <= f.w / 2 + tol and math.abs(ly) <= f.l / 2 + tol
end

---Vinklen mellem to retninger, hvor forlæns og baglæns er det samme (0-90 grader).
function Parking.angleOff(a, b)
    local d = math.abs(((tonumber(a) or 0) - (tonumber(b) or 0)) % 180)
    return math.min(d, 180 - d)
end

---Kontrol af en bil { x, y, z, h, w, l } mod et felt { x, y, z, h, w, l, ht }.
---Returnerer (ok, årsag, berørt). Årsag: "floor", "outside" eller "angle". berørt = bilen står (delvist) i feltet
---på samme etage; så får føreren besked om at rette parkeringen.
---@param rules { Tolerance: number, MaxAngle: number }
function Parking.check(car, f, rules)
    if math.abs((car.z or 0) - (f.z or 0)) > (f.ht or 1.5) then return false, "floor", false end
    local inCount = 0
    for _, p in ipairs(Parking.corners(car.x, car.y, car.h, car.w, car.l)) do
        if Parking.inside(f, p.x, p.y, rules.Tolerance) then inCount = inCount + 1 end
    end
    local touched = inCount > 0 or Parking.inside(f, car.x, car.y, 0)
    if inCount < 4 then return false, "outside", touched end
    if Parking.angleOff(car.h, f.h) > rules.MaxAngle then return false, "angle", true end
    return true, nil, true
end

---Feltet for en plads fra config/garage.lua (eller Garage Creator) med standardstørrelser.
function Parking.field(sp, defaults)
    local c = sp.coords
    local size = sp.size or {}
    return { x = c.x, y = c.y, z = c.z, h = c.h or 0, w = size.w or defaults.SpaceWidth,
        l = size.l or defaults.SpaceLength, ht = sp.heightTolerance or defaults.HeightTolerance }
end

return Parking
