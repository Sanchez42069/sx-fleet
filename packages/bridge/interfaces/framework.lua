-- Grænseflade: Framework (påkrævet). Spiller, identitet, job og livscyklus.
-- Produktmodulerne kalder aldrig ESX, QBCore eller Qbox direkte, kun denne grænseflade (ADR-0006).
--
-- Eksempel (server):
--   local job = Bridge.Framework.GetJob(src)
--   if not job.ok then return Bridge.Reply.fail(job.err) end   -- fx "unavailable" før spilleren er indlæst
--   if job.data.name ~= "police" then ... end
--
-- Eksempel (klient):
--   Bridge.Framework.OnLocalJobChanged(function(job) Store.set("job", job) end)

---@class SxJob
---@field name string Jobnavn, fx "police".
---@field label string Visningsnavn fra frameworket.
---@field grade integer Gradens nummer.
---@field gradeName? string Gradens tekniske navn, hvis frameworket har et.
---@field gradeLabel? string

---@class SxName
---@field first string
---@field last string

---@class SxFrameworkAdapter
---@field GetCharacterId fun(src: SxPlayerId): SxResult
---@field GetName fun(src: SxPlayerId): SxResult
---@field GetJob fun(src: SxPlayerId): SxResult
---@field GetPlayersByJob fun(jobs: string[]): SxResult
---@field IsLoaded fun(src: SxPlayerId): boolean
---@field OnLoaded fun(cb: fun(src: SxPlayerId, charId: SxCharId))
---@field OnUnloaded fun(cb: fun(src: SxPlayerId, charId: SxCharId))
---@field OnJobChanged fun(cb: fun(src: SxPlayerId, job: SxJob, previous?: SxJob))
---@field GetLocalJob fun(): SxResult
---@field OnLocalLoaded fun(cb: fun()) Klient.
---@field OnLocalJobChanged fun(cb: fun(job: SxJob)) Klient.

---@type SxInterfaceSpec
return {
    name = "Framework",
    contract = 1,
    side = "shared",
    required = true,
    default = "esx",
    adapters = {
        { id = "esx", basis = "dokumenteret",
          verify = "ESX Legacy-version på testserveren; esx:playerLoaded, esx:setJob og xPlayer.getJob" },
        { id = "qbcore", basis = "dokumenteret", verify = "Fase 14" },
        { id = "qbox", basis = "dokumenteret", verify = "Fase 14; klient-events" },
    },
    capabilities = {
        characterId = "Stabilt karakter-ID, der overlever reconnect.",
        jobGrades = "Job har numeriske grader.",
        jobEvents = "Frameworket melder jobskift (server og klient).",
        playersByJob = "Effektiv liste over spillere med et givet job.",
    },
    functions = {
        { name = "GetCharacterId", side = "server", capability = "characterId", yields = false, errors = {},
          sig = "GetCharacterId(src: SxPlayerId): SxResult",
          desc = "Stabilt karakter-ID. Fejler med 'unavailable', hvis spilleren ikke er indlæst endnu." },
        { name = "GetName", side = "server", yields = false, errors = {},
          sig = "GetName(src: SxPlayerId): SxResult",
          desc = "Karakterens fornavn og efternavn." },
        { name = "GetJob", side = "server", yields = false, errors = {},
          sig = "GetJob(src: SxPlayerId): SxResult",
          desc = "Aktuelt job og grad. Tjenestestatus hentes fra Duty, ikke herfra." },
        { name = "GetPlayersByJob", side = "server", capability = "playersByJob", yields = false, errors = {},
          sig = "GetPlayersByJob(jobs: string[]): SxResult",
          desc = "Spillere, hvis job er i listen. Tom liste betyder ingen." },
        { name = "IsLoaded", side = "server", yields = false, errors = {},
          sig = "IsLoaded(src: SxPlayerId): boolean",
          desc = "Om karakteren er indlæst. Fejler aldrig." },
        { name = "OnLoaded", side = "server", yields = false, errors = {},
          sig = "OnLoaded(cb: fun(src: SxPlayerId, charId: SxCharId))",
          desc = "Kaldes, når en karakter er indlæst. Også efter resource-genstart for spillere, der er inde." },
        { name = "OnUnloaded", side = "server", yields = false, errors = {},
          sig = "OnUnloaded(cb: fun(src: SxPlayerId, charId: SxCharId))",
          desc = "Kaldes ved logout eller disconnect." },
        { name = "OnJobChanged", side = "server", capability = "jobEvents", yields = false, errors = {},
          sig = "OnJobChanged(cb: fun(src: SxPlayerId, job: SxJob, previous?: SxJob))",
          desc = "Kaldes ved jobskift." },
        { name = "GetLocalJob", side = "client", yields = false, errors = {},
          sig = "GetLocalJob(): SxResult",
          desc = "Den lokale spillers job (kun til visning; serveren afgør rettigheder)." },
        { name = "OnLocalLoaded", side = "client", yields = false, errors = {},
          sig = "OnLocalLoaded(cb: fun())",
          desc = "Kaldes, når den lokale karakter er indlæst." },
        { name = "OnLocalJobChanged", side = "client", capability = "jobEvents", yields = false, errors = {},
          sig = "OnLocalJobChanged(cb: fun(job: SxJob))",
          desc = "Kaldes ved lokalt jobskift." },
    },
    rules = {
        "Job og grad er fakta, som Permissions bruger i krav. Framework afgør aldrig adgang (ADR-0034).",
        "Klientens job bruges kun til visning. Serveren afgør altid adgang (ADR-0012).",
        "Frameworkets objekter (fx xPlayer) forlader aldrig adapteren.",
    },
}
