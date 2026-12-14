-- sx-fleet – stationer, pladser og garagemotor. Åben fil: du må ændre værdierne. Den bevares ved opdateringer
-- (ADR-0006). Kun serveren læser filen. Ændringer gælder efter `restart sx-fleet`.
-- Koordinaterne kan findes i spillet med /fleetpos (kræver sx-fleet.admin). Senere kan stationer også
-- oprettes med placeringsværktøjet (F12).

return {
    -- Garagemodel:
    --   "dynamic" (standard): parkerede køretøjer indlæses, når en spiller nærmer sig stationen, og fjernes igen,
    --              når ingen har været i nærheden et stykke tid. Standen gemmes før fjernelse.
    --   "classic": parkerede køretøjer findes kun i databasen. Kun udleverede køretøjer er i verden.
    --   "permanent": EKSPERIMENTEL (F1b). Alle parkerede køretøjer er indlæst hele tiden. Kræver
    --              Experimental.Permanent = true og bør kun bruges efter målinger på testserveren.
    Model = "dynamic",
    Experimental = {
        Permanent = false,
    },

    -- Afstande i meter fra stationens midtpunkt. UnloadDistance skal være større end LoadDistance.
    LoadDistance = 150.0,
    UnloadDistance = 200.0,
    -- Sekunder uden spillere inden for UnloadDistance, før parkerede køretøjer fjernes.
    UnloadDelay = 30,
    -- Højst så mange køretøjer oprettes pr. omgang (hver TickMs millisekund), så store flåder fordeles.
    SpawnsPerTick = 2,
    TickMs = 500,
    -- Frit område omkring en plads (meter). Står der et andet køretøj eller en spiller, venter indlæsningen.
    SpaceClearance = 2.5,

    -- Stationer. Nøglen er stationens id (små bogstaver, tal og _). Navne er fiktive.
    -- Hver plads: id (unik på stationen), coords = { x, y, z, h } og valgfri categories (tilladte kategorier).
    -- terminals: udleveringsterminaler { x, y, z } (tryk E ved terminalen).
    -- workshops: værkstedsområder { id, x, y, z, radius } (meter). Står bilen i området, kan mekanikeren arbejde
    --   på den via ox_target på bilen. Placér midtpunktet med /fleetpos.
    Stations = {
        vestby = {
            label = "Vestby Station",
            district = "Vestby",
            terminals = {
                { x = 441.8, y = -1013.4, z = 28.6 },
            },
            workshops = {
                { id = "hal", x = 462.6, y = -1014.5, z = 28.1, radius = 6.0 },
            },
            spaces = {
                { id = "p01", coords = { x = 438.4, y = -1018.3, z = 27.7, h = 90.0 } },
                { id = "p02", coords = { x = 441.0, y = -1024.2, z = 28.3, h = 90.0 } },
                { id = "p03", coords = { x = 453.5, y = -1022.2, z = 28.0, h = 90.0 } },
                { id = "p04", coords = { x = 450.9, y = -1016.5, z = 28.1, h = 90.0 } },
            },
        },
    },
}
