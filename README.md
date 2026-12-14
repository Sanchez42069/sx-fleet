# SX Fleet Management (sx-fleet)

Flådestyring for politiets køretøjer i FiveM. Selvstændigt produkt i SX Police Suite. ESX først.

| | |
|---|---|
| Status | F0 Fundament (pre-alpha, 0.1.0) |
| Grundlag | `reference/specifikation-v1.0/` (låst) og `reference/simulation-s14/` (låst) |
| Plan | `docs/udviklingsplan.md` |
| Beslutninger | `docs/architecture/adr/` |
| Installation | `docs/install/sx-fleet.md` |

## Repository

```
resources/sx-fleet/   produktet (config, server, client, sql, locales, web)
packages/             versionsfastlåst kopi fra sx-police (VENDOR.json, ADR-0002). Ændres aldrig her
reference/            låste referencer med SHA256SUMS (ADR-0003). Kommer aldrig med i kundepakken
tools/                build, tests, database-kontroller og release
test-server/tools/    deploy til testserveren (bevarer kundens config, ADR-0006)
```

Grene: `main` (stabil), `develop` (integration), `feature/<fase>-<emne>`. Ændringer via pull request.

## Kommandoer

```bash
npm ci
npm run verify          # reference, vendor-kontrol, hemmeligheder, format, lint, JS- og Lua-tests
npm run build:fleet     # dist/sx-fleet og dist/sx-fleet-<version>.zip
LUA=lua5.4 node --test "tools/tests/**/*.test.mjs"   # inkl. opstart af den byggede pakke i FiveM-simulatoren
```

Databasetests mod MariaDB 10.11, 11.4 og MySQL 8.4 kører i CI (`tools/db/`).
