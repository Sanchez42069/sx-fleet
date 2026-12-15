-- sx-fleet · migration 0008 · Garage Creator og pladser uden reservation (F5c)
--
--   * Et køretøj har kun en aktuel plads, når det er parkeret på den (car_state = 'space'). Ude eller på værksted er
--     space NULL. Pladsen tilhører stationen, og biler bytter aldrig plads.
--   * sx_fleet_station_setups: stationer oprettet eller rettet med Garage Creator i spillet. setup er stationen som
--     JSON (samme felter som i config/garage.lua). En opsætning her erstatter stationen med samme id fra
--     config/garage.lua. deleted = 1: stationen er slettet i Garage Creator.

UPDATE sx_fleet_register SET space = NULL WHERE car_state <> 'space';

CREATE TABLE IF NOT EXISTS sx_fleet_station_setups (
    station_id   VARCHAR(32)      CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    setup        JSON             NOT NULL,
    deleted      TINYINT UNSIGNED NOT NULL DEFAULT 0,
    version      INT UNSIGNED     NOT NULL DEFAULT 1,
    updated_by   VARCHAR(64)      NULL,
    updated_name VARCHAR(96)      NULL,
    updated_at   BIGINT UNSIGNED  NOT NULL,
    PRIMARY KEY (station_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
