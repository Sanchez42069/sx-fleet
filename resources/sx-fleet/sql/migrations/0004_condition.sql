-- sx-fleet · migration 0004 · fejlmeldinger og service (F3)
--
--   * sx_fleet_faults: fejlmeldinger ved aflevering. normal = bemærkning, blocking = køretøjet er ikke klar, til
--     en mekaniker eller flådeansvarlig ophæver den. Lukkes (cleared_at), slettes aldrig.
--   * sx_fleet_register.service_due_m: kilometertal (meter), hvor næste service forfalder. NULL = intervallet fra
--     0 km (første service).

CREATE TABLE IF NOT EXISTS sx_fleet_faults (
    fault_id          CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    vehicle_uid       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    issue_id          CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NULL,
    kind              ENUM('normal','blocking') NOT NULL,
    text              VARCHAR(200)     NOT NULL,
    reported_by       VARCHAR(64)      NULL,
    reporter_name     VARCHAR(96)      NULL,
    reported_at       BIGINT UNSIGNED  NOT NULL,
    cleared_at        BIGINT UNSIGNED  NULL,
    cleared_by        VARCHAR(64)      NULL,
    PRIMARY KEY (fault_id),
    KEY ix_faults_vehicle (vehicle_uid, cleared_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- sx:only-if missing-column sx_fleet_register service_due_m
ALTER TABLE sx_fleet_register ADD COLUMN service_due_m BIGINT UNSIGNED NULL;
