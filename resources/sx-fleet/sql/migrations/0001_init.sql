-- sx-fleet · migration 0001 · fundament (F0)
--
-- Regler (samme som sx-police, ADR-0037):
--   * Kører på MySQL 8.0+ og MariaDB 10.11+ via oxmysql. Testes i CI mod MariaDB 10.11, 11.4 og MySQL 8.4.
--   * Idempotent: CREATE TABLE IF NOT EXISTS. Runneren registrerer versionen i sx_fleet_schema_migrations.
--   * ID'er er ULID (CHAR(26), ascii_bin). Tidspunkter er millisekunder siden epoch (BIGINT UNSIGNED, UTC).
--   * Kun tabeller med præfikset sx_fleet_. Kundens tabeller (fx users, owned_vehicles) røres aldrig.
--   * Forretningsdata slettes ikke. Kun kernens log- og køtabeller ryddes efter opbevaringstid.
--   * Køretøjer, stationer, værksted og økonomi får deres tabeller i F1-F12 som nye migrationer.

-- ---------------------------------------------------------------------------------------------------
-- Migrationer
-- ---------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sx_fleet_schema_migrations (
    version      INT UNSIGNED     NOT NULL,
    name         VARCHAR(64)      NOT NULL,
    checksum     CHAR(64)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    applied_at   BIGINT UNSIGNED  NOT NULL,
    duration_ms  INT UNSIGNED     NOT NULL DEFAULT 0,
    PRIMARY KEY (version)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------------------------------
-- Serverkernen: beskedkøer, idempotens, revisionsspor og driftstilstand (ADR-0017, ADR-0048 i sx-police)
-- ---------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sx_fleet_outbox (
    id                 CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,  -- = msgId
    adapter            VARCHAR(32)      NOT NULL,
    aggregate_type     VARCHAR(24)      NOT NULL,
    aggregate_id       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    aggregate_version  INT UNSIGNED     NOT NULL DEFAULT 0,
    msg_type           VARCHAR(32)      NOT NULL,
    payload            JSON             NOT NULL,
    status             ENUM('pending','sending','sent','failed','dead','expired','discarded')
                                        NOT NULL DEFAULT 'pending',
    attempts           SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    next_attempt_at    BIGINT UNSIGNED  NOT NULL,
    last_error         VARCHAR(255)     NULL,
    created_at         BIGINT UNSIGNED  NOT NULL,
    sent_at            BIGINT UNSIGNED  NULL,
    handled_at         BIGINT UNSIGNED  NULL,
    handled_by         VARCHAR(64)      NULL,
    PRIMARY KEY (id),
    KEY ix_outbox_due (status, next_attempt_at),
    KEY ix_outbox_aggregate (aggregate_type, aggregate_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sx_fleet_inbox (
    adapter           VARCHAR(32)      NOT NULL,
    msg_id            VARCHAR(64)      NOT NULL,
    msg_type          VARCHAR(32)      NOT NULL,
    ext_ref           VARCHAR(64)      NULL,
    seq               INT UNSIGNED     NULL,
    status            ENUM('received','processed','failed','ignored') NOT NULL DEFAULT 'received',
    result            JSON             NULL,
    error_code        VARCHAR(40)      NULL,
    received_at       BIGINT UNSIGNED  NOT NULL,
    processed_at      BIGINT UNSIGNED  NULL,
    PRIMARY KEY (adapter, msg_id),
    KEY ix_inbox_received (received_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Kortvarig idempotens for net-anmodninger (svar på dubletter). Ikke den eneste beskyttelse: varige handlinger
-- (betalinger, registreringer, delleverancer) får egne operations-id'er og unikke nøgler i deres faser.
CREATE TABLE IF NOT EXISTS sx_fleet_idempotency (
    char_id           VARCHAR(64)      NOT NULL,
    req_id            VARCHAR(36)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    action            VARCHAR(48)      NOT NULL,
    response          JSON             NOT NULL,
    created_at        BIGINT UNSIGNED  NOT NULL,
    expires_at        BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (char_id, req_id),
    KEY ix_idempotency_expires (expires_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sx_fleet_audit (
    id                BIGINT UNSIGNED  NOT NULL AUTO_INCREMENT,
    at                BIGINT UNSIGNED  NOT NULL,
    actor_type        ENUM('player','resource','system','external') NOT NULL,
    actor_char_id     VARCHAR(64)      NULL,
    actor_resource    VARCHAR(64)      NULL,
    action            VARCHAR(48)      NOT NULL,
    object_type       VARCHAR(24)      NULL,
    object_id         VARCHAR(64)      NULL,
    vehicle_uid       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NULL,
    data              JSON             NULL,
    PRIMARY KEY (id),
    KEY ix_audit_at (at),
    KEY ix_audit_object (object_type, object_id),
    KEY ix_audit_actor (actor_char_id, at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sx_fleet_state (
    name              VARCHAR(64)      NOT NULL,
    data              JSON             NOT NULL,
    updated_at        BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------------------------------------
-- Fleets egne fundamenttabeller
-- ---------------------------------------------------------------------------------------------------

-- Indstillinger, der ændres i portalen (stationer, takster, kategorier m.m.). Bevares ved opdateringer.
-- Én række pr. nøgle. version stiger ved hver ændring (optimistisk låsning). Ændringer skrives i historikken.
CREATE TABLE IF NOT EXISTS sx_fleet_settings (
    setting_key       VARCHAR(64)      NOT NULL,
    data              JSON             NOT NULL,
    version           INT UNSIGNED     NOT NULL DEFAULT 1,
    updated_by        VARCHAR(64)      NULL,
    updated_at        BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (setting_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Flådens historik (forretningsdata). Kun tilføjelser: rækker ændres og slettes aldrig, heller ikke af
-- opbevaringsreglerne. operation_id er den varige identitet for en handling, så en gentagelse aldrig giver en
-- dobbelt registrering (UNIQUE), også efter idempotensvinduet.
CREATE TABLE IF NOT EXISTS sx_fleet_history (
    id                CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    operation_id      CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    at                BIGINT UNSIGNED  NOT NULL,
    event_type        VARCHAR(48)      NOT NULL,
    subject_type      VARCHAR(24)      NOT NULL,
    subject_id        VARCHAR(64)      NOT NULL,
    actor_type        ENUM('player','resource','system','external') NOT NULL,
    actor_char_id     VARCHAR(64)      NULL,
    actor_name        VARCHAR(96)      NULL,
    data              JSON             NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_history_operation (operation_id, event_type),
    KEY ix_history_subject (subject_type, subject_id, at),
    KEY ix_history_at (at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
