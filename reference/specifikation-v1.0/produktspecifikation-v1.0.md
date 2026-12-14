# SX Fleet Management – Produktspecifikation v1.0

**Status:** låst version 1.0, godkendt 14. december 2026. Browsersimulationen er afsluttet, og S14 er den godkendte reference. Samler alle godkendte beslutninger fra researchrapport V2, de ti produktbeslutninger og simulationstrin S0.1–S14. Erstatter de enkelte trinbeskrivelser i fanen Arbejdsgrundlag S0–S13, som bevares uændret som beslutningslog. Ved uoverensstemmelse gælder denne fane. Der er ikke skrevet FiveM-kode, og ingen eksisterende SX-resources er ændret.

## 1. Formål og grundprincipper

SX Fleet Management (resource `sx-fleet`) er et selvstændigt flåde- og materielstyringssystem til politi-RP i FiveM. Politiet får en begrænset, fysisk og permanent køretøjsflåde, hvor hvert køretøj har identitet, historik, stand, udstyr, nøgler og økonomi.

- **Databasen er sandheden.** Entity'en er kun en visning og kan fjernes og genskabes uden datatab. Intet repareres, optankes eller afleveres automatisk.
- **Selvstændighed.** Fleet kræver ingen andre SX-produkter, og intet SX-produkt kræver Fleet. Integrationer er valgfrie og går gennem versionerede API'er og adaptere. Fleet ændrer ikke Bifrosts, ANPG's eller Pace-Tracks godkendte regler.
- **Serverautoritet.** Alle handlinger valideres på serveren. Skjulte faner og state bags er aldrig adgangskontrol. Offentlige state bags indeholder kun nummerpladen.
- **Ingen dubletter og ingen dobbeltbetaling.** Atomiske handlinger, unikke begrænsninger, idempotensnøgler, outbox og inbox. Ukendte udfald markeres til afstemning og gentages aldrig automatisk.
- **Konfigurerbar realisme.** Tre profiler på samme datamodel. Individuelle indstillinger gælder uanset profil. Profil- og modelskift taber aldrig data og påvirker kun nye handlinger.
- **Fleet administrerer køretøjer, ikke patruljer.** Kaldenavne vises kun skrivebeskyttet fra en patruljeintegration, ellers bruges vognnummeret. Fleet ejer alle flådens køretøjsblips.
- **Ingen officielle myndighedslogoer** i det kommercielle produkt. Simulationens logoer er kun til intern brug og erstattes af en lore-venlig identitet før salg.

**Uden for produktet:** eget patruljesystem og kaldenavne, automatisk skift mellem økonomikilder, separat værksteds- eller nøgleskabs-NUI, obligatoriske MLO'er, props og modeller, tagnumre og mærkater, obligatorisk fysisk montering af udstyr, våben, beklædning og personlig udrustning, rigtige politisystemnavne, automatiske sletteregler for forretningshistorik.

## 2. Moduler og afhængigheder

