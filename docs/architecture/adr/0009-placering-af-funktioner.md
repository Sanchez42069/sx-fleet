# ADR-0009: Placering af funktioner – nøgleskab, ved bilen, værksted og portal

- **Status:** Accepteret (projektejeren, 14. december 2026). F5 og F5b.
- **Dato:** 2026-12-14
- **Relaterede:** ADR-0008 (nøgleskab og automatisk parkering)

## Beslutning
Den daglige brug skal være simpel. Funktionerne placeres efter, hvem der bruger dem, og hvor:

| Sted | Hvem | Indhold |
|---|---|---|
| Nøgleskab (F5b) | Betjente | Tag og aflever nøgle, enkel oversigt over tilgængelighed |
| Ved bilen (ox_target "Materiel og udstyr") | Betjente | Kontrol af materiel (optælling) og fejlmelding af udstyr. Fra F5b også fejl på bilen |
| Værksted (ox_target "Værksted" på bilen i et værkstedsområde pr. station i `garage.lua`) | Mekaniker, flådeansvarlig | Eftermontering, afmontering, reparation af udstyr, genopfyldning. Fra F5b også reparation og frigivelse |
| Bilen ude i byen (ox_target, F5b) | Mekaniker, flådeansvarlig | Bjærg til værksted |
| Administrationsportal (`/fleet`) | Flådeansvarlig, ledelse, mekaniker, admin | Køretøjer med stamkort, katalog og udstyrsprofiler (kun visning til F11). Fra F5b tilbagekaldelse af glemte nøgler |

- Indlevering til værkstedet sker i F5b ved at parkere og forlade bilen i værkstedsområdet.
- Udleveringsterminalen bygges ikke videre ud. Den erstattes af nøgleskabet i F5b.
- Interaktionen ved bilen bruger kun ox_target (projektejerens valg). Fleet starter stadig uden ox_target, men så er
  interaktionen ved bilen ikke tilgængelig. Det er en bevidst afvigelse fra sx-police ADR-0036, hvor ox_target er
  en valgfri genvej ved siden af tasten E.
- Serveren kontrollerer altid afstand til bilen, værkstedsområdet og rettigheder. Klientens target-menu er kun en
  genvej.
