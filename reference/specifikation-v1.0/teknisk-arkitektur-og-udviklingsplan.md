# SX Fleet Management – Teknisk arkitektur og udviklingsplan

Dec 14, 2026 · @Liam Bøjlesen

SX Fleet bygges som én selvstændig resource, `sx-fleet`, i et eget privat repository. Den genbruger sx-police' bridge, build-system, migrationsværktøj, NUI-kerne og testværktøjer som versionsfastlåste kopier. Planen har 15 faser, og den første version kører på testserveren efter F2. Planen afventer godkendelse. Der er ikke skrevet FiveM-kode, og ingen eksisterende SX-produkter er ændret.

## Grundlag og principper

**Grundlag:** produktspecifikation v1.0 (låst 14. december 2026) og den godkendte S14-simulation, som er visuel og funktionel reference under hele udviklingen. Arkitekturen følger sx-police' ADR'er, hvor intet andet er nævnt. Afvigelser bliver nye ADR'er i sx-fleet.

**Præciseringer fra godkendelsen af S14, som planen bygger på:**

- Reservation kan slås til i alle tre profiler. Profilerne er forudindstillinger, og individuelle indstillinger går altid forud.
- Koblingen fra job og grade til roller er redigerbar konfiguration og er ikke hardcoded. Administratorrettigheder kontrolleres på serveren og er uafhængige af politijobbet.
- Import kræver godkendelse. Et importeret køretøj må ikke kunne udleveres både gennem Fleet og et andet garagescript. Kundens køretøjsdata ændres eller slettes aldrig uden udtrykkelig godkendelse.
- Placeringsværktøjet konfigurerer alt i spillet uden MLO- eller prop-redigering. Garagemotorens områder og afstande kan fortsat konfigureres.
- Opbevaringstiden for tekniske logs kan konfigureres. Standardværdierne fastlægges efter målinger i FiveM.
- Med både Bifrost og omik\_polititablet installeret vælger serverejeren patruljekilden.
- ANPG-hits har konfigurerbare farver og kategorier, bruger ANPG's eksisterende hotlist-arkitektur og undertrykker aldrig andre gyldige hits fra ANPG eller SX DMR.

**Principper:**

- **Selvstændig:** de eneste hårde afhængigheder er OneSync og oxmysql. Frameworket vælges gennem en adapter, og ESX er første adapter.
- **Serverautoritativ:** klienten sender hensigter, og serveren afgør. State bags er kun visning, og de offentlige indeholder kun nummerpladen.
- **Ingen genopfindelse:** det, sx-police har afprøvet på FXServer, genbruges uændret. Fleet-specifik kode skrives kun til Fleets eget domæne.
- **Ingen ændring i andre SX-produkter** uden et konkret integrationsbehov, der er godkendt for sig.

## Repository og genbrug fra sx-police

**Repository:** privat `Sanchez42069/sx-fleet`. `main` holdes stabil og får kun godkendte merges fra `develop`. Al udvikling sker i feature-branches (`feature/f1-register` osv.) med pull request til `develop`. CI kører på hver pull request. Deployment til testserveren sker manuelt fra `develop` som i sx-police (ADR-0040).

```
sx-fleet/
  packages/vendor/sx-shared/   fastlåst kopi fra sx-police (bridge, nui-core, test-kit)
  resources/sx-fleet/          produktet
  reference/simulation-s14/    låst reference, sendes aldrig til kunder
  tools/                       build, release, db, sync-shared, nui-dev
  docs/                        ADR'er, API, installation, adapterkapabiliteter
  test-server/                 deploy-scripts og testconfig
  .github/workflows/           verify og release
```

**Sådan genbruges koden uden afhængighed.** `tools/sync-shared.mjs` kopierer de valgte mapper fra et bestemt sx-police-tag ind i `packages/vendor/sx-shared/` og skriver kildens tag, commit og SHA-256 i `VENDOR.json`. Build vendorer derfra ind i resourcen som i ADR-0002 og ADR-0038. Kopien ændres aldrig i sx-fleet. En rettelse laves i sx-police og synkroniseres med en ny version. Runtime deler Fleet ingen kode med andre resources.

