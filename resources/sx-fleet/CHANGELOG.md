# Ændringslog – sx-fleet

## Unreleased

- Ny konsolkommando `sx-fleet:vehicle renumber [apply]` (ønske 49): gamle vognnumre får det nuværende format og
  den kreds, stationen hører til nu, fx `Bravo 11 01` → `Bravo 11-01`. Løbenummeret beholdes. Uden `apply` vises
  kun, hvad der ville ske. Numre, der er i brug, springes over. Historikken får `vehicle.renumbered`, og tællerne
  løftes, så nye køb ikke rammer et eksisterende nummer.
- Vognnumre har bindestreg før løbenummeret som standard: `Numbering.Format = "{series} {district}-{n}"` (fx Bravo
  11-01, ejeren 18. december 2026). Eksisterende vognnumre ændres ikke. Nøglebrikken viser stadig B1101.
- Statebaggen `sxFleet` (vognnummeret på bilen) er dokumenteret til brug for andre produkter. sx-bifrost bruger den
  som patruljens kaldenavn.
- Det monterede udstyr står på bilen i statebaggen `sxFleetEquip` (fx `{ bifrost = true, anpg = true }`), når bilen
  indlæses, og når udstyr monteres eller afmonteres. sx-bifrost og sx-anpg afgør derefter, om flådebilen har Bifrost
  og ANPG (ejeren 18. december 2026). Baggen sættes også, når modulet Udstyr er slået fra (profilens udstyr).

## 0.12.0 (pre-alpha) – F11 Portal: organisation og stationer

- Organisation og adgang (ADR-0015): Rigspolitichef, Politidirektør, Flådeansvarlig og Administrator. Rollen afgør
  hvad, tilknytningen (Indstillinger → Adgang) hvor. `Org.Model = "org"` eller `"global"`. Migration 0013.
- Al data i portalen filtreres på serveren efter brugerens område: køretøjer, stamkortets handlinger, indkøb,
  økonomi, stationer og historik.
- Organisationsvælger øverst til højre (hele organisationen, en politikreds eller en station).
- Nye sider: Stationer (kort med kapacitet, og pr. station Overblik, Garage med plan og pladskort, Nøgleskab kun til
  visning og Køretøjer), Udleveringer og Historik. Overblik viser nøgletal, opgaver og seneste aktivitet.
- Værksted og Materiel er skjult i portalen, mens de er på pause.
- Fejldetaljer (fx linje og udstyr i en samlet bestilling) sendes nu med til portalen.
- Nøgleskabet har en låge med en nøglelog, der skriver sig selv: dagens udleveringer med vognnummer, betjent og
  tidspunkt ud og ind. Bygger på de eksisterende udleveringer, ingen nye tabeller.
- Garage Creator: nøgleskabet placeres som target (kun zone) eller som objekt (`m25_1_prop_m51_key_cabinet_01a`
  eller `_01b`), som Fleet stiller på punktet med ox_target-zonen.
- Skrifttypen Anonymous Pro (SIL OFL 1.1) følger med til nøgleloggen (`web/fonts`).

## 0.11.0 (pre-alpha) – F7b Samlet bestilling

- Indkøb: de fire trin sammensætter én linje ad gangen (køretøj, udstyr, station og antal), og linjerne samles i
  en bestilling til højre. Linjerne kan rettes og fjernes før bekræftelsen. Vognnumrene er vejledende og
  fortløbende på tværs af linjerne. Højst `Purchase.MaxPerOrder` køretøjer (standard 5) pr. bestilling.
- Hele bestillingen kontrolleres på serveren, før noget reserveres. Hvert køretøj får sin egen ordrelinje og
  reservation, skrevet i én transaktion (alt eller intet). Reservationen er Fleets egen bogføring. Eksterne
  ESX-konti belastes først ved levering, ét køretøj ad gangen med F6's betalingskontrol og afstemning.
- Køretøjerne leveres hver for sig, når der er en ledig plads og krog. "Annullér resten" annullerer kun de
  køretøjer, der ikke er leveret, og frigiver kun deres reservationer. Bestillinger overlever genstart.