| Modul | Indhold | Afhænger af | Obligatorisk |
| --- | --- | --- | --- |
| M0 Kerne | Database, migrationer, hændelseslog, outbox/inbox, idempotens, konfiguration, locale (DA/EN), rettighedsmotor, adapterramme, revisionsspor | – | Ja |
| M1 Køretøjsregister | vehicleUid, stelnr., vognnr., reg.nr., stamkort, eksterne ID'er, arkiv, import | M0 | Ja |
| M2 Stationer og pladser | Kredse, stationer, områder, pladser, interaktionspunkter, placeringsværktøj | M0 | Ja |
| M3 Garagemotor | Klassisk og dynamisk model (permanent eksperimentel), indlæsning, fjernelse, genstart, teknisk tab, kontrolleret genskabelse | M1, M2, M6 | Ja |
| M4 Udlevering og adgang | Udlevering, aflevering, overdragelse, reservation, virtuelle nøgler og lås, patruljeadgang | M1–M3, M6 | Ja (reservation valgfri) |
| M5 Avanceret nøgleadministration | Hoved-, reserve- og erstatningsnøgler, nøgleskab, fysiske nøgle-genstande | M4, M10 | Valgfri |
| M6 Stand og telemetri | Skader, fejlmeldinger, kilometer, brændstof, kørebog, serviceinterval | M1 | Ja |
| M7 Værksted og bjærgning | Arbejdsordrer, taksering, reparation, kassation, bjærgning, midlertidig adgang | M1, M6, M8, M10 | Ja |
| M8 Katalog, udstyr og materiel | Modelkatalog, udstyrsprofiler, installation, driftsstatus, materielpakker | M1 | Ja |
| M9 Indkøb | Rekvisition, godkendelse, opbygning, levering, delleveringer, registrering, salg og udfasning | M1, M8, M10 | Ja |
| M10 Økonomi | Kontoniveauer, kategorier, bevillinger, reservation, betaling, afstemning, adaptere | M0 | Valgfri (fra i Simpel) |
| M11 Registrering og efterlysning | Nummerplader, pladehistorik, omregistrering, efterlysning, pladecache, synkronisering | M1, M10 | Ja (efterlysning til ANPG/MDT valgfri) |
| M12 Kort og blips | Blips pr. kategori, synlighed, rækkevidde, civile politibiler | M1, M4 | Ja |
| M13 Brugerflader | Udleveringsterminal og Flåde- og materielstyring i én NUI, Indstillinger, Historik | Alle | Ja |

## 3. Identiteter og statusdimensioner

| Identitet | Regel |
| --- | --- |
| vehicleUid | Teknisk nøgle (ULID). Ændres aldrig. Vises aldrig for spillere. |
| Eksterne ID'er | Koblinger til Bifrost, ANPG, MDT og registre. Pr. system. |
| Stelnr. | SXQ + oprettelsesår + 10-cifret globalt løbenummer (17 tegn), fx SXQ20260000000001. Ændres og genbruges aldrig. |
| Vognnr. | Serie pr. kategori med egen tæller: Lima, Foxtrot, Bravo, Hotel, Mike Kilo, Mike, Reaktionspatruljen (kun tal), Kilo og Kilo Lima. Genbruges aldrig. Kun administrativ rettelse med begrundelse. |
| Reg.nr. | Aktiv nummerplade. Ændres kun ved omregistrering. Tidligere plader gemmes permanent og genudstedes ikke som standard. |
| Kaldenavn | Kun fra patruljeintegration, skrivebeskyttet. Ellers vognnr. Aldrig et krav for udlevering. |
| NetID | Kun den aktuelle entity. Aldrig en nøgle og aldrig vist i historik. |

Status er uafhængige dimensioner: fysisk tilstand (intakt, beskadiget, ødelagt, totalskadet), tilgængelighed (driftsklar, ikke klar, på værksted, i transit, spærret, udfaset), udleveringsstatus, aktive hændelser (efterladt, bortkommet, stjålet, teknisk tab, efterlysning, bjærgning – flere samtidig), tildelt plads, faktisk placering, entity-status, registrerings- og synkroniseringsstatus og udstyrets driftsstatus pr. enhed. Ødelagt medfører hverken totalskade, kassation, tyveri, efterlysning eller omkostninger.

## 4. Funktionelle regler pr. område

**Stationer og garage.** Garagemodellerne klassisk og dynamisk (standard). Permanent er eksperimentel. Udleverede eller benyttede køretøjer og køretøjer med spillere fjernes aldrig. Tilstanden gemmes før fjernelse. Skift af garagemodel ændrer ingen data. Pladspræference (garage, udendørs, ingen) pr. kategori og station. Reserverede, blokerede eller af en rekvisition holdte pladser tildeles aldrig andre.

**Udlevering.** Betjenten overtager den fysiske bil. Én personlig udlevering pr. betjent. Km og brændstof registreres ved aflevering. Almindelige og spærrende fejl skelnes. Overdragelse flytter adgangen. Udlevering er spærret ved uafklaret betaling, kritisk registreringsændring, stjålet, bortkommet eller teknisk tabt køretøj samt manglende påkrævet udstyr.

