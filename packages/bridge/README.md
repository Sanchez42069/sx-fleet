# packages/bridge – fælles kildekode

**Eneste kilde** til fælles framework- og integrationskode (ADR-0002). Indholdet vendores ind i hver resource af build-systemet ud fra `bridge.include` i resourcens `build.json` (ADR-0038). Versionen står i `version.json` og øges efter SemVer, når bridge-koden ændres.

| Mappe | Indhold | Oprettes i |
|---|---|---|
| `core/` | Bootstrap (modulsystem, ADR-0044), opstart, kapabiliteter, version/semver, locale, log, validate og fælles config-skema. Callbacks, ids, ratelimit og queue følger | 1.1 og frem |
| `core/server/` | Kun server: migrationsrunner, SQL-opdeling og -kontrol, strukturkontrol, SHA-256 og oxmysql-executor (ADR-0045). Sendes ikke til klienterne | 1.2 |
| `interfaces/` | Grænseflader, fejlkatalog og event-skemaer (LuaLS-annotationer + maskinlæsbare specifikationer). Se `docs/api/` | 0.4 |
| `tests/contracts/` | Kontrakttests for grænseflader og event-skemaer | 0.4 |
| `framework/` | `esx/` (v1). `qbcore/`, `qbox/`, `standalone/` senere (ADR-0006) | fase 1 |
| `adapters/` | Én fil pr. adapter + `custom.lua` + `none.lua` pr. type (åbne filer). `database/oxmysql.lua` (fase 1.3, ADR-0046) | fase 1+ |

Regler: ingen globale navne, ingen runtime-deling mellem resources, ændringer kræver review.

## Modulsystem (ADR-0044)

Bridge-filerne er almindelige Lua-moduler (`return M`). Build pakker dem ind som `SxModules.define('packages.bridge.<sti>', function(require, ...) … end)` og lister dem som scripts, så de virker med escrow. Parameteren `require` er SX-indlæseren, så modulernes egne `require`-kald virker uden FiveMs globale `require`. `core/bootstrap.lua` opretter `SxModules`, er ikke selv indpakket og står altid først. I tests bruges almindelig `require` med `package.path`.

Ændres en fil her, øges `version.json` (0.2.0: kernen fra fase 1.1. 0.2.1: SX-modulindlæseren efter FXServer-fejlen med `package.preload`. 0.2.2: migrationsrunneren i `core/server/` og rettelserne F2 og F3. 0.2.3: database-adapteren og rettelserne F6 og F7).