- Bestillinger vises samlet (fx "6 × Vapid Police Cruiser · 2 leveret · 4 tilbage").
- Udstyr kan kræve andet udstyr (`Equipment.<id>.requires`). Standard: ANPG kræver Bifrost. Gælder køb (Bifrost
  vælges med, og er Bifrost allerede inkluderet, betales det ikke igen), montering og afmontering (Bifrost kan
  ikke afmonteres, mens ANPG er monteret). ANPG og Bifrost virker stadig uden Fleet.
- Database: migration 0012 (`batch_no` på ordrerne).

## 0.10.0 (pre-alpha) – F7 Køb og salg

Rettelser efter FXServer-testen 15. december 2026:

- Kritisk: et køretøj kunne blive skabt med forkert køretøjstype (fx en motorcykel som bil) og blev da usynligt.
  En spiller måler nu modellernes type, og en forkert skabt entity fjernes og skabes igen (log i konsollen).
- Kundens `Models` flettes med standardmodellerne. `Categories` og `Departments` flettes fortsat ikke (advarsel ved
  ukendte kategorier i en afdeling).
- En model uden pris kan ikke købes, når økonomien er slået til (advarsel ved start).
- Extras: alle slået fra som standard (`Purchase.ExtrasOff`), undtagen extras knyttet til monteret udstyr
  (`Models.<model>.extras`, fx `{ anpg = 12 }`) og modellens standard (`Models.<model>.standardExtras`).
- `Purchase.DefaultModels = false`: kataloget viser kun kundens egne modeller.
- Genskabelse ved forkert type rører aldrig udleverede, flyttede eller besatte køretøjer. Standen gemmes før
  fjernelse. Identitet, nøgle og historik er uændrede.
- Stamkortet viste "–" for monteret udstyr. Nøglebrikkens kode bruger nu hele vognnummeret (Bravo 11 01 → B1101).

- Indkøbssiden i portalen efter prototypen godkendt 15. december 2026: fire trin (afdeling, køretøj, udstyr,
  levering) med købsoversigten til højre (pris, ekstraudstyr, betalende konto, politikreds, vejledende
  vognnummer og disponibelt efter købet), bestillinger og opsætning. Lyst og mørkt tema.
- Køretøjskort med billede: `Models.<model>.image` ("config/images/<fil>" eller https). Uden billede vises et
  neutralt standardbillede (bil, motorcykel eller helikopter). Modellens navn (`label`) og pris (`price`) står i
  `Models`. Spawnnavnet vises ikke.
- Afdelinger (`Departments`) er filtre for kategorier og modeller. Kategoriernes udstyrsregler
  (`Categories.<id>.equipment`: standard, option eller none) og modellens kompatibilitet (fastmonteret, kan
  monteres, ingen) valideres på serveren. ANPG: kun tilvalg for uniformerede færdselsvogne i standardopsætningen.
- Politikredse (`Districts`, alle 12): stationens politikreds bestemmer kredsnummeret.
- Vognnumre `{series} {district} {n}` (fx Bravo 11 01) med én tæller pr. bogstavkode og kreds (`Numbering`).
  Kategorier med samme bogstavkode deler tæller. Eksisterende vognnumre ændres ikke. Et ugyldigt format blokerer
  kun nye køb (fejl i portalen og konsollen).
- Køb: beløbet reserveres (F6), og køretøjet leveres efter `Purchase.DeliveryMinutes` (0 = straks): betaling,
  registrering (vognnummer, plade, Radio ID, udstyr), ledig kompatibel plads og krog i nøgleskabet i én
  transaktion. Uden ledig plads eller krog venter ordren. Helikoptere kræver en plads til kategorien.
- Salg og flytning fra stamkortet: salget bogføres på kontoen, der finansierede køretøjet, nøglen fjernes, og
  historikken bevares. Flytning giver en ledig plads og krog på den nye station. Vognnummeret ændres ikke.