**Reservation (valgfri).** Fra som standard og kan slås til pr. kategori i alle tre profiler, fordi profilerne er forudindstillinger, og individuelle indstillinger altid går forud. Et bestemt køretøj, start og slut, ansvarlig betjent, valgfrit formål, annullering, automatisk udløb og højeste varighed (standard 72 timer). Ingen overlap for samme køretøj. Spærringsperioden før start er konfigurerbar (standard 60 min). I perioden kan køretøjet kun udleveres til den reserverende betjent. Godkendte roller kan udlevere som undtagelse med begrundelse, som logges. En reservation giver hverken nøgler eller adgang, og køretøjet bliver på sin plads. Skade, tyveri eller efterlysning, værksted og udlevering til en anden markerer reservationen som berørt. Uafhentet reservation udløber (standard 30 min efter start). Slået fra gør den ikke udlevering sværere.

**Nøgler.** Indbygget virtuelt nøglesystem og låste parkerede køretøjer i alle profiler. Patruljemedlemmer får adgang via patruljeintegrationen. Værksted og bjærgning får midlertidig adgang, som fjernes automatisk. Avanceret nøgleadministration (til i Realistisk) giver unikke nøgle-ID'er knyttet til vehicleUid, erstatningsnøgler mod betaling (standard 1.500 kr) og nøgleskab som fane i terminalen. Fysiske nøgle-genstande er valgfrie og fra som standard. Fleet lover ikke beskyttelse mod nøgler fra andre scripts, hvor adapteren ikke kan det. Pladebaserede eksterne nøgler flyttes ved omregistrering med egen synkroniseringsstatus.

**Stand og kilometer.** Egen km-tæller uafhængig af Pace-Track, beskyttet mod teleport, respawn, admin-flytning og genstart. Kørebog: Simpel fra, Balanceret automatisk, Realistisk automatisk med formål. Serviceinterval standard 15.000 km pr. køretøj, model eller standard.

**Værksted og bjærgning.** Arbejdsordrer, taksering, reparationsgrænse (standard 25.000 kr), totalskadegrænse (standard 60 % af værdien), kassation med begrundelse og bjærgning (standard 1.800 kr). Mekaniker frigiver i Simpel og Balanceret, i Realistisk kun flådeansvarlig og administrator. Aldrig automatisk kassation ved teknisk fjernelse.

**Katalog, udstyr og materiel.** Udstyrsprofil pr. model: ikke kompatibelt, eftermonterbart eller fastmonteret samt egenskaben påkrævet. Katalogændringer ændrer aldrig eksisterende køretøjer. Manglende løst materiel giver en bemærkning. Kun påkrævet udstyr gør køretøjet ikke driftsklart. Udstyr ændres kun, når køretøjet står på stationen eller værkstedet og ikke er udleveret.

**Indkøb.** Hele beløbet reserveres ved rekvisitionen og betales ved levering, ved flere køretøjer som én delbetaling pr. køretøj. Pris, udstyr og materiel fastlåses på rekvisitionen. Forhøjelser kræver ny godkendelse. Rekvisitionen afsluttes, når køretøjerne kan udleveres.

**Økonomi.** Kontoniveauer stat, kreds og station. Beløbsgrænser 10.000 kr automatisk, 50.000 kr flådeansvarlig, derover ledelsen (konfigurerbart). Krav om forskellig opretter og godkender kan slås til. Et deaktiveret niveau kan erstattes af nærmeste aktive niveau. En utilgængelig konto erstattes aldrig. Posteringer er uforanderlige.

**Registrering og efterlysning.** Omregistrering i 10 trin med pladereservation, gebyr (standard 1.180 kr) og synkronisering pr. integration. Spærret for udleverede, stjålne, efterlyste og bortkomne køretøjer, medmindre administrator laver en undtagelse med begrundelse. Efterlysningens tre tilstande: efterlyst, lokaliseret og afventer overtagelse, afsluttet. Civile politibiler fremstår som almindelige køretøjer ved almindelige opslag.

**Kort og blips.** Fleet ejer alle køretøjsblips. Konfiguration pr. kategori. Standard: udleverede køretøjer for autoriserede politispillere. Serveren filtrerer pr. modtager, og civile modtager intet. Sidst kendt position vises nedtonet og aldrig som liveposition.

