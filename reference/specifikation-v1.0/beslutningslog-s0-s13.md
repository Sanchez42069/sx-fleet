# SX Fleet Management – Produktspecifikation og simulationsplan (forslag)

Dec 7, 2026 · @Liam Bøjlesen

Den samlede produktspecifikation for SX Fleet Management, bygget på researchrapport V2 og de ti godkendte produktbeslutninger. **Godkendt 7. december 2026 som grundlag for browsersimulationen**, med de præciseringer der er indarbejdet nedenfor. Ved uoverensstemmelse har [beslutningsloggen i researchrapporten](https://claude.ai/artifact/D5cbUFvuMzKttwaSHWajTr) forrang. Der er ikke skrevet FiveM-kode.

## Formål, afgrænsning og grundprincipper

SX Fleet Management er et selvstændigt flåde- og materielstyringssystem til politi-RP i FiveM. Politiet får en reel, begrænset og fysisk køretøjsflåde, hvor hvert køretøj har permanent identitet, historik, stand, udstyr og økonomi.

### I produktet

- Køretøjsregister med permanent identitet, stamkort og historisk arkiv.
- Stationer, parkeringspladser og tre garagemodeller (klassisk, dynamisk som standard, permanent som eksperimentel).
- Udlevering og aflevering, adgang og almindelig nøgle- og låsestyring; avanceret nøgleadministration som valgfri.
- Stand, skader, kilometer, brændstof (via adapter), taksering, værksted, arbejdsordrer og bjærgning.
- Køretøjskatalog med udstyrskompatibilitet, opbygning og materiel knyttet til køretøjer.
- Indkøb (rekvisition), økonomi med op til tre kontoniveauer, registrering og omregistrering, efterlysning (valgfri).
- Kortblips for flådekøretøjer.
- Udleveringsterminal (inkl. nøgleskabsvisning) og Flåde- og materielstyring i én fælles NUI.
- Adaptere til økonomi, nøgler, inventory, brændstof, target-systemer, køretøjsregistre, ANPG, MDT og Bifrost.

### Ikke i produktet

| Fjernet eller afgrænset | Kilde |
| --- | --- |
| Eget patruljesystem og administration af kaldenavne (Fleet viser kun kaldenavnet fra Bifrost eller et eksternt patruljesystem, skrivebeskyttet; ellers vognnr.) | Beslutning 2 |
| Automatisk skift mellem økonomikilder | Beslutning 2 og 6 |
| Tredje separat værkstedsbrugerflade og separat nøgleskabs-NUI | Beslutning 3 og 10 |
| Obligatoriske MLO'er, props eller 3D-modeller | Beslutning 3 og 10 |
| Dynamiske tagnumre, udvendige vognnumre og indvendige identifikationsmærkater | Beslutning 5 |
| Obligatorisk system til fysisk montering af politiudstyr på modeller | Præcisering 7. dec. |
| Officielle danske myndighedslogoer, rigsvåben og politiets mærker | Beslutning 9 |
| Rigtige politisystemnavne i brugerfladen | V2, beslutning 9 |
| Automatiske sletteregler for historik (indtil tests) | Beslutning 4 |
| Godkendt 7. dec.: våben, magtmidler og beklædning (som CFM også forvalter) hører ikke til Fleet; "materiel" betyder køretøjsrelateret udstyr | Godkendt 7. dec. |

### Grundprincipper

1. **Databasen er sandheden.** Den fysiske entity er kun en visning og kan fjernes og genskabes uden datatab. Ingen automatisk reparation, optankning eller tilbagelevering ved aflevering, respawn, dynamisk fjernelse eller genstart.
2. **Selvstændighed.** Fleet kræver ingen andre SX-produkter, og ingen SX-produkter kræver Fleet. Integrationer går gennem dokumenterede, versionerede API'er og adaptere. Bifrosts godkendte regler ændres ikke.
3. **Serverautoritet.** Alle handlinger valideres på serveren. Skjulte faner og state bags er aldrig adgangskontrol eller autoritativ identitet.
4. **Beskyttelse af civile politibiler.** Ingen offentlige state bags med polititilknytning, udstyr, patruljer eller vognnumre. Følsomme oplysninger kun via autoriserede server-API'er.
5. **Ingen dubletter og ingen dobbeltbetaling.** Atomiske tildelinger, unikke begrænsninger, idempotensnøgler og outbox. Ukendte udfald gentages eller tilbageføres aldrig automatisk, men markeres til afstemning.
6. **Konfigurerbar realisme.** Tre profiler; alle bruger samme datamodel, og profil- eller modelskift taber aldrig data.
7. **Ærlig kildebrug.** Produktet og dokumentationen skelner mellem verificeret dansk praksis, historiske oplysninger, udenlandsk politi, civile flådesystemer, FiveM-tekniske muligheder og vores egne RP-mekanikker.

## Moduloversigt

De 14 moduler fordeler sig i fire grupper oven på en fælles kerne (M0) og under én fælles brugerflade (M13). Alle integrationer er valgfrie og går gennem kernens API og adaptere.

&#91;embedded content: SX Fleet Management · 14 moduler i fire grupper\]

Flådegruppen (M1–M3) er grundlaget for alle andre; derfor starter simulationen der efter fundamentet.

## Modulspecifikationer

Produktet foreslås opdelt i 14 moduler. M0 er fælles fundament; resten kan specificeres, simuleres og testes hver for sig.

| Modul | Indhold | Centrale regler | Beslutninger | Afhænger af |
| --- | --- | --- | --- | --- |
| **M0 Kerne** | Database, hændelseslog, outbox og inbox, idempotens, versionsnumre, konfiguration, locale (DA/EN), rettighedsmotor, adapterramme | Kernehændelser, driftshistorik og tekniske logs adskilt; ingen automatiske sletteregler | 4, 6, 8, 9 | – |
| **M1 Køretøjsregister** | vehicleUid, stelnr., vognnr., reg.nr., stamkort, koblingstabel til eksterne ID'er, historisk arkiv | Syv adskilte identiteter; vognnr. i kategoribaserede serier med egne tællere; stelnr. og vognnr. genbruges aldrig | 4, 5, 9 | M0 |
| **M2 Stationer og pladser** | Stationer, pladser (størrelse, type, fast eller dynamisk), kapacitet, interaktionspunkter, placeringsværktøj | Ingen obligatoriske props eller MLO'er | 1, 3, 10 | M0 |
| **M3 Garagemotor** | Klassisk, dynamisk og permanent model; indlæsning, fjernelse, blokering, ticks, genstart, teknisk tab | Udleverede eller benyttede køretøjer fjernes aldrig; tilstand gemmes før fjernelse; forskellige afstande; ingen dubletter | 1, 7 | M1, M2, M6 |
| **M4 Udlevering og adgang** | Udlevering, aflevering, overdragelse, skrivebeskyttet kaldenavn fra patruljeintegration, patruljeadgang, adgangstyper, efterladte køretøjer, låse og virtuelle nøgler | Overtag den fysiske bil, ingen kopi; én personlig udlevering pr. betjent som standard; km registreres automatisk ved aflevering | 1, 2, 7, 10 | M1–M3, M6 |
| **M5 Avanceret nøgleadministration** | Nøgleskabsvisning, hoved- og reservenøgle, tabt og stjålet nøgle, spærring, erstatning, fysiske nøgle-genstande | Valgfri; unik nøgle-ID knyttet til vehicleUid; tilbagekaldelse hvor integrationen tillader | 10 | M4, M10 |
| **M6 Stand og telemetri** | Mekanisk stand, egenskaber, visuelle skader, skadesrapporter, fejlmeldinger, kilometertæller, brændstof via adapter | Egen km-tæller uafhængig af Pace Tracker; beskyttet mod teleport, respawn, admin-flytning og genstart; almindelige fejl vs. spærrende fejl | 4, 7, 10 | M1 |
| **M7 Værksted** | Arbejdsordrer, service, taksering, reparation, kassation, bjærgning (tre former), opbygningsordrer, tidsbegrænset værksteds- og bjærgningsadgang | Aldrig automatisk kassation ved teknisk fjernelse; udstyrsskader registreres separat | 7, 10 | M1, M6, M8, M10 |
| **M8 Katalog, udstyr og materiel** | Modelkatalog med udstyrsprofil (ikke kompatibel, eftermonterbar, fastmonteret, påkrævet), udstyrsenheder, installation, funktionel driftsstatus, lager og optælling | Fastmonteret udstyr kan ikke afmonteres via portalen og bliver ikke løst materiel ved kassation | 2, præcisering 7. dec., 7 | M1 |
| **M9 Indkøb** | Katalogvisning, rekvisition, godkendelse, betaling, konfigurerbare trin (levering, opbygning, klargøring), registrering, salg og udfasning | Ingen køretøjer uden om register og økonomi (undtagen særskilt admin-funktion); leveringstid fra som standard | 2, 6 | M1, M8, M10 |
| **M10 Økonomi** | Op til tre kontoniveauer, kategorier, bevillinger, overførsler, posteringer, reservation, adaptere, afstemning | Ingen automatisk kildeskift; ukendt udfald til afstemning; uforanderlige posteringer | 2, 6 | M0 |
| **M11 Registrering og efterlysning** | Reg.nr., omregistrering med reservation, pladehistorik, cache over aktive plader og efterlysninger, efterlysning, synkroniseringsstatus | Blokeret ved efterlyst, stjålet, savnet eller udleveret; gamle flådeplader genudstedes ikke; spærret for udlevering ved uafklaret omregistrering | 4, 7, 8 | M1, M10, M12-integrationer |
| **M12 Kort og blips** | Blips pr. kategori, ikoner, farver, retning, synlighed, adgang, intervaller | Kun til autoriserede spillere; ingen state bags; ingen dobbelte blips | 5 | M1, M4 |
| **M13 Brugerflader og administration** | Udleveringsterminal (inkl. nøgleskabsvisning), Flåde- og materielstyring med ti faner, profiler, administration i spillet | Server-pagination; ingen løkker når NUI er lukket; rollebaseret | 3, 9 | Alle |

### Præcisering af materiel (godkendt 7. december 2026)

SX Fleet afgrænses til køretøjsrelateret materiel. Der udvikles ikke et generelt system til våben, beklædning eller personlig udrustning. M8 skelner mellem to typer:

| Type | Eksempler | Registreres |
| --- | --- | --- |
| Fastmonteret politiudstyr | ANPG-kamera, Bifrost-terminal, Pace Tracker, radio, blå blink, sirener, arbejdslys, kameraer | Installation, installationstype (eftermonteret eller fastmonteret) og funktionel driftsstatus |
| Løst materiel, der tilhører køretøjet | Førstehjælpskasser, hjertestartere, brandslukkere, trafikkegler, afspærringsmateriel, lommelygter, startkabler, øvrigt bagagerumsudstyr | Tilknytning til køretøjet og status: til stede, mangler, anvendt, skal udskiftes |

Løst materiel kan kontrolleres og fejlmeldes ved aflevering og optælles i fanen Materiel. Mangler eller forbrug kan udløse en genopfyldning eller udskiftning, der bogføres under kategorien politiudstyr. Om manglende materiel gør køretøjet ikke driftsklart, styres af udstyrsprofilen ("påkrævet for driftsklar").

**Udstyrsprofil pr. model (godkendt 7. december 2026):** hver køretøjsmodel har sin egen kompatibilitet for hver udstyrstype. Installationstypen er *ikke kompatibel*, *eftermonterbar* eller *fastmonteret*. **Påkrævet** er en selvstændig egenskab, der kan kombineres med både eftermonterbart og fastmonteret udstyr, og som afgør, om manglende eller defekt udstyr gør køretøjet ikke driftsklart.

## Datamodel, identiteter og statusdimensioner

Aktuel tilstand ligger i faste tabeller med præfikset `sx_fleet_`, og hver ændring skrives samtidig i en hændelseslog, der kun tilføjes til. Status er opdelt i uafhængige dimensioner, så ingen oplysning overskriver en anden.

### Syv identiteter

| Identitet | Formål | Ændres | Synlig for |
| --- | --- | --- | --- |
| vehicleUid | Teknisk nøgle i alle integrationer | Aldrig | Ingen spillere |
| Eksterne køretøjs-ID'er | Kobling til Bifrost, ANPG, MDT og registre | Pr. system | Kun integrationer |
| Stelnr. | Synlig permanent identitet ved registrering, service, indkøb, salg og værksted | Aldrig | Autoriserede brugere |
| Vognnr. | Internt flådenummer i kategoriserier | Kun administrativ rettelse med begrundelse | Autoriserede brugere og integrationer |
| Reg.nr. | Aktiv nummerplade | Ved omregistrering | Alle (på bilen) |
| Kaldenavn | Patruljens betegnelse fra Bifrost eller eksternt patruljesystem; vises skrivebeskyttet, ellers vognnr. | Kun i patruljesystemet, aldrig i Fleet | Autoriserede brugere |
| FiveM NetID | Den aktuelle fysiske entity | Ved hver genskabelse | Kun teknisk; aldrig en nøgle |

### Stelnummerformat (godkendt 7. december 2026)

- Format: `SXQ` + 4 cifre for oprettelsesår + 10-cifret løbenummer = 17 tegn. Eksempel: `SXQ20260000000001`.
- `SXQ` er et fiktivt præfiks. Fordi Q aldrig forekommer i standardiserede stelnumre (ISO 3779), kan nummeret ikke forveksles med et rigtigt stelnummer.
- Oprettelsesåret er året, hvor køretøjet oprettes i registret. Løbenummeret foreslås at være en global tæller, der ikke nulstilles ved nyt år; det gør nummeret unikt uafhængigt af årstallet.
- Formatet er konfigurerbart, unikt og permanent. Genbruges aldrig og ændres ikke ved omregistrering, overførsel, respawn eller ændret anvendelse.

### Vognnr.-serier (RP-standard, konfigurerbar)

| Kategori | Serie |
| --- | --- |
| Indsatsleder | Lima 01 |
| Foxtrot | Foxtrot 01 |
| Almen | Bravo 01 |
| Hundevogn | Hotel 01 |
| Civil | Mike Kilo 01 |
| Motorcykel | Mike 01 |
| Reaktionspatruljen | 01 |
| Kriminaltekniker | Kilo 01 og Kilo Lima 01 (serie vælges ved oprettelse; konfigurerbar standard) |

Egen permanent tæller pr. serie, mindst to cifre, fortsætter over 99, fuldt nummer globalt unikt, huller accepteres, numre genbruges aldrig.

### Hovedentiteter

| Område | Entiteter |
| --- | --- |
| Register | Køretøj, stamkort, nummerserie, ekstern kobling, arkivpost |
| Registrering | Nummerplade, pladehistorik, pladereservation, omregistreringssag, efterlysning |
| Stationer | Organisation, politikreds, station, afdeling, plads, interaktionspunkt |
| Brug | Udlevering, adgangstilladelse, overdragelse, nøgle, nøgleshændelse |
| Stand | Tilstandssnapshot, skade, skadesrapport, fejlmelding, km-registrering |
| Værksted | Arbejdsordre, taksering, opbygningsordre, bjærgning |
| Katalog og udstyr | Model, udstyrstype, udstyrsprofil pr. model, udstyrsenhed, installation, lagerplacering |
| Indkøb og økonomi | Rekvisition, godkendelse, konto, bevilling, overførsel, reservation, postering, afstemningssag |
| Teknik | Hændelse, outbox, inbox, idempotensnøgle, blipprofil |

### Statusdimensioner

| Dimension | Værdier eller indhold | Type |
| --- | --- | --- |
| Fysisk tilstand | Intakt, beskadiget, afventer taksering, totalskadet | Én værdi |
| Tilgængelighed | Driftsklar, ikke driftsklar, under klargøring, på værksted, i transit, spærret (fx uafklaret omregistrering), udfaset | Én værdi |
| Udleveringsstatus | Parkeret, udleveret, efterladt, overdraget | Én værdi |
| Aktive hændelser | Tyveri, savnet, savnet (teknisk), efterlysning, bjærgningsordre, afventer genskabelse | **Flere samtidigt**; hver er en selvstændig post med egen start, slut og historik |
| Tildelt parkeringsplads | Station og plads, køretøjet hører til | Én værdi (eller ingen) |
| Faktisk fysisk placering | Kendt position eller zone, på pladsen, ukendt | Én værdi; adskilt fra tildelt plads |
| Entity-status | Ikke indlæst, indlæst, fjernet planlagt, fejlet, ukendt | Én værdi |
| Registrerings- og synkroniseringsstatus | Aktiv, omregistrering afventer, synkronisering afventer, ukendt udfald | Én værdi pr. integration |
| Udstyrets driftsstatus (pr. enhed) | I drift, slukket, defekt, midlertidigt ude af drift | Én værdi pr. enhed |

**Godkendt 7. december 2026:** hændelser er ikke én eksklusiv værdi. Et køretøj kan på samme tid være stjålet, efterlyst, beskadiget og afvente bjærgning. Efterlysninger, bjærgningsordrer og tyverier registreres derfor som selvstændige poster, der hver kan åbnes og lukkes uden at påvirke de andre. Køretøjets tildelte parkeringsplads og dets faktiske fysiske placering er to forskellige felter: et udleveret, stjålet eller efterladt køretøj beholder sin tildelte plads, mens den faktiske placering er et andet sted eller ukendt.

Databasekonstanterne er engelske og sprogneutrale; de danske ord ovenfor er visningsnavne fra locale-filerne.

## Roller, rettigheder og brugerflader

Rettigheder er fine-kornede og tildeles roller; roller kobles til serverens job og grader via adapter (ESX først, QBCore og Qbox senere). Alle kontroller sker på serveren.

### Foreslåede standardroller (RP)

| Rolle | Typiske rettigheder |
| --- | --- |
| Betjent | Udlevering, aflevering, fejlmelding, se egen stations køretøjer; kaldenavn vises fra patruljeintegrationen |
| Flådeansvarlig (station eller kreds) | Køretøjsregister, overførsler, pladser, opret rekvisitioner, bestil bjærgning, registrér tyveri og efterlysning, se økonomi |
| Politiledelse | Godkend rekvisitioner, budgetfordeling, overførsler, salg, omregistrering, kassation |
| Mekaniker | Værkstedsvisning, arbejdsordrer, taksering, opbygning, tidsbegrænset køretøjsadgang |
| Bjærgning | Tidsbegrænset adgang til køretøjer under bjærgning |
| Økonomiansvarlig | Økonomiske rettelser (modposteringer), afstemning |
| Administrator | Administrative undtagelser med begrundelse, afskrivning, manuel vognnr., genskabelse, placeringsværktøj |
| Serverejer | Konfigurationsfiler, profiler, adaptere |

Særskilte rettigheder fra beslutning 6 og 10: oprettelse og godkendelse af bestillinger, indkøb, budgetfordeling, overførsler, salg, økonomiske rettelser, visning af økonomi, afskrivning, omregistrering og overdragelse. Konfigurerbart krav om, at godkender og opretter er forskellige personer.

### Brugerflader (én fælles NUI)

| Brugerflade | Visninger | Adgang |
| --- | --- | --- |
| **Udleveringsterminal** | Ved køretøjet: netop det køretøj. Ved stationens terminal: stationens oversigt. Nøgleskabsvisning: vognnr., nøgleplacering, tilgængelige, udleverede og spærrede nøgler, køretøj og plads. Viser stand, udstyr og plads samt skrivebeskyttet kaldenavn fra patruljeintegrationen. | Ved køretøjet, terminal, nøgleskab, target-systemer, indbygget E-interaktion |
| **Flåde- og materielstyring** | Faner: Overblik, Køretøjer (stamkort med registrering og omregistrering), Udleveringer og reservationer, Værksted (rollebaseret værkstedsvisning), Materiel, Indkøb, Økonomi, Stationer og parkeringspladser, Historik og revisionsspor, Administration | Administrativ computer, værkstedscomputer; tablet og kommando valgfri og slået fra |
| **Konfiguration** | Konfigurationsfiler (tekniske og sikkerhedskritiske indstillinger) plus Administration-fanen (stationer, pladser, terminaler, computere, værkstedsområder, katalog, priser, udstyrskatalog, placeringsværktøj) | Serverejer og administrator |

**Design:** professionel, desktop-orienteret administrativ stil; lyst tema som standard, mørkt valgfrit; Vognnr. og Kaldenavn altid tydeligt mærket; diskret SX-betegnelse nederst, som kan skjules; organisationens navn og eget logo konfigurerbart.

## Integrationer og adaptere

Alle integrationer er valgfrie og går gennem et versioneret server-API (`sx-fleet`, engelske navne, v1) og udgående hændelser via outbox. Andre ressourcer får kun adgang, hvis de står på en liste over tilladte ressourcer.

### API-overflade (skitse, ikke endelig)

| Funktion | Bruges af |
| --- | --- |
| Slå køretøj op ud fra vehicleUid, eller ud fra en entity for autoriserede ressourcer | Bifrost, ANPG, MDT |
| Er udstyr X installeret og i drift i dette køretøj? | Bifrost, ANPG, Pace Tracker |
| Slå plade op i cachen: aktivt flådekøretøj, kategori, efterlyst | ANPG (eget og eksterne) |
| Aktiv udlevering, adgang og kaldenavn | Bifrost, MDT, dispatch |
| Hændelser: udleveret, afleveret, overdraget, fjernet planlagt, genskabt, ødelagt, savnet, stjålet, efterlyst, genfundet, plade ændret, kasseret, solgt | Alle integrationer |

### Integrationer pr. system

| System | Hvad Fleet gør | Uden Fleet |
| --- | --- | --- |
| SX Bifrost | Udleveret køretøj kobles til patrulje via Bifrosts eksisterende API; planlagt fjernelse meldes med årsag; udstyrscheck; patruljens kaldenavn til Fleets blips (Fleet ejer alle køretøjsblips) | Bifrost kører som i dag |
| SX ANPG | Pladecache, efterlysninger, udstyrscheck, visning pr. kategori uden afsløring af civile biler | ANPG kører som i dag |
| SX Pace Tracker | Udstyrscheck; Pace Tracker leverer ikke km til Fleet | Pace Tracker kører som i dag |
| Eksterne ANPG- og MDT-systemer | Hændelser om plader og efterlysninger; synkroniseringsstatus | – |
| Økonomi (ESX AddonAccount/Society, QBCore/Renewed-Banking, Qbox-bankscripts, eksterne) | Adapter pr. kontoniveau; kapabiliteter kortlægges pr. adapter | Indbygget budget eller ingen økonomi |
| Nøglescripts | Giv og fjern nøgle ved udlevering, aflevering og overdragelse | Indbygget låsestyring |
| Inventory | Fysiske nøgle-genstande med unik ID (valgfrit) | – |
| Brændstofscripts | Læs og skriv niveau | Fleet virker uden brændstof |
| Target-systemer | Interaktionspunkter | Indbygget E-interaktion |
| Serverens køretøjsregister | Valgfri envejs-spejling; Fleet-biler kan ikke udtages via garagescripts | Kun Fleets tabeller |
| Forhandler-, mekaniker- og autohjælpsscripts | Køb af civil bil til flåden; fysisk bjærgning | Indbyggede flows |

**Godkendte forbehold (7. december 2026):**

- Fleet lover ikke beskyttelse mod nøgleudstedelse gennem tredjepartsscripts, når scriptet ikke selv understøtter det. Dokumentationen og administrationen skal sige det tydeligt pr. adapter.
- Spejling til serverens eksterne køretøjsregister må kun aktiveres, når risikoen for dobbelt udlevering er håndteret (fx ved at Fleet-køretøjer ikke kan tages ud gennem garagescripts).
- Almindelige ANPG-opslag må ikke returnere unødvendige interne oplysninger om civile politibiler.

### Nøglescripts: hvad de faktisk understøtter

Gennemgang af offentlig dokumentation den 7. december 2026:

| Script | Dokumenterede funktioner | Bemærkning |
| --- | --- | --- |
| [qbx\_vehiclekeys](https://docs.qbox.re/resources/qbx_vehiclekeys/exports/server) | Server: `HasKeys`, `GiveKeys`, `RemoveKeys` pr. entity | Ingen dokumenteret begrænsning af, hvilke ressourcer der må give nøgler |
| [qs-vehiclekeys](https://docs.quasar-store.com/player-systems/vehicle-keys/exports-and-commands/server-side-exports/giveserverkeys) | Server: `GiveServerKeys`, `GetServerKey`; klient: `GiveKeys` med mulighed for at springe nøglekontrol over | Nøgler bundet til plade og model; nøgler kan også gives fra klientsiden |
| [wasabi\_carlock](https://docs.wasabiscripts.com/advanced-series/wasabi-carlock/exports) | Server-tildelinger beskrevet som betroede ressource-API'er; klient: `GiveKeys` pr. plade | Pladebaseret; kompatibilitet med qbx-eksporter |
| [MrNewbVehicleKeys](https://mrnewbs-scrips.gitbook.io/guide/vehiclekeys-1/vehicle-keys-exports/client-exports) | Klient: `GiveKeysByPlate`, `RemoveKeys`, `RemoveKeysByPlate` | Klientbaseret |

**Konklusion:** Ingen af de gennemgåede scripts dokumenterer en mekanisme, der begrænser, hvilke ressourcer der må udstede nøgler. Fleet kan derfor ikke love beskyttelse mod uautoriseret nøgleudstedelse. Fleet kan:

1. Udstede og fjerne nøgler korrekt.
2. Kontrollere nøglebesiddelse, hvor scriptet har et opslag, og fjerne uautoriserede nøgler, hvor `RemoveKeys` findes.
3. Holde sin egen låsetilstand på parkerede biler.

Vigtigt: mange scripts binder nøgler til nummerpladen. En omregistrering skal derfor fjerne nøgler til den gamle plade og udstede nye til den nye.

### Udskudte integrationsspørgsmål

- Det præcise snit til Bifrosts patruljemodul og hvordan fjernelsesårsager kortlægges (Bifrost skelnede i fase 1.7 mellem `garage`, `unknown` og `destroyed`).
- Afklaret 14. december 2026: Fleet viser alle køretøjsblips, også når køretøjet er koblet til en Bifrost-patrulje. Bifrost leverer kun kaldenavnet.
- Hvordan Bifrost, ANPG og Pace Tracker opfører sig om udstyr, når Fleet ikke kører: det fastlægges i de produkter, ikke i Fleet.
- Kortlægning af hitkategorier mellem Fleet og ANPG.
- Konkret liste over økonomi-, nøgle-, inventory-, brændstof-, MDT-, forhandler- og mekanikerscripts i første udgivelse, med en kapabilitetsmatrix pr. adapter.

## Konfigurationsprofiler

Balanceret er standard. Alle profiler bruger samme datamodel, og hver funktion kan ændres uafhængigt, hvor det giver teknisk mening. **Alle værdier i tabellen er godkendt 7. december 2026.**

**Ændret 7. december 2026 – kaldenavne:** SX Fleet administrerer køretøjer, ikke patruljernes kaldenavne. Betjenten kan ikke vælge, indtaste eller ændre et kaldenavn i Fleet, hverken ved udlevering, overdragelse eller i portalen. Er Bifrost eller et eksternt patruljesystem tilsluttet, hentes kaldenavnet automatisk fra den patrulje, betjenten er registreret på, og vises kun skrivebeskyttet. Findes der ingen patruljeintegration, er integrationen nede, eller er betjenten ikke tilknyttet en patrulje, identificeres køretøjet alene ved vognnr. Det forhindrer aldrig udlevering, heller ikke i den realistiske profil.

| Funktion | Simpel | Balanceret (standard) | Realistisk |
| --- | --- | --- | --- |
| Garagemodel | Klassisk | Dynamisk | Dynamisk |
| Begrænset og permanent flåde | Til | Til | Til |
| Permanent nummerplade | Til | Til | Til |
| Omregistrering | Fra | Til, pris og rettigheder | Til, pris og rettigheder |
| Køretøjsindkøb | Fra; administrator tilføjer køretøjer uden betaling, når økonomien er deaktiveret | Til, med godkendelse | Til, med godkendelse |
| Leveringstid og trin | Fra | Fra | Til, med konfigurerbare korte standardtider |
| Kontoniveauer | Ingen økonomi | Kredsens fælleskonto | Kredskonto og stationskonti til; statskonto valgfri og fra som standard |
| Automatiske bevillinger | Fra | Fra | Fra |
| Individuelt politiudstyr | Til (standardpakker som genvej) | Til | Til |
| Vedvarende skader og historik | Til | Til | Til |
| Reparation | Gratis øjeblikkelig reparation som aktiv handling (aldrig automatisk) | Reparationsomkostninger | Reparationsomkostninger |
| Serviceintervaller | Fra | Påmindelse | Spærring ved overskridelse |
| Kørebøger | Fra | Automatisk | Automatisk; formål som valgfrit felt, der kan gøres påkrævet |
| Værkstedsstyring | Gratis øjeblikkelig reparation | Automatisk værksted, mekanikerrolle valgfri | Mekanikerrolle og arbejdsordrer |
| Totalskade | Gratis reparation som aktiv handling | Taksering; reparation altid mulig mod betaling | Taksering med totalskadegrænse; admin-undtagelse med begrundelse |
| Låste parkerede køretøjer og virtuelle nøgler | Til | Til | Til |
| Avanceret nøgleadministration | Fra | Fra | Til |
| Elektroniske nøgleskabe | Fra | Valgfri | Valgfri |
| Fysiske nøgle-genstande | Fra | Fra | Valgfri, fra som standard |
| Kaldenavn ved udlevering | Hentes automatisk fra patruljeintegration; ellers vognnr. | Hentes automatisk fra patruljeintegration; ellers vognnr. | Hentes automatisk fra patruljeintegration; ellers vognnr. Aldrig et krav for udlevering |
| Køretøjsreservation | Fra | Fra | Til for udvalgte, konfigurerbare kategorier |
| Automatisk bjærgning uden bestilling | Fra | Fra | Fra |
| Efterlysning til ANPG/MDT | Fra | Fra | Fra (integration slås til aktivt) |
| Kortblips | Udleverede køretøjer for autoriserede politispillere | Udleverede køretøjer for autoriserede politispillere | Som balanceret |
| Udlevering direkte ved køretøjet | Til | Til | Til som standard; nøgleskab kan kræves pr. station |

Testserveren skal på sigt køre alle tre profiler.

## Ikke-funktionelle krav og testprotokol

Ingen performance loves, før den er målt på en rigtig FiveM-server. Browsersimulationen kan afprøve logik og brugerflader, men ikke FiveM-performance.

### Krav

- **Performance:** ingen aktive løkker eller timere, når NUI er lukket; serverpagination, søgning og filtrering; oprettelse af køretøjer fordelt over ticks; pladecache i hukommelsen; eksterne kald blokerer ikke serveren.
- **Sikkerhed:** serverautoritet, rollebaserede rettigheder, ingen følsomme state bags, liste over tilladte ressourcer for API'et, begrundelse og revisionsspor ved administrative handlinger.
- **Dataintegritet:** transaktioner, unikke begrænsninger, versionsnumre, idempotensnøgler, outbox og inbox, afstemning ved ukendt udfald.
- **Sprog:** dansk og engelsk fra første udgivelse; alle tekster i locale-filer.

### Tekniske begrænsninger, der skal afklares ved test

| Begrænsning | Status |
| --- | --- |
| Klientens grænse for synlige netværkskøretøjer (angivet til 256) | Tredjepartsoplysning, ikke verificeret officiel grænse |
| Ejerskabsmigrering kan få serveroprettede køretøjer til at forsvinde eller fryse | Brugerrapporter |
| Spidsbelastning ved samtidig oprettelse af mange køretøjer | Tredjeparts-benchmark |
| Om entities slettes, når den oprettende ressource stoppes | Ukendt |
| Hvilke skader der kan genskabes præcist | Ukendt |
| Pladelængde højst 8 tegn | Almindeligt kendt i FiveM, ikke kildebelagt |
| Interiør-garager; routing buckets frarådes til interiører | Verificeret (FiveM-dokumentation) |
| Beskyttelse mod uautoriseret nøgleudstedelse fra andre ressourcer | Ikke dokumenteret i de gennemgåede nøglescripts |
| Eksterne økonomisystemers idempotens og transaktioner | Må ikke antages |

### Samlet testprotokol (FiveM)

**Måletal i alle tests:** serverbelastning (ms og tick-spidser), klient-FPS og frametime, hukommelse, netværkstrafik, databaseskrivninger pr. udlevering, aflevering og økonomisk handling.

| Område | Tests |
| --- | --- |
| Garage og skalering | 10, 25, 50 og 100 køretøjer; alle tre garagemodeller; pludselig indlæsning af store flåder; flere stationer samtidig; blokerede pladser; ingen dubletter ved samtidige ankomster, udleveringer og afleveringer |
| Genstart og tab | Resource- og servergenstart (også med mange udleverede køretøjer); teknisk tab af entities; genskabelse uden dubletter med bevaret identitet, stand, brændstof og udstyr; låsetilstand efter respawn |
| Udlevering og adgang | Samtidig udlevering; disconnect og genforbindelse med udleveret køretøj; patruljemedlemmers adgang; overdragelse; værksteds- og bjærgningsadgang |
| Nøgler | Tildeling og tilbagekaldelse; tabte nøgler og reservenøgler; inventory-integration; dublerede nøgle-genstande; udfald af eksternt nøglescript; tyveri og genfinding |
| Værksted og bjærgning | Samtidige bjærgninger; økonomisk afregning ved bjærgning og kassation |
| Økonomi | Samtidige indkøb; utilstrækkelig saldo; integrationsudfald; genstart under betaling; ukendt betalingsresultat; automatiske bevillinger udbetales ikke dobbelt efter genstart |
| Registrering og ANPG | Samtidige omregistreringer; pladekonflikter; scanning under omregistrering; historiske plader; genudstedelse via eksterne systemer; efterlysning på tværs af kredse; genfinding; integrationsudfald; genstart under synkronisering; mange samtidige ANPG-opslag; beskyttelse af civile politibilers oplysninger |
| Blips | Netværkstrafik ved mange autoriserede spillere og udleverede køretøjer; ingen dobbelte blips med Bifrost |
| Profiler | Skift af garagemodel og profil uden datatab; alle tre profiler på testserveren |

## Plan for browsersimulationen

Simulationen bygges modul for modul som en selvstændig browserside, ligesom Bifrost-simulationen. Hvert trin leveres, gennemgås og godkendes, før det næste begynder. Den simulerer logik, regler og brugerflader med en fiktiv server og database i browseren. Den er ingen FiveM-kode og måler ikke FiveM-performance.

### Principper for simulationen (godkendt 7. december 2026)

- Én sammenhængende browserapp med fælles simuleret server og database.
- Fælles køretøjsidentiteter og fælles hændelseslog på tværs af alle moduler.
- Konsekvenser på tværs af moduler: fx ændrer en udlevering pladsen, køretøjets status og blippet, og en fejlmelding opretter en arbejdsordre og påvirker økonomien.
- Hele livscyklussen kan på sigt følges: bevilling og anskaffelse, registrering, opbygning, udstationering, udlevering, vedligehold og udfasning.
- Separat testpanel, tydeligt adskilt fra produktets brugerflade, med rollevælger (herunder civil spiller uden adgang), simuleret tidsstyring, konfigurationsprofiler, simulerede integrationer og fejltilstande.
- Simulationsdata kan gemmes og nulstilles.
- Kun fiktive testdata, ingen afhængighed af FiveM og ingen påstande om målt FiveM-performance.
- Der bevares en fungerende version efter hvert godkendt simulationstrin.

### Faste værktøjer i alle trin

- Rollevælger: civil spiller (ingen adgang), betjent, flådeansvarlig, ledelse, mekaniker, administrator.
- Hændelseslog, der viser, hvad den simulerede server registrerer.
- Tidsstyring, til frister, leveringstider og bevillinger.
- Fejlinjektion: integration nede, ukendt betalingsudfald, genstart, teknisk tab.
- Scenarieliste med forventede resultater, som du kan krydse af.

### Trin

| Trin | Indhold | Moduler | Godkendes når |
| --- | --- | --- | --- |
| S0 Fundament | NUI-skal med Udleveringsterminal og Flåde- og materielstyring, lyst og mørkt tema, dansk og engelsk, fiktiv server og database med én station og én patruljevogn | M0, M13 | Designsprog og navigation er godkendt |
| S1 Køretøjsregister | Stamkort, syv identiteter, vognnr.-serier med egne tællere, SXQ-stelnumre, historisk arkiv, revisionsspor | M1 | Identiteter og nummerregler opfører sig som besluttet |
| S2 Stationer og garage | 2D-stationskort med pladser, kapacitet, fast og dynamisk tildeling, fejlparkering; visualisering af dynamisk indlæsning og fjernelse (afstande, ticks, blokeret plads, dubletværn); skift mellem tre garagemodeller | M2, M3 | Reglerne fra beslutning 1 kan afprøves visuelt |
| S3 Udlevering og aflevering | Terminal ved bil og station, overtag den fysiske bil, km og brændstof, almindelige og spærrende fejl, overdragelse, kaldenavn hentet fra Bifrost (ellers vognnr.), patruljeadgang med Bifrost slået til og fra, én personlig udlevering | M4 | Hverdagsflowet er hurtigt og regelret |
| S4 Stand og kilometer | Skader, skadesrapporter, km-tæller med værn mod teleport, respawn og admin-flytning | M6 | Intet nulstilles utilsigtet |
| S5 Værksted og bjærgning | Arbejdsordrer, taksering, totalskadegrænse, kassation, efterladte køretøjer, tre former for bjærgning | M7 | Beslutning 7 kan afprøves |
| S6 Katalog og udstyr | Udstyrsprofiler pr. model, installation, fastmonteret udstyr, funktionel driftsstatus, opbygningsordrer, lager | M8 | Kompatibilitetsreglerne holder |
| S7 Økonomi | Tre kontoniveauer, kategorier, bevillinger, posteringer, reservation, adaptere med ukendt udfald og afstemning | M10 | Ingen dobbeltbetaling i fejlscenarier |
| S8 Indkøb | Katalog, rekvisition, godkendelse af anden person, betaling, trin, registrering, ny bil på plads, salg og udfasning | M9 | Progressionen fra én patruljevogn kan spilles igennem |
| S9 Registrering og efterlysning | Omregistrering med pladereservation, synkroniseringsstatus pr. integration, blokeringer, efterlysning, almindelig vs. autoriseret ANPG-visning | M11 | Ingen modstridende oplysninger i fejlscenarier |
| S10 Nøgler | Virtuelle nøgler, nøgleskabsvisning, hoved- og reservenøgle, tabt og stjålet nøgle, simuleret nøglescript (også pladebaseret ved omregistrering) | M4, M5 | Beslutning 10 kan afprøves |
| S11 Kort og blips | Autoriseret og civil visning, kategorier, Bifrost-koordinering simuleret | M12 | Civile ser intet |
| S12 Robusthed | Simuleret genstart, teknisk tab, savnet, stjålet og efterlyst, flere statusdimensioner samtidig | M3, M7, M11 | Alle fejlscenarier ender korrekt |
| S13 Samlet portal og profiler | Overblik, historik og revisionsspor, administration, profilskift uden datatab, fuldt scenarie fra ny station til voksende flåde | M13 | Hele produktet hænger sammen |
| S14 Afslutning | Gennemgang, rettelser og låsning af specifikation v1.0 som grundlag for FiveM-udvikling | Alle | Specifikationen er godkendt |

### Afhængigheder mellem trinene

| Trin | Bygger på | Midlertidig simulationsfunktion indtil det rigtige trin | Gentestes ved erstatning |
| --- | --- | --- | --- |
| S0 | – | Alle senere moduler vises som "ikke implementeret" | – |
| S1 | S0 | – | – |
| S2 | S1 | – | – |
| S3 | S1, S2 | Lås og adgang via udlevering (til S10); km og brændstof som simple felter (til S4) | Udlevering og aflevering efter S4 og S10 |
| S4 | S1, S3 | – | Aflevering (S3) |
| S5 | S1, S4 | Omkostninger oprettes som posteringer med status "ikke bogført" (til S7) | Værkstedsflow efter S7 |
| S6 | S1, S2 | – | Driftsklar-regler i S3 |
| S7 | S0; bogfører posteringer fra S5 og S6 | – | Værksted og udstyr |
| S8 | S1, S2, S6, S7 | – | – |
| S9 | S1, S7 | Nøglegenudstedelse ved omregistrering som simpel hændelse (til S10) | Omregistrering efter S10 |
| S10 | S3, S9 | – | Udlevering, overdragelse og omregistrering |
| S11 | S2, S3 | Bifrost-koordinering som simuleret integration | – |
| S12 | S3–S11 | – | Alle fejlscenarier |
| S13 | Alle | – | Fuldt livscyklusscenarie |
| S14 | Alle | – | – |

**Regel for midlertidige funktioner:** en midlertidig funktion ligger i den fælles kerne, er tydeligt markeret i brugerfladen og testpanelet og bruger samme datamodel som det rigtige modul. Den erstattes, når modulet bygges, og de arbejdsgange, der brugte den, gentestes. Der laves ingen parallelle datamodeller og ingen dobbelt implementeret forretningslogik.

Repository, FiveM-kode og ændringer i eksisterende SX-produkter påbegyndes først efter S14 og efter særskilt godkendelse.

## Åbne punkter til godkendelse

Disse punkter er ikke afgjort af de ti beslutninger. De kan godkendes nu eller afklares undervejs i simulationen.

- [x] **Specifikation og simulationsplan:** godkendt 7. december 2026 som grundlag for browsersimulationen; S0 påbegyndt.
- [x] **Simulationsstatus:** S0.1–S5 godkendt 7. december 2026, S6 godkendt 13. december 2026, S7 og S8 godkendt 14. december 2026, hver bevaret som separat fungerende version. S9 godkendt 14. december 2026. S10 godkendt 14. december 2026. S11 godkendt 14. december 2026. S12 godkendt 14. december 2026. S13 godkendt 14. december 2026 med præcisering om profilskift og økonomiske forpligtelser. S14 Afslutning leveret som endelig simulation; den samlede specifikation står i fanen Specifikation v1.0 og afventer godkendelse.
- [x] **Værksted – frigivelse og godkendelse (S5):** Mekanikeren må frigive køretøjer i Simpel og Balanceret; i Realistisk kun flådeansvarlig og administrator. Ledelsen har adgang til Værksted og kan godkende arbejdsordrer over reparationsgrænsen, men ikke annullere eller indstille til kassation.
- [x] **Værksted – standardværdier (S5):** Reparationsgrænse 25.000 kr, totalskadegrænse 60 % af køretøjsværdien, bjærgning 1.800 kr, simuleret reparationstid 1 time. Alle værdier er konfigurerbare.
- [x] **Bjærgning af udleverede køretøjer:** Et udleveret køretøj kan bjærges direkte til værkstedet. Udleveringen afsluttes kontrolleret, når værkstedet overtager køretøjet: kilometer, brændstof, skader, adgang og historik registreres. Køretøjer med spillere i eller ved sig (aktivt rollespil) fjernes eller læsses aldrig automatisk.
- [x] **Genfundne køretøjer:** Hændelserne efterladt, bortkommet og stjålet afsluttes først, når køretøjet faktisk er bjærget og overtaget. Efterlysninger håndteres senere via den relevante integration (S9).
- [x] **Teknisk mistede køretøjer:** Kun flådeansvarlig og administrator kan genskabe. Genskabelse ændrer aldrig identitet, kilometertal, brændstof, skader eller materiel, skaber ingen dubletter og reparerer ikke.
- [x] **Katalog, udstyr og materiel – roller (S6):** Flådeansvarlig og administrator redigerer kataloget. Mekaniker, flådeansvarlig og administrator eftermonterer, afmonterer og genopfylder. Betjente melder fejl og registrerer optælling. Ledelsen har læseadgang.
- [x] **Ændring af udstyr (S6):** Kun når køretøjet ikke er udleveret og holder på stationen eller værkstedet.
- [x] **Katalog, standardudstyr og installeret udstyr (S6):** Tre adskilte begreber: modellens kompatibilitet (ikke kompatibelt, kan eftermonteres, fastmonteret), modellens standardudstyr (hvad nye køretøjer får) og det enkelte køretøjs installerede udstyr. Ændringer i kataloget installerer eller fjerner aldrig udstyr på eksisterende køretøjer.
- [x] **Manglende materiel (S6):** Giver en bemærkning og blokerer ikke udlevering. Kun påkrævet udstyr kan gøre et køretøj ikke driftsklart.
- [x] **Standarddata (S6):** Det fiktive eksempelkatalog bevares foreløbigt. De faktiske køretøjsmodeller tilføjes senere.
- [x] **Udstyrskontrol for SX-produkter:** Når Fleet-integrationen er aktiveret i Bifrost, ANPG eller Pace Track, kan produktet spørge Fleet, om udstyret er kompatibelt med køretøjet, installeret, funktionsdygtigt, defekt eller under reparation, og afvise brug, fx ANPG i en bil uden ANPG. En integrationsforbindelse, der er oppe, betyder ikke i sig selv, at det fysiske udstyr fungerer: funktionstilstand og forbindelse er adskilte. Alle produkter fungerer selvstændigt uden SX Fleet. Simuleret i S7; de faktiske SX-resources ændres ikke.
- [x] **Fleet svarer ikke (S7):** Produkterne fortsætter med sidst kendte udstyrsstatus. Er køretøjet registreret som inkompatibelt, uden installeret udstyr, med defekt udstyr eller under reparation, giver et forbindelsesudfald aldrig adgang. Findes der ingen tidligere status, afgør en konfigurerbar fallback (tillad eller afvis). Uden aktiveret Fleet-integration fungerer produkterne selvstændigt.
- [x] **Beløbsgrænser (S7):** Op til 10.000 kr automatisk, op til 50.000 kr flådeansvarlig, over 50.000 kr ledelsen, administrator alle beløb. Grænserne er konfigurerbare. Det kan kræves, at godkenderen er en anden end den, der opretter anmodningen. En tidligere godkendelse af en arbejdsordre genbruges økonomisk, så længe beløbet og omfanget er dækket; et overskydende beløb kræver ny godkendelse.
- [x] **Roller i økonomien (S7):** Administrator: manuelle indbetalinger, økonomiindstillinger og afstemning. Ledelse og administrator: bevillinger og overførsler.
- [x] **Omkostningsfordeling (S7):** Et bevidst deaktiveret niveau kan erstattes af det nærmeste aktive niveau, og det fremgår af konfigurationen. En konto eller integration, der midlertidigt er utilgængelig, vises separat og erstattes aldrig. Ved utilstrækkelige midler, tekniske fejl eller ukendt betalingsresultat vælges aldrig automatisk en anden konto.
- [x] **Standardværdier (S7):** Redigerbare simulationsværdier: politikreds 5.000.000 kr, politistation 500.000 kr, omregistreringsgebyr 1.180 kr, brændstof 14 kr/l, salgspris 45 % og restværdi ved kassation 3 % (foreløbige). Statens konto kan være begrænset eller ubegrænset; ubegrænset finansiering er et aktivt valg. Omregistreringsgebyret opkræves kun ved en faktisk omregistrering (S9), ikke ved overførsel mellem stationer eller kredse.
- [x] **Testdata og import (S7):** Testpanelets testflåde bogføres ikke. Administratoren kan tilføje et køretøj uden betaling ved serveropsætning eller import; det kræver en begrundelse og registreres i historikken.
- [x] **S8 Indkøb – godkendte præciseringer (14. december 2026):** Materielpakker, mængdefaktor for udvidet pakke og stykpriser er konfigurerbare. Betegnelsen er registreringsgebyr. Hele beløbet reserveres ved rekvisitionen, og betalingen gennemføres ved levering. Køretøjer kan registreres, mens en betaling afventer afklaring, men kan ikke udleveres, før betalingen er afklaret. Rekvisitionen afsluttes først, når køretøjerne kan udleveres. Ved flere køretøjer deles betalingen i én delbetaling pr. køretøj, som bogføres én gang ved levering af netop det køretøj, så delleveringer aldrig giver dobbelt betaling eller dobbelt registrering. Pris, udstyr og materiel fastlåses på rekvisitionen, så senere katalog- og prisændringer ikke ændrer en eksisterende bestilling. En ændring af antal, ekstraudstyr eller materielpakke, der øger beløbet ud over det godkendte, sender bestillingen tilbage til godkendelse; en nedjustering bevarer godkendelsen. Automatisk tildeling af en egnet ledig plads er standard; flådeansvarlig kan vælge en bestemt plads ved bestilling af ét køretøj eller ved registrering. Pladspræference (garage, udendørs eller ingen præference) konfigureres pr. kategori og station. En reserveret, blokeret eller af en rekvisition holdt plads tildeles aldrig et andet køretøj. I forløbet viser det aktuelle trin den faktiske status, fx »Afventer godkendelse«.
- [ ] **S9 Registrering og efterlysning (godkendt 14. december 2026):** Køretøjer har et permanent registreringsnummer, tildelt automatisk eller manuelt, med kontrol for dubletter mod aktuelle, reserverede, tidligere udstedte og eksternt optagne nummerplader. Tidligere nummerplader gemmes permanent og genbruges som standard ikke (kan konfigureres). Køretøjs-ID, stelnummer og vognnummer ændres aldrig ved omregistrering, og nummerpladen bevares ved udlevering, aflevering, respawn, genstart og overførsel. Omregistrering følger 10 trin: anmodning, kontrol af rettigheder og status, ledighed, reservation, betaling via S7-økonomien, opdatering af registrering og historik, fysisk nummerplade, synkronisering, nøgler og afslutning. Synkroniseringsstatus registreres pr. integration. Køretøjet kan ikke udleveres, mens en kritisk registreringsændring eller betaling afventer afklaring; ventende synkronisering spærrer ikke. Ingen dobbeltbetaling, dobbeltregistrering eller automatisk gentagelse af ukendte betalingsresultater, også ved genstart midt i forløbet. Omregistrering er spærret for udleverede, stjålne, efterlyste og bortkomne køretøjer; en administrativ undtagelse kræver administratorrettighed og begrundelse. Omregistreringsgebyret (standard 1.180 kr., konfigurerbart) opkræves kun, når omregistreringen gennemføres. Omregistrering er som standard deaktiveret i Simpel og aktiveret i Balanceret og Realistisk. Civile tjenestekøretøjer fremstår som almindelige køretøjer ved ANPG- og MDT-opslag; polititilknytning, vognnummer, station, politiudstyr, udleveringshistorik og tidligere nummerplader vises kun ved autoriserede Fleet-opslag. Den aktuelle registrering har forrang; en tidligere nummerplade, som et eksternt register genudsteder, giver ingen falsk identifikation, og historiske oplysninger vises adskilt fra aktuelle. Efterlysninger gemmer ID, årsag, tidspunkt, ansvarlig, køretøjsidentitet, aktuel og relevante tidligere nummerplader, status, synkronisering samt afslutning og begrundelse; de afsluttes først, når køretøjet er genfundet og overtaget, og afsluttes aldrig af en omregistrering eller udløses af teknisk tab. Statusdimensionerne forbliver uafhængige. Efterlysninger til ANPG og MDT er deaktiveret som standard i alle profiler og aktiveres hver for sig. Alle integrationer (SX ANPG, Bifrost OPSLAG, SX DMR, eksterne ANPG-, MDT- og køretøjsregistre samt pladebaserede nøgler) er valgfrie; uniformerede køretøjer giver ingen falske hits uden registerintegration, og spejlede Fleet-køretøjer kan ikke udtages via et andet garagescript. En serverbaseret pladecache besvarer ANPG-opslag uden databaseopslag og opdateres ved registrering, omregistrering, efterlysning, genfinding, salg, udfasning, kassation og genstart. Offentlige state bags indeholder kun nummerpladen. Brugerfladen er samlet i køretøjets stamkort (fanen Registrering) og en oversigt under Køretøjer, rollebaseret og uden tekniske ID'er. Nøglegenudstedelsen er erstattet af den egentlige nøglelogik i S10.
- [x] **S9 – godkendte præciseringer (14. december 2026):** En efterlysning har tre tilstande: efterlyst; lokaliseret eller genfundet, afventer overtagelse; overtaget og afsluttet. ANPG-hits ophører først, når køretøjet er overtaget. Hits på tidligere nummerplader angives tydeligt som historisk nummerplade og ikke som en bekræftet aktuel identifikation, og en nummerplade, der er genudstedt til et andet køretøj, giver intet hit. Udlevering er spærret, så længe betalingen ikke er afklaret, den permanente registrering eller den fysiske nummerplade ikke er opdateret, nødvendige pladebaserede nøgler ikke er opdateret, eller et autoritativt køretøjsregister (SX DMR eller eksternt register) har en uafklaret registreringskonflikt. Konflikten afklares af flådeansvarlig med begrundelse. Øvrige integrationer synkroniserer efterfølgende uden at spærre. Civile politibiler fremstår som almindelige køretøjer ved almindelige opslag; leverer et tilsluttet køretøjsregister gyldige almindelige ejeroplysninger, bruges de frem for opdigtede. Omregistreringsgebyret bogføres i økonomikategorien Omregistrering.
- [ ] **S10 Nøgler og adgangsstyring (godkendt 14. december 2026):** Et indbygget virtuelt nøglesystem virker i alle profiler uden eksterne scripts. Parkerede tjenestekøretøjer er låst som standard. Den ansvarlige betjent får adgang ved udlevering, og patruljens øvrige medlemmer får adgang gennem patruljeintegrationen; Fleet administrerer ikke patruljer eller kaldenavne. Adgangen fjernes ved aflevering, overføres ved overdragelse og bevares ved genstart, respawn og dynamisk indlæsning. Værksted og bjærgning får midlertidig adgang, mens køretøjet er på værkstedet eller under bjærgning. Avanceret nøgleadministration (fra i Simpel og Balanceret, til i Realistisk) giver hovednøgle, reservenøgle og erstatningsnøgler med permanent unik nøgle-ID knyttet til vehicleUid, aldrig til nummerplade eller NetID, samt udleverede, afleverede, tabte, stjålne og spærrede nøgler og fuld nøglehistorik. Spærring og erstatning registreres i historikken, og erstatningsnøglen bogføres i økonomien (kategorien Nøgler, standard 1.500 kr., konfigurerbar). Det elektroniske nøgleskab er en fane i den eksisterende Udleveringsterminal og vises kun, når det er slået til. Det viser vognnummer, køretøj, plads, nøgleplacering, tilgængelige og udleverede nøgler, hvem der har nøglen samt tabte og spærrede nøgler, med udtag og aflevering med ét tryk. Hver station kan sættes til direkte udlevering eller obligatorisk nøgleskab, og der kræves ingen MLO'er, props eller 3D-modeller. Fysiske nøgle-genstande er valgfrie og slået fra som standard. De har egen unik identitet knyttet til nøglen og køretøjet og understøtter udlevering, aflevering, overdragelse, tab, tyveri, spærring, erstatning og afvisning af dublerede genstande. Uden inventory bruges det virtuelle system fuldt ud. Autoriseret adgang, faktisk låsetilstand, uautoriseret adgang og registreret tyveri holdes adskilt: et brudt låsesystem eller en nøgle fra et andet script udløser hverken tyverihændelse eller efterlysning. Ved omregistrering bevares interne nøgler; pladebaserede eksterne nøgler tilbagekaldes for den gamle nummerplade og udstedes til den nye med særskilt synkroniseringsstatus. Mangler tilbagekaldelse, registreres det tydeligt, og en senere bruger af den gamle plade får ingen adgang gennem Fleet. Valgfrie adaptere til eksterne nøglescripts er simuleret for entity, nummerplade, nummerplade og model samt inventory-genstande, med en kapabilitetsmatrix pr. adapter. Fleet lover ikke tilbagekaldelse eller beskyttelse mod andre scripts, hvor adapteren ikke understøtter det, og skifter aldrig automatisk til en anden nøgleintegration. Stamkortet har fanen Adgang og nøgler med adgangsstatus, lås, eksternt nøglescript og nøglehistorik; nøgletabellen vises, når avanceret nøgleadministration er slået til. Indstillingerne ligger under Køretøjer → Nøgler. Køretøjsreservationer og øvrige åbne beslutninger færdiggøres inden S14.
- [x] **S10 – godkendte præciseringer (14. december 2026):** En erstatningsnøgle er bestilt, indtil betalingen er gennemført, og kan først bruges, når den er udstedt; en afvist bestilling annulleres. Når avanceret nøgleadministration er slået fra, gør nøgler aldrig udlevering sværere. Nøgleskabet viser nøgler i skabet, udleverede nøgler og tabte eller spærrede nøgler hver for sig. Tekniske oplysninger som NetID vises ikke i den almindelige nøglehistorik. Midlertidig adgang for værksted og bjærgning fjernes automatisk, når opgaven afsluttes. Begrænsninger i det valgte nøglescript vises tydeligt, og en ekstern nøgle vises først som tilbagekaldt, når scriptet har bekræftet det.
- [ ] **S11 Kort og blips (godkendt 14. december 2026):** Fleet ejer og håndterer alle flådens køretøjsblips; Bifrost overtager aldrig visningen og leverer kun patruljens kaldenavn, når Bifrost er tilsluttet og køretøjet hører til en patrulje. Ellers vises vognnummeret, og Bifrosts forbindelsesstatus påvirker ikke, om blips vises. Hver kategori (Lima, Foxtrot, Bravo, Hotel, Mike Kilo, Mike, Reaktionspatruljen, Kilo/Kilo Lima) har sin egen konfiguration: aktiveret, GTA blip-sprite, farve, størrelse, visningsnavn, vognnummer, kaldenavn fra patruljeintegrationen, kørselsretning, minimap, stort kort, roller og opdateringsinterval. I alle profiler vises udleverede køretøjer som standard for autoriserede politispillere, og parkerede køretøjer vises ikke. Synligheden er konfigurerbar for parkerede, udleverede, efterladte og stjålne køretøjer samt køretøjer under bjærgning og på værksted. Rækkevidden kan være egen station, egen politikreds eller alle. Civile politibiler har egne regler: hvilke roller der ser dem, og om patruljens egne medlemmer ser køretøjet. Et blip forsvinder ikke, fordi betjenten stiger ud. Aktuel, sidst kendt og ukendt position holdes adskilt, og en sidst kendt position vises nedtonet med tidspunkt og aldrig som liveposition. Serveren filtrerer pr. modtager, så civile spillere hverken modtager blips eller positioner. Mister en spiller sin rettighed, fjernes blippene, og opdateringerne stopper. Opdateringer sendes som ændringer frem for fulde datasæt, og stillestående køretøjer springes over. Blips er knyttet til vehicleUid, så nyt NetID, ny nummerplade, genstart, respawn, overdragelse og garagemodellernes indlæsning ikke skaber ekstra blips. Offentlige state bags indeholder kun nummerpladen. Indstillingerne ligger under Køretøjer → Blips med forhåndsvisning. Kortet i simulationen er et eget stiliseret kort, ikke spillets kortmateriale, og findes kun som en visning i testpanelet.
- [x] **S11 – godkendte præciseringer (14. december 2026):** Et køretøj kan have flere tilstande samtidig. Blippet vises, hvis mindst én af køretøjets tilstande er slået til, og den viste tilstand følger prioriteten stjålet, efterladt, bjærgning, værksted, udleveret, parkeret. Køretøjets egen patrulje modtager kun blippet, så længe spillerne har politirettigheder. Et parkeret køretøj uden indlæst entity vises kun på den plads, hvor det senest er bekræftet parkeret; en tildelt plads alene er ikke en position. Fleet ejer alle køretøjsblips, og Bifrost leverer udelukkende kaldenavnet. De faktiske GTA-sprites og farve-ID'er kontrolleres under FiveM-implementeringen.
- [ ] **S12 Robusthed og fejlhåndtering (godkendt 14. december 2026):** Ingen nye funktioner. Genstart bevarer identitet, vognnummer, nummerplade, tildelt og faktisk placering, kilometer, brændstof, skader, udstyr, materiel, udleveringer, nøgler og adgang, arbejdsordrer, bjærgninger, rekvisitioner, betalinger, efterlysninger og historik. Udleverede køretøjer genskabes ved genstart på deres senest gyldige position, også når betjenten ikke er online, uden aflevering, reparation eller optankning. Kan positionen ikke bruges, afventer køretøjet kontrolleret genskabelse, som flådeansvarlig udfører fra stamkortet; køretøjet forbliver udleveret. Planlagt fjernelse, teknisk tab, efterladt, bortkommet, stjålet, ødelagt og totalskadet holdes adskilt. Ødelagt er en fysisk tilstand og medfører hverken totalskade, kassation, tyveri, efterlysning eller omkostninger; totalskade afgøres fortsat ved taksering. Garagemotoren fjerner ikke en entity, før køretøjets tilstand er gemt, fjerner aldrig køretøjer med spillere i, og skift af garagemodel ændrer ingen data. Retter fejl fra tidligere trin: tekster, der utilsigtet blev overskrevet af nyere tekster med samme navn (nøgletal på Overblik, »Ledig« plads, overskrifter i Nummerserier og Identiteter samt dialogen til afslutning af hændelser).
- [ ] **S13 Samlet portal, administration og profiler (godkendt 14. december 2026):** Indstillinger samler 14 kategorier kun for Administrator: Generelt og organisation, Profiler, Roller og rettigheder, Stationer og garage, Udlevering og reservation, Køretøjer og registrering, Værksted og service, Udstyr og materiel, Økonomi og budgetter, Indkøb og levering, Nøgler og adgang, Kort og blips, Integrationer samt Historik og logning. Hver indstilling vises ét sted i Indstillinger og skriver til samme lager som modulets egen side, så værdierne aldrig kan afvige; de godkendte modulsider er uændrede. Ændringer af indstillinger registreres i historikken. **Profiler:** matrix over de funktioner, Simpel, Balanceret og Realistisk aktiverer, med gældende værdi og markering af individuelle indstillinger, som fortsat gælder uanset profil. Et profilskift viser først, hvad der ændres, hvad der fastholdes, og at køretøjer, saldi, historik og udstyrskonfiguration bevares; åbne sager lukkes ikke, og allerede reserverede beløb gennemføres som oprettet. **Reservationer:** valgfrie pr. køretøjskategori, et bestemt køretøj, start og slut, ansvarlig betjent, valgfrit formål, annullering, automatisk udløb, ingen overlap og højeste varighed. En reservation giver hverken nøgler eller adgang, og køretøjet bliver på pladsen. I en spærringsperiode før start kan køretøjet kun udleveres til den reserverende betjent; autoriserede roller kan udlevere som undtagelse med begrundelse, som logges. Skade, tyveri eller efterlysning, værksted og udlevering til en anden markerer reservationen som berørt. Vist i Udleveringer (fane Reservationer) og i terminalen (Mine reservationer, mærkning af reserverede køretøjer). Slået fra påvirker den ikke udlevering. **Roller og rettigheder:** adgang til sider og funktioner pr. rolle, adgang efter alle kredse, egen kreds eller egen station, udlevering pr. køretøjskategori med krav om kvalifikation (fx hundefører, indsatsleder) og simuleret kobling fra job og grade til rolle. Standard svarer til hidtidig adfærd. **Overblik:** tilgængelige, udleverede, på værksted og ikke klar; Kræver handling efter rolle (godkendelser, efterlysninger, værksted, nøgler, mislykkede registreringer, berørte reservationer); kommende leverancer og reservationer; budget for ledelse og flådeansvarlig. **Historik:** fælles side med søgning og filtre på køretøj, vognnummer, nummerplade, station, handling, ansvarlig og dato, uden tekniske id'er. **Import:** simuleret import fra et eksisterende garagescript med forhåndsvisning af klar, manglende data, konflikter, dubletter og ugyldige rækker; nummerplader og data bevares, faste Fleet-identiteter tildeles, og der oprettes ingen betaling. **Placeringsværktøj:** simulation under Stationer og garage af kredse, stationer, parkeringsområder, pladser, udleveringsterminal, nøgleskab og værkstedsområde, oven på den eksisterende stationsadministration. Et automatiseret livsforløb (ny kreds med én patruljevogn → bevilling → indkøb → opbygning → levering → udlevering → kørsel → skade → værksted → reparation → omregistrering → salg) bekræfter, at økonomi, historik, identitet, nøgler og pladser hænger sammen.
- [ ] **Anbefalinger til S14:** **Adaptere i første udgivelse:** ESX-framework, egen nøgleadapter (entity/plade) samt ox\_inventory og qb-inventory til fysiske nøgler; Bifrost, ANPG og Pace Tracker via SX-snit; øvrige adaptere efter efterspørgsel med kapabilitetsmatrix. **Frameworks:** ESX først; QBCore/Qbox som næste adapter bag samme rolle- og job-kobling. **Ekstern logning:** valgfri Discord-webhook og generisk JSON-webhook for udvalgte hændelsestyper, uden persondata ud over navn og rolle. **Opbevaring og arkivering:** historik bevares uden udløb pr. køretøj; tekniske logge 90 dage; udfasede køretøjer arkiveres og kan eksporteres. **Bifrost-patruljemodul:** Bifrost leverer kaldesignal og patruljemedlemmer via et læse-snit; Fleet ejer køretøjer, blips og udlevering. **Fjernelsesårsager:** planlagt fjernelse, teknisk tab, efterladt, bortkommet, stjålet, ødelagt, totalskadet, udfaset (salg, ophugning, afskrivning). **Hitkategorier Fleet–ANPG:** efterlyst, stjålet, lokaliseret/afventer overtagelse, tidligere nummerplade, ikke klar. **Placeringsværktøj:** første udgivelse med placering af pladser, terminaler, nøgleskabe og værkstedsområder i spillet; avancerede zoner senere. **Importadaptere:** jg-advancedgarages, qb-garages/qbx\_garages og esx\_advancedgarage med samme forhåndsvisning og konfliktregler. Ingen tredjepartsintegrationer implementeres før godkendelse.
- [ ] **Åbne produktbeslutninger til S13 og S14:** reservationer, samlet administration, standardroller med job og grader, import og placeringsværktøjet er afklaret i S13. Til beslutning i S14: adaptere i første udgivelse, frameworks, ekstern logning, opbevaring og arkivering, Bifrost-patruljemodulet, fjernelsesårsager, hitkategorier og importadaptere (se Anbefalinger til S14).
- [x] **Stelnummerformat:** `SXQ` + oprettelsesår + 10-cifret globalt løbenummer uden nulstilling (17 tegn) – godkendt 7. december 2026.
- [x] **Materielafgrænsning:** køretøjsrelateret materiel med skel mellem fastmonteret udstyr og løst materiel; ingen våben, beklædning eller personlig udrustning – godkendt 7. december 2026.
- [x] **Profilværdier:** godkendt 7. december 2026 og indarbejdet i profiltabellen. Hver værdi kan fortsat ændres individuelt i konfigurationen, uafhængigt af den valgte profil.
- [x] **Kørebog:** godkendt 7. december 2026 – Simpel fra, Balanceret automatisk, Realistisk automatisk med valgfrit formål ved aflevering. Kørebogen registrerer start-km, slut-km og kørte km pr. udlevering og noterer afviste kilometermålinger.
- [x] **Serviceintervaller:** godkendt 7. december 2026 – Simpel fra, Balanceret påmindelse, Realistisk spærring ved overskridelse. Standard 15.000 km. Intervallet slås op pr. køretøj, derefter pr. model og ellers standardværdien; opsætning i Værksted fra S5.
- [ ] **Frameworks i første udgivelse:** ESX først; QBCore og Qbox senere via samme adaptere.
- [ ] **Adaptere i første udgivelse:** konkret liste over økonomi-, nøgle-, inventory-, brændstof-, target- og MDT-scripts.
- [ ] **Standardroller** og deres kobling til job og grader.
- [ ] **Reservation:** regler når funktionen er slået til.
- [ ] **Import af eksisterende politikøretøjer** fra serverens garage eller køretøjsregister ved installation.
- [ ] **Placeringsværktøjet:** omfang i første udgivelse.
- [ ] **Ekstern logning** (fx webhooks til revisionsspor): skal det med som valgfri funktion?
- [ ] **Udskudte integrationsspørgsmål** (se Integrationer): afklares før eller under S3, S9 og S11.
- [ ] **Opbevaring og arkivering:** fastlægges efter praktiske tests (beslutning 4).