- Radio ID (`Purchase.RadioFirst`–`RadioLast`): unikt og adskilt fra vognnummeret. Eksisterende køretøjer får et
  ved første start.
- Nummerplader er som standard tilfældige danske plader (AB12345), unikke og aldrig genbrugt
  (`Register.PlateFormat = "random"`, `PlateBlocked`).
- Kategorier (ADR-0014): Foxtrot er helikopter, ny "Uniformeret færdselsvogn" (Bravo), "Almen" hedder
  "Uniformeret patruljevogn", "Civil" hedder "Civil færdselsvogn". Bifrost monteres efter kategoriens regel.
- Rettigheder: `purchase.view`, `purchase.buy`, `vehicle.sell` og `vehicle.move`.
- Migration 0011: `sx_fleet_orders` og `sx_fleet_register.radio_id`.

## 0.9.0 (pre-alpha) – F6 Økonomi

- Økonomisiden i portalen (Oversigt, Konti, Transaktioner, Indstillinger) efter prototypen godkendt
  15. december 2026.
- Konti: én fælles konto for politikredsen (standard) eller egne stationsbudgetter (`Economy.StationBudgets`).
  Kredsens konto ligger i Fleet eller i serverens økonomi (ESX society via esx_addonaccount, fx `society_police`).
  Med serverens økonomi er saldoen de rigtige penge. Ændringer uden for Fleet (fx chefmenuen) vises som
  eksterne saldoændringer uden gættet årsag eller afsender. Svarer serverens økonomi ikke, skifter Fleet aldrig
  til intern økonomi.
- Tildel budget (kreds → station), tilbagefør og overfør. Manuelle ind- og udbetalinger (kun administrator) med
  begrundelse. Ingen konto går i minus gennem Fleet.
- Transaktionshistorik med fortløbende numre, søgning og filtre. Posteringer ændres og slettes aldrig, og en
  handling bogføres aldrig to gange (unik operation pr. konto).
- Ukendt udfald i serverens økonomi gentages og tilbagebetales aldrig automatisk: betalingen afventer afstemning
  af en administrator.
- Rettigheder (kan ændres i `Access`): `economy.view` (flådeansvarlig, ledelse), `economy.transfer` (ledelse),
  `economy.adjust`, `economy.reconcile` og `economy.settings` (administrator).
- Fundament for F7: reservationer, betalende konto pr. station og kontoen, der finansierede et køretøj
  (`funding_account`). Salg indtægtsføres som udgangspunkt på den konto.
- Rettet efter FXServer-kontrollen: manglende tekst for "Tilbagekalde nøgler" under Din adgang, den forældede
  tekst "Fundamentet er på plads" er fjernet, konsollen skriver "indbetalte"/"udbetalte", og indstillingen for
  serverens økonomi forklarer, at det er samme konto som chefmenuen.
- Migration 0010: `sx_fleet_accounts`, `sx_fleet_transactions`, `sx_fleet_payments` og
  `sx_fleet_register.funding_account`.

## 0.8.0 (pre-alpha) – F5c Garage Creator

- Garage Creator i spillet (`/garagecreator`, kun ACE `sx-fleet.admin`): frit kamera, zoner tegnet i verden,
  gennemsigtige prøvebiler (lokale, ikke flådekøretøjer), gizmo, menu i siden. Politikredse og stationer,
  garageområde, parkeringsfelter, kopiering, rækker, automatisk nummerering, køretøjstyper pr. plads, nøgleskab,
  administrationscomputer, værkstedsområde, bjærgningspunkt og etager. Test af parkering med en prøvebil før
  gemning, fortryd og annullér, import og eksport af en station som JSON.
- Stationer gemmes i databasen (migration 0008: `sx_fleet_station_setups`) og gælder med det samme uden genstart.
  De erstatter stationen med samme id fra `config/garage.lua`, som fortsat virker. En plads med en bil kan flyttes
  (bilen bliver stående), men ikke slettes. En station med køretøjer kan ikke slettes.
- Pladser tilhører stationen: en bil har kun en aktuel plads, når den er parkeret der. Biler bytter aldrig plads,
  og en bil på værksted reserverer ingen plads (migration 0008 rydder op).