**Profilskift og økonomiske forpligtelser (S14).** Et profilskift påvirker kun nye handlinger. Indgåede forpligtelser gennemføres efter de regler, de blev indgået under. Det gælder godkendte eller påbegyndte arbejdsordrer, rekvisitioner og bestillinger, delleveringer, bjærgninger, omregistreringer, erstatningsnøgler, reserverede beløb og betalinger under afstemning. En godkendt arbejdsordre bliver derfor ikke gratis ved skift til Simpel. Arbejdsordrer, der endnu ikke er godkendt, behandles efter den nye profil gennem en kontrolleret ændring, som registreres i historikken. Historikken bevares altid.

**Robusthed.** Genstart bevarer alle data. Udleverede køretøjer genskabes på senest gyldige position, ellers afventer de kontrolleret genskabelse. Planlagt fjernelse, teknisk tab, efterladt, bortkommet, stjålet, ødelagt og totalskadet holdes adskilt.

## 5. Konfigurationsprofiler (kontrolleret mod simulationen)

| Funktion | Simpel | Balanceret (standard) | Realistisk |
| --- | --- | --- | --- |
| Garagemodel | Klassisk | Dynamisk | Dynamisk |
| Økonomiske niveauer | Fra | Kreds | Kreds og station (stat valgfri) |
| Indkøbsforløb | Direkte, uden betaling | Med godkendelse | Fuldt forløb med bestilling |
| Byggetid / leveringstid | 0 / 0 dage | 0 / 0 dage | 2 / 1 dage |
| Reparation | Gratis øjeblikkelig som aktiv handling | Betalt værksted | Arbejdsordrer med mekaniker |
| Totalskade | – | Taksering, reparation altid mulig mod betaling | Totalskadegrænse, admin-undtagelse med begrundelse |
| Service | Fra | Påmindelse | Spærring |
| Kørebog | Fra | Automatisk | Automatisk med formål |
| Omregistrering | Fra | Til | Til |
| Låste køretøjer og virtuelle nøgler | Til | Til | Til |
| Avanceret nøgleadministration | Fra | Fra | Til |
| Nøgleskab | Fra | Valgfrit | Valgfrit |
| Fysiske nøgle-genstande | Fra | Fra | Valgfrit, fra |
| Reservation | Fra, kan slås til pr. kategori | Fra, kan slås til pr. kategori | Fra, kan slås til pr. kategori |
| Efterlysning til ANPG/MDT | Fra | Fra | Fra |
| Automatiske bevillinger og automatisk bjærgning | Fra | Fra | Fra |
| Blips | Udleverede for politi | Som Simpel | Som Simpel |

Simulationen afviger fra den oprindelige profiltabel på ét punkt: i Simpel er indkøb ikke slået fra, men direkte og gratis, fordi økonomien er slået fra. Det er den godkendte adfærd.

## 6. Roller og rettigheder

Fem roller: Betjent, Mekaniker, Flådeansvarlig, Ledelse og Administrator. Serverejeren styrer konfigurationsfilerne. De tidligere foreslåede roller Bjærgning og Økonomiansvarlig er ikke selvstændige roller: bjærgning får midlertidig adgang gennem opgaven eller bjærgningsadapteren, og økonomiske rettelser og afstemning ligger hos Administrator.

| Rolle | Standardrettigheder |
| --- | --- |
| Betjent | Udlevering, aflevering, overdragelse, fejlmelding, egne reservationer, materieloptælling, se egne stationers køretøjer |
| Mekaniker | Værksted, taksering, reparation, frigivelse (Simpel og Balanceret), udstyr og materiel, midlertidig køretøjsadgang |
| Flådeansvarlig | Køretøjsregister, overførsler, pladser, rekvisitioner, bjærgning, efterlysning, omregistrering, reservationer for andre, undtagelser fra reservation, godkendelser op til 50.000 kr |
| Ledelse | Godkendelser over grænsen, bevillinger, overførsler, læseadgang til værksted og økonomi |
| Administrator | Alt ovenstående, Indstillinger, profiler, administrative undtagelser med begrundelse, afskrivning, manuelt vognnr., genskabelse, import, placeringsværktøj |

