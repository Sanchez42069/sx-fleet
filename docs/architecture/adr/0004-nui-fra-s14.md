# ADR-0004: Byg portalen på S14 uden nyt designsprog

- **Status:** Accepteret
- **Dato:** 2026-12-14
- **Beslutningstager:** Projektejer
- **Relaterede:** ADR-0003

## Kontekst
Den godkendte simulation S14 er designreferencen. NUI kører i FiveMs indbyggede Chromium (CEF), som er ældre
end en almindelig browser.

## Beslutning
- `web/portal.css` er S14's tokens, skal (sidebar, header) og kort uændret. Testpanelet og simulationens data
  kommer ikke med.
- S14 bruger CSS-funktionen `light-dark()`, som kræver Chromium 123. Den er skrevet ud som to temaer
  (`:root` og `:root[data-ui=dark]`) med præcis de samme farver.
- Skrifttypen Inter hentes ikke fra internettet. Siden bruger Inter, hvis den findes, ellers systemskrift.
- Kun et neutralt mærke. Kunden kan lægge sit eget logo i `web/brand/`. Ingen officielle myndighedslogoer.
- Brugerfladen åbnes først, når serveren har godkendt adgangen. Klienten får kun afgørelser til visning.

## Verifikation
`resources/sx-fleet/tests/test_fleet.lua` afviser `light-dark()`, simulationsmarkører og eksterne ressourcer.
Build afviser `window.SIM` og kopier af S14. `boot_fleet.lua` viser, at portalen ikke åbnes uden serverens ja.