- Administrationscomputeren åbner portalen ("Åbn Fleet" i ox_target). En bjærget bil sættes ved
  bjærgningspunktet.
- Ny nøglelyd (egen, `web/sounds`). Egen lyd kan vælges med `UI.KeySound` (filen i `config/sounds/`).
- Garageområdet er en polygon: hjørnerne sættes ét ad gangen, og et klik på det første hjørne lukker området.
  Nøgleskab, computer og bjærgningspunkt følger overfladen under musen og sidder, hvor man klikker, også på en
  væg. Et nyt klik med "Nøgleskab" flytter stationens skab.
- Nøglen kan kun afleveres, når bilen er parkeret (ellers "Parkér bilen på en ledig plads, før nøglen afleveres").
  En bil, der står ude med nøglen i skabet (tilbagekaldt nøgle), kan tages ud igen.
- Migration 0009: biler på værksted står ikke længere på en plads.

## 0.7.0 (pre-alpha) – F5b Nøgleskab og automatisk parkering

- Nøgleskabet erstatter terminalen (ox_target på skabet, design fra simulation S15). Kun ledige biler hænger. Tag,
  aflever og flyt nøgler. Hover viser model, nummerplade og plads. Nøglelyd ved hver handling.
- Automatisk aflevering med parkeringsfelter (roterede rektangler, ADR-0011): hele bilen skal stå i en ledig,
  kompatibel plads på rette etage, lige eller baglæns, stille og forladt. Ellers "Ret parkeringen". Bilen bliver
  stående, hvor den er, og den faktiske position og retning gemmes. Pladser er ikke fast tildelt. Parkering i
  værkstedsområdet er indlevering.
- Ved bilen: kun "Meld fejl" (Kan køre / Kan ikke køre). Værkstedshandlinger på target i værkstedsområdet.
  "Bjærg til værksted" på bilen ude i byen.
- Parkeringskontrollen bruger hver models faktiske mål (målt i spillet og gemt pr. model). `/fleetpos` i en bil
  giver en pladslinje med feltets midte på jorden, retning og størrelse.
- En bil, der ikke er i verden (fx på værksted), holder ikke sin plads: en anden bil kan parkere der, og den får
  den parkerende bils tidligere plads. Rettes en plads i `garage.lua`, flyttes en bil, der aldrig er kørt fra den,
  til det nye felt ved genstart. Portalens køretøjsliste viser pladsen.
- Portalen: tilbagekald en glemt nøgle (`issue.revoke`).
- Migration 0007: `car_state`, `cab_station`, `cab_hook`.

## 0.6.0 (pre-alpha) – F5 Katalog og udstyr (valgfrit modul)

- Valgfrit modul `Modules.Equipment`, slået fra som standard.
- Katalog i konfigurationen: `Equipment`, `Kit` og `Models` (udstyrsprofil pr. model, ellers `default`).
- Migration 0006: `sx_fleet_equipment`, `sx_fleet_kit` og `equipment_at`. Profilen kopieres ved oprettelsen.
  Katalogændringer ændrer ikke eksisterende køretøjer.
- Slået til: "Meld fejl på udstyr" ved bilen og "Værksted" i værkstedsområder pr. station (ox_target). Fejl
  blokerer aldrig udlevering. Portalen viser stamkort og katalog.
- Portalen: Køretøjer med stamkort.

## 0.5.0 (pre-alpha) – F4 Værksted og bjærgning

- Migration 0005: `sx_fleet_workorders` (én åben pr. køretøj, profil og overslag på ordren) og `sx_fleet_tows`.
- Indlevering, reparation (aktiv handling, SetVehicleFixed hos ejeren, brændstof bevares), frigivelse (strengere i
  Realistisk), godkendelse over reparationsgrænsen, Simpel som ét trin.
- Bjærgning af udleverede og tabte køretøjer: udleveringen afsluttes kontrolleret, arbejdsordre "via bjærgning".

