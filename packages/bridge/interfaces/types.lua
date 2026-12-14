-- Fælles typer for alle grænseflader og event-skemaer (fase 0.4, ADR-0030 og ADR-0032).
--
-- Filen indeholder kun LuaLS-annotationer og beskrivende data. Den implementerer ingen funktioner.
-- Modulet returnerer de tilladte værdier, så kontrakttests og dokumentation kan bruge dem.

---@alias SxSide
---| "server" # Kører kun på serveren.
---| "client" # Kører kun på klienten.
---| "shared" # Findes på begge sider med samme signatur.

---@alias SxPlayerId integer Serverens spiller-ID (`source`). Kun runtime, gemmes aldrig.
---@alias SxCharId string Stabilt karakter-ID fra frameworket (ESX: identifier).
---@alias SxUlid string 26 tegn, Crockford base32. Bruges til unitId, vehicleUid, taskId m.fl.
---@alias SxReqId string Klientgenereret request-ID (UUID v4 eller ULID), unikt pr. handling.
---@alias SxNetId integer Netværks-ID for en entity (server og klient).
---@alias SxEntity integer Lokalt entity-handle (kun klient).
---@alias SxTimestamp integer Millisekunder siden Unix-epoch (UTC).

---@class SxCoords
---@field x number
---@field y number
---@field z number

---Kategorien fortæller, *hvorfor* et kald ikke gav et svar (ADR-0030).
---@alias SxErrorCategory
---| "capability" # Manglende funktionalitet: adapteren understøtter ikke handlingen.
---| "data" # Manglende data: kilden svarede, men det efterspurgte findes ikke.
---| "integration" # Integrationsfejl: kilden kunne ikke spørges (nede, timeout, fejl).
---| "request" # Ugyldig anmodning: forkert payload, version eller værdi.
---| "access" # Adgang nægtet: rettighed, tjeneste, sæde eller kaldende resource.
---| "state" # Tilstandskonflikt: forældet version, ulovlig overgang, forkert ejer.
---| "internal" # Uventet fejl i vores egen kode.

---@class SxError
---@field code string Stabil fejlkode fra `errors.lua`, fx "unavailable".
---@field category SxErrorCategory Afledt af koden. Sendes med, så modtageren ikke behøver kataloget.
---@field retryable boolean Om samme kald kan forsøges igen senere.
---@field message? string Teknisk forklaring til log. Vises aldrig direkte for spilleren (brug locale).
---@field source? string Adapter eller resource, fejlen stammer fra, fx "pma-voice".
---@field details? table Ikke-følsomme detaljer, fx `{ field = "plate" }`.

---Standardsvar fra alle grænsefladefunktioner, der kan fejle.
---`ok = true` betyder, at kilden svarede. `data` kan stadig være en tom liste eller `false`.
---`ok = false` betyder, at der ikke findes et svar. `err` forklarer hvorfor.
---@class SxResult
---@field ok boolean
---@field data? any Funktionsspecifikke data, når `ok = true`.
---@field err? SxError Når `ok = false`.
---@field source? string Adapteren, der leverede svaret, fx "esx_license".
---@field at? SxTimestamp Hvornår svaret blev hentet (bruges ved cache og "sidst kendte").
---@field statements? SxSqlStatement[] Kun internt i serverkernen: sætninger, der gemmes med svaret (ADR-0048).
---@field after? fun() Kun internt i serverkernen: køres, når svaret er sendt (ADR-0048).

---Beskrivelse af en grænseflade (maskinlæsbar kontrakt). Bruges af loader, tests og dokumentation.
---@class SxInterfaceSpec
---@field name string Grænsefladens navn, fx "Radio".
---@field contract integer Kontraktversion. Øges ved brud.
---@field side SxSide Hvor adapteren kører.
---@field required boolean Om produktet kræver en implementering (ellers bruges "none").
---@field default string Standardadapter i ESX-v1.
---@field adapters SxAdapterRef[] Kendte adapters. Kun dokumenterede API'er (ADR-0023).
---@field capabilities table<string, string> Kapabilitet → beskrivelse. Alle er `false` i "none" og "custom".
---@field functions SxFunctionSpec[]
---@field rules? string[] Regler, som enhver implementering skal overholde.

---@class SxAdapterRef
---@field id string Adapterens id, fx "pma-voice".
---@field basis string Grundlag: "dokumenteret", "readme", "konvention", "egen" eller "kunde".
---@field verify? string Hvad der skal verificeres i fase 0.10, før adapteren bygges.

---@class SxFunctionSpec
---@field name string
---@field side SxSide
---@field sig string Signatur i LuaLS-notation, fx "SetChannel(src: SxPlayerId, channel: string): SxResult".
---@field capability? string Kræver denne kapabilitet. `nil` betyder altid tilgængelig.
---@field yields boolean Om kaldet kan vente på en integration (skal køre i en tråd, har timeout).
---@field errors string[] Fejlkoder, funktionen kan returnere ud over de generelle.
---@field desc string

local Types = {}

Types.sides = { "server", "client", "shared" }

Types.categories = { "capability", "data", "integration", "request", "access", "state", "internal" }

-- Grundlag for en adapter (ADR-0023): kun dokumenterede API'er eller egen/kundens kode.
Types.adapterBasis = { "dokumenteret", "readme", "konvention", "egen", "kunde" }

-- Fejlkoder, alle funktioner implicit kan returnere (se errors.lua).
Types.genericErrors = { "unsupported", "unavailable", "timeout", "integration_error", "invalid_argument", "internal" }

return Types
