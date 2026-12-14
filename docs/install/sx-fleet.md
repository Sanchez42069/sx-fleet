# sx-fleet – installation

sx-fleet er flådestyring for politiets køretøjer i FiveM. Produktet virker alene. Andre SX-produkter og
omik_polititablet er valgfrie integrationer.

## Krav

- FXServer med OneSync
- oxmysql
- ESX Legacy (es_extended). QBCore og Qbox kommer i en senere udgave.

## Installation

1. Læg mappen `sx-fleet` i `resources/`.
2. Tilføj i `server.cfg` efter oxmysql og es_extended:

   ```cfg
   ensure sx-fleet
   add_ace group.admin sx-fleet.admin allow
   ```

3. Start serveren. sx-fleet opretter selv sine tabeller (`sx_fleet_*`). Andre tabeller røres aldrig.
4. Kontrollér i serverkonsollen:

   ```
   sx-fleet:status
   ```

   Statussen viser version, framework, database og valgfrie integrationer.

## Konfiguration

Alle indstillinger står i `config/config.lua`. Egne adgangsregler skrives i `config/access_custom.lua`.
Rollerne (Betjent, Flådeansvarlig, Ledelse, Mekaniker) er et forslag ud fra job og grad, som du retter i
`Access.roles`. Administrator kræver ACE-rettigheden `sx-fleet.admin`.

## Opdatering

Dine konfigurationsfiler bevares: `config/config.lua`, `config/access_custom.lua` og alle andre filer i
`config/`. Den nye udgaves standardfil lægges ved siden af som `<navn>.default.lua`, så du kan se nye
indstillinger. Stationer og indstillinger, der er gemt i databasen, bevares altid.

Med deploy-scriptet (`test-server/tools/sx-deploy.sh`) sker det automatisk.

## Portalen

Chatkommandoen er `/flaade` (kan ændres i `UI.Command`). Serveren kontrollerer adgangen, før portalen åbnes.
