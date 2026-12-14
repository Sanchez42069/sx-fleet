-- Kontrakter mellem produkterne (ADR-0003, ADR-0019, ADR-0031).
--
-- Produkterne er selvstændige resources og deler ingen kode under kørsel (rapport 2.2).
-- De taler kun via:
--   export – server- eller klient-exports, fx GetApiVersion.
--   pub    – server-lokale events (TriggerEvent + AddEventHandler). Registreres aldrig som net-events,
--            så en klient ikke kan udløse dem.
--   clpub  – klient-lokale events mellem to resources på samme klient.
-- Handshake (fase 1.8, ADR-0051, packages/bridge/core/server/partners.lua): forbrugeren kalder GetApiVersion,
-- når den selv er klar, når partneren melder sig klar (pub:product:ready), ved partnerens onResourceStart og
-- med tiltagende pause, til partneren er klar. Major skal være lig den forventede og minor ≥ minimum. Ellers
-- deaktiveres integrationen med en konsoladvarsel (fejlkode incompatible_version). Selve resourcen fortsætter.

---@class SxApiVersion
---@field product "sx-bifrost"|"sx-anpg"|"sx-pacetrack"
---@field major integer
---@field minor integer
---@field build string Produktversion (SemVer), fx "1.4.2".

---@class SxProductSpec: SxEventSpec
---@field status "forslag"|"afventer-import"|"implementeret" "afventer-import" kræver godkendelse efter ADR-0019.