Adgang til sider og funktioner kan ændres pr. rolle. Overblik er altid tilgængeligt og Indstillinger kun for Administrator. Rækkevidden er alle kredse, egen kreds eller egen station. Udlevering kan begrænses pr. køretøjskategori med krav om kvalifikation (hundefører, indsatsleder, civil tjeneste, MC-fører). Roller kobles til frameworkets job og grade (se beslutning 3).

## 7. Brugerflader

Én fælles NUI med lyst tema som standard, mørkt valgfrit, dansk og engelsk:

- **Udleveringsterminal:** ved køretøjet, stationens køretøjer, mine reservationer og nøgleskab, når det er slået til.
- **Flåde- og materielstyring:** Overblik, Køretøjer, Udleveringer (med Reservationer), Værksted, Materiel, Indkøb, Økonomi, Stationer, Historik og Indstillinger.
- **Indstillinger** samler 14 kategorier. Hver indstilling vises ét sted og skriver til samme lager som modulets side. Ændringer logges i historikken.
- **Historik:** fælles søgning og filtre uden tekniske ID'er.

Ingen løkker eller timere, når NUI'en er lukket. Server-pagination ved store lister.

## 8. Integrationsgrænser

Alle integrationer er valgfrie, aktiveres i konfigurationen og kontrolleres med handshake (`GetApiVersion`). Fleet's eget server-API (`sx-fleet`, v1) og udgående hændelser via outbox kræver, at kalderen står på listen over tilladte resources.

| System | Fleet læser | Fleet skriver | Fleet gør aldrig |
| --- | --- | --- | --- |
| SX Bifrost | Patrulje og kaldenavn for betjent eller køretøj | Registrerer køretøjer med `RegisterVehicle(netId, {registryAdapter = "sx-fleet", registryKey = vehicleUid})`, kobler og afkobler køretøj til patrulje, melder planlagt fjernelse | Opretter patruljer, sætter kaldenavne, overlader blips til Bifrost |
| SX ANPG | – | Svarer på pladeopslag fra cachen (hitkategorier, se beslutning 9) og udstyrsforespørgsler | Afslører civile politibiler ved almindelige opslag |
| SX Pace-Track | – | Svarer på udstyrsforespørgsler | Henter km fra Pace-Track |
| Patruljesystemer (fx omik\_polititablet) | Patruljenummer og medlemmer, når Bifrost ikke bruges | – | Ændrer patruljer |
| Økonomi, nøgler, inventory, brændstof, target | Efter adapterens kapabiliteter | Efter adapterens kapabiliteter | Skifter automatisk til en anden kilde |
| Garagescripts og køretøjsregistre | Import ved installation, valgfri spejling | – | Lader flådekøretøjer udtage via et andet garagescript |

Udstyrskontrol: når et SX-produkt spørger, svarer Fleet med kompatibilitet, installation og driftsstatus. Forbindelsesstatus og funktionstilstand holdes adskilt. Svarer Fleet ikke, bruger produktet sidst kendte status, og et kendt problem giver aldrig adgang. Ellers afgør en konfigurerbar fallback.

## 9. Obligatorisk og valgfrit

**Altid med:** M0–M4 (uden reservation), M6–M9, M11 (uden efterlysningsintegration), M12, M13, indbygget nøglesystem og lås, revisionsspor, DA/EN.

**Valgfrit:** økonomi (M10), avanceret nøgleadministration og nøgleskab (M5), fysiske nøgle-genstande, reservation, omregistrering i Simpel, efterlysning til ANPG/MDT, ekstern logning, import, permanent garagemodel (eksperimentel), alle eksterne integrationer.

## 10. Simulation og FiveM

