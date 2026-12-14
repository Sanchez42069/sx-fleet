-- Outbox (ADR-0017, ADR-0048): udgående beskeder til eksterne systemer leveres mindst én gang.
--
--   * Beskeden gemmes i samme transaktion som ændringen (outbox.message giver sætningen).
--   * Leveringen sker bagefter fra en tråd: beskeden overtages (pending/failed → sending), leveres via
--     adapterens funktion og markeres sent. Ved en midlertidig fejl prøves igen med stigende ventetid.
--     Efter maxAttempts forsøg eller en fejl, der ikke kan prøves igen, bliver den dead. Efter ttlMs
--     bliver den expired.
--   * Genstart midt i en levering: beskeder i sending sættes til failed og leveres igen. Modtageren kan
--     derfor få en dublet. Den har samme id (idempotency_key), så modtagere med idempotens kan se det.
--   * Beskeder til en adapter, der ikke er registreret, bliver liggende som pending, til den registreres.
--
-- Fase 1.9b (ADR-0048 tillæg, godkendt af projektejeren):
--   * Kun konfigurerede adaptere får beskeder (configure). message() til en adapter, der ikke er konfigureret,
--     giver ingen sætning. En konfigureret, men midlertidigt utilgængelig modtager får sine beskeder senere.
--   * dead og expired bevares, til en administrator håndterer dem (retry eller discard). attention() finder
--     beskeder, der kræver håndtering, også til adaptere, der ikke længere er konfigureret.
--   * retry nulstiller forsøgene, men kun for beskeder, der ikke er forældede (TTL). Forældede kan kun kasseres.

local Outbox = {}

-- opts: store: table, clock: fun(): integer, newId: fun(): string, log: fun(level: string, key: string, params:
--   table)?, maxAttempts: integer?, ttlMs: integer?, batch: integer?, backoffMs: integer?, maxBackoffMs: integer?
---@param opts table
function Outbox.new(opts)
    local maxAttempts = opts.maxAttempts or 10
    local ttl = opts.ttlMs or 24 * 3600 * 1000
    local batch = opts.batch or 25
    local base, cap = opts.backoffMs or 2000, opts.maxBackoffMs or 300000
    local log = opts.log or function(_, _, _) end
    local handlers, order, configured = {}, {}, {}
    local stats = { sent = 0, retried = 0, dead = 0, expired = 0, skipped = 0 }
    local ob = {}

    ---Sætningen, der gemmer beskeden. Lægges i samme transaktion som ændringen.
    ---@param m { id: string?, adapter: string, aggregateType: string, aggregateId: string,
    ---  aggregateVersion: integer?, msgType: string, payload: table?, notBefore: integer? }
    ---@return SxSqlStatement? statement nil, når adapteren ikke er konfigureret (fase 1.9b)
    ---@return string? id
    function ob.message(m)
        if not configured[m.adapter] then
            log("warn", "outbox.not_configured", { adapter = m.adapter, type = m.msgType })
            return nil, nil
        end
        m.id = m.id or opts.newId()
        return opts.store.outboxInsert(m, opts.clock()), m.id
    end

    ---Fase 1.9b: om adapteren er konfigureret (fx patrol, når Units.mode = "external").
    ---@param adapter string
    ---@param on boolean
    function ob.configure(adapter, on)
        configured[adapter] = on and true or nil
    end

    function ob.configured(adapter)
        return configured[adapter] == true
    end

    ---Beskeder, der kræver opmærksomhed: til adaptere, der ikke er konfigureret (permanent deaktiveret), og
    ---dead/expired til konfigurerede. Én databaseforespørgsel. data = { { adapter, status, n, oldest,
    ---unconfigured } }.
    function ob.attention()
        local r = opts.store.outboxSummary()
        if not r.ok then return r end
        local out = {}
        for _, row in ipairs(r.data) do
            local unconfigured = not configured[row.adapter]
            if unconfigured or row.status == "dead" or row.status == "expired" then
                row.unconfigured = unconfigured
                out[#out + 1] = row
            end
        end
        return { ok = true, data = out }
    end

    ---Administrativt nyt forsøg for én besked (id) eller alle til en adapter. data = antal.
    function ob.retry(target, byAdapter, actor)
        local now = opts.clock()
        return opts.store.outboxAdminRetry(target, byAdapter, now, actor, now - ttl)
    end

    ---Administrativ kassering for én besked (id) eller alle til en adapter. data = antal.
    function ob.discard(target, byAdapter, actor)
        return opts.store.outboxDiscard(target, byAdapter, opts.clock(), actor)
    end

    ---@param adapter string
    ---@param deliver fun(msg: table): SxResult  må vente (yield)
    function ob.register(adapter, deliver)
        if not handlers[adapter] then order[#order + 1] = adapter end
        handlers[adapter] = deliver
    end

    function ob.backoff(attempts)
        return math.min(cap, base * (1 << math.min(math.max(0, attempts - 1), 20)))
    end

    ---Efter genstart: afbrudte leveringer prøves igen. data = antal.
    function ob.recover()
        return opts.store.outboxRecover(opts.clock())
    end

    local function deliverOne(adapter, row)
        local now = opts.clock()
        if row.created_at + ttl <= now then
            local e = opts.store.outboxExpire(row.id, row.status, row.attempts)
            if e.ok and e.data then
                stats.expired = stats.expired + 1
                log("warn", "outbox.expired", { id = row.id, adapter = adapter, type = row.msg_type })
            end
            return
        end
        local claim = opts.store.outboxClaim(row.id, row.status, row.attempts)
        if not claim.ok then return claim end
        if not claim.data then
            stats.skipped = stats.skipped + 1 -- en anden kom først
            return
        end
        local attempts = row.attempts + 1
        local msg = { id = row.id, adapter = adapter, aggregateType = row.aggregate_type,
            aggregateId = row.aggregate_id, aggregateVersion = tonumber(row.aggregate_version) or 0,
            msgType = row.msg_type, payload = row.payload, attempt = attempts }
        local ok, result = pcall(handlers[adapter], msg)
        if not ok then
            result = { ok = false, err = { code = "internal", retryable = true, message = tostring(result) } }
        end
        now = opts.clock()
        if type(result) == "table" and result.ok then
            stats.sent = stats.sent + 1
            return opts.store.outboxSent(row.id, now)
        end
        local err = type(result) == "table" and result.err or { code = "internal", retryable = true }
        local code = tostring(err.code or "internal"):sub(1, 40)
        if err.retryable == false or attempts >= maxAttempts then
            stats.dead = stats.dead + 1
            log("warn", "outbox.dead", { id = row.id, adapter = adapter, type = row.msg_type, code = code,
                attempts = attempts })
            return opts.store.outboxRetry(row.id, "dead", now, code)
        end
        stats.retried = stats.retried + 1
        return opts.store.outboxRetry(row.id, "failed", now + ob.backoff(attempts), code)
    end

    ---Én leveringsrunde for alle registrerede adaptere. Returnerer første databasefejl, hvis nogen.
    function ob.tick()
        local firstError
        for _, adapter in ipairs(order) do
            local due = opts.store.outboxDue(adapter, opts.clock(), batch)
            if not due.ok then
                firstError = firstError or due
            else
                for _, row in ipairs(due.data) do
                    local r = deliverOne(adapter, row)
                    if r and not r.ok then firstError = firstError or r end
                end
            end
        end
        return firstError
    end

    function ob.stats()
        local out = {}
        for k, v in pairs(stats) do out[k] = v end
        return out
    end

    return ob
end

return Outbox
