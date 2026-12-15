# Udviklingsplan

Godkendt 14. december 2026 sammen med produktspecifikation v1.0 og den tekniske arkitektur. De låste originaler
ligger i `reference/specifikation-v1.0/`. Denne fil er arbejdsudgaven: status opdateres her, aldrig i `reference/`.

## Revideret plan (14. december 2026, ADR-0010, ændret ved ADR-0012)

SX Fleet er først og fremmest et flådestyringssystem. Kerneloopet og Garage Creator kommer først, derefter
administrationsportalen og så indkøb og økonomi. Sekundære funktioner er sat på pause. Multiplayer-tests blokerer
ikke udviklingen (samles i `docs/fxserver-test/aabne.md`).

### Prioritet 1 – kerneloopet og Garage Creator

| Fase | Indhold | Status |
| --- | --- | --- |
| F0–F5 | Fundament, register, garagemotor, nøgler og lås, stand, værksted, udstyr (valgfrit) | Færdig |
| F5b Nøgleskab og automatisk aflevering | Nøgleskab (S15), parkeringsfelter som roterede rektangler med kontrol af hele grundfladen, retning (forlæns og baglæns), etage, ledig og kompatibel plads, "Ret parkeringen", faktisk position gemmes, nøglen afleveres i skabet | Færdig (PR #7) |
| F5c Garage Creator | Visuel editor i spillet: stationer, felter, rækker, kopiering, nummerering, nøgleskabe, computere, værksteds- og bjærgningspunkter, test før gemning, fortryd, JSON. Gemmes uden genstart | Færdig (PR #8, godkendt 15. december 2026) |
| F5d Første brugbare version | Kerneloopet gennemtestet på testserveren med én spiller, fejlbeskeder, robusthed, installationsvejledning. Udgives som første brugbare version | Efter F5c |

### Prioritet 2 – administrationsportal, økonomi og indkøb (ADR-0012, 15. december 2026)

| Fase | Indhold |
| --- | --- |
| F6 Økonomi | Budgetter, konti på kreds- og stationsniveau, tildeling og overførsel, ESX society-konti, transaktionshistorik, økonomisiden i portalen, fundament for køb og salg. Prototype til gennemgang først |
| F7 Køb og salg af køretøjer (ADR-0014, tillæg 1) | Køb af køretøjer, levering på en ledig plads, tilfældige nummerplader (AB12345, `docs/noter.md`), fordeling mellem stationer, salg og udfasning, administration af køretøjskataloget |

### Vurderes senere (ikke planlagt)

Værksted, materiel, service, bjærgning og avanceret udstyr (eksisterende arbejde bevares), registrering og
efterlysning, avancerede nøgler, kort og blips, integrationer med SX-produkter, QBCore og Qbox, permanent
garagemodel (F1b). De tages kun op, når de skaber værdi.

## Status

| Fase | Status |
|---|---|
| F0 Fundament | Færdig (PR #1, kontrolleret på FXServer 14. december 2026) |
| F1 Register, stationer og garagemotor | Færdig (PR #2, kontrolleret på FXServer 14. december 2026) |
| F2 Udlevering og nøgler | Færdig (PR #3, grundforløbet kontrolleret på FXServer med én spiller) |
| F3 Stand, kilometer og brændstof (enkel) | Færdig (PR #4, kontrolleret på FXServer) |
| F4 Værksted og bjærgning | Færdig (PR #5, kontrolleret på FXServer). Videre udvikling på pause |
| F5 Katalog og udstyr | Færdig (PR #6, modulet Udstyr slået fra som standard). Videre udvikling på pause |
| F5b Nøgleskab og automatisk aflevering | Færdig (PR #7, kontrolleret på FXServer med én spiller) |
| F5c Garage Creator | Færdig (PR #8, godkendt 15. december 2026) |
| F6 Økonomi | Færdig (PR #9, kontrolleret på FXServer med én spiller 15. december 2026) |
| F7 Køb og salg | Pull request (`feature/f7-koeb-salg`). Prototypen godkendt 15. december 2026 |

## Oprindelig plan (historik)

Tabellen herunder er den godkendte plan fra 14. december 2026 (formiddag). Den er afløst af den reviderede plan
ovenfor og står kun som historik.


| Fase | Formål | Funktionalitet | Afhænger af | Leverancer | Fungerende i FiveM |
| --- | --- | --- | --- | --- | --- |
| F0 Fundament | Et byggeklart repository | Repository, CI, sync af delte pakker, build, migrationer, config, locale, statuskommando, NUI-skal, ACE-administrator | – | sx-fleet starter på testserveren og opretter tabeller | Resourcen starter, migrerer og viser status |
| F1 Register, stationer og garage | Flåden findes i verden | Identiteter, vognnummerserier, stelnumre, stationer og pladser fra config, klassisk og dynamisk garagemotor, genstart | F0 | Oprettelse af køretøjer som administrator, køretøjer på pladser | Køretøjer indlæses og fjernes på Vestby uden dubletter |
| F1b Permanent garagemodel (eksperimentel) | Måle om permanent tilstedeværelse kan bære | Prototype af den permanente model bag config, målinger af entities, netværk og hukommelse på testserveren, beslutningsoplæg | F1 + målinger | Målerapport og anbefaling. Slås ikke til som standard uden godkendelse | Kun som forsøg |
| F2 Udlevering og nøgler | Hverdagsflowet | Terminal ved bil og station, udlevering, aflevering, overdragelse, virtuelle nøgler og lås, historik, rollekobling fra esx\_policejob | F1 | **Første testserverversion** | Betjente henter og afleverer patruljevogne |
| F3 Stand og telemetri | Intet nulstilles | Skader, km med værn, brændstof, kørebog, service | F2 | Stand følger køretøjet gennem genstart | Ja |
| F4 Værksted og bjærgning | Reparation og bjærgning | Arbejdsordrer, taksering, gratis og betalt reparation, bjærgning, midlertidig adgang | F3 | Værkstedsflow (uden økonomi til F6) | Ja |
| F5 Katalog og udstyr | Udstyr pr. model og køretøj | Katalog, udstyrsprofiler, installation, driftsstatus, materiel, optælling | F1 | Udstyr påvirker driftsklar | Ja |
| F6 Økonomi | Penge og godkendelser | Konti, betalinger, bevillinger, afstemning, ESX society-konti, forpligtelsesregler ved profilskift | F0 | Værksted og udstyr bogføres | Ja |
| F7 Indkøb | Flåden kan vokse | Rekvisition, godkendelse, opbygning, levering, delleveringer, salg og udfasning | F5, F6 | Ny bil leveres på en plads | Ja |
| F8 Registrering og efterlysning | Plader og efterlysninger | Omregistrering, pladehistorik, pladecache, efterlysning | F6 | Pladecache klar til ANPG | Ja |
| F9 Avancerede nøgler | Realistisk nøglehåndtering | Hoved-, reserve- og erstatningsnøgler, nøgleskab som terminalfane | F2, F6 | Realistisk profil komplet for nøgler | Ja |
| F10 Kort og blips | Flåden på kortet | Blips pr. kategori, filtrering pr. modtager, ændringer, sidst kendt position | F2 | Netværksmåling af blips | Ja |
| F11 Portal og administration | Samlet portal | Overblik, Historik, Indstillinger, profiler, roller, reservationer, import, ekstern logning | F1–F10 | Portal svarende til S14 | Ja |
| F12 Placeringsværktøj | Installation på andre servere | Værktøj i spillet, eksport og import af opstillinger, garageparametre | F1, F11 | Stationer oprettes uden config-redigering | Ja |
| F13 Integrationer | Samspil med SX-produkter | Handshake, Bifrost (identitet, patruljekobling, fjernelse), omik\_polititablet, ANPG-hotlister, udstyrscheck. Integrationsbehov forelægges først | F8, F10 | Integrationstests med begge produkter tændt og slukket | Ja |
| F14 QBCore og Qbox | Flere frameworks | Frameworkadaptere og kontrakttests | F13 | Fleet kører på QB-baserede testservere | Ja |

Første testserverversion er efter F2. F0, F1 og F2 har højeste prioritet. ESX er første udgivelse, og QBCore/Qbox
(F14) må ikke forsinke en stabil ESX-version.

## Ændring 14. december 2026: nøgleskab og automatisk parkering (F5b)

Den almindelige udleveringsterminal erstattes for betjente af et interaktivt nøgleskab, og afleveringen af bilen
sker automatisk ved korrekt parkering på en ledig Fleet-plads. Aflevering af nøglen er en separat handling i
nøgleskabet. Beslutningen står i `reference/beslutning-noegleskab-2026-12-14/beslutning.md` og ADR-0008. Den
implementeres som F5b lige efter F5 og før F6, så resten af planen bygger på den nye arbejdsgang.

Placeringen af funktionerne følger ADR-0009: nøgleskab (kun nøgler og tilgængelighed), ved bilen via ox_target
(materiel og fejlmelding), værksted via ox_target i et værkstedsområde, administrationsportal (stamkort, katalog og
udstyrsprofiler). F5 placerer sine egne funktioner sådan. F5b flytter resten:

- Nøgleskabet erstatter udleveringsterminalen helt.
- Automatisk parkering. Parkering i et værkstedsområde opretter arbejdsordren.
- Reparation og frigivelse flyttes til værkstedstarget, og bjærgning bliver target på bilen ude i byen.
- Fejlmelding af bilen flyttes til "Materiel og udstyr" ved bilen.
- Tilbagekaldelse af glemte nøgler sker i portalen.

Tidspunktet (F5b efter F5 og før F6) er godkendt af projektejeren 14. december 2026.

## Brugerflade

S14 er den visuelle reference. F0-portalen er kun en skal og redesignes ikke. Politilogoet (organisationens logo,
konfigurerbart i `Organisation.logo`) og brugerprofilen nederst i sidemenuen kommer tilbage, efterhånden som
skærmene overføres fra S14 (F2 og frem, samlet i F11).

## Databasen

Fleet administrerer udelukkende sine egne tabeller (`sx_fleet_*`), håndhævet af databasevagten (ADR-0002).
Bifrosts tabelnavne under præfikset er reserveret, så F1's register hedder fx `sx_fleet_register`, ikke
`sx_fleet_vehicles`.

## Bindende tekniske præciseringer (14. december 2026)

Ordlyden står i `reference/specifikation-v1.0/godkendelse-2026-12-14.md`. Her er, hvor de håndteres.

| Præcisering | Hvor | Hvordan det kontrolleres |
|---|---|---|
| Højst ét fysisk køretøj pr. vehicleUid. Ingen efterladt gammel entity | F1 garagemotor | Kontrakttest: dobbelt spawn-anmodning, genstart, oprettelse mens gammel entity findes |
| Forsinket `entityRemoved` påvirker ikke et nyt køretøj | F1 | Hver binding har en generation. Hændelser for en ældre generation ignoreres. Test med forsinket hændelse |
| Genbrug af NetID giver ikke forkert identifikation | F1 | Bindingen ligger kun på serveren (entity → vehicleUid, intet i state bags). Klienten får et tilfældigt token pr. binding. Model kontrolleres hver omgang. Test med genbrugt entity-nummer og fremmed netId |
| Uklar entity-status → kontrolleret afklaring, aldrig et ekstra køretøj | F1 | Tilstand `afklares`. Ingen oprettelse, før afklaring er afsluttet. Test |
| Udleverede køretøjer fjernes ikke af den dynamiske motor | F1/F2 | Den dynamiske motor kan kun fjerne køretøjer med status `på plads`. Test |
| Grundlæggende stand gemmes og genskabes i F1 | F1 | Ingen auto-reparation eller auto-optankning. Test: skade og brændstof overlever genstart |
| Idempotens ud over 10 minutter for permanente handlinger | F0 fundament, F6–F8 | `sx_fleet_history.operation_id` (UNIQUE). Betalinger, registreringer og delleveringer får egne operations-id'er og unikke nøgler |
| Ukendte eksterne betalingsresultater gentages aldrig automatisk | F6 | Status `afstemning`. Kun manuel afklaring |
| Følsomme API'er kræver rettigheds- og resourcekontrol | F0 (`Api.Allowed`), F13 | Test pr. export |
| Ingen broadcast af civile biler, pladehistorik, patruljer, udstyr | F1–F13 | Test: ingen `-1`-events med disse data |
| Import fra `owned_vehicles`: verificér at garagescriptet ikke kan udlevere | F11 | Adapter pr. garagescript. Ellers status `afventer frigivelse` |
| Kundens config og databaseindstillinger bevares | F0 (deploy, migrationer) | `deploy.test.mjs`, SQL-tests (ADR-0006) |
| Ingen eksisterende SX-resource ændres uden godkendelse | Alle faser | Integrationsbehov forelægges før F13 |
