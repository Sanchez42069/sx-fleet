-- Fælles regler for event-skemaer (ADR-0031). Data, ingen implementering.
-- core/validate (fase 1) validerer indgående payloads mod skemaerne i denne mappe.

---@alias SxFieldType
---| "string" # Tekst. `max` = maks længde (påkrævet).
---| "integer"
---| "number"
---| "boolean"
---| "ulid" # 26 tegn, Crockford base32.
---| "reqid" # UUID v4 eller ULID.
---| "coords" # { x, y, z } som tal.
---| "enum" # En af `values`.
---| "object" # Tabel med `fields`. Ukendte felter afvises.
---| "array" # Liste af `items`. `max` = maks antal (påkrævet).
---| "any" # Kun i svar til NUI (fx opslagsresultater). Aldrig i indgående payloads.

---@class SxFieldSpec
---@field type SxFieldType
---@field optional? boolean
---@field max? number
---@field min? number
---@field values? string[]
---@field fields? table<string, SxFieldSpec>
---@field items? SxFieldSpec

---@alias SxChannel
---| "net" # FiveM net-event mellem klient og server (TriggerServerEvent/TriggerClientEvent).
---| "nui" # Besked fra klient til NUI (SendNUIMessage).
---| "nuicb" # NUI-callback fra NUI til klient (fetch → RegisterNUICallback).
---| "pub" # Server-lokalt event mellem vores resources (TriggerEvent + AddEventHandler, aldrig net).
---| "clpub" # Klient-lokalt event mellem vores resources.
---| "export" # Export mellem vores resources.
---| "bus" # Intern besked mellem moduler i samme resource (ingen FiveM-events).

---@class SxEventSpec
---@field name string Fuldt navn efter navnereglen for kanalen.
---@field channel SxChannel
---@field from string Afsender, fx "client", "server", "nui", "sx-anpg".
---@field to string
---@field v integer Payloadens major-version.
---@field data table<string, SxFieldSpec> Felter i `data`.
---@field reply? table<string, SxFieldSpec> Felter i svarets `data`, hvis anmodningen har et svar.
---@field permission? string Handling fra Permissions.actions (påkrævet for net fra klient).
---@field permissionByKey? table<string, string> Handling pr. værdi af feltet `key` (fx vehicle:control).
---@field checks? string[] Ekstra serverkontroller ud over skema og rettighed, fx "seat", "onDuty".
---@field rate? { burst: integer, perSecond: number } Rate limit pr. spiller (påkrævet for net fra klient).
---@field idempotent? "store"|"state" "store" = svar gemmes i idempotency (TTL). "state" = statusmaskine.
---@field errors? string[] Fejlkoder ud over de generelle.
---@field desc string

local Schema = {}

Schema.fieldTypes = { "string", "integer", "number", "boolean", "ulid", "reqid", "coords", "enum", "object", "array",
    "any" }

Schema.channels = { "net", "nui", "nuicb", "pub", "clpub", "export", "bus" }

-- Navneregler pr. kanal (Lua-mønstre, hele navnet skal matche).
-- Domæne og handling: små bogstaver, tal og _. Resource: sx-bifrost, sx-anpg eller sx-pacetrack.
Schema.namePatterns = {
    net = "^sx%-[a-z]+:[a-z][a-z]:[a-z][a-z0-9_]*:[a-z][a-z0-9_]*$", -- sx-bifrost:sv:task:status (se netScopes)
    pub = "^sx%-[a-z]+:pub:[a-z][a-z0-9_]*:[a-z][a-z0-9_]*$", -- sx-anpg:pub:read:hit
    clpub = "^sx%-[a-z]+:clpub:[a-z][a-z0-9_]*:[a-z][a-z0-9_]*$", -- sx-anpg:clpub:view:state
    nui = "^[a-z][a-z0-9_]*:[a-z][a-z0-9_]*$", -- task:delta (feltet `type` i beskeden)
    nuicb = "^[a-z][a-z0-9_]*:[a-z][a-z0-9_]*$", -- task:status (callback-navn)
    export = "^%u%a+$", -- GetApiVersion
    bus = "^[a-z][a-z0-9_]*%.[a-z][a-z0-9_]*$", -- task.updated
}

-- Retning i net-navne: sv = håndteres af serveren (sendt af klienten), cl = håndteres af klienten.
Schema.netScopes = { sv = "server", cl = "client" }

-- Konvolutter. `data` beskrives pr. event. Felterne her er fælles og valideres altid.
Schema.envelopes = {
    -- Klient → server (net) og NUI → klient (nuicb): en anmodning.
    request = {
        v = { type = "integer", min = 1, max = 99 },
        reqId = { type = "reqid" },
        data = { type = "object" },
    },
    -- Server → klient (net) og klient → NUI (nui): svar på en anmodning.
    reply = {
        v = { type = "integer", min = 1, max = 99 },
        reqId = { type = "reqid" },
        ok = { type = "boolean" },
        data = { type = "any", optional = true },
        err = { type = "object", optional = true, fields = {
            code = { type = "string", max = 40 },
            category = { type = "string", max = 20 },
            retryable = { type = "boolean" },
            details = { type = "any", optional = true },
        } },
    },
    -- Server → klient (net), klient → NUI (nui), pub, clpub og bus: en meddelelse uden svar.
    notice = {
        v = { type = "integer", min = 1, max = 99 },
        seq = { type = "integer", optional = true, min = 0 },
        data = { type = "object" },
    },
}

-- Svar-eventet pr. resource (net). NUI får svaret som callback-svar.
Schema.replyEvent = "%s:cl:sys:reply" -- fx sx-bifrost:cl:sys:reply

-- Generelle grænser for indgående payloads (net og nuicb).
Schema.limits = {
    maxPayloadBytes = 8192, -- større payloads afvises før parsing af felter
    maxDepth = 4,
    maxStringDefault = 256,
}

return Schema
