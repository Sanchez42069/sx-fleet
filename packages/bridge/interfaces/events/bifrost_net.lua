-- Net-events mellem klient og server i sx-bifrost (ADR-0031). Kanal "net".
--
-- Klient → server ("sv"): konvolut `request` { v, reqId, data }. Serveren svarer altid én gang med
--   sx-bifrost:cl:sys:reply { v, reqId, ok, data?, err? } – også ved afvisning.
--   Rækkefølge i serveren: størrelse → konvolut → skema → rate limit → framework indlæst →
--   enhed (installeret, sæde, strøm) → krav til handlingen (Permissions) → checks → idempotency → handling.
--   `permission` er en handling fra Permissions.actions (ADR-0034). Tjeneste kræves kun, hvis kunden har
--   sat onDuty i handlingens krav.
-- Server → klient ("cl"): konvolut `notice` { v, seq?, data }. Sendes kun til spillere med rettighed.
--   Følsomme data (opslag, nødkald, opgavetekst) sendes aldrig til alle (-1) og aldrig i state bags.
--
-- Fælles skærm (ADR-0041): Bifrost er én computer. Alle med adgang til enheden får samme skærmtilstand
--   (cl:device:view) og samme OPSLAG-tilstand (cl:lookup:state), sendt pr. spiller med TriggerClientEvent.
--   Åbning og lukning af brugerfladen, markør, mikrofon, PTT og logininput er individuelt og sendes ikke.
--   Serveren behandler handlinger pr. enhed i én kø. Sidste gyldige seq vinder (docs/api/skaerm.md).

local VIEW_MODULES = { "home", "nav", "radio", "lights", "anpg", "tasks", "emergency", "lookup", "settings" }

local S = { maxText = 500 }

