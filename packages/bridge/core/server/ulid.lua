-- ULID (26 tegn, Crockford base32): 48 bit tid i millisekunder + 80 bit tilfældighed (ADR-0037).
-- Monoton inden for samme millisekund: tilfældighedsdelen tælles op, så ID'er dannet af samme server sorterer
-- i den rækkefølge, de blev dannet.

local Ulid = {}

local ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
local CHARS = {}
for i = 1, #ALPHABET do CHARS[i - 1] = ALPHABET:sub(i, i) end

---@param value integer
---@param length integer
local function encode(value, length)
    local out = {}
    for i = length, 1, -1 do
        out[i] = CHARS[value % 32]
        value = value // 32
    end
    return table.concat(out)
end

---Er teksten et gyldigt ULID?
function Ulid.valid(text)
    return type(text) == "string" and #text == 26 and text:match("^[0-7][0-9A-HJKMNP-TV-Z]+$") ~= nil
end

-- opts: now: fun(): integer, random: fun(m: integer, n: integer): integer
-- now: millisekunder siden epoch (UTC). random: som math.random.
---@param opts table
function Ulid.generator(opts)
    local lastMs = -1
    local parts = {} ---@type integer[]
    return function()
        local ms = math.max(opts.now(), lastMs)
        local fresh = ms ~= lastMs
        if not fresh then
            -- Samme millisekund: tæl den sidste 16-bit del op med overførsel.
            local i = 5
            parts[i] = parts[i] + 1
            while parts[i] > 0xFFFF and i > 1 do
                parts[i] = 0
                i = i - 1
                parts[i] = parts[i] + 1
            end
            if parts[1] > 0xFFFF then
                ms = ms + 1 -- yderst usandsynligt: alle 80 bit brugt i ét millisekund
                fresh = true
            end
        end
        if fresh then
            for i = 1, 5 do parts[i] = opts.random(0, 0xFFFF) end
        end
        lastMs = ms
        -- 80 bit = 16 tegn: to halvdele à 40 bit (8 tegn).
        local high = parts[1] * 0x1000000 + parts[2] * 0x100 + (parts[3] >> 8)
        local low = (parts[3] & 0xFF) * 0x100000000 + parts[4] * 0x10000 + parts[5]
        return encode(ms, 10) .. encode(high, 8) .. encode(low, 8)
    end
end

return Ulid
