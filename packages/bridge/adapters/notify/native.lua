-- Notify-adapter: native (standard og fallback). GTA's egen feed. Kun klient. Kender ikke titel, type og varighed.
local Native = { id = "native", capabilities = { title = false, types = false, duration = false } }

---@param n SxNotification
---@param natives table klientens natives
function Native.show(n, natives)
    natives.BeginTextCommandThefeedPost("STRING")
    natives.AddTextComponentSubstringPlayerName(n.title and (n.title .. ": " .. n.text) or n.text)
    natives.EndTextCommandThefeedPostTicker(false, true)
    return true
end

function Native.available() return true end

return Native
