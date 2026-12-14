-- Interne beskeder mellem moduler i samme resource (kanal "bus", ADR-0031).
-- Bussen er en lokal Lua-funktion (core/events, fase 1), ikke FiveM-events. Den kan ikke nås udefra.
-- Navne er <domæne>.<hændelse i datid>. Payload er en `notice` med aggregatets id og version.
-- Handlere må ikke ændre payloaden og må ikke yield'e. Langsomt arbejde lægges i en tråd eller outboxen.
-- Hændelser udsendes først, når ændringen er gemt (efter transaktionen).

---@type SxEventSpec[]
local events = {
    { name = "unit.created", channel = "bus", from = "units", to = "*", v = 1,
      data = { unitId = { type = "ulid" } }, desc = "Patrulje oprettet." },
    { name = "unit.updated", channel = "bus", from = "units", to = "*", v = 1,
      data = { unitId = { type = "ulid" },
               fields = { type = "array", max = 16, items = { type = "string", max = 32 } } },
      desc = "Patrulje ændret (kaldenavn, besætning, status, køretøj)." },
    { name = "unit.member_joined", channel = "bus", from = "units", to = "*", v = 1,
      data = { unitId = { type = "ulid" }, charId = { type = "string", max = 64 } },
      desc = "En spiller er registreret på patruljen (auto, check-in eller eksternt). " ..
          "Aldrig ved blot at sidde i bilen." },
    { name = "unit.member_left", channel = "bus", from = "units", to = "*", v = 1,
      data = { unitId = { type = "ulid" }, charId = { type = "string", max = 64 },
               reason = { type = "enum", values = { "checkout", "disconnect", "timeout", "admin", "external" } } },
      desc = "Medlem afmeldt." },
    { name = "unit.vehicle_changed", channel = "bus", from = "units", to = "*", v = 1,
      data = { unitId = { type = "ulid" }, vehicleUid = { type = "ulid", optional = true },
               reason = { type = "enum", values = { "link", "unlink", "destroyed", "deleted", "external" } } },
      desc = "Køretøjstilknytning ændret. Patruljen består, også når køretøjet ødelægges." },

    -- Enhedens livscyklus og OPSLAG-session (ADR-0041) ------------------------------------------------
    -- Streaming (køretøjet kommer ud af OneSync-rækkevidde for spillerne) og skift af netværksejer er IKKE
    -- fjernelse og udsender ingen af disse hændelser. Kun en faktisk sletning på serveren (entityRemoved for
    -- et køretøj, der ikke findes igen), en garage-indlevering eller afmontering af Bifrost er fjernelse.
    { name = "vehicle.removed", channel = "bus", from = "vehicles", to = "*", v = 1,
      data = { vehicleUid = { type = "ulid" },
               cause = { type = "enum", values = { "garage", "deleted", "uninstalled", "unknown" } },
               replaced = { type = "boolean" } },
      desc = "Køretøjet og dermed enheden findes ikke længere. Afslutter enhedens OPSLAG-session " ..
          "(vehicle_removed). Udsendes ALDRIG ved streaming eller skift af netværksejer. cause = unknown, når " ..
          "årsagen ikke kendes sikkert (fx entityRemoved uden melding fra en integration, ADR-0049). " ..
          "esx:deletedExtendedVehicle bruges ikke som garage-årsag. replaced = true, når samme vehicleUid er " ..
          "registreret på et nyt køretøj (respawn); det er en markering, ikke en årsag (fase 1.6b)." },
    { name = "vehicle.destroyed", channel = "bus", from = "vehicles", to = "*", v = 1,
      data = { vehicleUid = { type = "ulid" } },
      desc = "Køretøjet er ødelagt, men findes stadig. Afslutter enhedens session (vehicle_destroyed), hvis " ..
          "Config.Lookup.EndOnVehicleDestroyed = true (standard). Ellers fortsætter sessionen, til køretøjet " ..
          "faktisk fjernes." },
    { name = "lookup.session_ended", channel = "bus", from = "lookup", to = "*", v = 1,
      data = { sessionId = { type = "ulid" }, vehicleUid = { type = "ulid", optional = true },
               reason = { type = "enum", values = { "logout", "power_off", "vehicle_removed", "vehicle_destroyed",
                   "revoked", "access_lost", "restart", "expired" } } },
      desc = "Enhedens session er afsluttet. Seneste resultat og synlig sessionshistorik slettes fra hukommelsen. " ..
          "Databasens opslagslog bevares." },
    { name = "unit.suspended", channel = "bus", from = "units", to = "*", v = 1,
      data = { unitId = { type = "ulid" } },
      desc = "Sidste medlem har mistet forbindelsen. Patruljen venter i Config.Units.disconnectGrace." },
    { name = "unit.closed", channel = "bus", from = "units", to = "*", v = 1,
      data = { unitId = { type = "ulid" },
               reason = { type = "enum", values = { "checkout", "timeout", "admin", "external" } } },
      desc = "Patrulje lukket. Tildelinger frigives efter Config.Units.onClose, før hændelsen udsendes." },
    { name = "unit.position_updated", channel = "bus", from = "units", to = "dispatch", v = 1,
      data = { unitId = { type = "ulid" }, at = { type = "integer" } },
      desc = "Ny position (kun hukommelse, ADR-0015). Ikke til persistens." },

    { name = "vehicle.bound", channel = "bus", from = "vehicles", to = "*", v = 1,
      data = { vehicleUid = { type = "ulid" }, netId = { type = "integer" },
               method = { type = "enum", values = { "registry", "explicit", "temporary" } } },
      desc = "Fysisk køretøj knyttet til vehicleUid (ADR-0013)." },
    { name = "vehicle.state_changed", channel = "bus", from = "vehicles", to = "*", v = 1,
      data = { vehicleUid = { type = "ulid" }, key = { type = "string", max = 32 }, seq = { type = "integer" } },
      desc = "Køretøjsindstilling ændret (debounce-persistens)." },

    { name = "task.created", channel = "bus", from = "tasks", to = "*", v = 1,
      data = { taskId = { type = "ulid" }, version = { type = "integer" } }, desc = "Opgave oprettet." },
    { name = "task.updated", channel = "bus", from = "tasks", to = "*", v = 1,
      data = { taskId = { type = "ulid" }, version = { type = "integer" } }, desc = "Opgave ændret." },
    { name = "task.closed", channel = "bus", from = "tasks", to = "*", v = 1,
      data = { taskId = { type = "ulid" }, version = { type = "integer" },
               state = { type = "enum", values = { "closed", "cancelled" } } },
      desc = "Opgave lukket eller annulleret." },
    { name = "assignment.changed", channel = "bus", from = "tasks", to = "*", v = 1,
      data = { taskId = { type = "ulid" }, unitId = { type = "ulid" },
               status = { type = "string", max = 16 }, version = { type = "integer" } },
      desc = "Patruljens status på en opgave ændret." },

    { name = "emergency.activated", channel = "bus", from = "emergency", to = "*", v = 1,
      data = { emergencyId = { type = "ulid" }, unitId = { type = "ulid", optional = true },
               vehicleUid = { type = "ulid", optional = true } },
      desc = "NØD udløst. Uden patrulje knyttes nødkaldet til køretøjet." },
    { name = "emergency.acknowledged", channel = "bus", from = "emergency", to = "*", v = 1,
      data = { emergencyId = { type = "ulid" } }, desc = "NØD kvitteret." },
    { name = "emergency.ended", channel = "bus", from = "emergency", to = "*", v = 1,
      data = { emergencyId = { type = "ulid" }, kind = { type = "enum", values = { "cancel", "resolve" } } },
      desc = "NØD afsluttet eller annulleret." },

    { name = "access.changed", channel = "bus", from = "access", to = "*", v = 1,
      data = { src = { type = "integer", min = 1 },
               cause = { type = "enum", values = { "seat", "job", "duty", "login", "unit", "power", "install",
                   "config" } } },
      desc = "Spillerens adgang kan være ændret. Udløser ny access:state til klienten." },
    { name = "dispatch.owner_changed", channel = "bus", from = "dispatch", to = "*", v = 1,
      data = { owner = { type = "enum", values = { "bifrost", "external" } },
               level = { type = "integer", min = 0, max = 2 } },
      desc = "Ejer eller niveau ændret (adapter startet/stoppet eller kapabiliteter ændret)." },
    { name = "dispatch.availability_changed", channel = "bus", from = "dispatch", to = "*", v = 1,
      data = { available = { type = "boolean" },
               kind = { type = "enum", values = { "technical", "simulated" } } },
      desc = "Udfald eller genforbindelse. Teknisk og simuleret holdes adskilt (ADR-0016)." },

    { name = "adapter.availability_changed", channel = "bus", from = "loader", to = "*", v = 1,
      data = { kind = { type = "string", max = 32 }, adapter = { type = "string", max = 32 },
               available = { type = "boolean" } },
      desc = "Et adapter-mål er startet eller stoppet. Kapabiliteter genprøves (rapport 8.3)." },
    { name = "partner.compatibility_changed", channel = "bus", from = "loader", to = "*", v = 1,
      data = { product = { type = "string", max = 32 }, compatible = { type = "boolean" } },
      desc = "Handshake med sx-anpg eller sx-pacetrack lykkedes eller fejlede." },
}

return events
