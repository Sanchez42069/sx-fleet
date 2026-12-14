-- Grænseflade: Notify. Notifikationer uden for Bifrost-skærmen.
-- Inde i Bifrost bruges Bifrosts egen NUI. Notify er til fx "Du er ikke i tjeneste", når skærmen er lukket.
-- Teksten er allerede oversat (locale) af kalderen.
--
-- Eksempel (server):
--   Bridge.Notify.Send(src, { text = Locale("perm.not_on_duty"), type = "error" })

---@class SxNotification
---@field text string Oversat tekst.
---@field title? string
---@field type "info"|"success"|"warning"|"error"
---@field duration? integer Millisekunder. Standard fra config.

---@class SxNotifyAdapter
---@field Send fun(src: SxPlayerId, n: SxNotification): SxResult
---@field Show fun(n: SxNotification): SxResult Klient.

---@type SxInterfaceSpec
return {
    name = "Notify",
    contract = 1,
    side = "shared",
    required = true,
    default = "native",
    adapters = {
        { id = "native", basis = "dokumenteret", verify = "GTA-feed via natives" },
        { id = "esx", basis = "dokumenteret",
          verify = "xPlayer.showNotification / ESX.ShowNotification. Kræver esx_notify, ellers native (0.10)" },
        { id = "ox_lib", basis = "dokumenteret", verify = "Valgfri (ADR-0008). Kræver ox_lib startet" },
    },
    capabilities = {
        title = "Viser titel.",
        types = "Skelner mellem info, success, warning og error.",
        duration = "Respekterer varighed.",
    },
    functions = {
        { name = "Send", side = "server", yields = false, errors = {},
          sig = "Send(src: SxPlayerId, n: SxNotification): SxResult",
          desc = "Sender til én spiller. Ukendte felter ignoreres af adaptere uden kapabiliteten." },
        { name = "Show", side = "client", yields = false, errors = {},
          sig = "Show(n: SxNotification): SxResult",
          desc = "Viser lokalt." },
    },
    rules = {
        "Ingen persondata eller opslagsresultater i notifikationer.",
    },
}
