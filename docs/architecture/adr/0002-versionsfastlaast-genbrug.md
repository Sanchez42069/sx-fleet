# ADR-0002: Genbrug sx-polices fælles pakker som versionsfastlåst kopi

- **Status:** Accepteret
- **Dato:** 2026-12-14
- **Beslutningstager:** Projektejer (godkendelse 14. december 2026)
- **Relaterede:** ADR-0001, sx-police ADR-0038 (build), ADR-0044 (modulindlæser)

## Kontekst
Bridge (adapters, database og migrationer, kerne, adgang, logning), NUI-grundmoduler og testværktøjer findes i
sx-police og er afprøvet der. De skal genbruges uden en runtime-afhængighed til andre SX-produkter.

## Beslutning
- Kopien ligger på **samme stier som i sx-police** (`packages/bridge`, `packages/nui-shared`,
  `packages/test-kit` og to testfiler under `test-server/`). Det afviger fra arkitekturdokumentets foreslåede
  `packages/vendor/sx-shared/`: med samme stier virker build-, test- og CI-værktøjerne uændret.
- `packages/VENDOR.json` angiver kilde (`Sanchez42069/sx-police`), commit (`0049c45`, develop,
  7. december 2026), bridge-version (`0.6.1`), SHA-256 for hver fil og et samlet tree-checksum.
- Kopien ændres aldrig i sx-fleet. `npm run vendor:check` (en del af `npm run verify` og CI) fejler ved enhver
  ændring. En rettelse laves i sx-police og hentes med `node tools/sync-shared.mjs --from <checkout>`.
- `adaptations` i VENDOR.json er tom: der er ingen tilpasninger.
- Ved build vendorer build-systemet bridgen ind i resourcen (som i sx-police). Den færdige resource har ingen
  afhængighed til andre resources end oxmysql og es_extended.
- To delte tests afprøver sx-polices egne migrationer (sx-bifrost, sx-anpg) og køres kun i sx-police
  (`SKIPPED_TESTS` i `tools/sync-shared.mjs`). sx-fleet har tilsvarende egne tests.

## Gennemgang af afhængigheder (F0)
- Bridgen indeholder Bifrost-specifikke SQL-sætninger i `core/server/corestore.lua` (køretøjer, enheder,
  OPSLAG-sessioner). De bruges kun, når de kaldes. sx-fleet kalder dem ikke (`core.lookupSessions` er ikke sat).
- **Databasevagt (godkendelse 14. december 2026):** `server/modules/dbguard.lua` er Fleets første servermodul.
  Det fjerner kernens Bifrost-funktioner fra Fleets store (et kald stopper med en fejl) og kontrollerer hver
  sætning gennem databaseadapteren: alle tabeller skal stå på Fleets liste (`DbGuard.OWN`, som en test holder i
  overensstemmelse med migrationerne). Bifrosts tabelnavne under Fleets præfiks (`vehicles`, `units`,
  `lookup_*` m.fl.) er reserveret og bruges aldrig af Fleet. Fleets eget register får derfor et andet navn.
  Kundens tabeller (`users`, `owned_vehicles`) og andre produkters tabeller afvises.
- `interfaces/permissions.lua` beskriver Bifrosts katalog. sx-fleet bruger sit eget katalog
  (`server/modules/actions.lua`).
- Ingen fil i bridgen kræver, at en anden SX-resource kører. Det er verificeret ved at starte den byggede pakke
  alene i FiveM-simulatoren.

## Konsekvenser
- Positive: afprøvet kode, ingen ny afhængighed, kendt version.
- Negative: rettelser i sx-police kommer kun med ved en bevidst synkronisering.

## Verifikation
`npm run vendor:check`, `tools/tests/build/boot.test.mjs` (alle bridge-moduler indlæses i den byggede pakke).
