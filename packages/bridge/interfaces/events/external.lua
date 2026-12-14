-- Kommunikation med eksterne integrationsadapters (ADR-0023, ADR-0033).
--
-- Adapters er Lua-moduler i vores resource (bridge/adapters), som oversætter mellem vores grænseflader
-- og et tredjepartsscript. Kun dokumenterede exports og events fra tredjepart må bruges.
-- Vi definerer her vores side af kommunikationen. Tredjepartens navne står kun i adapterens egen fil.
--
-- Synkrone opslag (MDT, register, licenser): grænsefladefunktion → SxResult. Ingen events.
-- Asynkrone beskeder (dispatch niveau 2): konvolutten SxDispatchMessage i begge retninger.
-- Server-exports, som eksterne scripts må kalde (fx en kundes custom dispatch-adapter), er adgangsstyret
-- med GetInvokingResource() og Config.Api.Allowed (rapport 9.2) og returnerer altid SxResult.

local Dispatch = require("packages.bridge.interfaces.dispatch")

---@param t table
---@return string[]
local function keys(t)
    local out = {}
    for k in pairs(t) do out[#out + 1] = k end
    table.sort(out)
    return out
end

---@type SxEventSpec[]
local events = {
    { name = "dispatch.inbound", channel = "bus", from = "dispatch-adapter", to = "dispatch", v = 1,
      data = {
          v = { type = "integer", min = 1, max = 99 },
          msgId = { type = "string", max = 64 },
          type = { type = "enum", values = keys(Dispatch.inbound) },
          extRef = { type = "string", max = 64, optional = true },
          taskId = { type = "ulid", optional = true },
          seq = { type = "integer", min = 0, optional = true },
          at = { type = "integer" },
          data = { type = "object" },
      },
      reply = {},
      idempotent = "store",
      errors = { "stale", "not_found", "closed", "invalid_payload" },
      desc = "Indgående besked fra adapteren (via OnInbound). Registreres i inbox (adapter, msgId) før " ..
          "behandling. Dublet → samme svar som første gang. Ældre seq → stale." },

    { name = "dispatch.outbound", channel = "bus", from = "outbox", to = "dispatch-adapter", v = 1,
      data = {
          v = { type = "integer", min = 1, max = 99 },
          msgId = { type = "string", max = 64 },
          type = { type = "enum", values = keys(Dispatch.outbound) },
          extRef = { type = "string", max = 64, optional = true },
          taskId = { type = "ulid", optional = true },
          seq = { type = "integer", min = 0, optional = true },
          at = { type = "integer" },
          data = { type = "object" },
      },
      reply = {},
      errors = { "unavailable", "timeout", "integration_error", "stale", "closed" },
      desc = "Udgående besked fra outboxen (Send/SendAlert). Fejl med retryable = true prøves igen med " ..
          "backoff. Efter N forsøg: status dead og admin-advarsel (rapport 8.4). Alerts ældre end " ..
          "Config.Dispatch.MaxAlertAge (standard 10 min) sendes ikke og markeres forældede (rapport 8.5)." },
}

return events
