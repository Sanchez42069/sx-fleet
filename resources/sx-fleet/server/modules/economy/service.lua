-- Økonomi (F6, ADR-0013): konti, posteringer, reservationer og serverens økonomi.
--
-- Konti: én pr. politikreds (district:<kreds>) og, når stationsbudgetter er slået til, én pr. station
-- (station:<id>). Kredsens konto er enten intern (source = "fleet") eller serverens økonomi (source = "esx", en
-- ESX society-konto). Stationernes konti er altid interne. En konto kan ikke gå i minus gennem Fleet.
--
-- Alle ændringer går gennem én kø (rpc-nøglen "economy"), så tilstanden i hukommelsen er den gældende, og
-- databasen skrives i én transaktion pr. handling. Hver handling har et operations-id, og (operation, konto) er
-- unik i databasen: en handling bogføres aldrig to gange.
--
-- En handling berører højst én konto i serverens økonomi. Før serverens økonomi kaldes, registreres en betaling
-- som "pending". Kendes udfaldet ikke, bliver den "unknown": den gentages og tilbagebetales aldrig automatisk, og
-- kontoens eksterne saldoændringer bogføres ikke, før en administrator har afstemt betalingen.

local Result = require("packages.bridge.core.server.result")

local Economy = {}

Economy.MAX_AMOUNT = 10000000000
Economy.MAX_TEXT = 120

local function fail(code, reason, extra)
    local details = { reason = reason }
    for k, v in pairs(extra or {}) do details[k] = v end
    return Result.fail(code, { details = details })
end
Economy.fail = fail

local TRANSLIT = { ["æ"] = "ae", ["ø"] = "oe", ["å"] = "aa", ["Æ"] = "ae", ["Ø"] = "oe", ["Å"] = "aa",
    ["é"] = "e", ["ü"] = "u", ["ö"] = "o", ["ä"] = "a" }

---Kredsens nøgle ud fra navnet på stationerne (fx "Vestby Politikreds" → vestby_politikreds).
function Economy.slug(label)
    local s = tostring(label or "")
    for k, v in pairs(TRANSLIT) do s = s:gsub(k, v) end
    s = s:lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if s == "" then s = "default" end
    return s:sub(1, 48)
end

---Gyldige indstillinger fra config og databasen. db (fra portalen) går forud for config.
---cfg: Config.Economy, profile: Config.Profile
function Economy.settings(cfg, profile, db)
    cfg = cfg or {}
    db = type(db) == "table" and db or {}
    local enabled = cfg.Mode == "on" or (cfg.Mode ~= "off" and profile ~= "simple")
    if type(db.enabled) == "boolean" then enabled = db.enabled end
    local stations = cfg.StationBudgets == true
    if type(db.stationBudgets) == "boolean" then stations = db.stationBudgets end
    local districts = {}
    for key, d in pairs(cfg.Districts or {}) do
        districts[Economy.slug(key)] = { source = d.source, society = d.society }
    end
    for key, d in pairs(type(db.districts) == "table" and db.districts or {}) do
        if type(d) == "table" then districts[key] = { source = d.source, society = d.society } end
    end
    return { enabled = enabled, stationBudgets = stations, districts = districts,
        source = cfg.Source or "fleet", society = cfg.Society or "society_police" }
end