| Del i sx-police | Genbruges som | Ændres for Fleet |
| --- | --- | --- |
| `packages/bridge/core` (modulindlæser, opstart, validate, locale, log, kapabiliteter, version) | Uændret | Nej |
| `core/server` (migrationsrunner med lås og strukturkontrol, oxmysql-executor) | Uændret | Nej |
| `adapters/framework/esx`, `adapters/database/oxmysql`, `adapters/notify/*`, `adapters/duty/job_map` | Uændret | Nej |
| `interfaces` (framework, database, notify, permissions, errors, events-skema) | Uændret som kontrakter | Fleet tilføjer egne grænseflader i sit eget repository |
| Handshake og exportguard (ADR-0051) | Uændret | Nej |
| `packages/nui-shared/core` (bus, store, i18n, dom, scale) | Uændret | Nej. Bifrosts Patroller-visning og designsystem bruges ikke |
| `packages/test-kit` (luaunit, fake-ESX, fake-oxmysql, SQL-runner) | Uændret | Nej |
| `tools/build`, `tools/release`, `tools/db`, `tools/luals`, CI-workflows, lint-konfiguration | Kopieret ved start | Tilpasset produktnavnet |
| Konventioner: ULID, ms-tidsstempler, ingen sletning, outbox og inbox, konvolutter, bevarelse af kundens config (ADR-0017, 0031, 0037, 0053) | Overtaget som ADR'er i sx-fleet | Nej |

Som start får sx-fleet sine egne ADR'er 0001–0010, som henviser til de overtagne sx-police-ADR'er og kun beskriver Fleets egne valg.

## Resource-struktur og moduler

`sx-fleet` er én resource med samme opbygning som sx-bifrost: en `build.json`, vendoret bridge, moduler som `SxModules` (ADR-0044) og en åben config.

```
resources/sx-fleet/
  build.json  version.json  CHANGELOG.md  README.md
  config/        config.lua (åben), access.lua, garage.lua, adapters_custom.lua
  locales/       da.json (reference), en.json
  sql/migrations/  manifest.lua + 0001_*.sql …
  shared/        product.lua, states.lua, enums.lua, models.lua (kun LuaLS)
  server/modules/  core/ registry/ stations/ garage/ issue/ keys/ condition/
                   workshop/ catalog/ procurement/ economy/ registration/
                   blips/ admin/ placement/ importer/ integrations/ api/
  server/main.lua
  client/modules/  interaction/ entities/ telemetry/ blips/ placement/ nui/
  client/main.lua
  web/           index.html, app.js, portal/, terminal/, shared/ (vendoret NUI-kerne)
  bridge/        genereres af build, versioneres ikke
```

Hvert servermodul har samme lag: `service.lua` (forretningsregler), `repo.lua` (SQL), `actions.lua` (validerede anmodninger fra NUI og klient) og `events.lua` (udgående hændelser). Kun `service` kalder andre modulers services. SQL ligger kun i `repo`.