| Kun i simulationen | Skal implementeres i FiveM |
| --- | --- |
| Testpanel, rollevælger, simuleret tid og fejlinjektion | Rigtige roller fra framework og grade |
| Fiktive data, testflåde og fiktive registre (DMR, eksternt register, MDT) | Rigtige adaptere efter beslutning 1 |
| Stiliseret kort | GTA-blips med sprites og farver, der kontrolleres i spillet |
| Simulerede nøglescripts, mekaniker- og bjærgningsscripts | Adaptere med kapabilitetsmatrix |
| 2D-placeringssimulation | Placeringsværktøj i spillet (beslutning 5) |
| Simuleret importkilde | Importadaptere (beslutning 4) |
| Prøvefelt for job og grade | Rollekobling i konfigurationen |
| Lore-logoer | Lore-venlig identitet før salg |

Ingen performance er lovet, før den er målt på testserveren. Testprotokollen for FiveM (garage og skalering, genstart og tab, udlevering, nøgler, værksted, økonomi, registrering og ANPG, blips, profiler) gælder uændret.

## 11. Godkendte beslutninger (14. december 2026)

**1. Adaptere i første udgivelse.** *Anbefaling:* ESX (es\_extended), oxmysql, indbygget økonomi og ESX society-konti (esx\_addonaccount), indbyggede nøgler og lås, indbygget E-interaktion, ox\_lib-notifikationer som valgfri, sx-bifrost, sx-anpg, sx-pacetrack og omik\_polititablet som patruljekilde. Nøglescripts (qbx\_vehiclekeys, wasabi\_carlock, qs-vehiclekeys), ox\_inventory-nøgler, ox\_fuel og LegacyFuel, ox\_target og okokVehicleShop i version 1.1. *Begrundelse:* matcher testserveren og holder første udgivelse testbar. *Alternativ:* bredere adapterliste fra start mod mere test. *Betydning:* v1.0 virker fuldt uden tredjepartsscripts.

**2. Frameworkunderstøttelse.** *Anbefaling:* ESX først bag en framework-uafhængig bridge. QBCore og Qbox i 1.x, når ESX-versionen er stabil. *Begrundelse:* samme strategi som sx-police (ADR-0006) og serverens ESX Legacy 1.16.3. *Alternativ:* standalone-tilstand med ACE-rettigheder. *Betydning:* ingen QB-specifik kode i v1.0, men ingen ESX-kald uden for adapteren.

**3. Standardroller og job og grade.** *Anbefaling:* de fem roller i afsnit 6. Standardkobling: job police grade 0–2 → Betjent, grade 3 → Flådeansvarlig, grade 4 (boss) → Ledelse, job mechanic → Mekaniker, Administrator via ACE-rettigheden `sx-fleet.admin`. *Begrundelse:* følger esx\_policejobs standardgrader og holder administration uafhængig af jobbet. *Alternativ:* Administrator som højeste grade. *Betydning:* virker uden ændringer på testserveren.

**4. Importadaptere.** *Anbefaling:* v1.0 importerer fra ESX `owned_vehicles` (job-køretøjer, som esx\_garage bruger) og fra en generisk CSV/JSON-fil, med forhåndsvisning, konflikter og dubletter som i simulationen. jg-advancedgarages, qbx\_garages og cd\_garage følger senere. *Begrundelse:* dækker testserveren og alle andre via filen. *Betydning:* import er engangsadministration og kører aldrig automatisk.

**5. Placeringsværktøjets omfang.** *Anbefaling:* et administrationsværktøj i spillet til kredse, stationer, parkeringsområder, pladser (position, retning, størrelse), udleveringsterminaler, nøgleskabe, værkstedsområder og afleveringspunkter for bjærgning. Kopiér række af pladser, test af spawn og flyt. Ingen polyzoner, props eller MLO-redigering i v1.0. *Begrundelse:* dækker hele simulationens model uden afhængigheder. *Alternativ:* kun konfigurationsfiler i v1.0. *Betydning:* nødvendigt for at installere på andre servere.

**6. Ekstern logning.** *Anbefaling:* valgfri og fra som standard. Discord-webhook og generisk JSON-webhook for udvalgte hændelsestyper, leveret via outbox (mindst én gang, med idempotensnøgle), kun med navn, rolle, vognnummer og handling. *Begrundelse:* revisionsspor uden for spillet uden at gøre Fleet afhængig. *Betydning:* lille modul i v1.0.

