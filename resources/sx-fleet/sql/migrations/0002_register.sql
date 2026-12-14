-- sx-fleet · migration 0002 · køretøjsregister og nummerserier (F1)
--
--   * Registret hedder sx_fleet_register. Navnet sx_fleet_vehicles er reserveret (databasevagten, ADR-0002).
--   * vehicle_uid (ULID), vin (stelnummer) og unit (vognnummer) er unikke og genbruges aldrig.
--   * Nummerpladen er aldrig en nøgle og aldrig unik her. Plader og pladehistorik kommer i F8.
--   * En plads har højst ét køretøj hjemme (home_key). Arkiverede køretøjer holder ingen plads.
--   * Standen (condition) er den senest gemte og ændres kun ud fra målinger. Intet repareres eller optankes
--     automatisk. condition_version stiger ved hver gemning.
--   * Rækker slettes aldrig. Et udfaset køretøj arkiveres (archived_at).

CREATE TABLE IF NOT EXISTS sx_fleet_register (
    vehicle_uid       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    vin               CHAR(17)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    unit              VARCHAR(24)      NOT NULL,
    category          VARCHAR(32)      NOT NULL,
    model             VARCHAR(32)      NOT NULL,
    plate             VARCHAR(8)       NOT NULL,
    station           VARCHAR(32)      NULL,
    space             VARCHAR(32)      NULL,
    availability      ENUM('ready','not_ready','workshop','transit','blocked','retired') NOT NULL DEFAULT 'ready',
    physical          ENUM('intact','damaged','destroyed','total_loss') NOT NULL DEFAULT 'intact',
    issue_state       ENUM('parked','issued') NOT NULL DEFAULT 'parked',
    vehicle_condition JSON             NULL,
    condition_version INT UNSIGNED     NOT NULL DEFAULT 0,
    condition_at      BIGINT UNSIGNED  NULL,
    last_position     JSON             NULL,
    version           INT UNSIGNED     NOT NULL DEFAULT 1,
    created_by        VARCHAR(64)      NULL,
    created_at        BIGINT UNSIGNED  NOT NULL,
    updated_at        BIGINT UNSIGNED  NOT NULL,
    archived_at       BIGINT UNSIGNED  NULL,
    home_key          VARCHAR(66)
        GENERATED ALWAYS AS (IF(archived_at IS NULL AND space IS NOT NULL, CONCAT(station, '/', space), NULL)) STORED,
    PRIMARY KEY (vehicle_uid),
    UNIQUE KEY uq_register_vin (vin),
    UNIQUE KEY uq_register_unit (unit),
    UNIQUE KEY uq_register_home (home_key),
    KEY ix_register_station (station, archived_at),
    KEY ix_register_plate (plate)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Tællere for stelnumre (series_key = 'vin') og vognnummerserier (series_key = 'unit:<serie>') samt
-- automatiske plader ('plate'). Tællerne går kun op. Huller accepteres, numre genbruges aldrig.
CREATE TABLE IF NOT EXISTS sx_fleet_series (
    series_key        VARCHAR(48)      NOT NULL,
    next_value        BIGINT UNSIGNED  NOT NULL DEFAULT 1,
    updated_at        BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (series_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
