# ADR-0003: Lås referencerne i repositoryet, uden for kundepakken

- **Status:** Accepteret
- **Dato:** 2026-12-14
- **Beslutningstager:** Projektejer
- **Relaterede:** reference/README.md

## Kontekst
Produktspecifikation v1.0, teknisk arkitektur, udviklingsplan F0–F14, den endelige simulation S14 og de
godkendte beslutninger er grundlaget for udviklingen og må ikke ændres utilsigtet.

## Beslutning
- `reference/simulation-s14/` og `reference/specifikation-v1.0/` med en `SHA256SUMS` pr. mappe.
- `npm run check:reference` og en test kontrollerer checksummerne. Build kontrollerer, at intet fra `reference/`
  og ingen kopi af S14 kommer med i pakken, og at referencerne er uændrede efter en build.
- En ny godkendt version lægges i en ny mappe. Eksisterende filer ændres ikke.

## Verifikation
`tools/check-reference.mjs`, `tools/tests/sha256sums.test.mjs`, `tools/tests/build/repo.test.mjs`.