## 0.4.0 (pre-alpha) – F3 Stand, kilometer og brændstof

- Brændstofadapter: ox_fuel, LegacyFuel eller GTA (`Fuel.adapter`). Fleet optanker aldrig.
- Fysisk tilstand (intakt, beskadiget, ødelagt) fra netværksejerens målinger. Ødelagt kan ikke udleveres.
- Fejlmelding ved aflevering (almindelig eller spærrende), ophæves i terminalen. Migration 0004 (`sx_fleet_faults`,
  `service_due_m`).
- Service med påmindelse eller spærring efter profil. Spring i kilometertælleren logges som afviste.
- Rettet: ruder og døre, som modellen ikke har, blev meldt som skadede (uskadte biler stod som "beskadiget").
- Terminalen: bredere, model under vognnummeret, aflevering med fejlmelding på egen linje.

## 0.3.0 (pre-alpha) – F2 Udlevering, aflevering, virtuelle nøgler og lås

- Migration 0003: `sx_fleet_issues` (én aktiv pr. køretøj og pr. betjent), `sx_fleet_access_grants` (nøgler
  knyttet til vehicleUid) og kilometertæller i registret.
- Udleveringsterminal (S14-terminalen) ved stationen: oversigt, udlever, aflever, værksteds- og
  bjærgningsadgang. Ingen overdragelse (projektejerens beslutning).
- Lås (tast L) efter Fleet-adgang: nøgle, patrulje (sx-bifrost, kun læsning), mekaniker, bjærgning, admin.
- Grundlæggende kilometertæller med værn mod teleport. Udleverede køretøjer genskabes efter servergenstart.
- `sx-fleet:vehicle end` afslutter en udlevering administrativt. Modelnavne er uafhængige af store/små bogstaver.

## 0.2.0 (pre-alpha) – F1 Register, stationer og garagemotor

- Migration 0002: `sx_fleet_register` (vehicleUid, stelnr., vognnr., plade, kategori, model, plads, status,
  stand) og `sx_fleet_series` (tællere). Unikke nøgler for stelnr., vognnr. og hjemmeplads.
- Kategorier og vognnummerserier (Lima, Foxtrot, Bravo, Hotel, Mike Kilo, Mike, Reaktionspatruljen, Kilo,
  Kilo Lima) i `config/config.lua`. Stelnumre SXQ + år + 10 cifre. Automatiske plader (`Register.PlateFormat`).
- `config/garage.lua`: stationer, pladser, afstande og garagemodel (dynamic, classic, permanent som
  eksperimentel bag `Experimental.Permanent`).
- Garagemotor: højst ét fysisk køretøj pr. vehicleUid, ingen efterladte entities, forsinkede entityRemoved
  rammer ikke nye køretøjer, NetID er aldrig en nøgle, uklar status giver afklaring, udleverede og besatte
  køretøjer fjernes aldrig, standen gemmes før fjernelse og genskabes uden reparation.
- Administration: `sx-fleet:vehicle` og `sx-fleet:garage` (ACE `sx-fleet.admin`), `/fleetpos`.

## 0.1.0 (pre-alpha) – F0 Fundament

- Resource-struktur med bridge fra sx-police (bridge 0.6.1, commit 0049c45) og ESX-adapter.
- Konfiguration (`config/config.lua`) med profil, organisation, integrationer, patruljekilde, adgang, opbevaring.
- Databasemigrationer med kernetabeller samt `sx_fleet_settings` og `sx_fleet_history` (kun tilføjelser).
- Dansk og engelsk.
- Statuskommando `sx-fleet:status`, adgangskommando `sx-fleet:access`, outbox-kommando `sx-fleet:outbox`.
- Adminrettighed `sx-fleet.admin` kontrolleret på serveren.
- Databasevagt: kun egne tabeller, kernens Bifrost-SQL kan ikke køres.
- Portalens skal fra simulation S14, åbnes efter serverens adgangskontrol (`/fleet`).
- Rettet: mørkt tema gjorde spillet mørkt efter lukning (temaet sidder nu på vinduet, ikke på `<html>`).
