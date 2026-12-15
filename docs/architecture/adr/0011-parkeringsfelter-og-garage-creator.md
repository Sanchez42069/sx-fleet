# ADR-0011: Parkeringsfelter og Garage Creator

- **Status:** Accepteret (projektejeren, 14. december 2026). Parkeringsfelterne i F5b, Garage Creator i F5c.
- **Dato:** 2026-12-14
- **Relaterede:** ADR-0008 (nøgleskab og automatisk parkering), ADR-0010 (omprioritering)

## Parkeringsfelter
1. En parkeringsplads er et roteret rektangulært felt: midtpunkt (x, y, z), bredde, længde, rotation og
   højdetolerance (etage). Ikke et enkelt koordinat.
2. Pladser er ikke permanent tildelt bestemte køretøjer. Alle kompatible, ledige pladser på stationen kan bruges.
   En plads kan valgfrit begrænses til bestemte køretøjskategorier. Pladsen tilhører stationen: et køretøj har kun
   en aktuel plads, når det er registreret som parkeret der. Biler bytter aldrig plads, og en bil på værksted
   reserverer ingen plads (præciseret 15. december 2026).
3. Automatisk aflevering kræver, at
   - hele køretøjets grundflade (de fire hjørner af modellens dimensioner) ligger inden for feltet med en lille,
     konfigurerbar tolerance. Det er ikke nok, at midtpunktet er i feltet,
   - køretøjets retning passer med feltet inden for en konfigurerbar vinkel. Forlæns og baglæns parkering
     accepteres begge (retning ± 180°),
   - køretøjet holder stille og er forladt i en fast tid,
   - pladsen ikke er optaget eller reserveret af et andet køretøj,
   - køretøjet er på den rigtige etage (højden inden for feltets højdetolerance),
   - køretøjet er kompatibelt med pladsen.
4. Holder bilen stille og forladt i et felt, men er ikke parkeret korrekt, får føreren en enkel besked: "Ret
   parkeringen".
5. Ved korrekt parkering gemmes bilens faktiske position, rotation, aktuelle plads og stand. Bilen teleporteres
   ikke og rettes ikke op.
6. Den gamle plads frigives, når bilen forlader den.
7. Bilen er først ledig for næste betjent, når nøglen også hænger i skabet, og bilen er driftsklar.
8. Fleet håndterer selv felterne. Ingen obligatorisk afhængighed af PolyZone eller andre zonescripts.

## Garage Creator
1. Et visuelt værktøj i spillet, inspireret af en map editor, hvor man ser præcis, hvad man placerer. Serverejeren
   skal ikke finde koordinater eller redigere konfigurationsfiler.
2. Indhold: politikredse og stationer, garageområder, parkeringsfelter (med gennemsigtig prøvebil og valgfri
   model), position, rotation, højde, bredde og længde, kopiering, rækker med valgfrit antal og afstand,
   automatisk nummerering, redigering og sletning, valgfri køretøjskategorier pr. plads, nøgleskabe,
   administrationscomputere, værkstedsområder og bjærgningspunkter, forhåndsvisning og test før gemning, fortryd og
   annullér, import og eksport af stationer som JSON.
   Garageområdet er en polygon, der tegnes hjørne for hjørne (ejerens ønske 15. december 2026). Parkeringsfelterne
   er fortsat rektangler, fordi kontrollen af bilens grundflade bygger på dem.
3. Uafhængig af maps og MLO'er. Understøtter underjordiske garager og parkeringshuse med flere etager.
4. Ingen obligatoriske eksterne placeringsscripts. Prøvebiler er lokale entities, aldrig flådekøretøjer.
5. Ændringer gælder uden servergenstart.
6. Køretøjer og historik går aldrig tabt ved redigering. En plads med en bil på kan flyttes, men ikke slettes, før
   bilen er flyttet. Et køretøj på en slettet plads bliver stående, hvor det er.
7. Kun administratorer (ACE `sx-fleet.admin`) kan bruge værktøjet. Serveren kontrollerer alt, der gemmes.
8. Stationer oprettet i værktøjet gemmes i Fleets egne tabeller. `config/garage.lua` virker fortsat og kan
   importeres én gang.
