-- Fejlkatalog (ADR-0030). Koderne er stabile og en del af API'et:
-- en ny kode øger API-minor, ændret betydning eller fjernelse øger major.
--
-- De tre vigtigste skel:
--   unsupported       = manglende funktionalitet (kategori "capability")
--   not_found         = manglende data (kategori "data")
--   unavailable m.fl. = integrationsfejl (kategori "integration")
-- Et register, der ikke kan spørges, giver ALDRIG et negativt svar som "ikke efterlyst".

---@class SxErrorDef
---@field category SxErrorCategory
---@field retryable boolean
---@field desc string

---@type table<string, SxErrorDef>
local Errors = {
    -- Manglende funktionalitet
    unsupported = {
        category = "capability", retryable = false,
        desc = "Adapteren understøtter ikke handlingen (kapabilitet er false, eller adapteren er 'none').",
    },

    -- Manglende data
    not_found = {
        category = "data", retryable = false,
        desc = "Kilden svarede, men objektet findes ikke (fx ukendt registryKey eller intet kaldenavn).",
    },

    -- Integrationsfejl
    unavailable = {
        category = "integration", retryable = true,
        desc = "Kilden er ikke startet eller ikke klar (resource stoppet, database nede).",
    },
    timeout = {
        category = "integration", retryable = true,
        desc = "Kilden svarede ikke inden for tidsgrænsen.",
    },
    integration_error = {
        category = "integration", retryable = true,
        desc = "Kilden svarede med en fejl eller et svar, der ikke kunne tolkes.",
    },
    incompatible_version = {
        category = "integration", retryable = false,
        desc = "Partnerens API-major passer ikke (handshake). Integrationen er deaktiveret.",
    },

    -- Ugyldig anmodning
    invalid_argument = {
        category = "request", retryable = false,
        desc = "Et argument til en grænsefladefunktion er ugyldigt (programmeringsfejl).",
    },
    invalid_payload = {
        category = "request", retryable = false,
        desc = "Event-payload opfylder ikke skemaet (type, længde, enum, ukendt felt).",
    },
    unknown_version = {
        category = "request", retryable = false,
        desc = "Payloadens `v` har en ukendt major-version.",
    },
    unknown_event = {
        category = "request", retryable = false,
        desc = "Eventet eller NUI-callbacken findes ikke i skemaet.",
    },

    -- Adgang nægtet
    forbidden = {
        category = "access", retryable = false,
        desc = "Kravet til handlingen er ikke opfyldt. details.missing angiver hvilke (SxAccessFact).",
    },
    not_installed = {
        category = "access", retryable = false,
        desc = "Køretøjet har ikke Bifrost installeret.",
    },
    power_off = {
        category = "access", retryable = false,
        desc = "Enheden er slukket. Kun device.open og device.power virker.",
    },
    not_on_duty = {
        category = "access", retryable = false,
        desc = "Handlingen kræver tjeneste (onDuty i kravet), og spilleren er ikke i tjeneste.",
    },
    not_unit_member = {
        category = "access", retryable = false,
        desc = "Handlingen kræver medlemskab af en registreret patrulje (ADR-0036).",
    },
    wrong_seat = {
        category = "access", retryable = false,
        desc = "Spilleren sidder ikke på et sæde, der må betjene køretøjet.",
    },
    not_logged_in = {
        category = "access", retryable = false,
        desc = "Enheden er ikke logget ind i OPSLAG, eller sessionen er afsluttet (ADR-0041).",
    },
    invalid_credentials = {
        category = "access", retryable = false,
        desc = "Brugernavn eller adgangskode blev afvist ved OPSLAG-login. Ingen detaljer om hvilket (U8).",
    },
    resource_not_allowed = {
        category = "access", retryable = false,
        desc = "Den kaldende resource må ikke bruge exporten (Config.Api.Allowed).",
    },
    rate_limited = {
        category = "access", retryable = true,
        desc = "For mange anmodninger. `details.retryAfterMs` angiver ventetiden.",
    },

    -- Tilstandskonflikt
    conflict = {
        category = "state", retryable = false,
        desc = "Ulovlig statusovergang eller objektet er låst af en anden handling.",
    },
    stale = {
        category = "state", retryable = false,
        desc = "Anmodningen bygger på en forældet version eller sekvens (seq/version).",
    },
    not_owner = {
        category = "state", retryable = false,
        desc = "Bifrost ejer ikke objektet. Ved ekstern dispatch sendes en anmodning i stedet.",
    },
    closed = {
        category = "state", retryable = false,
        desc = "Opgaven eller nødkaldet er allerede afsluttet eller annulleret.",
    },

    -- Intern fejl
    internal = {
        category = "internal", retryable = false,
        desc = "Uventet fejl i vores kode. Logges med reqId.",
    },
}

return Errors
