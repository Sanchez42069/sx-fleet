# ADR-0010: Omprioritering – kerneloopet først, sekundære funktioner på pause

- **Status:** Accepteret (projektejeren, 14. december 2026)
- **Dato:** 2026-12-14
- **Relaterede:** ADR-0008, ADR-0009, ADR-0011

## Baggrund
Udviklingen var begyndt at bruge tid på sekundære funktioner (værksted, materiel, service, bjærgning, udstyr), før
den grundlæggende brugeroplevelse var færdig. SX Fleet skal først og fremmest være et flådestyringssystem.

## Beslutning
1. **Prioritet 1 – kerneloopet og Garage Creator.** Betjenten går til nøgleskabet, tager en nøgle, finder bilen,
   låser op og kører patrulje, kommer tilbage, parkerer på en valgfri, kompatibel og ledig plads, systemet
   registrerer parkeringen og gemmer bilens faktiske placering og stand, betjenten hænger nøglen i skabet, og
   bilen er ledig for næste betjent, hvis den er driftsklar. Samtidig skal serverejere kunne oprette stationer,
   parkeringsfelter og nøgleskabe i spillet (Garage Creator, fremrykket fra F12 til F5c).
2. **Prioritet 2 – administrationsportalen.** Professionel brugerflade til flåde, køretøjsregister, stationer,
   historik, indkøb og økonomi. Designet gennemgås side for side, før det færdigimplementeres.
3. **Prioritet 3 – indkøb og økonomi.** Køb af køretøjer, budgetter, økonomisk historik, fordeling mellem
   stationer, salg og udfasning, administration af køretøjskataloget.
4. **På pause:** videre udvikling af værksted, materiel, service, bjærgning og avanceret udstyr. Det eksisterende
   arbejde bevares. Det vurderes senere, om funktionerne skal laves, som de var planlagt.
5. Sekundære funktioner må aldrig stå i vejen for den almindelige flåde. Manglende konfiguration af materiel,
   udstyr eller værkstedsområder må ikke gøre det umuligt at tage, køre og aflevere en bil.
6. Funktioner implementeres ikke, bare fordi de står i den gamle plan.
7. Multiplayer-tests blokerer ikke udviklingen. De samles i `docs/fxserver-test/aabne.md` til en senere testrunde.

## Konsekvenser
- Den reviderede plan står i `docs/udviklingsplan.md`. Den låste plan i `reference/specifikation-v1.0/` ændres
  ikke.
- `Modules.Equipment` er slået fra som standard. Værkstedsområder er valgfri: uden dem vises ingen
  værkstedshandlinger. Service spærrer kun, når kunden selv vælger det.