| Modul | Servermappe | Svarer til | Klientdel |
| --- | --- | --- | --- |
| M0 Kerne | `core` | Konfiguration, profiler, rettigheder, historik, outbox, idempotens, statusrapport | – |
| M1 Register | `registry`, `importer` | Identiteter, vognnummerserier, stamkort, import | – |
| M2 Stationer | `stations`, `placement` | Kredse, stationer, områder, pladser, interaktionspunkter | Placeringsværktøj |
| M3 Garagemotor | `garage` | Indlæsning, fjernelse, genskabelse, teknisk tab | `entities` |
| M4 Udlevering | `issue` | Udlevering, aflevering, overdragelse, reservation | `interaction` |
| M5 Nøgler | `keys` | Virtuelle nøgler, lås, avanceret nøgleadministration, nøgleskab | Låsetilstand |
| M6 Stand | `condition` | Skader, km, brændstof, kørebog, service | `telemetry` |
| M7 Værksted | `workshop` | Arbejdsordrer, taksering, bjærgning | – |
| M8 Katalog | `catalog` | Modeller, udstyr, materiel | – |
| M9 Indkøb | `procurement` | Rekvisitioner, levering, salg | – |
| M10 Økonomi | `economy` | Konti, betalinger, bevillinger, afstemning | – |
| M11 Registrering | `registration` | Plader, omregistrering, efterlysning, pladecache | Plade på entity |
| M12 Blips | `blips` | Filtrering pr. modtager, ændringer | `blips` |
| M13 Portal | `admin`, `api` | Overblik, historik, indstillinger, server-API | `nui` |
| Integrationer | `integrations` | Handshake og adaptere til SX-produkter og patruljekilder | – |

## Database og persistens

Alle tabeller har præfikset `sx_fleet_` og følger ADR-0037: ID'er som ULID i `CHAR(26) ascii_bin`, tidspunkter som millisekunder i `BIGINT UNSIGNED`, en `version`-kolonne til optimistisk låsning, ingen kaskadesletning og ingen fremmednøgler til andre produkter. Migrationerne kører kun fremad med lås og strukturkontrol (ADR-0045) og testes mod MariaDB 10.11, MariaDB 11.4 og MySQL 8.4.

| Gruppe | Tabeller | Vigtigste regler |
| --- | --- | --- |
| Register | `vehicles`, `external_ids`, `series`, `imports`, `import_rows` | `vehicle_uid`, `vin` og `unit` er unikke. Nummerpladen er ikke en nøgle |
| Registrering | `plates`, `plate_history`, `plate_reservations`, `reg_operations`, `wanted` | En plade er aktiv på højst ét køretøj. Historik slettes aldrig |
| Stationer | `districts`, `stations`, `areas`, `spaces`, `points` | Pladser og interaktionspunkter har position, retning og størrelse |
| Brug | `issues`, `access_grants`, `reservations`, `keys`, `key_events` | Højst én aktiv udlevering pr. køretøj og pr. betjent (genereret kolonne og unikt indeks) |
| Stand | `vehicle_state`, `damages`, `odometer_log` | Stand som JSON med versionsnummer. Afviste km-målinger logges |
| Værksted | `workorders`, `workorder_lines`, `tows` | Forpligtelsens økonomiske regler gemmes på ordren (S14) |
| Katalog | `models`, `equipment_types`, `vehicle_equipment`, `kit_items` | Pris og indhold fastlåses på rekvisitionen |
| Indkøb og økonomi | `requisitions`, `requisition_units`, `accounts`, `transactions`, `payments`, `grant_rules` | Posteringer er uforanderlige. Betalinger har idempotensnøgle |
| Administration | `settings`, `rights`, `role_map` | Indstillinger fra spillet med versionsnummer. Rollekobling er data, ikke kode |
| Teknik | `history`, `events`, `outbox`, `inbox`, `idempotency`, `migrations`, `schema_lock` | `history` tilføjes kun til. `events` er teknisk log |

**Persistens.** Databasen er sandheden. Hver ændring, der skal holde, skrives i samme transaktion som sin historikpost og eventuelle outbox-besked (ADR-0017). Serveren holder kun et hukommelsesbillede af det, der læses ofte: aktive udleveringer, pladser, pladecachen og blip-modtagere. Billedet genopbygges fra databasen ved start.

**Konfiguration og indstillinger.** `config/config.lua` er serverejerens åbne fil og overskrives aldrig ved opdatering (ADR-0053). Indstillinger, som administratoren ændrer i spillet, ligger i `settings` og går forud for filens standard. Statusrapporten viser, hvor hver værdi kommer fra. Sikkerhedskritiske værdier kan kun sættes i filen: API-tilladelser, ACE-navne og webhook-adresser.

