-- sx-fleet · migration 0010 · økonomi (F6, ADR-0012 og ADR-0013)
--
--   * sx_fleet_accounts: én konto pr. politikreds og, hvis stationsbudgetter er slået til, én pr. station.
--     source = 'fleet': saldoen findes kun i Fleet. source = 'esx': saldoen er pengene i serverens økonomi
--     (ESX society-kontoen i `society`), og balance er den seneste kendte saldo. reserved er beløb reserveret
--     til betalinger, der ikke er gennemført (F7). Konti slettes aldrig (active = 0, når kontoen ikke bruges).
--   * sx_fleet_transactions: posteringer. Kun tilføjelser: rækker ændres og slettes aldrig. tx_no er det
--     fortløbende nummer, brugeren ser (T-000123). (operation_id, account_id) er unik, så en handling aldrig
--     bogføres to gange på samme konto. counter_id er modkontoen ved overførsler. ref_type/ref_id peger på det,
--     posteringen vedrører (fx et køretøj i F7).
--   * sx_fleet_payments: reservationer og handlinger mod serverens økonomi. En handling mod serverens økonomi
--     registreres som 'pending', før serverens økonomi kaldes. Kendes udfaldet ikke, bliver den 'unknown' og
--     gentages eller tilbagebetales aldrig automatisk: en administrator afstemmer den.
--   * funding_account: kontoen, der betalte køretøjet (F7). Et salg indtægtsføres som udgangspunkt her.
--   * Beløb i hele kroner (BIGINT).

CREATE TABLE IF NOT EXISTS sx_fleet_accounts (
    account_id        VARCHAR(64)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    level             ENUM('district','station') NOT NULL,
    label             VARCHAR(96)      NOT NULL,
    parent_id         VARCHAR(64)      CHARACTER SET ascii COLLATE ascii_bin NULL,
    source            ENUM('fleet','esx') NOT NULL DEFAULT 'fleet',
    society           VARCHAR(64)      NULL,
    balance           BIGINT           NOT NULL DEFAULT 0,
    reserved          BIGINT UNSIGNED  NOT NULL DEFAULT 0,
    active            TINYINT UNSIGNED NOT NULL DEFAULT 1,
    version           INT UNSIGNED     NOT NULL DEFAULT 1,
    created_at        BIGINT UNSIGNED  NOT NULL,
    updated_at        BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (account_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sx_fleet_transactions (
    tx_id             CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    tx_no             BIGINT UNSIGNED  NOT NULL,
    operation_id      CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    account_id        VARCHAR(64)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    at                BIGINT UNSIGNED  NOT NULL,
    tx_type           VARCHAR(24)      NOT NULL,
    amount            BIGINT           NOT NULL,
    balance_after     BIGINT           NOT NULL,
    counter_id        VARCHAR(64)      CHARACTER SET ascii COLLATE ascii_bin NULL,
    text              VARCHAR(160)     NULL,
    actor_type        ENUM('player','resource','system','external') NOT NULL,
    actor_char_id     VARCHAR(64)      NULL,
    actor_name        VARCHAR(96)      NULL,
    ref_type          VARCHAR(24)      NULL,
    ref_id            VARCHAR(64)      NULL,
    PRIMARY KEY (tx_id),
    UNIQUE KEY uq_transactions_no (tx_no),
    UNIQUE KEY uq_transactions_operation (operation_id, account_id),
    KEY ix_transactions_account (account_id, tx_no),
    KEY ix_transactions_at (at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sx_fleet_payments (
    payment_id        CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    operation_id      CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    kind              VARCHAR(24)      NOT NULL,
    state             ENUM('reserved','pending','done','failed','unknown','released') NOT NULL,
    account_id        VARCHAR(64)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    counter_id        VARCHAR(64)      CHARACTER SET ascii COLLATE ascii_bin NULL,
    amount            BIGINT UNSIGNED  NOT NULL,
    intent            JSON             NOT NULL,
    created_by        VARCHAR(64)      NULL,
    created_name      VARCHAR(96)      NULL,
    created_at        BIGINT UNSIGNED  NOT NULL,
    resolved_by       VARCHAR(64)      NULL,
    resolved_name     VARCHAR(96)      NULL,
    resolved_at       BIGINT UNSIGNED  NULL,
    resolution        VARCHAR(200)     NULL,
    PRIMARY KEY (payment_id),
    UNIQUE KEY uq_payments_operation (operation_id),
    KEY ix_payments_state (state, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- sx:only-if missing-column sx_fleet_register funding_account
ALTER TABLE sx_fleet_register ADD COLUMN funding_account VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NULL;
