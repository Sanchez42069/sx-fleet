-- Net-events mellem klient og server i sx-fleet (samme kontrakt som sx-police, ADR-0031).
-- Klient → server ("sv"): { v, reqId, data }. Serveren svarer altid én gang med sx-fleet:cl:sys:reply.
-- Identiteten kommer fra `source`, aldrig fra payloaden. Følsomme data sendes kun til den spiller, der spurgte.

---@type SxEventSpec[]
return {
    { name = "sx-fleet:sv:portal:open", channel = "net", from = "client", to = "server", v = 1,
      data = {},
      reply = { roles = { type = "any" }, actions = { type = "any" } },
      permission = "portal.open", rate = { burst = 3, perSecond = 0.5 },
      desc = "Spilleren vil åbne portalen. Serveren kontrollerer adgangen og svarer med de handlinger, " ..
          "spilleren må bruge (kun visning)." },

    { name = "sx-fleet:cl:sys:reply", channel = "net", from = "server", to = "client", v = 1,
      data = {},
      desc = "Svar på en anmodning. Klienten matcher på reqId." },
}