**Opbevaring.** Forretningsdata, identiteter, historik og posteringer slettes aldrig automatisk. Opbevaringstiden for `events`, behandlede `outbox`- og `inbox`-rækker og `idempotency` kan konfigureres. Standardværdierne fastlægges efter målinger i F2–F6. Oprydning kører i små portioner uden for spidsbelastning.

## Serverautoritet, entity-livscyklus og garagemodeller

**Serverautoritet.** Hver anmodning fra NUI eller klient er en konvolut `{ v, reqId, data }` og valideres i fast rækkefølge: størrelse, konvolut, skema, rate limit, indlæst, rettighed, forretningsregler og idempotens (ADR-0031). Serveren svarer én gang pr. anmodning. Kritiske handlinger gemmer svaret i 10 minutter, så et gentaget tryk aldrig udleverer, betaler eller registrerer to gange. Klienten bestemmer aldrig position, stand eller km alene. Klientens målinger er prøver, som serveren kontrollerer mod grænser for hastighed og spring.

**Entity-livscyklus.** Køretøjet kendes altid på `vehicleUid`. Entity'en er en midlertidig visning med tilstandene ikke indlæst → i kø → indlæst → i brug → planlagt fjernet, samt teknisk tabt og afventer genskabelse.

- Køretøjer oprettes på serveren med `CreateVehicleServerSetter` under OneSync og får model, plade, stand, brændstof og lås, før de vises.
- Koblingen mellem `vehicleUid` og entity ligger kun i serverens hukommelse og i en server-KVP ved stop, som i ADR-0049. Der er ingen state bag med identiteten.
- Før en planlagt fjernelse gemmes tilstanden. Et køretøj med spillere i eller ved sig fjernes aldrig. `entityRemoved` uden planlagt fjernelse giver teknisk tab, aldrig tyveri eller kassation.
- Hvert `vehicleUid` kan højst have én entity. En ny entity med samme `vehicleUid` frigiver den gamle kobling først. Samtidige ankomster samles i én køpost.
- Efter en genstart genskabes udleverede køretøjer på senest gyldige position. Ellers afventer de kontrolleret genskabelse fra stamkortet.

**Garagemodeller.** Alle tre bruger samme data og kan skiftes uden datatab.

| Model | Hvornår findes entity'en | Brug |
| --- | --- | --- |
| Klassisk | Kun når køretøjet er udleveret eller i brug. Parkerede køretøjer findes kun i databasen | Simpel. Laveste belastning |
| Dynamisk (standard) | Parkerede køretøjer indlæses, når en spiller kommer inden for stationens indlæsningsafstand, og fjernes efter en forsinkelse, når ingen er inden for fjernelsesafstanden | Balanceret og Realistisk |
| Permanent (eksperimentel) | Alle parkerede køretøjer er indlæst hele tiden | Kun efter målinger på testserveren |

Afstande, forsinkelse, antal oprettelser pr. tick og blokerede pladser konfigureres pr. station i `config/garage.lua` og i placeringsværktøjet. Garagemotoren kører som en serverkø med faste små portioner pr. tick, så store flåder aldrig oprettes på én gang. En optaget plads (en spiller, et fremmed køretøj) udskyder indlæsningen i stedet for at skabe en dublet.

## Frameworkadaptere, adapterliste og rettigheder

**Frameworkadapter.** Al adgang til frameworket går gennem bridgens `Bridge.Framework`: spiller, karakter-ID, navn, job og grade, penge og notifikationer. v1.0 bruger den eksisterende ESX-adapter fra sx-police. QBCore og Qbox kommer som nye adaptere i F14 uden ændringer i Fleets moduler.

**Adapterliste til første udgivelse.** Fleet fungerer fuldt med intern økonomi, virtuelle nøgler og indbygget E-interaktion. Alt andet er valgfrit.

