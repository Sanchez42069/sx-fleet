-- sx-fleet · migration 0007 · nøgleskab og automatisk parkering (F5b)
--
--   * car_state: hvor bilen fysisk står. space = på sin plads (station/space), workshop = i et værkstedsområde,
--     away = ude (senest gyldige position i last_position).
--   * cab_station / cab_hook: det nøgleskab og den krog, nøglen hænger på, når den er afleveret. NULL = første
--     ledige krog i skabet på bilens station.

-- sx:only-if missing-column sx_fleet_register car_state
ALTER TABLE sx_fleet_register ADD COLUMN car_state ENUM('space','workshop','away') NOT NULL DEFAULT 'space';

-- sx:only-if missing-column sx_fleet_register cab_station
ALTER TABLE sx_fleet_register ADD COLUMN cab_station VARCHAR(32) NULL;

-- sx:only-if missing-column sx_fleet_register cab_hook
ALTER TABLE sx_fleet_register ADD COLUMN cab_hook SMALLINT UNSIGNED NULL;