---@type SxProductSpec[]
local events = {
    -- Fælles for alle tre produkter ------------------------------------------------------------------
    { name = "GetApiVersion", channel = "export", from = "any", to = "server", v = 1, status = "implementeret",
      data = {},
      reply = { product = { type = "string", max = 32 }, major = { type = "integer" },
                minor = { type = "integer" }, build = { type = "string", max = 32 },
                status = { type = "enum", values = { "starting", "ready", "degraded", "failed", "stopped" } },
                ready = { type = "boolean" }, instance = { type = "string", max = 64 },
                bridge = { type = "string", max = 32, optional = true },
                capabilities = { type = "array", max = 32, items = { type = "string", max = 64 } } },
      desc = "Server-export i hvert af vores produkter (fase 1.8, ADR-0051). Returnerer SxApiVersion direkte " ..
          "(ingen konvolut) med produktets faktiske tilstand: en resource, der er startet i FiveM, er ikke klar, " ..
          "før status er ready eller degraded. capabilities er kun udfyldt, når produktet er klar. instance " ..
          "skifter ved hver start. sx-pacetrack 1.0.0 har den ikke: brug GetResourceState og pcall " ..
          "(afvigelse 11, 0.10)." },
    { name = "sx-bifrost:pub:product:ready", channel = "pub", from = "sx-bifrost", to = "any", v = 1,
      status = "implementeret",
      data = { product = { type = "string", max = 32 }, instance = { type = "string", max = 64 } },
      desc = "sx-bifrost er klar (server-lokalt). Kun et signal: partneren kalder GetApiVersion og afgør selv." },
    { name = "sx-bifrost:pub:product:stopping", channel = "pub", from = "sx-bifrost", to = "any", v = 1,
      status = "implementeret",
      data = { product = { type = "string", max = 32 }, instance = { type = "string", max = 64 } },
      desc = "sx-bifrost stopper. Partneren afbryder integrationen og genopretter den, når den er klar igen." },
    { name = "sx-anpg:pub:product:ready", channel = "pub", from = "sx-anpg", to = "any", v = 1,
      status = "implementeret",
      data = { product = { type = "string", max = 32 }, instance = { type = "string", max = 64 } },
      desc = "sx-anpg er klar (server-lokalt). Kun et signal: partneren kalder GetApiVersion og afgør selv." },
    { name = "sx-anpg:pub:product:stopping", channel = "pub", from = "sx-anpg", to = "any", v = 1,
      status = "implementeret",
      data = { product = { type = "string", max = 32 }, instance = { type = "string", max = 64 } },
      desc = "sx-anpg stopper. Partneren afbryder integrationen og genopretter den, når den er klar igen." },

    -- Køretøjsidentitet i sx-bifrost (fase 1.6, ADR-0049). Server-exports for garage- og spawnscripts. ----
    -- Skrivende exports kræver, at den kaldende resource står i Config.Api.Allowed. Svaret er et SxResult.
    { name = "RegisterVehicle", channel = "export", from = "any", to = "sx-bifrost", v = 1, status = "implementeret",
      data = { netId = { type = "integer", min = 1 },
               vehicleUid = { type = "ulid", optional = true },
               registryAdapter = { type = "string", max = 32, optional = true },
               registryKey = { type = "string", max = 64, optional = true } },
      reply = { vehicleUid = { type = "ulid" }, created = { type = "boolean" }, rebound = { type = "boolean" },
                unchanged = { type = "boolean" } },
      desc = "RegisterVehicle(netId, opts?). Giver køretøjet permanent identitet: ny (uden opts), samme som før " ..
          "(vehicleUid) eller genkendt via en unik nøgle fra integrationen (registryAdapter + registryKey). " ..
          "Plade, model og job bruges aldrig. rebound = et andet køretøj med samme vehicleUid blev erstattet. " ..
          "unchanged = køretøjet var allerede bundet sådan (intet ændret, intet audit). Audit: vehicle.register " ..
          "ved første registrering, ellers vehicle.rebind. " ..
          "Fejl: resource_not_allowed, not_found, invalid_argument, conflict." },
    { name = "GetVehicleUid", channel = "export", from = "any", to = "sx-bifrost", v = 1, status = "implementeret",
      data = { netId = { type = "integer", min = 1 } },
      reply = { vehicleUid = { type = "ulid" }, temporary = { type = "boolean" }, installed = { type = "boolean" } },
      desc = "GetVehicleUid(netId). Køretøjets identitet (permanent eller midlertidig) og om det har Bifrost." },
    { name = "ReportVehicleRemoval", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { netId = { type = "integer", min = 1 },
               cause = { type = "enum", values = { "garage", "deleted", "unknown" } } },
      reply = {},
      desc = "ReportVehicleRemoval(netId, cause). Integrationen melder årsagen, lige før den fjerner køretøjet " ..
          "(gælder 10 sekunder). Ellers registreres fjernelsen med årsagen unknown." },

    -- Patruljer i sx-bifrost (fase 1.7, ADR-0036, ADR-0050). Læsende exports er åbne for server-resources.
    -- Skrivende kræver Config.Api.Allowed og er i revisionssporet. Svaret er et SxResult.
    -- Bruges fx af et garage- eller flådesystem ved udlevering. Patruljen er ikke bundet til én garage.
    { name = "GetUnit", channel = "export", from = "any", to = "sx-bifrost", v = 1, status = "implementeret",
      data = { unitId = { type = "ulid" } }, reply = { unit = { type = "any" } },
      desc = "GetUnit(unitId). Patruljen: unitId, callsign, type, status, state, source, members (charId, role, " ..
          "state, playerId), vehicleUid, extRef. not_found, hvis den ikke er åben." },
    { name = "GetUnits", channel = "export", from = "any", to = "sx-bifrost", v = 1, status = "implementeret",
      data = { state = { type = "string", max = 16, optional = true },
               status = { type = "string", max = 16, optional = true } },
      reply = { units = { type = "any" } },
      desc = "GetUnits(filter?). Alle åbne patruljer, evt. filtreret på state og status." },
    { name = "GetUnitForPlayer", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { playerId = { type = "integer", min = 1 } }, reply = { unit = { type = "any" } },
      desc = "GetUnitForPlayer(playerId). Spillerens patrulje (medlemskab følger karakteren, ikke spiller-ID)." },
    { name = "GetUnitForVehicle", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { ref = { type = "any" } }, reply = { unit = { type = "any" } },
      desc = "GetUnitForVehicle(netId eller vehicleUid). Patruljen, køretøjet er tilknyttet." },
    { name = "GetUnitPositions", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { maxAgeMs = { type = "integer", min = 0, optional = true } }, reply = { units = { type = "any" } },
      desc = "GetUnitPositions(opts?). Seneste position pr. patrulje med at, ageMs, source (vehicle/member) og " ..
          "stale (ældre end maxAgeMs, ADR-0015). Også ledige og optagne patruljer." },
    { name = "FindNearestUnits", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { coords = { type = "any" }, statuses = { type = "any", optional = true },
               maxAgeMs = { type = "integer", min = 0, optional = true },
               limit = { type = "integer", min = 1, optional = true },
               includeStale = { type = "boolean", optional = true } },
      reply = { units = { type = "any" } },
      desc = "FindNearestUnits(coords, opts?). Aktive patruljer sorteret efter afstand. Friske positioner først, " ..
          "forældede sidst og markeret stale (ADR-0015). Grundlag for automatisk dispatch senere." },
    { name = "CreateUnit", channel = "export", from = "any", to = "sx-bifrost", v = 1, status = "implementeret",
      data = { players = { type = "any" }, callsign = { type = "string", max = 16, optional = true },
               type = { type = "string", max = 32, optional = true }, netId = { type = "integer", optional = true },
               status = { type = "string", max = 16, optional = true } },
      reply = { unitId = { type = "ulid" }, callsign = { type = "string", max = 16, optional = true } },
      desc = "CreateUnit(opts). Opretter en patrulje (første spiller er ansvarlig), evt. med køretøj. " ..
          "Afvises i mode = external. Fejl: resource_not_allowed, not_found, not_installed, conflict, " ..
          "invalid_argument, unsupported." },
    { name = "AddUnitMember", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { unitId = { type = "ulid" }, playerId = { type = "integer", min = 1 } },
      reply = { unitId = { type = "ulid" } },
      desc = "AddUnitMember(unitId, playerId). Fejl: conflict (crew_full, already_member), closed." },
    { name = "RemoveUnitMember", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { unitId = { type = "ulid" }, who = { type = "any" } },
      reply = { unitId = { type = "ulid" }, closed = { type = "boolean" } },
      desc = "RemoveUnitMember(unitId, playerId eller charId). Sidste medlem lukker patruljen." },
    { name = "LinkUnitVehicle", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { unitId = { type = "ulid" }, netId = { type = "integer", min = 1 } },
      reply = { vehicleUid = { type = "ulid" } },
      desc = "LinkUnitVehicle(unitId, netId). Køretøjet skal have Bifrost. Et tidligere køretøj frakobles " ..
          "(skift). Højst én patrulje pr. køretøj (conflict)." },
    { name = "UnlinkUnitVehicle", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret", data = { unitId = { type = "ulid" } }, reply = {},
      desc = "UnlinkUnitVehicle(unitId)." },
    { name = "SetUnitStatus", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { unitId = { type = "ulid" },
               status = { type = "enum", values = { "available", "busy", "unavailable" } } },
      reply = { status = { type = "string", max = 16 } },
      desc = "SetUnitStatus(unitId, status)." },
    { name = "SetUnitCallsign", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { unitId = { type = "ulid" }, callsign = { type = "string", max = 16 } },
      reply = { callsign = { type = "string", max = 16 } },
      desc = "SetUnitCallsign(unitId, callsign). Ekstern tildeling af kaldenavne (U1). Kun længde, tegn og " ..
          "unikhed kontrolleres. Virker i alle modes." },
    { name = "CloseUnit", channel = "export", from = "any", to = "sx-bifrost", v = 1, status = "implementeret",
      data = { unitId = { type = "ulid" } }, reply = { unitId = { type = "ulid" }, closed = { type = "boolean" } },
      desc = "CloseUnit(unitId). Alle medlemmer afmeldes (admin), og køretøjet frakobles." },
    { name = "PatrolInbound", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { msg = { type = "any" } }, reply = { result = { type = "any" }, duplicate = { type = "boolean" } },
      desc = "PatrolInbound(msg). Kun mode = external. Besked i dispatch-konvolutten { v, msgId, type, extRef, " ..
          "seq, at, data } efter PatrolRegistry.inbound. Inbox: samme msgId har højst én effekt, ældre seq " ..
          "ignoreres." },
    { name = "SetPatrolRequestHandler", channel = "export", from = "any", to = "sx-bifrost", v = 1,
      status = "implementeret",
      data = { fn = { type = "any" } }, reply = {},
      desc = "SetPatrolRequestHandler(fn). Kun mode = external. fn(msg) modtager Bifrosts anmodninger " ..
          "(unit.status, unit.vehicle) fra outboxen og returnerer { ok = true } eller en fejl (nyt forsøg)." },

    -- sx-anpg → sx-bifrost ---------------------------------------------------------------------------
    { name = "sx-anpg:pub:read:hit", channel = "pub", from = "sx-anpg", to = "sx-bifrost", v = 1,
      status = "forslag",
      data = {
          readId = { type = "ulid" },
          netId = { type = "integer", min = 1 },
          vehicleUid = { type = "ulid", optional = true },
          plate = { type = "string", max = 16 },
          category = { type = "string", max = 32 },
          priority = { type = "integer", min = 1, max = 3 },
          multipleRegistrations = { type = "boolean" },
          recipients = { type = "array", max = 8, items = { type = "integer", min = 1 } },
          at = { type = "integer" },
      },
      desc = "Hotlist-træf fra ANPG-udstyret i et køretøj. recipients er spillere i køretøjet, der opfylder " ..
          "anpg.hits. Bifrost viser det kun for dem (ingen persondata)." },

    { name = "sx-anpg:pub:equipment:changed", channel = "pub", from = "sx-anpg", to = "sx-bifrost", v = 1,
      status = "forslag",
      data = { netId = { type = "integer", min = 1 }, vehicleUid = { type = "ulid", optional = true },
               online = { type = "boolean" } },
      desc = "ANPG-udstyret i et køretøj er tændt eller slukket." },

    { name = "CheckHotlists", channel = "export", from = "sx-bifrost", to = "sx-anpg", v = 1, status = "forslag",
      data = { plate = { type = "string", max = 16 } },
      reply = { hits = { type = "any" } },
      desc = "Server-export i sx-anpg. Returnerer SxResult med hotlist-træf. Bruges som fallback-kilde " ..
          "for efterlysninger i OPSLAG (rapport 5.4). Vises som egen kilde, aldrig som MDT-svar." },

    -- Indlejring på klienten (ANPG-visning inde i Bifrost) -------------------------------------------
    { name = "sx-anpg:clpub:view:state", channel = "clpub", from = "sx-anpg", to = "sx-bifrost", v = 1,
      status = "forslag",
      data = { view = { type = "any" } },
      desc = "Visningsdata til Bifrosts anpg-modul, når ANPG er indlejret. Ingen persondata." },

    { name = "SetEmbedded", channel = "export", from = "sx-bifrost", to = "sx-anpg", v = 1, status = "forslag",
      data = { host = { type = "string", max = 32, optional = true } },
      desc = "Klient-export i sx-anpg. host = 'sx-bifrost' skjuler ANPG's egen UI og sender view:state. " ..
          "nil = selvstændig igen (også hvis Bifrost stopper)." },

    { name = "Command", channel = "export", from = "sx-bifrost", to = "sx-anpg", v = 1, status = "forslag",
      data = { action = { type = "string", max = 32 }, args = { type = "any" } },
      reply = { ok = { type = "boolean" } },
      desc = "Klient-export i sx-anpg. Knaptryk fra Bifrosts anpg-modul. ANPG validerer selv og spørger " ..
          "sin egen server." },

    -- sx-bifrost → sx-anpg og sx-pacetrack ---------------------------------------------------------
    { name = "sx-bifrost:pub:unit:vehicle", channel = "pub", from = "sx-bifrost", to = "sx-anpg", v = 1,
      status = "forslag",
      data = { vehicleUid = { type = "ulid" }, netId = { type = "integer", min = 1, optional = true },
               unitId = { type = "ulid", optional = true }, callsign = { type = "string", max = 16, optional = true },
               members = { type = "array", max = 8, items = { type = "integer", min = 1 } } },
      desc = "Hvilken registreret patrulje og besætning et køretøj har (kun registrerede medlemmer, ADR-0036)." },

    -- sx-pacetrack (afventer import, ADR-0019 og ADR-0052) --------------------------------------------
    { name = "sx-pacetrack:clpub:view:state", channel = "clpub", from = "sx-pacetrack", to = "sx-bifrost",
      v = 1, status = "afventer-import",
      data = { view = { type = "any" } },
      desc = "Ønsket visningsdata til indlejring. Kræver godkendelse, da sx-pacetrack importeres uændret. " ..
          "Indtil da læser en Bifrost-adapter kun det eksisterende API: state bag sxPaceTrack, GetSessionInfo, " ..
          "GetLastResult, GetHistory og sx-pacetrack:server:measurementCompleted (ADR-0052, fase 12)." },
}

return events