| Adapter | Type | Afhængighed | Fase |
| --- | --- | --- | --- |
| OneSync | Platform | Obligatorisk | F0 |
| oxmysql | Database | Obligatorisk | F0 |
| ESX Legacy (es\_extended) | Framework | Obligatorisk i v1.0 | F0 |
| Intern økonomi | Økonomi | Indbygget | F6 |
| ESX society-konti (esx\_addonaccount) | Økonomi | Valgfri | F6 |
| Virtuelle nøgler og lås | Nøgler | Indbygget | F2 |
| Indbygget E-interaktion | Interaktion | Indbygget | F2 |
| Native brændstofniveau | Brændstof | Indbygget | F3 |
| ox\_lib (notifikationer) | Notifikation | Valgfri. ESX-notify er standard | F0 |
| sx-bifrost | Patruljekilde, køretøjsidentitet, udstyrscheck | Valgfri | F13 |
| omik\_polititablet | Patruljekilde | Valgfri | F13 |
| sx-anpg | Hotlist-kilde, udstyrscheck | Valgfri | F13 |
| sx-pacetrack | Udstyrscheck | Valgfri | F13 |
| SX DMR | Autoritativt køretøjsregister | Valgfri, når SX DMR har et API | F13 |
| ESX `owned_vehicles`, CSV, JSON | Import | Valgfri | F11 |
| Discord-webhook, JSON-webhook | Ekstern logning | Valgfri, fra som standard | F11 |

Efter første udgivelse: nøglescripts (qbx\_vehiclekeys, wasabi\_carlock, qs-vehiclekeys), ox\_inventory-nøgler, ox\_fuel og LegacyFuel, ox\_target, okokVehicleShop og flere importkilder. Hver adapter erklærer sine kapabiliteter (ADR-0023), og statusrapporten viser dem.

**Patruljekilde.** `Config.Patrols.source = "auto" | "sx-bifrost" | "omik_polititablet" | "none"`. Med `auto` bruges Bifrost, hvis den er forbundet, ellers omik\_polititablet. Serverejeren kan låse valget, så Fleet aldrig skifter kilde af sig selv, også hvis den valgte kilde er nede.

**Rettigheder.** Rettighedsmotoren bruger samme kravformat som bridgens `Permissions` (roller, job og grade, ACE, kundefunktion, `anyOf`).

- **Roller:** Betjent, Mekaniker, Flådeansvarlig, Ledelse og Administrator.
- **Rollekobling:** en standard i `config/access.lua`. Administratoren kan redigere den i Indstillinger, og ændringen gemmes i `role_map`. Standardkoblingen er police grade 0–2 → Betjent, grade 3 → Flådeansvarlig, grade 4 → Ledelse og mechanic → Mekaniker. Intet job eller grade står i koden.
- **Administrator:** kræver ACE-rettigheden `sx-fleet.admin`, der kontrolleres på serveren ved hver handling og er uafhængig af politijobbet. Indstillingsfanen kan aldrig fjerne den sidste administratoradgang.
- **Rettigheder pr. side, funktion, kategori og rækkevidde** gemmes i `rights` med samme standard som i simulationen. Kvalifikationer (hundefører, indsatsleder, civil tjeneste, MC-fører) kobles til karakterer i Fleet og kan senere hentes fra en adapter.
- **Afgørelsen** sker altid på serveren og fejler lukket: kan den ikke træffes, nægtes handlingen med en forklaring.

## Integrations-API'er

Fleet udstiller et versioneret server-API (`sx-fleet`, major 1) med handshake som de øvrige SX-produkter (ADR-0051): `GetApiVersion()`, `sx-fleet:pub:product:ready` og `sx-fleet:pub:product:stopping`. Læsende exports er åbne for forbundne SX-produkter og for resources i `Config.Api.Allowed`. Skrivende exports kræver altid en plads på listen og logges i historikken.

