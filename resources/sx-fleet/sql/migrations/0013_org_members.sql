-- sx-fleet · migration 0013 · organisatorisk tilknytning (F11)
--
--   * Rollen (job og grad) afgør, hvad en person må. Tilknytningen afgør, hvor: en politikreds (Politidirektør)
--     eller en politistation (Flådeansvarlig). Den gemmes på karakterens identitet (char_id).
--   * level: district eller station. target: kredsens nøgle i Districts eller stationens id.

CREATE TABLE IF NOT EXISTS sx_fleet_org_members (
    char_id      VARCHAR(64)      NOT NULL,
    name         VARCHAR(96)      NULL,
    level        VARCHAR(16)      NOT NULL,
    target       VARCHAR(64)      NOT NULL,
    assigned_by  VARCHAR(96)      NULL,
    updated_at   BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (char_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
