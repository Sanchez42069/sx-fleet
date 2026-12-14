# ADR-0001: Byg sx-fleet i sit eget repository

- **Status:** Accepteret
- **Dato:** 2026-12-14
- **Beslutningstager:** Projektejer (godkendelse af arkitektur, specifikation v1.0 og plan F0–F14)
- **Relaterede:** ADR-0002, reference/specifikation-v1.0/teknisk-arkitektur-og-udviklingsplan.md

## Kontekst
sx-fleet er et selvstændigt kommercielt produkt i SX Police Suite. Det skal virke uden Bifrost, ANPG og andre
SX-produkter og må ikke ændre eksisterende SX-resources uden særskilt godkendelse.

## Beslutning
- Repository `Sanchez42069/sx-fleet` (privat) med `main` (stabil), `develop` (integration) og
  `feature/<fase>-<emne>`-grene. Ændringer går via pull requests til `develop`. `main` opdateres ved udgivelser.
- Samme principper som sx-police: build-system, CI, ULID, millisekunder, ingen sletning af forretningsdata,
  outbox/inbox, server-autoritet, kundens konfiguration bevares.
- Én resource: `resources/sx-fleet`. ESX er første framework. QBCore/Qbox forsinker ikke ESX-udgaven.

## Konsekvenser
- Positive: uafhængig udgivelse og versionering. Ingen risiko for at ændre sx-police ved et uheld.
- Negative: delt kode skal synkroniseres bevidst (ADR-0002).

## Alternativer, der blev overvejet
| Alternativ | Hvorfor fravalgt |
|---|---|
| Ny resource i sx-police-monorepoet | Strider mod kravet om selvstændighed og om ikke at ændre eksisterende SX-resources |

## Verifikation
`tools/tests/build/repo.test.mjs` bygger sx-fleet og afviser filer og tabelnavne fra andre SX-produkter.
`tools/tests/build/boot_fleet.lua` starter sx-fleet alene uden andre SX-produkter.