| Export eller hændelse | Retning | Formål |
| --- | --- | --- |
| `GetVehicle(vehicleUid \| netId)` | Ind | Fleets offentlige oplysninger om et flådekøretøj, efter kalderens rettighed |
| `GetEquipment(vehicleUid \| netId, type)` | Ind | Kompatibilitet, installation og driftsstatus for Bifrost, ANPG og Pace-Track |
| `GetPlateStatus(plate)` | Ind | Fra pladecachen uden databaseopslag: Fleet-kategori og eventuel efterlysning. Civile politibiler oplyses kun til autoriserede kaldere |
| `GetActiveIssue(vehicleUid \| netId)` | Ind | Ansvarlig, patrulje og adgang |
| `sx-fleet:pub:vehicle:issued` / `returned` / `handover` | Ud | Udlevering, aflevering og overdragelse |
| `sx-fleet:pub:vehicle:removed` | Ud | Planlagt fjernelse med årsag |
| `sx-fleet:pub:plate:changed` | Ud | Omregistrering, med gammel og ny plade |
| `sx-fleet:pub:wanted:changed` | Ud | Efterlyst, lokaliseret og afsluttet |
| `sx-fleet:pub:equipment:changed` | Ud | Udstyr installeret, fjernet eller ændret driftsstatus |

**Bifrost (eksisterende API, ingen ændring).** Ved oprettelse af en entity kalder Fleet `RegisterVehicle(netId, { registryAdapter = "sx-fleet", registryKey = vehicleUid })`, så Bifrost giver samme permanente identitet hver gang. Ved udlevering til en betjent i en patrulje kaldes `LinkUnitVehicle`, og ved aflevering `UnlinkUnitVehicle`. Kaldenavnet læses med `GetUnitForVehicle` og `GetUnit`. Ved planlagt fjernelse kaldes `ReportVehicleRemoval` med `garage` og ved udfasning med `deleted`. Fleet kalder aldrig `CreateUnit` eller `SetUnitCallsign`, og Fleet ejer fortsat alle køretøjsblips. Indtil Fleet står i Bifrosts partnerliste, kræver det, at `sx-fleet` står i Bifrosts `Config.Api.Allowed`. Det er kundens config, ikke en kodeændring.

**omik\_polititablet.** Læser patruljenummer og medlemmer gennem dens dokumenterede `FleetManagement()`-exports. Fleet skriver ikke til den.

**ANPG (hotlist-kilde).** Fleet bygger ikke sit eget hitsystem. Fleets efterlysninger bliver poster i ANPG's eksisterende hotlister med kategori, farve og prioritet, som konfigureres: rød »Efterlyst køretøj«, gul »Lokaliseret – afventer overtagelse« og gul »Historisk nummerplade«. Fleet giver intet hit på almindelige tjenestekøretøjer og civile politibiler uden efterlysning og undertrykker aldrig andre hits fra ANPG eller SX DMR. sx-anpg har i dag hotlister i sin datamodel, men ingen udstillet API til en ekstern kilde. **Integrationsbehov 1** er derfor en lille export i sx-anpg til at oprette og lukke hotlist-poster fra en kilde. Det forelægges til godkendelse i F13 og ændres ikke før.

**Udstyrscheck.** Bifrost, ANPG og Pace-Track spørger `GetEquipment`. Det kræver en lille adapter i hvert produkt, når de vil bruge Fleet. **Integrationsbehov 2** forelægges også i F13. Fleet virker uden.

**SX DMR.** Når SX DMR får et server-API, bliver den et autoritativt register for nummerplader og ejeroplysninger (S9). Indtil da bruger Fleet sin egen pladecache.

**Garagescripts (import).** Importen læser kun, indtil administratoren godkender. Den foreslår derefter én af to løsninger mod dobbelt udlevering, som administratoren skal godkende for sig:

