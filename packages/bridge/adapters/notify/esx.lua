-- Notify-adapter: esx (verificeringsnoter §1, afvigelse 9). Kalder esx_notify direkte (export Notify).
-- ESX.ShowNotification viser intet uden esx_notify, så adapteren bruges kun, når esx_notify kører.
-- Ellers falder Notify tilbage til native. Kun klient. esx_notify 1.16.3 kender info, success, warning og error.
local Esx = { id = "esx", resource = "esx_notify", capabilities = { title = true, types = true, duration = true } }

function Esx.available(natives)
    return natives.GetResourceState("esx_notify") == "started"
end

---@param n SxNotification
function Esx.show(n, natives)
    natives.exports.esx_notify:Notify(n.type, n.duration, n.text, n.title)
    return true
end

return Esx
