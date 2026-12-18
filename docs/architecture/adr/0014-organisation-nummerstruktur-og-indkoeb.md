# ADR-0014: Politikredse, nummerstruktur, afdelinger og udstyr (grundlag for F7)

- **Status:** Accepteret som grundlag (projektejeren, 15. december 2026). Prototypen af indkøbet gennemgås før
  implementering. Punkterne under "Konflikter" afgøres af projektejeren.
- **Dato:** 2026-12-15
- **Relaterede:** Tillæg 1 (`docs/specifikation/`), ADR-0010, ADR-0012, ADR-0013, spec v1.0 afsnit 3

## Beslutning
1. **Politikredse:** alle 12 danske kredse (Danmarks Statistik, nr. 01–12) medfølger i config. Serverejeren
   bestemmer aktive kredse, stationer, afdelinger og indkøbssteder.
2. **Indkøbssted bestemmer kredsen.** Indkøbsstedet er den modtagende station: hver station hører til én kreds.
   Spilleren vælger aldrig kreds, og spillerens position bruges ikke. Stationens `district` bliver nøglen til
   en kreds i config (`Districts`). Nøglen er den samme som kontoens navn i F6 (`district:<nøgle>`), så
   eksisterende konti ikke flyttes.
3. **Afdelinger er filtre:** en afdeling viser kun sine tilladte kategorier og modeller. En kategori kan bruges af
   flere afdelinger, og flere kategorier kan dele bogstavkode.
4. **Vognnummer:** konfigurerbart format, standard `{series} {kreds} {n}` (tillæg 18. december 2026: standarden er nu `{series} {district}-{n}`, fx Bravo 11-01, efter ejerens ønske; eksisterende vognnumre ændres ikke) med 2 cifre (Bravo 11 01, Mike Kilo
   09 26). Den eksisterende tæller genbruges uændret: én tæller pr. bogstavkode (`unit:<serie>`), fælles for alle
   kategorier med samme kode. Derfor kan to kategorier med samme kode aldrig få samme vognnummer, og databasens
   unikke nøgle på vognnummeret er den sidste beskyttelse. Nummeret tildeles først ved det gennemførte køb.
5. **Ingen omnummerering:** eksisterende køretøjer beholder deres vognnummer (fx Bravo 01). Nye køretøjer i samme
   serie fortsætter tælleren (Bravo 11 05). Et vognnummer ændres heller ikke, når et køretøj flyttes til en anden
   kreds, og genbruges aldrig efter salg eller udfasning.
6. **Fem adskilte oplysninger:** permanent køretøjsidentitet (vehicle_uid og stelnummer), vognnummer,
   registreringsnummer (plade), Radio ID og patruljens aktive kaldesignal. Radio ID er et nyt, unikt felt i Fleet
   (konfigurerbart interval) og afledes ikke af vognnummeret. Kaldesignalet tilhører patruljen, ikke køretøjet, og
   gemmes ikke af Fleet.
7. **Udstyr:** tre tilstande pr. kategori: standard (monteres ved køb), tilvalg (kan vælges, mod pris) og ingen.
   Modellens faktiske kompatibilitet respekteres oven i reglen: fastmonteret udstyr er altid med, og en model, der
   ikke kan have udstyret, får det aldrig. Reglerne valideres på serveren ved køb og eftermontering.
8. **ANPG (aftalt):** ikke for Beredskab, ikke for civile køretøjer (også civil færdsel), kun tilvalg for
   godkendte uniformerede færdselsvogne. Kunden kan ændre reglerne.
9. **Eftermontering og afmontering** sker senere fra køretøjets stamkort uden værkstedssystem (værksted er på pause).
10. **Indkøb:** afdeling → køretøj → kompatibelt ekstraudstyr → bekræft → betaling med F6 (reservation, betales ved
    levering) → automatisk registrering → i flåden og nøgleskabet, når køretøjet er klar til udlevering. Ingen
    godkendelsesproces endnu.
11. **Salg og udfasning:** køretøjet arkiveres, historikken bevares, og et salg indtægtsføres på kontoen, der
    finansierede køretøjet.
12. **Integrationer:** Fleet ejer køretøjets registrerede oplysninger og udstyr. Bifrost, ANPG og Pace Track virker
    fortsat selvstændigt og kan senere læse fra Fleets API. Ingen ændringer i andre SX-resources nu.

## Afgjort af projektejeren 15. december 2026
1. **Foxtrot er helikopter** (som i Danmark). Standardkategorien `foxtrot` bliver "Helikopter" i afdelingen
   Luftstøtte (type heli). Eksisterende køretøjer i kategorien beholder model, vognnummer og historik. Ændringen
   gælder kun nye køb.
