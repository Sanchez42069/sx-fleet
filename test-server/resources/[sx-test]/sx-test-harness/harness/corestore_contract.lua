-- Kontrakttests for kernens SQL (core/server/corestore.lua, fase 1.5). Køres tre steder med samme tests:
--   * lokalt og i CI mod den falske database (packages/test-kit/fakecore.lua), test_kernel.lua,
--   * i CI mod MariaDB 10.11, MariaDB 11.4 og MySQL 8.4 (tools/db/core_db_test.lua),
--   * på testserveren mod dens database (D02, harness/core.lua).
-- Kun gennem Store-API'et. env.make() giver { store, notes, seedSession(id, vehicleUid) } for tomme tabeller.

return function(lu, env)
    local T = {}

    local function noFailures(notes, why)
        for _, n in ipairs(notes) do
            lu.assertFalse(n.key == "database.query_failed" or n.key == "database.transaction_failed",
                (why or "ingen fejlede sætninger") .. ": " .. tostring(n.key))
        end
    end

    function T.testIdempotencyStoredInTransactionAndExpires()
        local e = env.make()
        local s = e.store
        lu.assertNil(s.idemGet("char1:a", "req-1", 1000).data)
        local t = s.transaction({ s.idemInsert("char1:a", "req-1", "sx-bifrost:sv:task:status",
            { ok = true, data = { status = "ack" } }, 1000, 600000) })
        lu.assertTrue(t.ok, t.err and t.err.message)
        local got = s.idemGet("char1:a", "req-1", 2000)
        lu.assertTrue(got.ok)
        lu.assertEquals(got.data.action, "sx-bifrost:sv:task:status")
        lu.assertEquals(got.data.response.data.status, "ack")
        lu.assertNil(s.idemGet("char1:a", "req-1", 601000).data, "udløbet")
        lu.assertNil(s.idemGet("char1:b", "req-1", 2000).data, "andre karakterer er adskilt")
        noFailures(e.notes)
        lu.assertEquals(s.cleanup("idempotency", 601000).data, 1)
        lu.assertEquals(s.cleanup("idempotency", 601000).data, 0)
    end

    function T.testRealConflictFailsAndRollsBackEverything()
        local e = env.make()
        local s = e.store
        lu.assertTrue(s.transaction({ s.idemInsert("c", "r", "a", { ok = true }, 1, 1000) }).ok)
        lu.assertEquals(s.stateSet("probe", { v = 1 }, 1).ok, true)
        -- Samme nøgle to gange er et ægte kapløb. Det må ikke skjules: transaktionen fejler, og intet gemmes.
        local t = s.transaction({ s.stmt("stateSet", "probe", '{"v":2}', 2, '{"v":2}', 2),
            s.idemInsert("c", "r", "a", { ok = true }, 1, 1000) })
        lu.assertFalse(t.ok)
        lu.assertEquals(s.stateGet("probe").data.data.v, 1, "rullet tilbage")
    end

    function T.testAuditWriteAndRetention()
        local e = env.make()
        local s = e.store
        local r = s.auditWrite({ at = 1000, actorType = "player", charId = "char1:a", action = "radio.talkgroup",
            objectType = "device", objectId = "01HZZZZZZZZZZZZZZZZZZZZZZZ", data = { key = "radio.tg", value = "1" } })
        lu.assertTrue(r.ok, r.err and r.err.message)
        lu.assertTrue(s.auditWrite({ at = 5000, actorType = "system", action = "core.test" }).ok)
        lu.assertEquals(s.cleanup("audit", 2000).data, 1, "kun den gamle")
        lu.assertEquals(s.cleanup("audit", 2000).data, 0)
        noFailures(e.notes)
    end

    function T.testOutboxClaimDeliveryRetryAndRecovery()
        local e = env.make()
        local s = e.store
        local msgs = {}
        for i, id in ipairs({ "01HOUTBOX00000000000000001", "01HOUTBOX00000000000000002" }) do
            msgs[#msgs + 1] = s.outboxInsert({ id = id, adapter = "fakecad", aggregateType = "task",
                aggregateId = "01HTASK0000000000000000001", aggregateVersion = i, msgType = "task.status",
                payload = { status = "ack" } }, 1000)
        end
        msgs[#msgs + 1] = s.outboxInsert({ id = "01HOUTBOX00000000000000003", adapter = "other", aggregateType = "unit",
            aggregateId = "01HUNIT0000000000000000001", msgType = "unit.status", payload = {} }, 1000)
        lu.assertTrue(s.transaction(msgs).ok)
        local due = s.outboxDue("fakecad", 1000, 10)
        lu.assertTrue(due.ok)
        lu.assertEquals(#due.data, 2, "kun adapterens egne")
        lu.assertEquals(due.data[1].payload.status, "ack")
        local first = due.data[1]
        lu.assertTrue(s.outboxClaim(first.id, first.status, first.attempts).data, "første overtager")
        lu.assertFalse(s.outboxClaim(first.id, first.status, first.attempts).data, "anden får den ikke")
        lu.assertTrue(s.outboxSent(first.id, 1100).ok)
        local second = due.data[2]
        lu.assertTrue(s.outboxClaim(second.id, second.status, second.attempts).data)
        lu.assertTrue(s.outboxRetry(second.id, "failed", 5000, "timeout").ok)
        lu.assertEquals(#s.outboxDue("fakecad", 4999, 10).data, 0, "venter til næste forsøg")
        local again = s.outboxDue("fakecad", 5000, 10).data[1]
        lu.assertEquals(again.attempts, 1)
        lu.assertTrue(s.outboxClaim(again.id, again.status, again.attempts).data)
        -- Genstart midt i leveringen: sending → failed, og den leveres igen.
        lu.assertEquals(s.outboxRecover(6000).data, 1)
        local recovered = s.outboxDue("fakecad", 6000, 10).data[1]
        lu.assertEquals(recovered.status, "failed")
        lu.assertEquals(recovered.attempts, 2)
        local counts = s.outboxCount().data
        lu.assertEquals(counts.sent, 1)
        lu.assertEquals(counts.failed, 1)
        lu.assertEquals(counts.pending, 1)
        local other = s.outboxDue("other", 6000, 10).data[1]
        lu.assertTrue(s.outboxExpire(other.id, other.status, other.attempts).data)
        -- Fase 1.9b: kun leverede (og kasserede) ryddes. Ventende, fejlede, dead og expired bevares.
        lu.assertEquals(s.cleanup("outbox", 2000).data, 1, "kun den leverede ryddes")
        lu.assertEquals(s.outboxCount().data.failed, 1)
        lu.assertEquals(s.outboxCount().data.expired, 1, "udløbet bevares, til den håndteres")
        -- Oversigt over beskeder, der venter eller kræver håndtering (ikke sent og discarded).
        local summary = {}
        for _, row in ipairs(s.outboxSummary().data) do summary[row.adapter .. "/" .. row.status] = row.n end
        lu.assertEquals(summary["other/expired"], 1)
        lu.assertEquals(summary["fakecad/failed"], 1)
        lu.assertEquals(#s.outboxList(20).data, 2, "failed og expired (sent vises ikke)")
        -- Administrativt nyt forsøg: ikke for udløbne og ikke for forældede (ældre end TTL).
        lu.assertEquals(s.outboxAdminRetry(other.id, false, 7000, "console", 0).data, 0, "expired kan ikke prøves igen")
        lu.assertEquals(s.outboxAdminRetry("fakecad", true, 7000, "console", 999999).data, 0, "forældet")
        lu.assertEquals(s.outboxAdminRetry("fakecad", true, 7000, "console", 0).data, 1, "den fejlede")
        local retried = s.outboxDue("fakecad", 7000, 10).data
        lu.assertEquals(#retried, 1)
        lu.assertEquals(retried[1].attempts, 0, "forsøgene nulstilles")
        -- Kassering: også udløbne. Kasserede slettes efter perioden regnet fra håndteringen.
        lu.assertEquals(s.outboxDiscard(other.id, false, 8000, "console").data, 1)
        lu.assertEquals(s.outboxDiscard(other.id, false, 8000, "console").data, 0, "allerede kasseret")
        lu.assertEquals(s.cleanup("outbox", 7999).data, 0, "kasseret efter cutoff: bevares")
        lu.assertEquals(s.cleanup("outbox", 8001).data, 1, "kasseret før cutoff: slettes")
        lu.assertEquals(s.outboxDiscard("fakecad", true, 9000, "console").data, 1)
        noFailures(e.notes)
    end

    function T.testInboxDuplicateIsNotAnError()
        local e = env.make()
        local s = e.store
        local m = { adapter = "fakecad", msgId = "ext-1", msgType = "task.created", extRef = "T-1", seq = 7 }
        lu.assertTrue(s.inboxClaim(m, 1000).data, "ny")
        lu.assertFalse(s.inboxClaim(m, 1001).data, "dublet: ingen række, ingen fejl")
        local plain = { adapter = "fakecad", msgId = "ext-2", msgType = "x" } -- uden ext_ref og seq (NULL)
        lu.assertTrue(s.inboxClaim(plain, 1000).data)
        noFailures(e.notes, "en forventet dublet må ikke give en fejlet sætning")
        lu.assertEquals(s.inboxGet("fakecad", "ext-1").data.status, "received")
        lu.assertTrue(s.transaction({ s.inboxDone("fakecad", "ext-1", "processed", { taskId = "t1" }, 1100) }).ok)
        local got = s.inboxGet("fakecad", "ext-1").data
        lu.assertEquals(got.status, "processed")
        lu.assertEquals(got.result.taskId, "t1")
        lu.assertTrue(s.inboxFailed("fakecad", "ext-2", "unavailable", 1100).ok)
        lu.assertEquals(s.inboxGet("fakecad", "ext-2").data.errorCode, "unavailable")
        lu.assertTrue(s.inboxRetry("fakecad", "ext-2", 1200).data)
        lu.assertFalse(s.inboxRetry("fakecad", "ext-2", 1200).data, "kun fra failed")
        lu.assertEquals(s.cleanup("inbox", 1150).data, 1, "kun behandlede og ældre")
        lu.assertNil(s.inboxGet("nope", "nope").data)
    end

    function T.testStateUpsert()
        local e = env.make()
        local s = e.store
        lu.assertNil(s.stateGet("dispatch.mode").data)
        lu.assertTrue(s.stateSet("dispatch.mode", { mode = "auto" }, 1).ok)
        lu.assertTrue(s.stateSet("dispatch.mode", { mode = "manual" }, 2).ok)
        local got = s.stateGet("dispatch.mode").data
        lu.assertEquals(got.data.mode, "manual")
        lu.assertEquals(got.updatedAt, 2)
        noFailures(e.notes)
    end

    function T.testRestartEndsActiveSessions()
        local e = env.make()
        local s = e.store
        lu.assertEquals(s.endSessionsOnRestart(1000).data, 0, "intet at gøre")
        e.seedSession("01HSESSION0000000000000001", "01HVEHICLE0000000000000001")
        e.seedSession("01HSESSION0000000000000002", nil)
        lu.assertEquals(s.endSessionsOnRestart(2000).data, 2)
        lu.assertEquals(s.endSessionsOnRestart(3000).data, 0, "alle afsluttet")
        lu.assertEquals(e.sessionState("01HSESSION0000000000000001"), "ended:restart:2000")
        lu.assertEquals(e.activeCount(), 0)
        noFailures(e.notes)
    end

    function T.testVehicleIdentityRegistryKeyIsUniqueAndPlateIsNot()
        local e = env.make()
        local s = e.store
        local a = { vehicleUid = "01HVEHICLE000000000000000A", method = "explicit", model = "police",
            plate = "SX 12345", actor = "resource:sx-test" }
        local b = { vehicleUid = "01HVEHICLE000000000000000B", method = "explicit", model = "police",
            plate = "SX 12345", actor = "resource:sx-test" }
        lu.assertTrue(s.vehicleCreate(a, 1000).ok, "eksplicit registrering")
        lu.assertTrue(s.vehicleCreate(b, 1000).ok, "samme plade og model er to køretøjer")
        local k = { vehicleUid = "01HVEHICLE000000000000000C", method = "registry", registryAdapter = "garage",
            registryKey = "42", model = "police2", plate = "SX 12345", actor = "resource:garage" }
        lu.assertTrue(s.vehicleCreate(k, 1000).ok)
        local dup = { vehicleUid = "01HVEHICLE000000000000000D", method = "registry", registryAdapter = "garage",
            registryKey = "42", model = "police2", plate = "X", actor = "resource:garage" }
        lu.assertFalse(s.vehicleCreate(dup, 1000).ok, "samme registernøgle to gange er en reel fejl")
        lu.assertNil(s.vehicleGet("01HVEHICLE000000000000000D").data, "rullet tilbage: ingen halv registrering")
        lu.assertEquals(s.vehicleByKey("garage", "42").data.vehicleUid, "01HVEHICLE000000000000000C")
        lu.assertNil(s.vehicleByKey("garage", "43").data)
        local got = s.vehicleGet("01HVEHICLE000000000000000A").data
        lu.assertEquals(got.plate, "SX 12345")
        lu.assertTrue(got.installed)
        lu.assertEquals(got.version, 0)
        lu.assertFalse(got.retired)
        lu.assertEquals(e.bindingCount(), 3)
    end

    -- Fase 1.8: en manglende plade (NULL) bevarer den kendte. Samme plade på to køretøjer er tilladt.
    function T.testVehiclePlateIsKeptWhenMissingAndIsNotUnique()
        local e = env.make()
        local s = e.store
        local a, b = "01HVEHICLE000000000000000P", "01HVEHICLE000000000000000Q"
        lu.assertTrue(s.vehicleCreate({ vehicleUid = a, method = "explicit", model = "police", actor = "t" }, 1).ok)
        lu.assertNil(s.vehicleGet(a).data.plate)
        lu.assertTrue(s.vehicleSeen(a, "SX 12345", 2).ok)
        lu.assertTrue(s.vehicleSeen(a, nil, 3).ok)
        lu.assertEquals(s.vehicleGet(a).data.plate, "SX 12345", "NULL overskriver ikke")
        lu.assertTrue(s.vehicleCreate({ vehicleUid = b, method = "registry", registryAdapter = "garage",
            registryKey = "row-1", model = "police", plate = "SX 12345", actor = "t" }, 4).ok, "samme plade er tilladt")
        lu.assertTrue(s.vehicleSeen(a, "NY 1", 5).ok)
        lu.assertEquals(s.vehicleGet(a).data.plate, "NY 1", "omregistrering ændrer kun pladen")
    end

    function T.testVehicleSettingsUseOptimisticLockingAndInstallFlag()
        local e = env.make()
        local s = e.store
        local uid = "01HVEHICLE000000000000000E"
        lu.assertTrue(s.vehicleCreate({ vehicleUid = uid, method = "explicit", model = "police", actor = "admin" },
            1).ok)
        lu.assertTrue(s.vehicleSettings(uid, { volume = "70" }, 0, 2).data)
        lu.assertFalse(s.vehicleSettings(uid, { volume = "10" }, 0, 3).data, "forældet version")
        local got = s.vehicleGet(uid).data
        lu.assertEquals(got.settings.volume, "70")
        lu.assertEquals(got.version, 1)
        lu.assertTrue(s.vehicleSeen(uid, "NEW 1", 4).ok)
        lu.assertEquals(s.vehicleGet(uid).data.plate, "NEW 1")
        lu.assertTrue(s.vehicleInstalled(uid, false, 5).data)
        lu.assertFalse(s.vehicleInstalled(uid, false, 6).data, "allerede afmonteret")
        lu.assertFalse(s.vehicleGet(uid).data.installed)
        noFailures(e.notes)
    end

    -- Patruljer (fase 1.7, ADR-0014, ADR-0036) ------------------------------------------------------------
    local U1, U2 = "01HUNIT00000000000000000A1", "01HUNIT00000000000000000A2"

    local function unit(id, extra)
        local u = { unitId = id, source = "manual", status = "available", callsign = "P 1", type = "general",
            createdBy = "char1:a" }
        for k, v in pairs(extra or {}) do u[k] = v end
        return u
    end

    function T.testUnitMembersAreUniquePerCharacterAndHistoryIsKept()
        local e = env.make()
        local s = e.store
        lu.assertTrue(s.transaction({ s.unitInsert(unit(U1), 1000), s.memberInsert(U1, "char1:a", "leader", 1000),
            s.memberInsert(U1, "char1:b", "member", 1001) }).ok)
        lu.assertTrue(s.transaction({ s.unitInsert(unit(U2, { callsign = "P 1" }), 1002) }).ok,
            "kaldenavne er ikke unikke i databasen (U1)")
        local twice = s.transaction({ s.memberInsert(U2, "char1:a", "leader", 1003) })
        lu.assertFalse(twice.ok, "en karakter er højst aktivt medlem af én patrulje")
        lu.assertTrue(s.transaction({ s.memberSave(U1, "char1:a", { role = "member", state = "disconnected",
            disconnectedAt = 1004 }) }).ok)
        lu.assertTrue(s.transaction({ s.memberSave(U1, "char1:a", { role = "member", state = "left",
            disconnectedAt = 1004, leftAt = 1005, leftReason = "timeout" }),
            s.memberInsert(U2, "char1:a", "leader", 1006) }).ok, "efter afmelding kan karakteren melde sig igen")
        lu.assertTrue(s.transaction({ s.unitSave({ unitId = U1, callsign = "P 2", type = "general",
            status = "busy", state = "suspended", suspendedAt = 1007 }, 1007) }).ok)
        local loaded = s.unitsLoad()
        lu.assertTrue(loaded.ok)
        lu.assertEquals(#loaded.data.units, 2)
        local first = loaded.data.units[1]
        lu.assertEquals(first.unitId, U1)
        lu.assertEquals(first.callsign, "P 2")
        lu.assertEquals(first.state, "suspended")
        lu.assertEquals(first.version, 1)
        lu.assertEquals(#loaded.data.members, 2, "afmeldte medlemmer indlæses ikke")
        lu.assertTrue(s.transaction({ s.unitSave({ unitId = U1, callsign = "P 2", type = "general",
            status = "busy", state = "closed", closedAt = 1008, closeReason = "admin" }, 1008),
            s.memberSave(U1, "char1:b", { role = "member", state = "left", leftAt = 1008, leftReason = "admin" })
        }).ok)
        lu.assertFalse(s.transaction({ s.unitSave({ unitId = U2, status = "available", state = "closed" }, 1009) }).ok,
            "lukket kræver tidspunkt")
        loaded = s.unitsLoad()
        lu.assertEquals(#loaded.data.units, 1, "lukkede patruljer indlæses ikke")
        lu.assertEquals(loaded.data.members[1].charId, "char1:a")
        lu.assertEquals(loaded.data.members[1].role, "leader")
    end

    function T.testUnitVehicleLinkIsUniqueBothWaysAndExternalRefIsUnique()
        local e = env.make()
        local s = e.store
        local V1, V2 = "01HVEHICLE00000000000000U1", "01HVEHICLE00000000000000U2"
        lu.assertTrue(s.vehicleCreate({ vehicleUid = V1, method = "explicit", model = "police", actor = "t" }, 1).ok)
        lu.assertTrue(s.vehicleCreate({ vehicleUid = V2, method = "explicit", model = "police", actor = "t" }, 1).ok)
        lu.assertTrue(s.transaction({ s.unitInsert(unit(U1), 1), s.unitInsert(unit(U2), 1) }).ok)
        lu.assertTrue(s.transaction({ s.unitVehicleLink(V1, U1, 2, "char1:a") }).ok)
        lu.assertFalse(s.transaction({ s.unitVehicleLink(V1, U2, 3, "char1:b") }).ok, "højst én patrulje pr. bil")
        lu.assertFalse(s.transaction({ s.unitVehicleLink(V2, U1, 3, "char1:a") }).ok, "højst én bil pr. patrulje")
        lu.assertTrue(s.transaction({ s.unitVehicleUnlink(U1), s.unitVehicleLink(V2, U1, 4, "char1:a") }).ok,
            "skift af køretøj i én transaktion")
        local loaded = s.unitsLoad().data
        lu.assertEquals(#loaded.vehicles, 1)
        lu.assertEquals(loaded.vehicles[1].vehicleUid, V2)
        local ext = unit("01HUNIT00000000000000000A3", { source = "external", extAdapter = "mdt", extRef = "P-17" })
        lu.assertTrue(s.transaction({ s.unitInsert(ext, 5) }).ok)
        local dup = unit("01HUNIT00000000000000000A4", { source = "external", extAdapter = "mdt", extRef = "P-17" })
        lu.assertFalse(s.transaction({ s.unitInsert(dup, 6) }).ok, "samme eksterne patrulje to gange")
        lu.assertFalse(s.transaction({ s.unitInsert(unit("01HUNIT00000000000000000A5", { source = "external" }), 7) })
            .ok, "ekstern kræver extRef")
    end

    return T
end