1. Fleet markerer rækken i `owned_vehicles` som overtaget, fx med `stored = 0` og `parking = 'sx-fleet'`, og gemmer de oprindelige værdier i `sx_fleet_import_rows`, så ændringen kan rulles tilbage.
2. Kildedata røres ikke. Køretøjet får status *afventer frigivelse* i Fleet og kan først udleveres, når serverejeren selv har fjernet det fra det andet garagescript.

Kundens data slettes aldrig.

## NUI og placeringsværktøj

**NUI.** Én NUI i vanilla JS, HTML og CSS uden framework og uden bundler (ADR-0005), bygget på den vendorede NUI-kerne: bus, store, i18n og dom. Brugerfladen overføres fra S14-simulationen: samme layout, komponenter, CSS-variabler, lyst og mørkt tema og dansk og engelsk. Overførslen sker visning for visning, så den kan sammenlignes med referencen. Simulationens testpanel, fiktive server, kort og testdata flyttes ikke, og en pakkekontrol afviser en kundepakke, der indeholder dem.

- **Tre visninger i samme NUI:** Udleveringsterminal (ved køretøjet og ved stationens terminal), Flåde- og materielstyring (portal) og placeringsværktøjets panel.
- **Data:** NUI'en sender hensigter som konvolutter og viser serverens svar. Store lister hentes med server-pagination, søgning og filtre. NUI'en abonnerer kun på ændringer for den åbne visning.
- **Ingen aktivitet i lukket tilstand:** ingen timere, løkker eller abonnementer, når NUI'en er lukket.
- **Tekster:** alle i `locales/da.json` og `en.json` (ADR-0026). Simulationens tekster genbruges som udgangspunkt.
- **Visuel regression:** skærmbilleder af S14 i fire bredder og to temaer er referencen. Afvigelser godkendes eksplicit.

**Placeringsværktøj.** Et administrationsværktøj i spillet for Administrator. Det åbnes med en kommando eller fra Indstillinger → Stationer og garage.

- **Opretter og redigerer:** kredse, stationer, parkeringsområder, enkelte pladser, udleveringsterminaler, nøgleskabe, værkstedsområder og afleveringspunkter for bjærgning.
- **Placering:** en klientside-raycast viser en spøgelsesmarkering med position og retning. Pladsens størrelse vælges efter kategori (personbil, varevogn, MC). Funktionerne er kopiér række, flyt, drej, test spawn og slet ledig plads.
- **Garagemotorens parametre:** indlæsnings- og fjernelsesafstand, forsinkelse og stationens zone konfigureres i samme værktøj og vises som cirkler.
- **Regler:** som i simulationen. En plads i brug, tildelt, reserveret eller blokeret kan ikke fjernes, og alle ændringer logges i historikken.
- **Ingen MLO- eller prop-redigering.** Interaktionspunkter er usynlige zoner med markering og E-interaktion. ox\_target er en senere adapter.
- **Eksport og import** af en stations placeringer som JSON, så en serverejer kan dele eller gendanne opstillingen.

## Performance, netværk, installation og opdatering

Ingen performance er lovet, før den er målt på testserveren. Budgetterne nedenfor er føreløbige mål (ADR-0020) og måles med sx-police' perf-værktøjer fra F1.

**Server.** Ingen faste løkker uden arbejde. Garagekøen, oprydning og outbox kører med intervaller og små portioner. Pladecachen og aktive udleveringer ligger i hukommelsen. Databasekald er asynkrone med timeout (ADR-0046), og eksterne kald blokerer aldrig serveren. Hver udlevering, aflevering og økonomisk handling måles i antal databaseskrivninger.

**Klient.** Ingen tråd, når spilleren ikke er tæt på en station eller et flådekøretøj. Nærhed afgøres af sjældne afstandstjek (fx hvert sekund) og først tæt på af tjek pr. frame til E-interaktion. Telemetri (km, stand, brændstof) sendes kun fra føreren og samles til få prøver i minuttet.

