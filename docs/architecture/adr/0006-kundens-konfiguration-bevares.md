# ADR-0006: Bevar kundens konfiguration ved opdatering

- **Status:** Accepteret
- **Dato:** 2026-12-14
- **Beslutningstager:** Projektejer (godkendelse 14. december 2026)
- **Relaterede:** sx-police ADR-0053

## Beslutning
- Deploy-scriptet bevarer **alle** filer i den installerede `config/` (fx `config.lua`, `access_custom.lua`,
  senere `access.lua`, `garage.lua`, `adapters_custom.lua` og kundens egne filer). Den nye udgaves fil lægges
  ved siden af som `<navn>.default.lua`. Kun `--reset-config` erstatter dem.
- Stationer, indstillinger og forretningsdata i databasen ændres aldrig af en opdatering. Migrationer kører kun
  fremad, opretter kun `sx_fleet_*`-tabeller og indeholder ingen DROP, DELETE eller UPDATE af kundedata.
- Nye konfigurationsfelter har altid en standard, så en gammel config virker efter opdatering.

## Verifikation
`tools/tests/deploy.test.mjs` ("alle kundens konfigurationsfiler bevares, også egne filer"),
`tools/tests/sql/test_fleet_migrations.lua`, `resources/sx-fleet/tests/test_fleet.lua`
(tom config giver standarder).
