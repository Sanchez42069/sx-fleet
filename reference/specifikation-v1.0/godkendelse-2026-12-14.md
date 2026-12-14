# Godkendelse af specifikation v1.0, teknisk arkitektur og udviklingsplan

**Dato:** 14. december 2026. Projektejeren godkendte produktspecifikation v1.0, den tekniske arkitektur og udviklingsplanen
F0–F14 og gav lov til at påbegynde F0. Teksten i `teknisk-arkitektur-og-udviklingsplan.md` er eksporteret, før
godkendelsen blev skrevet ind, og står derfor som "afventer godkendelse". Denne fil er godkendelsen.

## Afsluttende tekniske præciseringer (bindende)

### Garagemotor
Koblingen mellem vehicleUid og entity er ikke alene beskyttelse mod dubletter. Det skal sikres, at:
- der højst findes ét fysisk køretøj pr. vehicleUid,
- en gammel entity ikke efterlades, når en ny oprettes,
- forsinkede `entityRemoved`-hændelser ikke påvirker et nyt køretøj,
- genbrug af NetID ikke giver forkert identifikation,
- uklar entity-status giver kontrolleret afklaring, aldrig automatisk oprettelse af endnu et køretøj,
- udleverede køretøjer ikke fjernes af den dynamiske garagemotor.

### Persistens
Grundlæggende lagring og genskabelse af køretøjets stand er en del af F1. F3 udvider med fuld telemetri,
kilometertæller, kørebog, service og detaljerede skaderapporter. Ingen midlertidige løsninger i garagemotoren, der
reparerer eller optanker automatisk.

### Idempotens
Den almindelige idempotensperiode på 10 minutter er ikke den eneste beskyttelse af permanente forretningshandlinger.
Betalinger, registreringer, delleveringer og andre permanente handlinger beskyttes vedvarende mod gentagelse gennem
egne identiteter, databaseregler og transaktionshistorik. Ukendte eksterne betalingsresultater gentages aldrig
automatisk.

### Integrationer
Alle følsomme API-opslag har rettigheds- og resourcekontrol. Udgående integrationshændelser med oplysninger om civile
politibiler, nummerpladehistorik, patruljer eller udstyr broadcastes aldrig til almindelige klienter. Ved import fra
ESX `owned_vehicles` verificeres konkret, at det eksisterende garagescript ikke længere kan udlevere køretøjet. En
ændring af `stored` eller `parking` er ikke nødvendigvis nok på alle servere. Kan det ikke garanteres, bruges status
*afventer frigivelse*.

### Opdateringer
Alle kundens konfigurationsfiler bevares ved opdatering (`config.lua`, `access.lua`, `garage.lua`,
`adapters_custom.lua` og øvrige brugerdefinerede konfigurationer), og det samme gælder stationsopsætninger og
indstillinger i databasen.

## Udviklingsplan
- F0–F14 er godkendt.
- Den permanente garagemodel er en eksplicit eksperimentel leverance (F1b, efter målinger), så den ikke glemmes.
- ESX er første udgivelse. QBCore og Qbox må ikke forsinke en færdig og stabil ESX-version.
- Integrationer med SX-produkterne håndteres i F13. Ingen eksisterende SX-resources ændres uden særskilt godkendelse.

## Arbejdsform
Effektiv proces. Erfaringer og afklarede beslutninger fra sx-police genbruges. Automatiske tests og korte praktiske
kontroller frem for lange manuelle testrunder. F0, F1 og F2 har højeste prioritet.
