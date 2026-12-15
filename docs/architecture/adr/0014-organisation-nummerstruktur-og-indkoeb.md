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
4. **Vognnummer:** konfigurerbart format, standard `{series} {kreds} {n}` med 2 cifre (Bravo 11 01, Mike Kilo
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

## Sammenligning med de eksisterende kategorier (ingen ændres uden godkendelse)

| Eksisterende | Serie | Model | Dokumentet | Vurdering |
|---|---|---|---|---|
| bravo "Almen" | Bravo | police, police2 | Beredskab – uniformeret (B) | Passer. Navnet kan blive "Uniformeret patruljevogn" |
| hotel "Hundevogn" | Hotel | policet | Hunde – hundevogn (H) | Passer |
| mikekilo "Civil" | Mike Kilo | police4, fbi | Færdsel – civil (MK) | Passer. Hører til Færdsel |
| mike "Motorcykel" | Mike | policeb | Færdsel – motorcykel (M) | Passer |
| lima "Indsatsleder" | Lima | police3 | Ledelse (L) | Passer |
| kilo "Kriminaltekniker" | Kilo | policet | Efterforskning – civil (K) | **Navn og model afviger** |
| kilolima "Kriminaltekniker (Kilo Lima)" | Kilo Lima | policet | Efterforskning – civil specialvogn (KL) | **Navnet afviger** |
| foxtrot "Foxtrot" | Foxtrot | fbi2 | Luftstøtte – helikopter (F) | **Konflikt: bil i dag, helikopter i dokumentet** |
| rp "Reaktionspatruljen" | (ingen) | riot | (ikke nævnt) | Beholdes, forslag: under Beredskab |
| (ny) Færdsel – uniformeret | Bravo | (vælges) | Færdsel – uniformeret (B) | Ny kategori. Deler Bravo-tælleren |

## Konflikter og åbne spørgsmål
1. **Foxtrot:** i dag en bil (fbi2; i S14 en mandskabsvogn), i dokumentet en helikopter. Forslag: behold den
   eksisterende kategori og tilføj en ny kategori "Helikopter" i afdelingen Luftstøtte. Hvis begge bruger serien
   Foxtrot, deler de tæller, og numrene er stadig unikke.
2. **Kilo og Kilo Lima:** i dag "Kriminaltekniker" med en varevogn (policet), i dokumentet civil efterforskning.
   Kræver godkendelse af nyt navn og modeller.
3. **Tæller pr. kreds:** dokumentet bruger den eksisterende tæller (pr. bogstavkode, på tværs af kredse). Ønskes
   numrene talt pr. kreds (Bravo 11 01 og Bravo 09 01 samtidig), er det en ny valgmulighed, som kræver godkendelse.
4. **Radio ID til eksisterende køretøjer:** forslag: migrationen giver eksisterende køretøjer et Radio ID fra
   intervallet. Vognnummer og plade ændres ikke.
5. **Kaldesignal i spec v1.0:** spec v1.0 bruger flere steder "kaldesignal" om vognnummeret. Fremover er
   vognnummer køretøjets nummer, og kaldesignal er patruljens.
6. **Indkøb i S14:** S14 har rekvisitioner med godkendelse, bestilling, opbygning og levering. F7 bruger kun
   direkte køb med en valgfri leveringstid. Godkendelser er udskudt (ADR-0012).
