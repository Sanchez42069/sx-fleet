-- Notify-adapter: ox_lib (valgfri, ADR-0008). lib.notify via exporten notify. Kun klient.
local OxLib = { id = "ox_lib", resource = "ox_lib", capabilities = { title = true, types = true, duration = true } }

function OxLib.available(natives)
    return natives.GetResourceState("ox_lib") == "started"
end

---@param n SxNotification
function OxLib.show(n, natives)
    natives.exports.ox_lib:notify({ title = n.title, description = n.text, type = n.type, duration = n.duration })
    return true
end

return OxLib
