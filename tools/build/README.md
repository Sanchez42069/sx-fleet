# tools/build – build-system

Bygger hvert produkt til en selvstændig resource og en distributionspakke (ADR-0038). Kun udviklingsværktøj. Ingen npm-afhængigheder.

## Kommandoer

| Kommando | Gør |
|---|---|
| `npm run build` | Bygger alle produkter til `dist/` |
| `npm run build:fleet` | Ét produkt |
| `node tools/build/build.mjs <produkt> --out <mappe>` | Andet output |
| `node tools/build/build.mjs --no-zip` | Kun resource-mapper, ingen ZIP |

## Output

```
dist/
├─ sx-fleet/                     resource-mappe, klar til en servers resources/
├─ sx-fleet-0.1.0.zip            distributionspakke (rod: sx-fleet/)
├─ sx-fleet-0.1.0.zip.sha256
└─ sx-fleet.build.json           byggerapport (filer og checksummer, leveres ikke)
```

## Trin pr. produkt

1. **Konfiguration:** læs `resources/<produkt>/build.json` og `version.json`. Kontrollér SemVer, API-version og at `schemaVersion` svarer til sidste migration.
2. **Kildefiler:** kun filer, der matcher `include`. Tests, `build.json`, genereret `bridge/` og `exclude` udelades altid.
3. **Locales:** alle sprog skal have samme nøgler som referencesproget, ingen tomme værdier og gyldige `${nøgle}`-referencer.
4. **Bridge:** kopiér de valgte filer fra `packages/bridge` til `bridge/`. Skriv `bridge/VERSION` (version og SHA-256 over de kopierede filer).
5. **NUI:** kopiér de valgte filer fra `packages/nui-shared` til `nui.target`.
6. **Licens og dokumentation:**
   - `LICENSE`.
   - `THIRD-PARTY-NOTICES.md`, kun med de komponenter, produktet faktisk leverer (`third-party.json`).
   - Genereret `README.md`.
   - `CHANGELOG.md`.
   - Valgfrie kundedokumenter fra `docs/install/` (aldrig `docs/architecture` eller `docs/research`).
7. **Versioner:** genereret `version.json` med produkt-, API- og bridge-version og checksummer.
8. **fxmanifest.lua:** genereres med versioner, afhængigheder, scripts (kun eksisterende filer), `ui_page`, `files` og `escrow_ignore`. `escrow_ignore` er en eksplicit liste over åbne Lua-filer.
9. **Kontrol:** pakken afvises, hvis den indeholder tests, test-kit, udviklingsværktøjer, interne dokumenter, en kopi af simulation S14 og specifikation v1.0 eller simulationens testpanel (`window.SIM`).
10. **Pakning:** deterministisk ZIP med sorterede stier, fast tidsstempel (1980-01-01) og faste rettigheder, plus SHA-256.

Build læser kun fra kildetræet og skriver kun til output-mappen. Output i `resources/`, `packages/`, `reference/`, `tools/`, `docs/` eller roden afvises.

## Sikkerhed for kilden

- Output-stien kontrolleres med symbolske links opløst. Den må ikke ligge i `resources/`, `packages/`, `reference/`, `tools/`, `docs/`, `test-server/` eller `.github/`, ikke være roden og ikke indeholde repositoryet. Kontrollen sker, før noget oprettes.
- Produktnavne skal matche `sx-<navn>` (ingen `..` eller `/`).
- Alle stier i pakken er relative, uden `..`, `\`, drevbogstav eller tomme segmenter. Hver fil kontrolleres igen, før den skrives.
- Symbolske links følges aldrig:
  - Links i kilden (produkt, bridge og NUI) stopper build.
  - Eksisterende output (resource-mappe, ZIP, SHA-256 og rapport), der er et link, bliver hverken slettet eller overskrevet.

## Status og kendte begrænsninger

Pakkerne er **interne udviklingspakker**, ikke færdige produkter. README i pakken siger det, indtil `status` i `version.json` er `stable`. Egentlig produktudgivelse aktiveres i fase 13.

| Begrænsning | Løses i |
|---|---|
| Faktisk opstart på FXServer er ikke verificeret | Fase 0.8 (testserver) |
| Ingen locale-filer eller NUI-komponenter endnu. Validering og kopiering er kun afprøvet med testdata | De faser, der bygger de enkelte moduler |
| sx-pacetrack springes over | Når den eksisterende kode importeres (U5) |

## Passthrough (sx-pacetrack)

`mode = "passthrough"` kopierer produktets egne filer uændret: ingen bridge, intet nyt manifest og ingen nye afhængigheder (ADR-0019). Versionen læses fra produktets egen `fxmanifest.lua`. Indtil koden er importeret, springes produktet over med en besked.

## build.json

| Felt | Indhold |
|---|---|
| `product`, `mode` | Produktnavn og `build` eller `passthrough` |
| `description`, `author` | Til fxmanifest og README |
| `requirements` | Krav i README (tekst) |
| `dependencies` | `dependencies` i fxmanifest (fx `/onesync`, `oxmysql`) |
| `optionalDependencies` | Valgfrie integrationer i README. Ingen hård afhængighed |
| `include`, `exclude` | Glob-mønstre for produktets egne filer |
| `scripts.shared/client/server` | Glob-mønstre for scripts i fxmanifest. Rækkefølgen følger mønstrene: `bridge/core/bootstrap.lua` først, indgangen (`server/main.lua`, `client/main.lua`) sidst |
| `modules.bridge`, `modules.product` | Filer, der registreres i SX-modulindlæseren med `SxModules.define` (ADR-0044). `bridge: true` gælder alle bridge-filer undtagen bootstrap. `product` er glob-mønstre for produktets egne moduler |
| `uiPage`, `clientFiles` | NUI-side og filer til klienten |
| `locales` | `{ dir, reference, required? }` |
| `bridge.include` | Glob-mønstre i `packages/bridge`. Hvert mønster skal matche mindst én fil |
| `nui` | `{ include, target }` fra `packages/nui-shared` |
| `escrowIgnore` | Åbne områder (config, locales, sql, adapters, interfaces, web) |
| `docs` | `[{ from, to, optional }]` kundedokumenter |
| `license` | Licensfil (standard: rodens `LICENSE`) |

## Tests

`tools/tests/build/`:
- `units`: glob, checksum, ZIP (også læst af Python), locales og manifest.
- `fixture`: komplet build af et fiktivt repository.
- `repo`: build af de rigtige produkter, reproducerbarhed og at kilden er uændret.