---@type SxEventSpec[]
local events = {
    -- System -----------------------------------------------------------------------------------------
    { name = "sx-bifrost:sv:sys:sync", channel = "net", from = "client", to = "server", v = 1,
      data = {},
      reply = { state = { type = "any" } },
      permission = "device.open", checks = { "device" }, rate = { burst = 3, perSecond = 0.2 },
      desc = "Fuld tilstand for enheden spilleren sidder ved, inkl. skærmtilstand (view) og OPSLAG. " ..
          "Klienten sender den, når brugerfladen åbnes, så skærmen viser enhedens aktuelle tilstand. " ..
          "Filtreres efter adgang." },

    { name = "sx-bifrost:cl:sys:reply", channel = "net", from = "server", to = "client", v = 1,
      data = {},
      desc = "Svar på en anmodning. Konvolut `reply`. Klienten matcher på reqId og sender videre til NUI." },

    { name = "sx-bifrost:cl:state:sync", channel = "net", from = "server", to = "client", v = 1,
      data = { state = { type = "any" } },
      desc = "Fuld tilstand: enhed, skærmtilstand (view), adgang (access), og kun hvis tilladt: OPSLAG, " ..
          "patrulje, opgaver, nødkald, dispatch. Sendes kun til spillere med adgang til enheden." },

    { name = "sx-bifrost:cl:access:state", channel = "net", from = "server", to = "client", v = 1,
      data = { actions = { type = "any" }, missing = { type = "any" } },
      desc = "Hvilke handlinger spilleren må bruge ved enheden lige nu (Permissions.Summary). Kun visning. " ..
          "Sendes ved sædeskift, login, patruljeskift, jobskift og tjenesteskift." },

    -- Køretøj ----------------------------------------------------------------------------------------
    { name = "sx-bifrost:sv:vehicle:control", channel = "net", from = "client", to = "server", v = 1,
      data = {
          netId = { type = "integer", min = 1 },
          key = { type = "enum", values = { "power", "volume", "brightness", "radio.net", "radio.tg",
              "radio.volume", "lights.blue", "lights.siren", "lights.program", "nav.dest" } },
          value = { type = "string", max = 32 },
          seq = { type = "integer", min = 0 },
      },
      reply = { key = { type = "string", max = 32 }, value = { type = "string", max = 32 },
                seq = { type = "integer" } },
      permission = "device.open",
      permissionByKey = { power = "device.power", volume = "device.volume", brightness = "device.volume",
          ["radio.net"] = "radio.talkgroup",
          ["radio.tg"] = "radio.talkgroup", ["radio.volume"] = "device.volume", ["lights.blue"] = "lights.control",
          ["lights.siren"] = "lights.control", ["lights.program"] = "lights.control", ["nav.dest"] = "nav.use" },
      checks = { "device", "powerUnlessPowerKey", "keyWhitelist", "valuePerKey" },
      rate = { burst = 10, perSecond = 5 }, idempotent = "state",
      errors = { "not_installed", "wrong_seat", "power_off", "stale", "unsupported", "conflict" },
      desc = "Skift i enhedens og køretøjets fælles tilstand: tænd/sluk, lydstyrke, lysstyrke, radio, " ..
          "udrykning og destination. Sidste gyldige seq vinder. Forældet seq → stale, og UI ruller tilbage. " ..
          "Modulskift sker med sv:device:view (ADR-0041). power = off afslutter enhedens OPSLAG-session " ..
          "(power_off) for alle ved enheden." },

    { name = "sx-bifrost:cl:vehicle:delta", channel = "net", from = "server", to = "client", v = 1,
      data = { vehicleUid = { type = "ulid" }, changes = { type = "any" } },
      desc = "Ændringer i køretøjets tilstand (strøm, radio, navigation, udrykning) til spillere med adgang " ..
          "til enheden. Ingen følsomme data." },

    -- Fælles skærm (ADR-0041) -------------------------------------------------------------------------
    { name = "sx-bifrost:sv:device:view", channel = "net", from = "client", to = "server", v = 1,
      data = {
          netId = { type = "integer", min = 1 },
          view = { type = "object", fields = {
              module = { type = "enum", values = VIEW_MODULES },
              page = { type = "string", max = 32, optional = true },
              tab = { type = "string", max = 32, optional = true },
              selection = { type = "string", max = 64, optional = true },
              dialog = { type = "string", max = 32, optional = true },
              dialogStep = { type = "integer", min = 0, max = 20, optional = true },
          } },
          seq = { type = "integer", min = 0 },
      },
      reply = { seq = { type = "integer" } },
      permission = "device.open", checks = { "device", "power", "seq", "viewKnown" },
      rate = { burst = 10, perSecond = 5 }, idempotent = "state",
      errors = { "not_installed", "wrong_seat", "power_off", "stale" },
      desc = "Ændrer enhedens fælles skærmtilstand: modul, underside, faneblad, valgt element og dialog. " ..
          "Sidste gyldige seq vinder. Visning af et modul, spilleren ikke har adgang til, er tilladt, men " ..
          "indholdet sendes kun til spillere med adgang. module spejles til state baggen sx:menu." },

    { name = "sx-bifrost:cl:device:view", channel = "net", from = "server", to = "client", v = 1,
      data = { vehicleUid = { type = "ulid" }, view = { type = "any" }, seq = { type = "integer" } },
      desc = "Ny skærmtilstand til alle spillere med adgang til enheden (pr. spiller, aldrig -1). " ..
          "vehicleUid er enhedens ID, også et midlertidigt." },

    { name = "sx-bifrost:cl:device:detach", channel = "net", from = "server", to = "client", v = 1,
      data = { vehicleUid = { type = "ulid" },
               reason = { type = "enum", values = { "seat", "left_vehicle", "access_lost", "vehicle_removed",
                   "vehicle_destroyed", "power_off" } } },
      desc = "Spilleren har ikke længere adgang til enheden. Klienten rydder lokale registeroplysninger, " ..
          "OPSLAG-tilstand og loginfelter (NUI ui:clear) og skjuler skærmen. Klienten rydder også selv, når den " ..
          "registrerer, at spilleren har forladt sædet. Afslutter ikke i sig selv enhedens session " ..
          "(seat, left_vehicle og access_lost). Ved vehicle_removed, vehicle_destroyed og power_off er sessionen " ..
          "allerede afsluttet af den årsag." },

    -- Patrulje ---------------------------------------------------------------------------------------
    { name = "sx-bifrost:cl:unit:delta", channel = "net", from = "server", to = "client", v = 1,
      data = { unitId = { type = "ulid" }, changes = { type = "any" } },
      desc = "Ændringer i egen patrulje (kaldenavn, besætning, status)." },

    -- Opgaver ----------------------------------------------------------------------------------------
    { name = "sx-bifrost:sv:task:status", channel = "net", from = "client", to = "server", v = 1,
      data = {
          taskId = { type = "ulid" },
          status = { type = "enum", values = { "ack", "enroute", "onscene", "cleared" } },
          version = { type = "integer", min = 0 },
      },
      reply = { status = { type = "string", max = 16 }, pending = { type = "boolean" } },
      permission = "tasks.status", checks = { "device", "vehicleUnitAssigned", "transition" },
      rate = { burst = 5, perSecond = 2 }, idempotent = "store",
      errors = { "conflict", "stale", "closed", "not_owner" },
      desc = "Patruljens status på en opgave. Ved ekstern ejer er svaret pending = true, til systemet bekræfter." },

    { name = "sx-bifrost:sv:task:assist", channel = "net", from = "client", to = "server", v = 1,
      data = { taskId = { type = "ulid" }, level = { type = "integer", min = 1, max = 3 } },
      reply = { pending = { type = "boolean" } },
      permission = "tasks.assist", checks = { "device", "vehicleUnitAssigned", "notAlreadyRequested" },
      rate = { burst = 2, perSecond = 0.2 }, idempotent = "store",
      errors = { "conflict", "closed" },
      desc = "Anmodning om assistance (niveau 1–3)." },

    { name = "sx-bifrost:sv:task:note", channel = "net", from = "client", to = "server", v = 1,
      data = { taskId = { type = "ulid" }, text = { type = "string", max = S.maxText } },
      reply = { noteId = { type = "ulid" } },
      permission = "tasks.note", checks = { "device", "vehicleUnitAssigned" },
      rate = { burst = 3, perSecond = 0.5 }, idempotent = "store",
      errors = { "closed" },
      desc = "Note på en opgave." },

    { name = "sx-bifrost:cl:task:delta", channel = "net", from = "server", to = "client", v = 1,
      data = { taskId = { type = "ulid" }, version = { type = "integer" }, changes = { type = "any" } },
      desc = "Ny eller ændret opgave for den patrulje, køretøjet er tilknyttet. Sendes til spillere ved enheden " ..
          "med tasks.view og til patruljens medlemmer. Ingen automatisk menuskift (ADR-0025)." },

    -- Patruljeregistrering (ADR-0036). Adskilt fra adgang til enheden. Afvises i mode = "external". ------
    { name = "sx-bifrost:sv:unit:checkin", channel = "net", from = "client", to = "server", v = 1,
      data = { locationId = { type = "string", max = 32 } },
      reply = { state = { type = "any" } },
      permission = "unit.register", checks = { "modeManual", "atLocation" },
      rate = { burst = 3, perSecond = 0.2 },
      errors = { "unsupported", "not_on_duty" },
      desc = "Check-in på en lokation. Serveren tjekker selv afstanden. Svaret åbner registreringsfladen." },

    { name = "sx-bifrost:sv:unit:create", channel = "net", from = "client", to = "server", v = 1,
      data = { callsign = { type = "string", max = 16, optional = true },
               type = { type = "string", max = 32 },
               locationId = { type = "string", max = 32, optional = true } },
      reply = { unitId = { type = "ulid" }, callsign = { type = "string", max = 16, optional = true } },
      permission = "unit.register", checks = { "notExternal", "checkedInOrAuto", "notMember", "callsignPolicy",
          "typeAllowed" },
      rate = { burst = 2, perSecond = 0.2 }, idempotent = "store",
      errors = { "conflict", "not_on_duty" },
      desc = "Opretter en patrulje med spilleren som første medlem og ansvarlig. Kaldenavn efter " ..
          "Config.Callsign (U1): uden kaldenavn, når det tildeles eksternt (callsign mangler i svaret)." },

    { name = "sx-bifrost:sv:unit:join", channel = "net", from = "client", to = "server", v = 1,
      data = { unitId = { type = "ulid" } },
      reply = { unitId = { type = "ulid" } },
      permission = "unit.register", checks = { "notExternal", "checkedInOrAuto", "notMember", "crewLimit" },
      rate = { burst = 3, perSecond = 0.2 }, idempotent = "store",
      errors = { "not_found", "conflict", "closed" },
      desc = "Tilslutter spilleren en eksisterende patrulje (makker)." },

    { name = "sx-bifrost:sv:unit:leave", channel = "net", from = "client", to = "server", v = 1,
      data = {},
      reply = { unitId = { type = "ulid" }, closed = { type = "boolean" } },
      permission = "unit.leave", checks = { "notExternal" },
      rate = { burst = 2, perSecond = 0.2 }, idempotent = "state",
      errors = { "not_unit_member" },
      desc = "Check-out. Sidste medlem lukker patruljen. Aktive opgaver frigives efter Config.Units.onClose." },

    { name = "sx-bifrost:sv:unit:status", channel = "net", from = "client", to = "server", v = 1,
      data = { status = { type = "enum", values = { "available", "busy", "unavailable" } } },
      reply = { status = { type = "string", max = 16 }, pending = { type = "boolean" } },
      permission = "unit.status", checks = {},
      rate = { burst = 3, perSecond = 0.5 }, idempotent = "state",
      errors = { "not_unit_member", "not_owner" },
      desc = "Patruljestatus. I mode = external sendes en anmodning (pending = true)." },

    { name = "sx-bifrost:sv:unit:vehicle", channel = "net", from = "client", to = "server", v = 1,
      data = { action = { type = "enum", values = { "link", "unlink" } },
               netId = { type = "integer", min = 1, optional = true } },
      reply = { vehicleUid = { type = "ulid", optional = true } },
      permission = "unit.vehicle", checks = { "inVehicleForLink", "patrolVehicle" },
      rate = { burst = 3, perSecond = 0.5 }, idempotent = "state",
      errors = { "not_unit_member", "not_installed", "conflict", "not_owner" },
      desc = "Tilknytter køretøjet, spilleren sidder i, eller frakobler det. Et køretøj har højst én patrulje." },

    -- Fase 1.7 (ADR-0050): den ansvarlige og administration. Afvises i mode = "external" (undtagen status).
    { name = "sx-bifrost:sv:unit:callsign", channel = "net", from = "client", to = "server", v = 1,
      data = { callsign = { type = "string", max = 16 } },
      reply = { unitId = { type = "ulid" }, callsign = { type = "string", max = 16 } },
      permission = "unit.callsign", checks = { "notExternal", "leader", "callsignPolicy" },
      rate = { burst = 2, perSecond = 0.2 }, idempotent = "state",
      errors = { "not_unit_member", "not_owner", "conflict" },
      desc = "Den ansvarlige ændrer patruljens kaldenavn. Kun når Config.Callsign.assign = input eller list." },

    { name = "sx-bifrost:sv:unit:leader", channel = "net", from = "client", to = "server", v = 1,
      data = { playerId = { type = "integer", min = 1 } },
      reply = { unitId = { type = "ulid" } },
      permission = "unit.leader", checks = { "notExternal", "leader" },
      rate = { burst = 2, perSecond = 0.2 }, idempotent = "state",
      errors = { "not_unit_member", "not_owner" },
      desc = "Den ansvarlige giver ansvaret videre til et andet medlem (spiller-ID fra unit:delta)." },

    { name = "sx-bifrost:sv:unit:manage", channel = "net", from = "client", to = "server", v = 1,
      data = { unitId = { type = "ulid" },
               action = { type = "enum", values = { "close", "remove", "status", "callsign", "leader" } },
               value = { type = "string", max = 16, optional = true },
               playerId = { type = "integer", min = 1, optional = true } },
      reply = { unitId = { type = "ulid", optional = true }, closed = { type = "boolean", optional = true },
                status = { type = "string", max = 16, optional = true },
                callsign = { type = "string", max = 16, optional = true },
                pending = { type = "boolean", optional = true } },
      permission = "unit.manage", checks = {},
      rate = { burst = 3, perSecond = 0.5 }, idempotent = "store",
      errors = { "not_found", "not_unit_member", "conflict", "invalid_argument", "unsupported" },
      desc = "Administration af andres patruljer (unit.manage): luk, fjern medlem, status, kaldenavn, ansvarlig." },

    { name = "sx-bifrost:cl:reg:state", channel = "net", from = "server", to = "client", v = 1,
      data = { state = { type = "any" } },
      desc = "Tilstand til registreringsfladen: egen patrulje, åbne patruljer at tilslutte, typer, kaldenavne." },

    -- Nødkald ----------------------------------------------------------------------------------------
    { name = "sx-bifrost:sv:emergency:activate", channel = "net", from = "client", to = "server", v = 1,
      data = { trigger = { type = "enum", values = { "button", "radio", "command" } },
               netId = { type = "integer", min = 1, optional = true } },
      reply = { emergencyId = { type = "ulid" }, status = { type = "string", max = 16 } },
      permission = "emergency.activate", checks = { "deviceOrRadio", "cooldown" },
      rate = { burst = 2, perSecond = 0.1 }, idempotent = "store",
      desc = "Udløser NØD. Skrives write-through før svar (rapport 8.1). Serveren læser selv positionen. " ..
          "Er spilleren ikke i en patrulje, knyttes nødkaldet til køretøjet uden at oprette en patrulje." },

    { name = "sx-bifrost:sv:emergency:end", channel = "net", from = "client", to = "server", v = 1,
      data = { emergencyId = { type = "ulid" }, kind = { type = "enum", values = { "cancel", "resolve" } } },
      reply = { status = { type = "string", max = 16 } },
      permission = "emergency.end.own", checks = { "ownerOrEndAny", "transition", "lock" },
      rate = { burst = 2, perSecond = 0.5 }, idempotent = "store",
      errors = { "conflict", "closed", "not_owner" },
      desc = "Annullér (før kvittering) eller afslut. emergency.end.any kræves for andres nødkald." },

    { name = "sx-bifrost:cl:emergency:delta", channel = "net", from = "server", to = "client", v = 1,
      data = { emergencyId = { type = "ulid" }, version = { type = "integer" }, changes = { type = "any" } },
      desc = "Ændringer i nødkald til de involverede og til vagtcentralen." },

    -- Opslag (sessionen følger enheden, ADR-0041) -----------------------------------------------------
    { name = "sx-bifrost:sv:lookup:login", channel = "net", from = "client", to = "server", v = 1,
      data = { username = { type = "string", max = 32, optional = true },
               password = { type = "string", max = 64, optional = true } },
      reply = { loggedIn = { type = "boolean" } },
      permission = "lookup.login", checks = { "device", "power", "credentials" },
      rate = { burst = 3, perSecond = 0.2 }, idempotent = "state",
      errors = { "invalid_credentials" },
      desc = "Logger enheden ind i OPSLAG med spilleren som ejer. Er enheden allerede logget ind, er det en " ..
          "no-op (loggedIn = true). Tildeling og validering af loginoplysninger afgøres i fase 5 (U8). " ..
          "Adgangskoden logges, gemmes og returneres aldrig." },

    { name = "sx-bifrost:sv:lookup:logout", channel = "net", from = "client", to = "server", v = 1,
      data = {},
      reply = { loggedIn = { type = "boolean" } },
      permission = "lookup.logout", checks = { "device" }, rate = { burst = 3, perSecond = 0.5 },
      idempotent = "state",
      desc = "Logger enheden ud. Seneste resultat og synlig sessionshistorik slettes. Alle ved enheden ser " ..
          "login-skærmen. Sessionen afsluttes med end_reason = logout og ended_by_char_id = spilleren." },

    { name = "sx-bifrost:sv:lookup:person", channel = "net", from = "client", to = "server", v = 1,
      data = { query = { type = "string", max = 64 } },
      reply = { resultSeq = { type = "integer" } },
      permission = "lookup.person", checks = { "device", "power", "deviceSession" },
      rate = { burst = 5, perSecond = 0.5 },
      errors = { "not_logged_in" },
      desc = "Personopslag med enhedens session. Resultatet sendes til alle med lookup.view ved enheden " ..
          "(cl:lookup:state). Logges med session_char_id og actor_char_id. Resultater gemmes aldrig." },

    { name = "sx-bifrost:sv:lookup:vehicle", channel = "net", from = "client", to = "server", v = 1,
      data = { plate = { type = "string", max = 16 } },
      reply = { resultSeq = { type = "integer" } },
      permission = "lookup.vehicle", checks = { "device", "power", "deviceSession" },
      rate = { burst = 5, perSecond = 0.5 },
      errors = { "not_logged_in" },
      desc = "Køretøjsopslag med enhedens session. Flere træf returneres som liste (rapport 7.3). Som person." },

    { name = "sx-bifrost:cl:lookup:state", channel = "net", from = "server", to = "client", v = 1,
      data = { vehicleUid = { type = "ulid" },
               loggedIn = { type = "boolean" },
               resultSeq = { type = "integer" },
               result = { type = "any", optional = true },
               history = { type = "any", optional = true } },
      desc = "Enhedens OPSLAG-tilstand: logget ind, seneste resultat og synlig sessionshistorik. Sendes pr. " ..
          "spiller til dem ved enheden. result og history kun til spillere med lookup.view. Aldrig i state " ..
          "bags. Sessionsejeren og adgangskoden sendes ikke." },

    -- Dispatch og vagtcentral ------------------------------------------------------------------------
    { name = "sx-bifrost:sv:dispatch:mode", channel = "net", from = "client", to = "server", v = 1,
      data = { mode = { type = "enum", values = { "auto", "manual" } } },
      reply = { mode = { type = "string", max = 16 } },
      permission = "dispatch.manage", checks = { "notExternalOwner" }, rate = { burst = 2, perSecond = 0.2 },
      idempotent = "state", errors = { "not_owner" },
      desc = "Skifter mellem auto og manuel vagtcentral. 'external' afledes af adapteren og kan ikke vælges her." },

    { name = "sx-bifrost:cl:dispatch:status", channel = "net", from = "server", to = "client", v = 1,
      data = { owner = { type = "enum", values = { "bifrost", "external" } },
               level = { type = "integer", min = 0, max = 2 },
               available = { type = "boolean" },
               simulatedOutage = { type = "boolean" },
               lastSyncAt = { type = "integer", optional = true } },
      desc = "Dispatch-status til visning. Teknisk udfald og simuleret SINE-udfald er adskilt (ADR-0016)." },
}

return events