**7. Opbevaring og arkivering.** *Anbefaling:* forretningsdata og historik slettes aldrig automatisk. Udfasede køretøjer arkiveres med historik. Tekniske logge, behandlede outbox- og inbox-rækker og idempotensposter ryddes efter konfigurerbar tid. Standardværdierne fastlægges efter målinger i FiveM. Administrator kan eksportere historik som CSV eller JSON. *Begrundelse:* følger beslutning 4 og sx-police ADR-0037. *Betydning:* databasen vokser kun med forretningshændelser.

**8. Bifrosts patruljemodul og fjernelsesårsager.** *Anbefaling:* Fleet læser patrulje og kaldenavn med `GetUnitForVehicle` og `GetUnit`, kobler ved udlevering med `LinkUnitVehicle` og afkobler med `UnlinkUnitVehicle`. Fleet bruger aldrig `CreateUnit` eller `SetUnitCallsign`. Fjernelsesårsager kortlægges til Bifrosts nuværende værdier: planlagt fjernelse → `garage`, salg, ophugning og afskrivning → `deleted`, alt andet meldes ikke og registreres i Bifrost som `unknown`. En senere udvidelse af Bifrosts API med destroyed, lost og stolen foreslås, men ændres ikke nu. *Begrundelse:* kræver ingen ændring i sx-bifrost og respekterer, at patruljerne ejes af patruljesystemet. *Betydning:* Fleet virker uden Bifrost og med Bifrost uden Bifrost-ændringer.

**9. Hitkategorier mellem Fleet og ANPG.** *Anbefaling:* rød »Efterlyst køretøj« ved aktiv efterlysning, gul »Lokaliseret – afventer overtagelse« og gul »Historisk nummerplade«, og intet hit ved almindelige flådekøretøjer og civile politibiler. »Ikke klar« er ikke et ANPG-hit. Efterlysning til ANPG er fra som standard. *Begrundelse:* passer til ANPG's farveskala og beskytter civile politibiler. *Betydning:* kræver kun Fleets pladecache og ANPG's eksisterende hitvisning.

**Præciseringer ved godkendelsen:**

- **Adaptere:** SX-produkterne og testserverens systemer prioriteres. Fleet fungerer selvstændigt med intern økonomi, virtuelle nøgler og indbyggede interaktioner. Flere tredjepartsadaptere følger efter første udgivelse.
- **Roller:** koblingen fra job og grade er en redigerbar standard og ikke hardcoded. Administratorrettigheder kontrolleres på serveren og er uafhængige af politijobbet.
- **Import:** ESX `owned_vehicles`, CSV og JSON. Importen er kontrolleret og kræver godkendelse. Et importeret køretøj må ikke kunne udleveres både gennem Fleet og et andet garagescript. Kundens køretøjsdata ændres eller slettes aldrig uden udtrykkelig godkendelse.
- **Placeringsværktøj:** stationer, parkeringsområder, pladser, terminaler, nøgleskabe, værkstedsområder og afleveringspunkter konfigureres i spillet. Der udvikles ikke MLO- eller prop-redigering. Garagemotorens områder og afstande kan fortsat konfigureres.
- **Opbevaring:** køretøjshistorik, identiteter, økonomiske posteringer og øvrige centrale forretningsdata slettes aldrig automatisk.
- **Bifrost:** Bifrosts eksisterende API og fjernelsesårsager bruges, hvor de dækker behovet. Er både Bifrost og omik\_polititablet installeret, vælger serverejeren patruljekilden. Fleet ejer alle køretøjsblips.
- **ANPG:** farver og kategorier kan konfigureres. Fleet bruger ANPG's eksisterende hitarkitektur og undertrykker aldrig andre gyldige hits fra ANPG eller SX DMR.

## 12. Overgang til FiveM

Den godkendte retning er udfoldet i Doc, som afløser forslaget nedenfor, hvor de afviger.

**Repository og branches.** Nyt privat repository `sx-fleet`, adskilt fra sx-police, med `main` (udgivelser) og `develop` (aktiv udvikling) samt korte feature-branches. Samme CI, lint og tests som sx-police.

