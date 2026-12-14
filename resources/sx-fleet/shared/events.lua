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

    -- Udleveringsterminalen og nøgler (F2). Køretøjer refereres med vognnummer (unit), aldrig vehicleUid.
    { name = "sx-fleet:sv:terminal:points", channel = "net", from = "client", to = "server", v = 1,
      data = {}, reply = { points = { type = "any" } },
      permission = "terminal.open", rate = { burst = 2, perSecond = 0.2 },
      desc = "Terminalernes positioner (kun til spillere med adgang til terminalen)." },
    { name = "sx-fleet:sv:terminal:open", channel = "net", from = "client", to = "server", v = 1,
      data = {}, reply = { view = { type = "any" } },
      permission = "terminal.open", rate = { burst = 3, perSecond = 1 },
      desc = "Stationens oversigt. Serveren kontrollerer, at spilleren står ved en terminal." },
    { name = "sx-fleet:sv:vehicle:issue", channel = "net", from = "client", to = "server", v = 1,
      data = { unit = { type = "string", max = 24 } }, reply = { view = { type = "any" } },
      permission = "vehicle.issue", idempotent = "state", rate = { burst = 3, perSecond = 1 },
      desc = "Udlever køretøjet til spilleren." },
    { name = "sx-fleet:sv:vehicle:return", channel = "net", from = "client", to = "server", v = 1,
      data = { unit = { type = "string", max = 24 },
          faultKind = { type = "enum", values = { "normal", "blocking" }, optional = true },
          faultText = { type = "string", max = 200, optional = true } },
      reply = { view = { type = "any" } },
      permission = "vehicle.return", idempotent = "state", rate = { burst = 3, perSecond = 1 },
      desc = "Aflever køretøjet ved stationen." },
    { name = "sx-fleet:sv:vehicle:clear", channel = "net", from = "client", to = "server", v = 1,
      data = { unit = { type = "string", max = 24 } }, reply = { view = { type = "any" } },
      permission = "vehicle.fault.clear", idempotent = "state", rate = { burst = 3, perSecond = 1 },
      desc = "Ophæv køretøjets åbne fejlmeldinger (et spærret køretøj bliver klar)." },
    { name = "sx-fleet:sv:vehicle:service", channel = "net", from = "client", to = "server", v = 1,
      data = { unit = { type = "string", max = 24 } }, reply = { view = { type = "any" } },
      permission = "vehicle.service", idempotent = "state", rate = { burst = 3, perSecond = 1 },
      desc = "Meld service udført (næste service om intervallet)." },
    { name = "sx-fleet:sv:access:grant", channel = "net", from = "client", to = "server", v = 1,
      data = { unit = { type = "string", max = 24 }, kind = { type = "enum", values = { "mechanic", "tow" } } },
      reply = { view = { type = "any" } },
      permission = "access.mechanic", idempotent = "state", rate = { burst = 3, perSecond = 1 },
      desc = "Midlertidig mekaniker- eller bjærgningsadgang (handlingen afhænger af kind)." },
    { name = "sx-fleet:sv:vehicle:lock", channel = "net", from = "client", to = "server", v = 1,
      data = { netId = { type = "integer", min = 1 } }, reply = { locked = { type = "any" } },
      permission = "vehicle.lock", rate = { burst = 4, perSecond = 2 },
      desc = "Lås eller lås op. Kræver Fleet-adgang til køretøjet "
          .. "(nøgle, patrulje, mekaniker, bjærgning, admin)." },

    { name = "sx-fleet:cl:sys:reply", channel = "net", from = "server", to = "client", v = 1,
      data = {},
      desc = "Svar på en anmodning. Klienten matcher på reqId." },
}
