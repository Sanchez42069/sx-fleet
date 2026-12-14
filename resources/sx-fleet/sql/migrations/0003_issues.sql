-- sx-fleet · migration 0003 · udlevering, adgang og kilometertal (F2)
--
--   * sx_fleet_issues: én række pr. udlevering. Højst én aktiv udlevering pr. køretøj og pr. betjent
--     (genererede kolonner med unikke nøgler). En overdragelse afslutter den aktive udlevering (transferred) og
--     opretter en ny med samme chain_id og previous_issue_id, så historikken hænger sammen.
--   * sx_fleet_access_grants: virtuelle nøgler. Altid knyttet til vehicle_uid, aldrig til plade eller NetID.
--     kind: issue (udleveringens fører), mechanic og tow (midlertidig, udløber), admin. Tilbagekaldes, aldrig
--     slettes.
--   * sx_fleet_register.odometer_m: Fleets egen kilometertæller i meter (F2: grundlæggende, F3 udvider).
--   * De genererede kolonner bygger kun på VARCHAR-kolonner (MariaDB, se vehicle_uid).
--   * sx_fleet_register.last_position: senest gyldige position for udleverede køretøjer (genskabelse).

CREATE TABLE IF NOT EXISTS sx_fleet_issues (
    issue_id          CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    chain_id          CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    previous_issue_id CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NULL,
    -- VARCHAR, ikke CHAR: MariaDB tillader ikke CHAR-kolonner i genererede kolonner (læsningen afhænger af
    -- sql_mode PAD_CHAR_TO_FULL_LENGTH, fejl 1901). Værdien er stadig et ULID på 26 tegn.
    vehicle_uid       VARCHAR(26)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    char_id           VARCHAR(64)      NOT NULL,
    holder_name       VARCHAR(96)      NULL,
    state             ENUM('active','returned','transferred','ended') NOT NULL DEFAULT 'active',
    issued_by         VARCHAR(64)      NULL,
    issued_at         BIGINT UNSIGNED  NOT NULL,
    odometer_start_m  BIGINT UNSIGNED  NOT NULL DEFAULT 0,
    fuel_start        DECIMAL(5,1)     NULL,
    ended_at          BIGINT UNSIGNED  NULL,
    ended_by          VARCHAR(64)      NULL,
    ended_reason      VARCHAR(32)      NULL,
    odometer_end_m    BIGINT UNSIGNED  NULL,
    fuel_end          DECIMAL(5,1)     NULL,
    active_vehicle    VARCHAR(26)      CHARACTER SET ascii COLLATE ascii_bin
        GENERATED ALWAYS AS (CASE WHEN state = 'active' THEN vehicle_uid END) STORED,
    active_holder     VARCHAR(64)
        GENERATED ALWAYS AS (CASE WHEN state = 'active' THEN char_id END) STORED,
    PRIMARY KEY (issue_id),
    UNIQUE KEY uq_issues_active_vehicle (active_vehicle),
    UNIQUE KEY uq_issues_active_holder (active_holder),
    KEY ix_issues_vehicle (vehicle_uid, issued_at),
    KEY ix_issues_chain (chain_id, issued_at),
    KEY ix_issues_char (char_id, issued_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sx_fleet_access_grants (
    grant_id          CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    vehicle_uid       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    char_id           VARCHAR(64)      NOT NULL,
    kind              ENUM('issue','mechanic','tow','admin') NOT NULL,
    source_id         CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NULL,
    reason            VARCHAR(128)     NULL,
    granted_by        VARCHAR(64)      NULL,
    granted_at        BIGINT UNSIGNED  NOT NULL,
    expires_at        BIGINT UNSIGNED  NULL,
    revoked_at        BIGINT UNSIGNED  NULL,
    revoked_by        VARCHAR(64)      NULL,
    revoked_reason    VARCHAR(32)      NULL,
    PRIMARY KEY (grant_id),
    KEY ix_grants_vehicle (vehicle_uid, revoked_at),
    KEY ix_grants_char (char_id, revoked_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- sx:only-if missing-column sx_fleet_register odometer_m
ALTER TABLE sx_fleet_register ADD COLUMN odometer_m BIGINT UNSIGNED NOT NULL DEFAULT 0;