**Genbrug fra SX-arkitekturen uden afhængighed.** Fra sx-police kopieres, i en fast og versioneret udgave, bridge-pakken (framework-, database- og notify-adaptere, modulindlæser, validering, locale, log, migrationsrunner), build-værktøjet med escrow-liste, test-kit og NUI-kernen (bus, store, i18n, dom). Kopien opdateres med et synkroniseringsscript og vendores ind i resourcen ved build som i ADR-0002. Konventionerne genbruges: ULID, tidspunkter i millisekunder, ingen sletning af forretningsdata, transaktionel outbox og inbox, event-konvolutter, handshake og bevarelse af kundens config. Bifrosts Patroller-visning og designsystem genbruges ikke, fordi Fleet har sit eget designsprog.

**Teknisk arkitektur.** Én resource `sx-fleet`. Serveren rummer kernen og domænetjenester pr. modul. Klienten håndterer interaktion, entities, telemetri-prøver og blips. NUI'en er vanilla JS uden bundler, overført fra simulationens brugerflade uden testpanel og simulationskode. Hårde afhængigheder: OneSync og oxmysql.

**Databasestruktur.** Præfiks `sx_fleet_`, egne migrationer med lås. Tabelgrupper: register (vehicles, external\_ids, series, plates, plate\_history), stationer (districts, stations, areas, spaces, placements), brug (issues, access, reservations, keys, key\_events), stand (condition, damages, odometer), værksted (workorders, workorder\_lines, tows), katalog (models, equipment, kit), indkøb og økonomi (requisitions, requisition\_units, accounts, transactions, payments, grant\_rules), registrering (reg\_operations, wanted), administration (settings, rights, role\_map) og teknik (history, events, outbox, inbox, idempotency, migrations, schema\_lock).

**Frameworkadaptere.** Al framework-adgang gennem bridgens Framework-grænseflade: spiller, job og grade, penge og notifikationer. Rollekoblingen ligger i Fleet-konfigurationen.

**Server og klient.** Serveren er autoritativ, validerer hver anmodning i fast rækkefølge og svarer én gang pr. anmodning. Klienten sender hensigter og viser serverens tilstand.

**Garagemotor.** Server-oprettede køretøjer (OneSync), tilstand gemmes før fjernelse, dynamisk indlæsning efter afstand og spillere, dubletværn pr. vehicleUid, genskabelse efter genstart og kontrolleret genskabelse.

**Integrationer.** Bygges efter kernen, hver bag handshake og en adapter med kapabilitetsmatrix, i rækkefølgen Bifrost, ANPG, Pace-Track og omik\_polititablet.

**Udviklingsrækkefølge.**

1. F0 Fundament: repository, build, CI, vendoret bridge, migrationer, config, locale, NUI-skal.
2. F1 Register, stationer og garagemotor.
3. F2 Udlevering, aflevering, nøgler og lås samt terminal.
4. F3 Stand, kilometer, brændstof og kørebog.
5. F4 Værksted og bjærgning.
6. F5 Katalog, udstyr og materiel.
7. F6 Økonomi.
8. F7 Indkøb.
9. F8 Registrering, efterlysning og pladecache.
10. F9 Avanceret nøgleadministration og nøgleskab.
11. F10 Kort og blips.
12. F11 Portal: Overblik, Historik, Indstillinger, profiler, reservationer og import.
13. F12 Placeringsværktøj i spillet.
14. F13 Integrationer med SX-produkter og patruljesystem.
15. F14 QBCore og Qbox.

**Første fungerende version på testserveren (efter F2).** Vestby Politistation placeret via konfiguration, Balanceret profil uden økonomi, oprettelse af køretøjer som administrator, dynamisk garage, udlevering og aflevering ved terminalen og ved bilen, indbyggede nøgler og lås, historik og rollekobling fra esx\_policejob. Den kører ved siden af esx\_garage og sx-police uden at ændre dem.

Implementeringen påbegyndes først efter godkendelse af S14 og denne specifikation v1.0.
