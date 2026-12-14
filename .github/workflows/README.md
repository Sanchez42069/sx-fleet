# GitHub Actions

Pipeline fra fase 0.7 (ADR-0039). Alle actions er låst til commit-SHA, standardrettighederne er `{}`, og hvert job får kun `contents: read` (release-udkast: `contents: write`, deaktiveret).

## Workflows

| Workflow | Udløses af | Jobs |
|---|---|---|
| `verify.yml` | Pull requests til `develop` og `main`, push til `develop` og `main`, manuelt | `checks` og `database` (3 databaser parallelt) |
| `release.yml` | Tags `<produkt>/v<SemVer>` | `package` og `publish` (deaktiveret til fase 13) |

Feature- og fix-branches kontrolleres via deres pull request (også som draft). Så kører kontrollerne én gang pr. ændring i stedet for to (push og pull request).

## Hvornår køres hvad

| Kontrol | PR | develop | main | Release-tag |
|---|---|---|---|---|
| Ren installation (`npm ci`) og uændret lockfil | ✓ | ✓ | ✓ | ✓ |
| SHA-256 for simulation S14 og specifikation v1.0 | ✓ | ✓ | ✓ | ✓ |
| Hemmeligheder i versionerede filer | ✓ | ✓ | ✓ | ✓ |
| Prettier, ESLint, luacheck | ✓ | ✓ | ✓ | – |
| JS-tests og Lua-tests (Lua 5.4.9) | ✓ | ✓ | ✓ | – |
| LuaLS-diagnostik | ✓ | ✓ | ✓ | – |
| Migrationer på MariaDB 10.11, 11.4 og MySQL 8.4 | ✓ | ✓ | ✓ | – |
| Build af hvert produkt for sig | ✓ | ✓ | ✓ | kun tagget produkt |
| Pakkekontrol: indhold, versioner, reproducerbarhed, hemmeligheder | ✓ | ✓ | ✓ | ✓ |
| Tag = version.json og CHANGELOG, commit i main | – | – | – | ✓ |
| Gemmer pakker som artefakt | – | Interne udviklingspakker, 14 dage | Stabile builds, 90 dage | Releasepakke, 90 dage |
| Release-udkast på GitHub | – | – | – | Kun med `SX_RELEASE_PUBLISH = true` (fase 13) |

Release-tags kører ikke lint og tests igen, fordi tagget skal pege på en commit i `main`, som allerede har bestået.

## Hemmeligheder

Workflows bruger ingen hemmeligheder. Databasejobbet bruger en engangsadgangskode til en midlertidig testcontainer uden data. `npm run check:secrets` og `npm run build:check` afviser licensnøgler, private nøgler, databaseforbindelser med adgangskode, tokens og webhooks i repositoryet og i pakkerne.

## Aktivering af udgivelse (fase 13)

1. Opret environment `release` med påkrævet godkendelse.
2. Sæt repository-variablen `SX_RELEASE_PUBLISH` til `true`.
3. Push et tag på en commit i `main`, fx `sx-fleet/v1.0.0`. Workflowet opretter et udkast, som gennemgås og udgives manuelt.

## Anbefalet branch-beskyttelse (konfigureres manuelt på GitHub)

Settings → Rules → Rulesets → New branch ruleset. Opret ét ruleset for `main` og ét for `develop` (eller ét med begge som mål).

| Indstilling | `main` | `develop` |
|---|---|---|
| Enforcement status | Active | Active |
| Target branches | `main` | `develop` |
| Restrict deletions | Ja | Ja |
| Block force pushes | Ja | Ja |
| Require a pull request before merging | Ja | Ja |
| – Required approvals | 1 (når der er flere udviklere, ellers 0) | 0 |
| – Dismiss stale approvals when new commits are pushed | Ja | Ja |
| – Require conversation resolution | Ja | Ja |
| – Allowed merge methods | Merge | Merge |
| Require status checks to pass | Ja | Ja |
| – Require branches to be up to date before merging | Ja | Ja |
| – Påkrævede kontroller | `Lint, tests og pakker`, `Migrationer (MariaDB 10.11)`, `Migrationer (MariaDB 11.4)`, `Migrationer (MySQL 8.4)` | Samme |
| Require linear history | Nej (vi bruger merge-commits) | Nej |
| Require signed commits | Valgfrit | Valgfrit |
| Bypass list | Ingen. Eventuelt kun repository-ejeren til nødsituationer | Samme |

Tags: opret et tag-ruleset for `sx-*/v*` med "Restrict creations", "Restrict updates" og "Restrict deletions", så kun ejeren kan oprette og flytte release-tags.

Kontrollernes navne skal stå præcis som ovenfor. GitHub foreslår dem i listen, når de har kørt mindst én gang.

## Krav til release-processen i fase 13

Før udgivelsen aktiveres, skal `release.yml` udvides, så den kontrollerer, at **netop den commit**, tagget peger på, har bestået alle påkrævede kontroller i `Verify` (de fire job ovenfor) på `main`. Det er ikke nok, at committen findes i `main`. Forslag: slå kørslerne for commit-SHA'en op via GitHub API'et (`actions: read`) og afbryd, hvis en påkrævet kontrol mangler eller ikke er `success`. Kravet står også i ADR-0039 og i `docs/architecture/udskudte-beslutninger.md` (U7).
