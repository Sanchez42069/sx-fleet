-- sx-fleet · migration 0006 · udstyr og materiel (F5)
--
--   * sx_fleet_equipment: køretøjets udstyr, kopieret fra modellens udstyrsprofil ved oprettelsen (katalogændringer
--     ændrer aldrig eksisterende køretøjer). compat: fastmonteret eller kan eftermonteres. Ikke kompatibelt udstyr
--     har ingen række. is_required: påkrævet for driftsklarhed. func_state: fungerer eller fejl.
--   * sx_fleet_kit: køretøjets løse materiel med standardantal, antal og beskadigede ved seneste optælling.
--   * sx_fleet_register.equipment_at: hvornår profilen blev kopieret (NULL = køretøjet er fra før F5 og får
--     profilen ved næste start).

CREATE TABLE IF NOT EXISTS sx_fleet_equipment (
    vehicle_uid       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    item              VARCHAR(32)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    compat            ENUM('fixed','retrofit') NOT NULL,
    is_required       TINYINT(1)       NOT NULL DEFAULT 0,
    installed         TINYINT(1)       NOT NULL DEFAULT 0,
    func_state        ENUM('ok','fault') NOT NULL DEFAULT 'ok',
    fault_text        VARCHAR(200)     NULL,
    updated_at        BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (vehicle_uid, item)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sx_fleet_kit (
    vehicle_uid       CHAR(26)         CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    item              VARCHAR(32)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    standard_qty      SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    quantity          SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    damaged           SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    counted_name      VARCHAR(96)      NULL,
    counted_at        BIGINT UNSIGNED  NULL,
    updated_at        BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (vehicle_uid, item)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- sx:only-if missing-column sx_fleet_register equipment_at
ALTER TABLE sx_fleet_register ADD COLUMN equipment_at BIGINT UNSIGNED NULL;