2. **Kilo og Kilo Lima** hedder fortsat "Kriminaltekniker" og "Kriminaltekniker (Kilo Lima)" og hører til
   afdelingen Efterforskning.
3. **Ny kategori "Uniformeret færdselsvogn"** med bogstavkoden Bravo i afdelingen Færdsel. **Reaktionspatruljen**
   hører til Beredskab.
4. **Tæller pr. bogstavkode og politikreds** (`unit:<serie>:<kreds>`): Bravo 11 01 og Bravo 09 01 kan findes
   samtidig. Kategorier med samme bogstavkode deler stadig tæller i samme kreds. Formatet skal indeholde `{kreds}`,
   når tælleren er pr. kreds (kontrolleres ved start), så to vognnumre aldrig kan blive ens. Den gamle tæller pr.
   serie og de eksisterende vognnumre (fx Bravo 01) bevares uændret.
5. **Radio ID:** migrationen giver eksisterende køretøjer et unikt Radio ID fra intervallet. Vognnummer og plade
   ændres ikke.

## Kategorier før og efter

| Kategori | Før | Efter | Afdeling |
|---|---|---|---|
| bravo | Almen, Bravo | Uniformeret patruljevogn, Bravo | Beredskab |
| rp | Reaktionspatruljen | uændret | Beredskab |
| faerdsel (ny) | – | Uniformeret færdselsvogn, Bravo | Færdsel |
| mikekilo | Civil, Mike Kilo | Civil færdselsvogn, Mike Kilo | Færdsel |
| mike | Motorcykel, Mike | uændret | Færdsel |
| hotel | Hundevogn, Hotel | uændret | Hundeafdelingen |
| lima | Indsatsleder, Lima | uændret | Ledelse |
| kilo, kilolima | Kriminaltekniker | uændret | Efterforskning |
| foxtrot | Foxtrot (fbi2) | Helikopter, Foxtrot | Luftstøtte |

Kunden kan ændre alle navne, koder, modeller, afdelinger og regler i config.

## Implementering (F7, 15. december 2026)

- Indkøbsstedet er den modtagende station. Stationens `district` matches mod `Districts` (nøgle, navn eller
  nummer).
- Standardprofilen i `Models` har nu Bifrost som "kan monteres" i stedet for fastmonteret, så kategoriens regel
  afgør, om Bifrost monteres ved køb. Eksisterende køretøjer er uændrede (udstyret blev kopieret ved oprettelsen).
- Modeller får `label`, `price` og `image` i `Models`. En model med kun disse felter bruger standardprofilens udstyr.
- Køb reserverer beløbet sammen med ordren. Ved levering betales reservationen, og køretøjet registreres i samme
  transaktion. Uden ledig plads eller krog venter ordren. Betaling med ukendt udfald afstemmes i Økonomi, før
  ordren leveres. Annullering frigiver reservationen og bruger intet vognnummer.
- Nummerplader følger noten fra 14. december 2026 (AB12345, tilfældige, unikke, aldrig genbrugt).
- Salg og flytning sker fra stamkortet. Udfasning uden salg er en salgspris på 0 kr.
- Vognnummeret er køretøjets identitet og følger med ved flytning til en anden kreds. Salgsindtægten går til den
  konto, der betalte (finansieringskontoen), også efter en flytning. Bekræftet ved testen 15. december 2026.
- Kundens `Models` flettes med standarderne. `Categories` og `Departments` flettes ikke, så en kunde kan fjerne
  kategorier og afdelinger.
- Extras: flådekøretøjer har alle extras slået fra (`Purchase.ExtrasOff`), undtagen dem, der er knyttet til monteret
  udstyr (`Models.<model>.extras`) eller sat som standard på modellen (`Models.<model>.standardExtras`). Godkendt
  15. december 2026.
- `Purchase.DefaultModels = false` fjerner standardmodellerne fra kataloget (godkendt 15. december 2026).

## Samlet bestilling (F7b, godkendt 15. december 2026)

- En bestilling (`batch_no`) består af ordrelinjer, én pr. køretøj, hver med sin egen reservation. Hele
  bestillingen kontrolleres og reserveres i én transaktion i Fleets database. Reservationer er Fleets egen
  bogføring, så det er atomisk, også ved ESX-konti. Betalingen til en ekstern konto sker først ved levering, ét
  køretøj ad gangen, og antages ikke at være atomisk: den følger F6 (pending, unknown og afstemning).
- Levering og annullering sker pr. køretøj. Leverede køretøjer påvirkes aldrig af en annullering.
- Ingen godkendelsesflow og ingen indkøbsadministration ud over dette.
- ANPG kræver Bifrost (`Equipment.anpg.requires`). Reglen gælder kun i Fleet. SX-produkterne virker fortsat
  selvstændigt.
