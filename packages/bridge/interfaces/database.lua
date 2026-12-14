-- Grænseflade: Database (påkrævet). SQL via oxmysql (ADR-0007).
-- Kun parameteriserede forespørgsler. Værdier sættes aldrig ind i SQL-teksten.
-- Funktionerne venter på svaret (yields) og skal kaldes fra en tråd eller et event-handler.
--
-- Fejl: databasen nede eller timeout → "unavailable"/"timeout" (integration).
--       SQL-fejl (syntaks, constraint) → "integration_error" med details.sqlState, hvis kendt.
--       Ingen rækker er ikke en fejl: Query → tom liste, Single → data = nil.
--
-- Eksempel (server):
--   local r = Bridge.Database.Single("SELECT data FROM sx_bifrost_tasks WHERE task_id = ?", { taskId })
--   if not r.ok then return r end
--   if r.data == nil then return Bridge.Fail("not_found") end
--
--   local t = Bridge.Database.Transaction({
--       { "UPDATE sx_bifrost_tasks SET state = ?, version = version + 1 WHERE task_id = ? AND version = ?",
--         { "closed", taskId, version } },
--       { "INSERT INTO sx_bifrost_outbox (id, adapter, type, payload) VALUES (?, ?, ?, ?)",
--         { outboxId, "fakecad", "panic.clear", payload } },
--   })

---@alias SxSqlParams any[]

---@class SxSqlStatement
---@field [1] string SQL med ?-pladsholdere.
---@field [2]? SxSqlParams

---@class SxDatabaseAdapter
---@field Query fun(sql: string, params?: SxSqlParams): SxResult
---@field Single fun(sql: string, params?: SxSqlParams): SxResult
---@field Scalar fun(sql: string, params?: SxSqlParams): SxResult
---@field Insert fun(sql: string, params?: SxSqlParams): SxResult
---@field Update fun(sql: string, params?: SxSqlParams): SxResult
---@field Transaction fun(statements: SxSqlStatement[]): SxResult
---@field IsReady fun(): boolean

---@type SxInterfaceSpec
return {
    name = "Database",
    contract = 1,
    side = "server",
    required = true,
    default = "oxmysql",
    adapters = {
        { id = "oxmysql", basis = "dokumenteret",
          verify = "2.14.4 (0.10): kun promise-varianter i pcall (callback kaldes ikke ved fejl). Tæl ? mod "
              .. "parametre. transaction giver true/false" },
    },
    capabilities = {
        transactions = "Kan køre flere sætninger atomisk.",
        insertId = "Insert returnerer det nye id.",
        affectedRows = "Update returnerer antal ændrede rækker.",
    },
    functions = {
        { name = "Query", side = "server", yields = true, errors = { "invalid_argument" },
          sig = "Query(sql: string, params?: SxSqlParams): SxResult",
          desc = "data = rækker (tabel af tabeller). Tom liste, hvis ingen." },
        { name = "Single", side = "server", yields = true, errors = { "invalid_argument" },
          sig = "Single(sql: string, params?: SxSqlParams): SxResult",
          desc = "data = første række eller nil." },
        { name = "Scalar", side = "server", yields = true, errors = { "invalid_argument" },
          sig = "Scalar(sql: string, params?: SxSqlParams): SxResult",
          desc = "data = første kolonne i første række eller nil." },
        { name = "Insert", side = "server", capability = "insertId", yields = true, errors = { "invalid_argument" },
          sig = "Insert(sql: string, params?: SxSqlParams): SxResult",
          desc = "data = indsat id (auto increment), hvis tabellen har et." },
        { name = "Update", side = "server", capability = "affectedRows", yields = true,
          errors = { "invalid_argument" },
          sig = "Update(sql: string, params?: SxSqlParams): SxResult",
          desc = "data = antal ændrede rækker. 0 ved optimistisk låsning betyder 'stale' for kalderen." },
        { name = "Transaction", side = "server", capability = "transactions", yields = true,
          errors = { "invalid_argument" },
          sig = "Transaction(statements: SxSqlStatement[]): SxResult",
          desc = "Alle eller ingen. data = true. Bruges til ændring + idempotency + outbox (ADR-0017)." },
        { name = "IsReady", side = "server", yields = false, errors = {},
          sig = "IsReady(): boolean",
          desc = "Om forbindelsen er klar. Fejler aldrig." },
    },
    rules = {
        "Kun parametre. SQL-teksten må ikke bygges med brugerdata.",
        "Konfigurerede tabel- og kolonnenavne valideres mod ^[%w_]+$ før brug.",
        "Kritiske ændringer, idempotency og outbox skrives i samme transaktion (ADR-0017).",
    },
}
