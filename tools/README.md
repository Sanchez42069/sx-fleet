# tools

Udviklingsværktøjer (Node.js, ADR-0004 og ADR-0029). Distribueres ikke til kunder.

| Sti | Indhold | Deltrin |
|---|---|---|
| `run-lua-tests.mjs` | Finder `tests/**/test_*.lua` og kører dem med LuaUnit | 0.3 |
| `check-reference.mjs` | Kontrollerer SHA-256 for den låste simulation S14 og specifikation v1.0 | 0.3 |
| `lib/` | Fælles hjælpefunktioner for scripts | 0.3 |
| `luals/` | LuaLS-typer for CfxLua-runtime (kun editor) | 0.3 |
| `db/` | `verify-migrations.sh`: kører migrationerne mod en rigtig database og afprøver constraints | 0.5 |
| `tests/` | JS-tests (`node:test`) | 0.3 |
| `build/` | Build-system: vendoring, manifest, versioner, locale-tjek, escrow, pakning. Se `build/README.md` | 0.6 |
| `release/` | `release-info.mjs`: kontrollerer release-tags mod version og CHANGELOG (bruges af `release.yml`). Escrow-upload i fase 13 | 0.7 |
| `check-secrets.mjs` | Søger efter hemmeligheder i versionerede filer | 0.7 |

Konfigurationsfilerne ligger i roden, så editorer og værktøjer finder dem selv: `.luacheckrc`, `.luarc.json`, `eslint.config.mjs`, `.prettierrc.json`, `.prettierignore`.

## Opsætning

1. **Node.js 26.14.0** (står i `.nvmrc`, fx `nvm use` eller `fnm use`). npm afviser andre hovedversioner (`.npmrc`). Kør `npm ci` i roden.
2. **Lua 5.4** og **LuaRocks**. Installér linteren: `luarocks install luacheck 1.2.0-1`.
   - Testkøreren bruger `lua5.4`, `lua54` eller `lua`. Brug miljøvariablen `LUA` for en anden sti.
3. **Lua Language Server 3.19.1:** VS Code-udvidelsen "Lua" (sumneko) læser `.luarc.json`. Til `npm run lint:luals` skal `lua-language-server` ligge på PATH (udpakket release fra github.com/LuaLS/lua-language-server).
4. ESLint- og Prettier-udvidelser til editoren læser rodens konfiguration.

## Kommandoer

| Kommando | Gør |
|---|---|
| `npm run lint` | ESLint og luacheck |
| `npm run lint:js` / `npm run lint:lua` | Kun JS / kun Lua |
| `npm run format` | Formaterer JS, JSON, CSS, HTML og YAML med Prettier |
| `npm run format:check` | Kontrollerer formatering uden at ændre filer |
| `npm test` | JS-tests og Lua-tests |
| `npm run test:js` / `npm run test:lua` | Kun JS / kun Lua |
| `npm run check:reference` | Kontrollerer, at simulation S14 og specifikation v1.0 er uændret |
| `npm run lint:luals` | LuaLS-diagnostik (typer og annotationer) |
| `npm run verify` | Referencetjek, hemmeligheder, formatering, lint og tests i rækkefølge |
| `npm run check:secrets` | Søger efter hemmeligheder i alle versionerede filer |
| `npm run build` | Bygger alle produkter til `dist/` (se `build/README.md`) |
| `npm run build:check` | Kontrollerer pakkerne i `dist/`: indhold, versioner, reproducerbarhed og hemmeligheder |
| `npm run build:fleet` | Bygger ét produkt |

## GitHub Actions

Jobbet "Migrationer" kører `tools/db/verify-migrations.sh` mod MariaDB 10.11, MariaDB 11.4 og MySQL 8.4. Lokalt: `DB_HOST=… DB_USER=… DB_PASSWORD=… tools/db/verify-migrations.sh` (kræver mysql- eller mariadb-klient og en testserver, ALDRIG en produktionsdatabase, da scriptet sletter sine testdatabaser).

`.github/workflows/verify.yml` kører på push til `main`, `develop`, `feature/**` og `fix/**` og på pull requests til `main` og `develop`. Den installerer alt fra bunden (`npm ci`, Lua 5.4.9, luacheck, LuaLS) og kører `npm run verify` og `npm run lint:luals`. Den skal være grøn, før en pull request merges.

## Det rører værktøjerne aldrig

`reference/` (låst simulation S14 og specifikation v1.0), `resources/*/bridge/` (genereret), `packages/test-kit/vendor/` (tredjepart) og Markdown-filer.