---opts: repo, clock, newId, society (Society.new), log(level, key, params)?, history(e) → statement?
function Economy.new(opts)
    local repo, clock, newId, society = opts.repo, opts.clock, opts.newId, opts.society
    local log = opts.log or function(_, _, _) end
    local e = { accounts = {}, open = {}, nextNo = 1, settings = nil, online = {} }

    ---@return table
    local function acc(id) return (id and e.accounts[id] or nil) --[[@as table]] end
    e.account = acc

    function e.disposable(a) return a.balance - (a.reserved or 0) end

    ---Har kontoen en betaling, der venter på afstemning (eller er i gang)?
    local function waiting(a)
        for _, p in pairs(e.open) do
            if p.account == a.id and (p.state == "unknown" or p.state == "pending") then return true end
        end
        return false
    end
    e.waiting = waiting

    local function copyAcc(a)
        return { id = a.id, level = a.level, label = a.label, parent = a.parent, source = a.source,
            society = a.society, balance = a.balance, reserved = a.reserved, active = a.active }
    end

    -- Indlæsning ----------------------------------------------------------------------------------------------

    ---Indlæser konti og åbne betalinger og opretter manglende konti ud fra stationerne.
    ---stations: { { id, label, district } }, districtLabel(""): navn på kredsen uden navn.
    function e.load(settings, stations, districtLabel)
        e.settings = settings
        local q = repo.accounts()
        if not q.ok then return q end
        for _, r in ipairs(q.data) do
            e.accounts[r.account_id] = { id = r.account_id, level = r.level, label = r.label, parent = r.parent_id,
                source = r.source, society = r.society, balance = tonumber(r.balance) or 0,
                reserved = tonumber(r.reserved) or 0, active = tonumber(r.active) == 1 }
        end
        local n = repo.txMaxNo()
        if not n.ok then return n end
        e.nextNo = n.data + 1
        local p = repo.paymentsOpen()
        if not p.ok then return p end
        local now = clock()
        for _, r in ipairs(p.data) do
            local state = r.state
            -- En betaling, der var i gang ved genstart, har et ukendt udfald.
            if state == "pending" then
                local u = repo.paymentState(r.payment_id, "pending", "unknown", nil, now, "restart")
                if u.ok then state = "unknown" end
            end
            e.open[r.payment_id] = { id = r.payment_id, operationId = r.operation_id, kind = r.kind, state = state,
                account = r.account_id, counter = r.counter_id, amount = tonumber(r.amount) or 0,
                intent = r.intent or {}, name = r.created_name, at = tonumber(r.created_at) or now }
        end
        return e.arrange(stations, districtLabel)
    end

    ---Konti efter stationerne og indstillingerne (nye stationer, kredse og skift af kreds). Kilde og society
    ---ændres kun af e.applySettings, så penge aldrig skifter system i det stille.
    function e.arrange(stations, districtLabel)
        local s, now, statements = e.settings, clock(), {}
        local want = {}
        e.districtOf = {}
        for _, st in ipairs(stations) do
            local dk = Economy.slug(st.district ~= "" and st.district or "default")
            local did = "district:" .. dk
            e.districtOf[st.id] = did
            if not want[did] then
                want[did] = { level = "district", label = st.district ~= "" and st.district or districtLabel,
                    key = dk }
            end
            if s.stationBudgets then
                want["station:" .. st.id] = { level = "station", label = st.label, parent = did }
            end
        end
        for id, w in pairs(want) do
            local a = e.accounts[id]
            local changed = false
            if not a then
                local d = w.level == "district" and (s.districts[w.key] or {}) or {}
                a = { id = id, level = w.level, label = w.label, parent = w.parent, balance = 0, reserved = 0,
                    source = w.level == "district" and (d.source or s.source) or "fleet", active = true }
                a.society = a.source == "esx" and (d.society or s.society) or nil
                -- Første aflæsning af serverens økonomi bogføres som åbningssaldo.
                a.fresh = a.source == "esx" or nil
                e.accounts[id] = a
                changed = true
            end
            if a.label ~= w.label or a.parent ~= w.parent or not a.active then
                a.label, a.parent, a.active = w.label, w.parent, true
                changed = true
            end
            if changed then statements[#statements + 1] = repo.accountStatement(a, now) end
        end
        for id, a in pairs(e.accounts) do
            if a.active and not want[id] and a.balance == 0 and (a.reserved or 0) == 0 then
                a.active = false
                statements[#statements + 1] = repo.accountStatement(a, now)
            end
        end
        if #statements > 0 then
            local t = repo.transaction(statements)
            if not t.ok then return t end
        end
        e.checkSocieties()
        return Result.ok(true)
    end

    ---To kredse må ikke dele én society-konto (pengene ville tælle dobbelt). Den anden markeres utilgængelig.
    function e.checkSocieties()
        local seen = {}
        local ids = {}
        for id in pairs(e.accounts) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local a = e.accounts[id]
            a.shared = nil
            if a.active and a.source == "esx" and a.society then
                if seen[a.society] then
                    a.shared = seen[a.society]
                    log("error", "economy.society_shared", { society = a.society, account = a.label })
                else
                    seen[a.society] = a.label
                end
            end
        end
    end

    -- Serverens økonomi ---------------------------------------------------------------------------------------

    ---Er kontoen klar til at flytte penge?
    local function usable(a)
        if not a or not a.active then return false, "account_unknown" end
        if a.source ~= "esx" then return true end
        if a.shared then return false, "society_shared" end
        if waiting(a) then return false, "awaiting_reconciliation" end
        return true
    end

    ---Læser saldoen i serverens økonomi. En ændring uden for Fleet bogføres som ekstern saldoændring (uden
    ---årsag og afsender, som Fleet ikke kender). Ventes der på afstemning, bogføres intet.
    function e.sync(a)
        if a.source ~= "esx" or not a.active or a.shared then return true end
        local money, why = society.balance(a.society)
        if money == nil then
            e.online[a.id] = false
            return false, why
        end
        e.online[a.id] = true
        if money == a.balance or waiting(a) then return true end
        local now, op = clock(), newId()
        local x = { id = newId(), no = e.nextNo, operationId = op, account = a.id, at = now,
            type = a.fresh and "opening" or "external", amount = money - a.balance, balance = money,
            actorType = "external" }
        local after = copyAcc(a)
        after.balance = money
        local t = repo.transaction({ repo.txStatement(x), repo.accountStatement(after, now) })
        if not t.ok then return true end
        e.nextNo = e.nextNo + 1
        a.balance, a.fresh = money, nil
        return true
    end

    function e.syncAll()
        for _, a in pairs(e.accounts) do e.sync(a) end
    end

    -- Bogføring -----------------------------------------------------------------------------------------------

    local TYPES = {}
    for _, t in ipairs({ "opening", "deposit", "withdraw", "alloc_out", "alloc_in", "back_out", "back_in", "tr_out",
        "tr_in", "external", "source", "purchase", "sale", "expense", "income" }) do TYPES[t] = true end
    Economy.TYPES = TYPES

    ---Udfører en handling. op: { id, kind, actor, lines = { { account, amount, type, counter?, text?, refType?,
    ---refId? } }, payment? (reservation, der indfries), history? }
    ---Returnerer Result.ok({ tx = { ... } }) eller en fejl (reason).
    local function execute(op)
        if not e.settings.enabled then return fail("conflict", "economy_off") end
        local ext
        local release = op.payment and e.open[op.payment]
        for _, l in ipairs(op.lines) do
            local a = acc(l.account)
            local ok, why = usable(a)
            if not ok then return fail("conflict", why, { account = a and a.label }) end
            if a.source == "esx" then
                if ext and ext.account ~= a.id then return fail("conflict", "two_external") end
                ext = l
            end
        end
        if ext then
            local a = acc(ext.account)
            local okSync, why = e.sync(a)
            if not okSync then
                return fail("unavailable", "economy_unavailable", { account = a.label, why = why })
            end
        end
        for _, l in ipairs(op.lines) do
            local a = acc(l.account)
            local free = e.disposable(a) + ((release and release.account == a.id) and release.amount or 0)
            if l.amount < 0 and free + l.amount < 0 then
                return fail("conflict", "insufficient_funds", { account = a.label, disposable = free })
            end
        end
        local now = clock()
        local actor = op.actor or {}
        local payId = release and release.id or nil
        local extBalance
        if ext then
            local a = acc(ext.account)
            local pending = { id = payId or newId(), operationId = op.id, kind = op.kind, state = "pending",
                account = a.id, counter = ext.counter, amount = math.abs(ext.amount),
                intent = { kind = op.kind, lines = op.lines, history = op.history }, name = actor.name, at = now }
            local w
            if payId then
                pending.intent.reserved = true
                w = repo.paymentPending(payId, pending.intent)
                if w.ok and w.data == 0 then w = fail("conflict", "payment_state") end
            else
                local st = repo.paymentInsertStatement({ id = pending.id, operationId = op.id, kind = op.kind,
                    state = "pending", account = a.id, counter = ext.counter, amount = pending.amount,
                    intent = pending.intent, by = actor.charId, name = actor.name, at = now })
                w = repo.transaction({ st })
            end
            if not w.ok then return w end
            payId = pending.id
            if release then
                release.state, release.intent = "pending", pending.intent
            else
                e.open[payId] = pending
            end
            local outcome, money = society.change(a.society, ext.amount)
            if outcome == "failed" then
                -- Intet er sket. En reservation frigives (fx et køb, der ikke kan betales).
                local b = copyAcc(a)
                if release then b.reserved = math.max(0, b.reserved - release.amount) end
                local t = repo.transaction({ repo.paymentStateStatement(payId, "pending", "failed", nil, clock(),
                    "declined"), repo.accountStatement(b, clock()) })
                if t.ok then
                    a.reserved = b.reserved
                    e.open[payId] = nil
                else
                    repo.paymentState(payId, "pending", "unknown", nil, clock(), "unknown")
                    e.open[payId].state = "unknown"
                end
                log("warn", "economy.declined", { account = a.label, amount = ext.amount })
                return fail("conflict", "economy_declined", { account = a.label })
            elseif outcome ~= "ok" then
                repo.paymentState(payId, "pending", "unknown", nil, clock(), "unknown")
                e.open[payId].state = "unknown"
                log("error", "economy.unknown", { account = a.label, amount = ext.amount, payment = payId })
                return fail("conflict", "economy_unknown", { account = a.label, payment = payId })
            end
            extBalance = money
        end
        -- Bogføring i én transaktion.
        local statements, after, tx, no = {}, {}, {}, e.nextNo
        for _, l in ipairs(op.lines) do
            local a = acc(l.account)
            local b = after[a.id] or copyAcc(a)
            after[a.id] = b
            b.balance = (ext and ext.account == a.id) and extBalance or (b.balance + l.amount)
            if release and release.account == a.id then b.reserved = b.reserved - release.amount end
            local x = { id = newId(), no = no, operationId = op.id, account = a.id, at = now, type = l.type,
                amount = l.amount, balance = b.balance, counter = l.counter, text = l.text,
                actorType = actor.type or "system", charId = actor.charId, name = actor.name,
                refType = l.refType, refId = l.refId }
            no = no + 1
            tx[#tx + 1] = x
            statements[#statements + 1] = repo.txStatement(x)
        end
        for _, b in pairs(after) do statements[#statements + 1] = repo.accountStatement(b, now) end
        if payId then
            statements[#statements + 1] = repo.paymentStateStatement(payId, ext and "pending" or "reserved", "done",
                actor, now, nil)
        end
        if op.history and opts.history then statements[#statements + 1] = opts.history(op, now) end
        for _, st in ipairs(op.extra or {}) do statements[#statements + 1] = st end
        local t = repo.transaction(statements)
        if not t.ok then
            if ext then
                -- Pengene er flyttet i serverens økonomi, men ikke bogført i Fleet: afstemning.
                repo.paymentState(payId, "pending", "unknown", nil, clock(), "booking_failed")
                if e.open[payId] then e.open[payId].state = "unknown" end
                return fail("conflict", "economy_unknown", { payment = payId })
            end
            return t
        end
        e.nextNo = no
        for id, b in pairs(after) do
            local a = e.accounts[id]
            a.balance, a.reserved = b.balance, b.reserved
        end
        if payId then e.open[payId] = nil end
        return Result.ok({ tx = tx })
    end
    e.execute = execute

    local function amountOk(n)
        return math.type(n) == "integer" and n > 0 and n <= Economy.MAX_AMOUNT
    end
    local function cleanText(t)
        if type(t) ~= "string" then return nil end
        t = t:gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", "")
        if t == "" then return nil end
        return t:sub(1, Economy.MAX_TEXT)
    end
    e.cleanText = cleanText

    ---Flyt penge mellem to konti. Fra kreds til egen station er en tildeling, fra station til egen kreds en
    ---tilbageførsel. Andre overførsler kræver en begrundelse.
    ---a: { from, to, amount, text }
    function e.transfer(actor, a)
        local from, to = acc(a.from), acc(a.to)
        if not from or not from.active or not to or not to.active then return fail("not_found", "account_unknown") end
        if from.id == to.id then return fail("invalid", "same_account") end
        if not amountOk(a.amount) then return fail("invalid", "amount") end
        local text = cleanText(a.text)
        local o, i = "tr_out", "tr_in"
        if to.parent == from.id then
            o, i = "alloc_out", "alloc_in"
        elseif from.parent == to.id then
            o, i = "back_out", "back_in"
        end
        if o == "tr_out" and not text then return fail("invalid", "text_required") end
        return execute({ id = newId(), kind = "transfer", actor = actor, history = { type = "economy." .. o:sub(1, -5),
            from = from.id, to = to.id, amount = a.amount },
            lines = { { account = from.id, amount = -a.amount, type = o, counter = to.id, text = text },
                { account = to.id, amount = a.amount, type = i, counter = from.id, text = text } } })
    end

    ---Manuel saldojustering (kun administrator). a: { account, amount (positiv = indbetaling), text }
    function e.adjust(actor, a)
        local x = acc(a.account)
        if not x or not x.active then return fail("not_found", "account_unknown") end
        local n = math.type(a.amount) == "integer" and a.amount or 0
        if not amountOk(math.abs(n)) then return fail("invalid", "amount") end
        local text = cleanText(a.text)
        if not text then return fail("invalid", "text_required") end
        local t = n > 0 and "deposit" or "withdraw"
        return execute({ id = newId(), kind = t, actor = actor, history = { type = "economy." .. t, account = x.id,
            amount = n }, lines = { { account = x.id, amount = n, type = t, text = text } } })
    end

    -- Reservationer og betalinger (fundament for F7) ----------------------------------------------------------

    ---Reserverer et beløb på en konto (fx et køb, der venter på levering). a: { account, amount, kind, text?,
    ---refType?, refId? }. Returnerer betalingens id.
    ---Reserverer flere beløb i én transaktion (samlet bestilling, F7b). Alt eller intet: hver konto skal kunne
    ---dække summen af sine reservationer. Reservationen er Fleets egen bogføring. Eksterne konti (ESX) belastes
    ---først ved betalingen (capture), én betaling ad gangen med F6's afstemning.
    ---items: { { account, amount, kind?, text?, refType?, refId?, paymentId? }, ... }. extra: sætninger i samme
    ---transaktion (fx ordrelinjerne).
    function e.reserveMany(actor, items, extra)
        if not e.settings.enabled then return fail("conflict", "economy_off") end
        local need, order = {}, {}
        for _, a in ipairs(items) do
            local x = acc(a.account)
            local ok, why = usable(x)
            if not ok then return fail("conflict", why) end
            if not amountOk(a.amount) then return fail("invalid", "amount") end
            if not need[x.id] then order[#order + 1] = x.id end
            need[x.id] = (need[x.id] or 0) + a.amount
        end
        for _, id in ipairs(order) do
            local x = acc(id)
            if e.disposable(x) < need[id] then
                return fail("conflict", "insufficient_funds", { account = x.label, disposable = e.disposable(x),
                    amount = need[id] })
            end
        end
        local now, statements, made = clock(), {}, {}
        for _, a in ipairs(items) do
            local id = a.paymentId or newId()
            local p = { id = id, operationId = newId(), kind = a.kind or "purchase", state = "reserved",
                account = a.account, amount = a.amount,
                intent = { text = cleanText(a.text), refType = a.refType, refId = a.refId },
                name = actor and actor.name, at = now }
            statements[#statements + 1] = repo.paymentInsertStatement({ id = id, operationId = p.operationId,
                kind = p.kind, state = "reserved", account = p.account, amount = a.amount, intent = p.intent,
                by = actor and actor.charId, name = p.name, at = now })
            made[#made + 1] = p
        end
        local after = {}
        for _, id in ipairs(order) do
            local a = copyAcc(acc(id))
            a.reserved = a.reserved + need[id]
            after[id] = a
            statements[#statements + 1] = repo.accountStatement(a, now)
        end
        for _, st in ipairs(extra or {}) do statements[#statements + 1] = st end
        local t = repo.transaction(statements)
        if not t.ok then return t end
        for _, id in ipairs(order) do acc(id).reserved = after[id].reserved end
        local ids = {}
        for _, p in ipairs(made) do
            e.open[p.id] = p
            ids[#ids + 1] = p.id
        end
        return Result.ok({ payments = ids })
    end

    function e.reserve(actor, a)
        local r = e.reserveMany(actor, { a }, a.extra)
        if not r.ok then return r end
        return Result.ok({ payment = r.data.payments[1] })
    end

    ---Frigiver en reservation uden betaling.
    function e.release(actor, paymentId, note, extra)
        local p = e.open[paymentId]
        if not p or p.state ~= "reserved" then return fail("conflict", "payment_state") end
        local x, now = acc(p.account), clock()
        local after = copyAcc(x)
        after.reserved = math.max(0, after.reserved - p.amount)
        local statements = { repo.paymentStateStatement(p.id, "reserved", "released", actor, now, note),
            repo.accountStatement(after, now) }
        for _, st in ipairs(extra or {}) do statements[#statements + 1] = st end
        local t = repo.transaction(statements)
        if not t.ok then return t end
        x.reserved = after.reserved
        e.open[paymentId] = nil
        return Result.ok(true)
    end

    ---Betaler en reservation. amount: det faktiske beløb (standard: det reserverede). type: posteringens type.
    ---extra: sætninger, der skal med i samme transaktion (fx kontoen, der finansierede et køretøj).
    function e.capture(actor, paymentId, a)
        a = a or {}
        local p = e.open[paymentId]
        if not p or p.state ~= "reserved" then return fail("conflict", "payment_state") end
        local n = a.amount or p.amount
        if not amountOk(n) then return fail("invalid", "amount") end
        local it = p.intent or {}
        return execute({ id = p.operationId, kind = p.kind, actor = actor, payment = p.id, extra = a.extra,
            history = { type = "economy.paid", account = p.account, amount = n, payment = p.id },
            lines = { { account = p.account, amount = -n, type = a.type or p.kind, text = a.text or it.text,
                refType = it.refType, refId = it.refId } } })
    end

    ---Indtægt på en konto (fx salg af et køretøj). a: { account, amount, type?, text?, refType?, refId?, extra? }
    function e.income(actor, a)
        if not amountOk(a.amount) then return fail("invalid", "amount") end
        return execute({ id = a.operationId or newId(), kind = a.type or "income", actor = actor, extra = a.extra,
            history = { type = "economy.income", account = a.account, amount = a.amount },
            lines = { { account = a.account, amount = a.amount, type = a.type or "income", text = cleanText(a.text),
                refType = a.refType, refId = a.refId } } })
    end

    ---Kontoen, der som udgangspunkt betaler for en station: stationens konto med stationsbudgetter, ellers
    ---kredsens.
    function e.payerFor(stationId)
        local st = acc("station:" .. tostring(stationId))
        if e.settings.stationBudgets and st and st.active then return st.id end
        return (e.districtOf or {})[stationId]
    end

    ---En betalings status i databasen (også afsluttede): reserved, pending, done, failed, unknown eller released.
    function e.paymentState(paymentId)
        local p = e.open[paymentId]
        if p then return p.state end
        local q = repo.paymentGet(paymentId)
        return q.ok and q.data or nil
    end

    -- Afstemning ----------------------------------------------------------------------------------------------

    ---En administrator afgør en betaling med ukendt udfald. done = true: pengene er flyttet i serverens økonomi,
    ---og Fleet bogfører handlingen. done = false: intet er sket, og intet bogføres.
    function e.reconcile(actor, paymentId, done, note)
        local p = e.open[paymentId]
        if not p or p.state ~= "unknown" then return fail("conflict", "payment_state") end
        note = cleanText(note)
        if not note then return fail("invalid", "text_required") end
        local now = clock()
        if not done then
            local x = acc(p.account)
            local statements = { repo.paymentStateStatement(p.id, "unknown", "failed", actor, now, note) }
            local after
            if p.intent and p.intent.reserved then
                after = copyAcc(x)
                after.reserved = math.max(0, after.reserved - p.amount)
                statements[#statements + 1] = repo.accountStatement(after, now)
            end
            local t = repo.transaction(statements)
            if not t.ok then return t end
            if after then x.reserved = after.reserved end
            e.open[paymentId] = nil
            return Result.ok({ outcome = "failed" })
        end
        local it = p.intent or {}
        local lines = it.lines or {}
        local statements, after, no, ext = {}, {}, e.nextNo, nil
        for _, l in ipairs(lines) do
            local a = acc(l.account)
            if not a then return fail("conflict", "account_unknown") end
            local b = after[a.id] or copyAcc(a)
            after[a.id] = b
            b.balance = b.balance + l.amount
            if a.source == "esx" then ext = a end
            statements[#statements + 1] = repo.txStatement({ id = newId(), no = no, operationId = p.operationId,
                account = a.id, at = now, type = l.type, amount = l.amount, balance = b.balance, counter = l.counter,
                text = l.text, actorType = actor.type or "player", charId = actor.charId, name = actor.name,
                refType = l.refType, refId = l.refId })
            no = no + 1
        end
        local x = acc(p.account)
        if x and it.reserved then
            local b = after[x.id] or copyAcc(x)
            b.reserved = math.max(0, b.reserved - p.amount)
            after[x.id] = b
        end
        for _, b in pairs(after) do statements[#statements + 1] = repo.accountStatement(b, now) end
        statements[#statements + 1] = repo.paymentStateStatement(p.id, "unknown", "done", actor, now, note)
        local t = repo.transaction(statements)
        if not t.ok then return t end
        e.nextNo = no
        for id, b in pairs(after) do
            e.accounts[id].balance, e.accounts[id].reserved = b.balance, b.reserved
        end
        e.open[paymentId] = nil
        -- Den rigtige saldo i serverens økonomi: en forskel bogføres nu som ekstern ændring.
        if ext then e.sync(ext) end
        return Result.ok({ outcome = "done" })
    end

    -- Indstillinger -------------------------------------------------------------------------------------------

    ---Skift kilde for en kreds. Til serverens økonomi kræver en intern saldo på 0. Tilbage til Fleet bliver
    ---pengene i serverens økonomi, og den interne saldo starter på 0. Begge dele bogføres som "source".
    function e.setSource(actor, accountId, source, societyName, statements, now)
        local a = acc(accountId)
        if not a or a.level ~= "district" then return fail("not_found", "account_unknown") end
        societyName = source == "esx" and societyName or nil
        if a.source == source and a.society == societyName then return Result.ok(false) end
        if (a.reserved or 0) > 0 or waiting(a) then return fail("conflict", "account_busy", { account = a.label }) end
        if a.source == "fleet" and a.balance ~= 0 then
            return fail("conflict", "balance_not_zero", { account = a.label })
        end
        local newBalance = 0
        if source == "esx" then
            local money = society.balance(societyName)
            if money == nil then return fail("unavailable", "economy_unavailable", { account = a.label }) end
            newBalance = money
        end
        local delta = newBalance - a.balance
        local b = copyAcc(a)
        b.source, b.society, b.balance = source, societyName, newBalance
        if delta ~= 0 then
            statements[#statements + 1] = repo.txStatement({ id = newId(), no = e.nextNo, operationId = newId(),
                account = a.id, at = now, type = "source", amount = delta, balance = newBalance,
                text = source == "esx" and societyName or nil, actorType = actor.type or "player",
                charId = actor.charId, name = actor.name })
            e.nextNo = e.nextNo + 1
        end
        statements[#statements + 1] = repo.accountStatement(b, now)
        return Result.ok(b)
    end

    local SOCIETY = "^[%w_%-%.]+$"

    ---Gemmer indstillinger fra portalen (kun administrator) og ændrer konti derefter.
    ---new: { enabled, stationBudgets, districts = { [kreds] = { source, society } } }
    function e.applySettings(actor, new, stations, districtLabel, base)
        local now, statements, changed = clock(), {}, {}
        local seen = {}
        for key, d in pairs(new.districts or {}) do
            if d.source ~= "fleet" and d.source ~= "esx" then return fail("invalid", "source") end
            if d.source == "esx" then
                if type(d.society) ~= "string" or #d.society > 64 or not d.society:match(SOCIETY) then
                    return fail("invalid", "society")
                end
                if seen[d.society] then return fail("conflict", "society_shared", { society = d.society }) end
                seen[d.society] = key
            end
        end
        if e.settings.stationBudgets and not new.stationBudgets then
            for _, a in pairs(e.accounts) do
                if a.active and a.level == "station" and (a.balance ~= 0 or (a.reserved or 0) > 0) then
                    return fail("conflict", "stations_have_money", { account = a.label })
                end
            end
        end
        local firstNo = e.nextNo
        for key, d in pairs(new.districts or {}) do
            local a = acc("district:" .. key)
            if a and a.active then
                local r = e.setSource(actor, a.id, d.source, d.society, statements, now)
                if not r.ok then
                    e.nextNo = firstNo
                    return r
                end
                if r.data then changed[a.id] = r.data end
            end
        end
        local stored = { enabled = new.enabled == true, stationBudgets = new.stationBudgets == true,
            districts = new.districts or {} }
        statements[#statements + 1] = repo.settingStatement("economy", stored, actor, now)
        local t = repo.transaction(statements)
        if not t.ok then
            e.nextNo = firstNo
            return t
        end
        for id, b in pairs(changed) do
            local a = e.accounts[id]
            a.source, a.society, a.balance = b.source, b.society, b.balance
        end
        e.settings = Economy.settings(base and base.cfg, base and base.profile, stored)
        return e.arrange(stations, districtLabel)
    end

    -- Visning -------------------------------------------------------------------------------------------------

    function e.view()
        local list = {}
        for _, a in pairs(e.accounts) do
            if a.active then
                list[#list + 1] = { id = a.id, level = a.level, label = a.label, parent = a.parent, source = a.source,
                    society = a.society, balance = a.balance, reserved = a.reserved,
                    disposable = e.disposable(a), online = a.source ~= "esx" or (e.online[a.id] ~= false),
                    shared = a.shared ~= nil, waiting = waiting(a) }
            end
        end
        table.sort(list, function(x, y)
            local px = x.level == "district" and x.id or (x.parent or "") .. "/" .. x.id
            local py = y.level == "district" and y.id or (y.parent or "") .. "/" .. y.id
            return px < py
        end)
        local open = {}
        for _, p in pairs(e.open) do
            if p.state == "unknown" or p.state == "pending" then
                open[#open + 1] = { id = p.id, kind = p.kind, state = p.state, account = p.account,
                    counter = p.counter, amount = p.amount, name = p.name, at = p.at,
                    lines = p.intent and p.intent.lines and #p.intent.lines or 0 }
            end
        end
        table.sort(open, function(x, y) return x.at < y.at end)
        return { accounts = list, open = open }
    end

    return e
end

return Economy