**Netværk.** Blips sendes kun til autoriserede modtagere som ændringer. Stillestående køretøjer springes over, og intervallet er konfigurerbart pr. kategori. NUI-data sendes kun til den spiller, der har visningen åben. State bags indeholder kun nummerpladen.

**Målepunkter på testserveren:** servertid (ms og spidser), klient-FPS og frametime, hukommelse, netværkstrafik og databaseskrivninger med 10, 25, 50 og 100 køretøjer og alle garagemodeller.

**Installation.**

1. Kræv OneSync, oxmysql og ESX Legacy. Kopiér `sx-fleet` og tilføj `ensure sx-fleet` efter oxmysql og es\_extended.
2. Migrationerne kører selv ved første start med lås og strukturkontrol. Der er ingen manuel SQL.
3. Giv administratorer `add_ace group.admin sx-fleet.admin allow`.
4. Vælg profil, patruljekilde og eventuelle adaptere i `config/config.lua`.
5. Opret stationer og pladser med placeringsværktøjet, eller importer en eksporteret opstilling.
6. Importer eventuelt eksisterende politikøretøjer med forhåndsvisning og godkendelse.

Kommandoen `sx-fleet:status` viser version, profil, adaptere, handshakes og eventuelle konfigurationsfejl.

**Opdatering.** Ny version lægges ind over den gamle. Kundens `config/config.lua` bevares, og pakkens standard lægges ved siden af som `config.default.lua` (ADR-0053). Nye felter har standardværdier, og fjernede felter står i `CHANGELOG.md`. Migrationerne kører kun fremad og rører kun Fleets egne tabeller. Data bevares ved enhver opdatering.

**Udgivelse.** Build med escrow på kerne og forretningslogik. Config, locales, SQL, adaptere og NUI forbliver åbne (ADR-0010). Release-workflowet bygger zip og checksum, men publicerer ikke automatisk (ADR-0039).

## Udviklingsplan F0–F14

Den første version kører på testserveren efter F2. Derefter får hver fase en ny version på testserveren, som afprøves mod S14-referencen, før næste fase begynder. Hver fase afsluttes med en kort rapport, test på FXServer og din godkendelse, før den merges fra `develop` til `main`.

| Fase | Formål | Funktionalitet | Afhænger af | Leverancer | Fungerende i FiveM |
| --- | --- | --- | --- | --- | --- |
| F0 Fundament | Et byggeklart repository | Repository, CI, sync af delte pakker, build, migrationer, config, locale, statuskommando, NUI-skal, ACE-administrator | – | sx-fleet starter på testserveren og opretter tabeller | Resourcen starter, migrerer og viser status |
| F1 Register, stationer og garage | Flåden findes i verden | Identiteter, vognnummerserier, stelnumre, stationer og pladser fra config, klassisk og dynamisk garagemotor, genstart | F0 | Oprettelse af køretøjer som administrator, køretøjer på pladser | Køretøjer indlæses og fjernes på Vestby uden dubletter |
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

**Første testserverversion efter F2.** Vestby Politistation med pladser fra config, Balanceret profil uden økonomi, dynamisk garage, administrator opretter køretøjer, udlevering og aflevering ved terminalen og ved bilen, virtuelle nøgler og lås, historik og rollekobling fra esx\_policejob. Den kører ved siden af esx\_garage og sx-police uden at ændre dem. Portalen viser i F2 kun Overblik og Køretøjer.

**Arbejdsform.** Hver fase starter med en kort fasebeskrivelse, som du godkender. Den bygges i en feature-branch med tests (luaunit, kontrakttests og migrationstests mod de tre databaser). Fasen deployes til testserveren fra `develop` og afsluttes med en rapport og din godkendelse. F4 og F5 kan køre parallelt, og det samme kan F8 og F10. F0–F2 kommer først, fordi de giver den hurtigste vej til noget, der kører i spillet.
