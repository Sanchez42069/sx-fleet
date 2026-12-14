# ADR-0005: Hold integrationer valgfri og følsomme API'er lukkede

- **Status:** Accepteret
- **Dato:** 2026-12-14
- **Beslutningstager:** Projektejer (godkendelse 14. december 2026)

## Beslutning
- Alle integrationer er valgfrie (`Integrations` i config). sx-fleet starter og virker uden dem.
- Følsomme API-opslag kræver både rettighedskontrol og kontrol af den kaldende resource (`Api.Allowed`,
  tom som standard).
- Udgående events med civile politibiler, pladehistorik, patruljer eller udstyr sendes aldrig til alle klienter
  (`-1`) og aldrig i state bags. Kun til spillere med rettighed.
- Integrationer med andre SX-produkter bygges i F13. Ingen eksisterende SX-resource ændres uden særskilt
  godkendelse. Konkrete integrationsbehov (fx en ekstern kilde til ANPG's hotlister) præsenteres før F13.

## Verifikation
Review af hver integration i F13. Fra F1 tester boot-testen, at følsomme events kun går til spillere med adgang.
