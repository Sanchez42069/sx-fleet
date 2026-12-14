-- sx-fleet · migration 0005 · værksted og bjærgning (F4)
--
--   * sx_fleet_workorders: én åben arbejdsordre pr. køretøj (genereret kolonne + unik nøgle, VARCHAR af hensyn til
--     MariaDB). Ordren gemmer profilen og overslaget, den blev oprettet under (forpligtelsens regler, S14).
--     Tilstande: open → repaired → released. Ordrer slettes aldrig.
--   * sx_fleet_tows: bjærgninger med position, årsag og gebyr (gebyret bogføres i F6).
--   * Beløb gemmes i hele kroner (BIGINT). Ingen økonomi trækkes endnu.

CREATE TABLE IF NOT EXISTS sx_fleet_workorders (
    workorder_id      CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    vehicle_uid       VARCHAR(26)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    state             ENUM('open','repaired','released') NOT NULL DEFAULT 'open',
    profile           VARCHAR(16)      NOT NULL,
    tow_id            CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NULL,
    reason            VARCHAR(200)     NULL,
    estimate          BIGINT UNSIGNED  NOT NULL DEFAULT 0,
    odometer_m        BIGINT UNSIGNED  NOT NULL DEFAULT 0,
    condition_before  JSON             NULL,
    opened_by         VARCHAR(64)      NULL,
    opened_name       VARCHAR(96)      NULL,
    opened_at         BIGINT UNSIGNED  NOT NULL,
    repaired_by       VARCHAR(64)      NULL,
    repaired_name     VARCHAR(96)      NULL,
    repaired_at       BIGINT UNSIGNED  NULL,
    released_by       VARCHAR(64)      NULL,
    released_name     VARCHAR(96)      NULL,
    released_at       BIGINT UNSIGNED  NULL,
    open_vehicle      VARCHAR(26)      CHARACTER SET ascii COLLATE ascii_bin
        GENERATED ALWAYS AS (CASE WHEN state <> 'released' THEN vehicle_uid END) STORED,
    PRIMARY KEY (workorder_id),
    UNIQUE KEY uq_workorders_open (open_vehicle),
    KEY ix_workorders_vehicle (vehicle_uid, opened_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sx_fleet_tows (
    tow_id            CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    vehicle_uid       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    issue_id          CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NULL,
    reason            VARCHAR(32)      NOT NULL,
    from_position     JSON             NULL,
    fee               BIGINT UNSIGNED  NOT NULL DEFAULT 0,
    towed_by          VARCHAR(64)      NULL,
    towed_name        VARCHAR(96)      NULL,
    towed_at          BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (tow_id),
    KEY ix_tows_vehicle (vehicle_uid, towed_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
