-- sx-fleet · migration 0009 · en bil på værksted reserverer ingen plads (F5c, ADR-0011)
--
-- Biler, der kom på værksted, mens de stod på deres plads (F4), står stadig registreret på pladsen. De flyttes til
-- værkstedet: ingen plads og ingen position. Når bilen frigives, får den en ledig plads på stationen.

UPDATE sx_fleet_register SET car_state = 'workshop', space = NULL, last_position = NULL
    WHERE availability = 'workshop' AND car_state = 'space';
