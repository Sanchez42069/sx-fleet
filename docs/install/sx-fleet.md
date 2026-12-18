# sx-fleet – installation

sx-fleet er flådestyring for politiets køretøjer i FiveM. Produktet virker alene. Andre SX-produkter og
omik_polititablet er valgfrie integrationer.

## Krav

- FXServer med OneSync
- oxmysql
- ESX Legacy (es_extended). QBCore og Qbox kommer i en senere udgave.

## Installation

1. Læg mappen `sx-fleet` i `resources/`.
2. Tilføj i `server.cfg` efter oxmysql og es_extended:

   ```cfg
   ensure sx-fleet
   add_ace group.admin sx-fleet.admin allow
   ```

3. Start serveren. sx-fleet opretter selv sine tabeller (`sx_fleet_*`). Andre tabeller røres aldrig.
4. Kontrollér i serverkonsollen:

   ```
   sx-fleet:status
   ```

   Statussen viser version, framework, database og valgfrie integrationer.

## Konfiguration

Alle indstillinger står i `config/config.lua`. Egne adgangsregler skrives i `config/access_custom.lua`.
Rollerne (Betjent, Flådeansvarlig, Ledelse, Mekaniker) er et forslag ud fra job og grad, som du retter i
`Access.roles`. Administrator kræver ACE-rettigheden `sx-fleet.admin`.

## Opdatering

Dine konfigurationsfiler bevares: `config/config.lua`, `config/access_custom.lua` og alle andre filer i
`config/`. Den nye udgaves standardfil lægges ved siden af som `<navn>.default.lua`, så du kan se nye
indstillinger. Stationer og indstillinger, der er gemt i databasen, bevares altid.

Med deploy-scriptet (`test-server/tools/sx-deploy.sh`) sker det automatisk.

## Stationer, køretøjer og garagemotor (F1)

Stationer og pladser står i `config/garage.lua`. Eksemplet `vestby` har fire pladser. Find nye koordinater i
spillet med `/fleetpos`, der skriver en færdig pladslinje i F8-konsollen.

Opret køretøjer fra serverkonsollen eller i spillet med ACE `sx-fleet.admin`:

```
sx-fleet:vehicle create bravo police vestby p01        # Bravo 01, plade FL00001, stelnr. SXQ…
sx-fleet:vehicle list [station]
sx-fleet:vehicle info "Bravo 01" | FL00001
sx-fleet:garage                                       # garagemotorens status
```

Garagemodellen `dynamic` (standard) indlæser parkerede køretøjer, når en spiller kommer inden for
`LoadDistance` af stationen, og fjerner dem, når ingen har været inden for `UnloadDistance` i `UnloadDelay`
sekunder. Standen (skader, brændstof, snavs, dæk, døre og ruder) gemmes før fjernelse og sættes igen ved næste
indlæsning. Intet repareres eller optankes automatisk.

Finder garagemotoren et køretøj, den ikke selv styrer, med samme model og plade som et flådekøretøj (fx efter
et nedbrud), oprettes intet nyt. Køretøjet markeres til afklaring:

```
sx-fleet:vehicle clarify FL00001 adopt     # overtag det fundne køretøj
sx-fleet:vehicle clarify FL00001 remove    # slet det fundne køretøj, flådekøretøjet indlæses igen
sx-fleet:vehicle clarify FL00001 release   # intet findes længere
```

## Garage Creator (F5c)

Stationer, parkeringsfelter, nøgleskabe og punkter oprettes i spillet uden koordinater og uden genstart. Skriv
`/garagecreator` (kræver ACE `sx-fleet.admin`).

- **Kamera:** W/A/S/D flytter, Mellemrum og C op og ned, Shift hurtigere, højre mus kigger rundt, hjulet frem og
  tilbage.
- **Placér:** vælg et værktøj i menuen og klik i verden. Felter sættes på jorden. Nøgleskab, computer og
  bjærgningspunkt sidder, hvor man klikker, også på en væg. Garageområdet tegnes hjørne for hjørne: klik på det
  første hjørne for at lukke det, Backspace fjerner det sidste. Træk et hjørne for at flytte det. Vælg et objekt med
  venstre mus og træk det. Q/E roterer (Shift 15°), PgUp/PgDn ændrer højden, Ctrl+D kopierer, Delete sletter.
- **Parkeringsfelter:** bredde, længde, rotation og højdetolerance i menuen. Den gennemsigtige prøvebil viser, om
  en bil kan stå der. "Opret række" laver flere pladser med valgfri afstand og nummererer dem. Felter, der
  overlapper, bliver røde og kan ikke gemmes. "Køretøjstyper" begrænser pladsen (ingen valgt = alle).
- **Etager:** "+ Over" og "+ Under" til parkeringshuse og kældre. Hver etage har sin højde.
- **Test parkering:** kør en lokal prøvebil ind på en plads (også ugemte felter). Backspace går tilbage.
- **Gem** gælder med det samme. **Annullér** går tilbage til det gemte. **Fortryd/Gentag** med Ctrl+Z/Ctrl+Y.
- **Eksportér/Importér** en station som JSON (fx til en anden server).

En station fra Garage Creator erstatter stationen med samme id i `config/garage.lua`. En plads, hvor en bil er
parkeret, kan flyttes, men ikke slettes, og bilen bliver stående. En station med køretøjer kan ikke slettes.

## Parkeringsfelter (F5b)

Hver plads i `config/garage.lua` er et felt: midten på jorden (`coords = { x, y, z, h }`, h = retning), valgfri
`size = { w, l }` (standard `Parking.SpaceWidth` × `Parking.SpaceLength`, 2,8 × 5,6 m) og `heightTolerance`
(standard 1,5 m, så felter på forskellige etager ikke blandes sammen). `categories` begrænser, hvilke køretøjer der
må stå på pladsen. Fra F5c oprettes og justeres felterne i spillet med Garage Creator.

## Udlevering, aflevering og nøgler (F2)

Hver station har ét nøgleskab (`cabinet = { x, y, z, hooks }` i `config/garage.lua`, standard 20 kroge). Uden
`cabinet` bruges den første `terminals`-position. Skabet åbnes med ox_target ("Åbn nøgleskab"):

- Kun nøgler til ledige biler hænger i skabet. Hover viser model, nummerplade og plads.
- **Tag en nøgle:** tryk på den. Bilen er udleveret til dig og låst op. Én nøgle pr. betjent.
- **Parkér:** stil bilen lige i en ledig, kompatibel plads og gå fra den. Efter `Parking.Seconds` er den parkeret,
  hvis hele bilen står i feltet (`Parking.Tolerance`), og retningen passer (`Parking.MaxAngle`, forlæns eller
  baglæns). Står den skævt eller ud over kanten, står der "Ret parkeringen". Bilen bliver stående, hvor den er.
  Pladsen er ikke fast: bilen bruger den plads, den sidst blev parkeret på. At køre igennem tæller ikke.
- **Aflever nøglen:** tryk på en tom krog. Bilen er ledig igen, når den er parkeret og nøglen hænger. En ubrugt
  nøgle kan afleveres med det samme.
- **Flyt nøgler:** træk en nøgle til en anden krog (byt med en anden nøgle).
- En glemt nøgle tilbagekaldes i portalen (flådeansvarlig og administrator).

Tryk **L** ved eller i en flådebil for at låse eller låse op. Det kræver Fleet-adgang: egen udlevering, patruljens
udlevering (med sx-bifrost som patruljekilde), mekaniker-/bjærgningsadgang eller ACE `sx-fleet.admin`. Begge
taster kan ændres i FiveMs tastindstillinger.

## Stand, fejl og service (F3)

- **Brændstof:** `Fuel.adapter = "auto"` bruger ox_fuel eller LegacyFuel, hvis de kører, ellers GTA's eget niveau.
  Niveauet gemmes og sættes igen. Fleet optanker aldrig.
- **Fysisk tilstand** (intakt, beskadiget, ødelagt) måles af bilens netværksejer. Et ødelagt køretøj kan ikke
  udleveres. Grænserne står i `Condition`.
- **Meld fejl** (target på bilen): "Kan køre" er en bemærkning. "Kan ikke køre" gør køretøjet "ikke klar", til en
  mekaniker eller flådeansvarlig trykker **Ophæv fejl** i værkstedet.
- **Service:** `Service.IntervalKm` (standard 15.000 km). `Service.Mode = "auto"` følger profilen: simple = fra,
  balanced = påmindelse, realistic = spærring. **Service udført** i værkstedet (mekaniker eller flådeansvarlig).

## Værksted og bjærgning (F4)

Værkstedet er et område pr. station (`workshops = { { id, x, y, z, radius } }` i `config/garage.lua`). Handlingerne
ligger på target "Værksted" på en flådebil i området.

- **Indlevering:** parkér bilen i værkstedsområdet. Den får en arbejdsordre med overslag og kan ikke udleveres.
- **Reparér** (mekaniker, flådeansvarlig): skader væk, brændstof og kilometer uændret. Over
  `Workshop.RepairLimit` kræves flådeansvarlig eller ledelse (ikke i Simpel). I Simpel er "Reparér" én handling
  direkte på et parkeret køretøj.
- **Frigiv**: køretøjet er klar igen, åbne fejl lukkes. I Realistisk (ordrens profil) kun flådeansvarlig og
  administrator.
- **Bjærg til værksted** (target på bilen uden for området, mekaniker, flådeansvarlig): udleveringen afsluttes
  (km, brændstof, stand, nøgle, historik), og bilen flyttes til stationens værkstedsområde. Køretøjer med
  personer i bjærges aldrig. Gebyret (`Workshop.TowFee`) registreres og bogføres med økonomien (F6).

Intet repareres eller optankes automatisk, heller ikke ved aflevering eller genstart.

## Udstyr og materiel (F5, valgfrit modul)

Modulet er **slået fra som standard** (`Modules = { Equipment = false }`). Fokus er at tage biler ud og stille dem
på plads. Slået fra: ingen valg ved bilen og intet udstyr i portalen. Modellens profil kopieres stadig til nye
køretøjer, så udstyret er klar, hvis modulet slås til senere.

Kataloget står i konfigurationen: `Equipment` (udstyr), `Kit` (løst materiel) og `Models` (udstyrsprofil pr.
FiveM-model, ellers `default`). Egne add-on-biler får deres profil i `Models` i kundens config. Senere ændringer i
kataloget ændrer aldrig eksisterende køretøjer.

Slået til (kræver ox_target):

- **Meld fejl på udstyr** (target på en flådebil): betjenten trykker på det udstyr, der ikke virker. Fejl blokerer
  aldrig for at tage bilen, heller ikke på påkrævet udstyr.
- **Værksted** (target på en flådebil i et værkstedsområde, mekaniker og flådeansvarlig): eftermontér, afmontér og
  meld udstyr fungerende, når bilen ikke er udleveret. Områderne står pr. station i `config/garage.lua`
  (`workshops = { { id, x, y, z, radius } }`).
- **Portalen:** udstyr og materiel på stamkortet og siden *Materiel* (katalog og udstyrsprofiler, kun visning).
- Optælling og genopfyldning af materiel er udskudt.

## Økonomi (F6)

Økonomien er slået til i Balanceret og Realistisk (`Economy.Mode = "auto"`) og ses i portalen under Økonomi
(flådeansvarlig, ledelse og administrator). Indstillingerne kan ændres i portalen (Økonomi → Indstillinger, kun
administrator). Portalens valg gælder frem for `config/config.lua`.

- **Én fælles konto** (standard): hele flåden administreres gennem politikredsens konto.
- **Stationsbudgetter** (`StationBudgets = true`): hver station får sin egen konto, og ledelsen fordeler penge
  fra kredsen. Køb betales af den modtagende station (F7). Stationsbudgetter kan kun slås fra, når stationerne
  ikke har penge.
- **Serverens økonomi** (`Source = "esx"`, `Society = "society_police"`): kredsens saldo er pengene på ESX
  society-kontoen (kræver esx_addonaccount). Fleet bruger kun esx_addonaccounts API og aldrig SQL mod andre
  tabeller. Ændringer uden for Fleet vises som eksterne saldoændringer. To kredse kan ikke dele én society-konto.
  Kilden kan skiftes fra Fleet til serverens økonomi, når Fleet-saldoen er 0.
  Bemærk: `stop esx_addonaccount` stopper også esx_society, og `start esx_addonaccount` starter den ikke igen.
  Start esx_society manuelt bagefter, ellers virker chefmenuen ikke.
- **Afstemning:** kendes udfaldet af en handling i serverens økonomi ikke, gentages den aldrig. Den står under
  "Afventer afstemning", til en administrator har kontrolleret society-kontoen og valgt "Pengene blev flyttet" eller
  "Pengene blev ikke flyttet".

## Køb og salg (F7)

Indkøb ses i portalen af flådeansvarlig, ledelse og administrator. Ledelse og administrator køber og sælger.

- **Politikredse:** `Districts` har alle 12 kredse. En station hører til den kreds, hvis nøgle, navn eller nummer
  står i stationens `district` (garage.lua eller Garage Creator), fx `district = "Københavns Politi"`. En station
  uden kreds kan ikke modtage køb. Brug egne nøgler, hvis stationerne har andre kredsnavne, fx
  `Districts = { vestby = { number = "11", label = "Københavns Politi" } }` (så gælder kun de kredse, du skriver).
- **Afdelinger og kategorier:** `Departments` (filtre) og `Categories` (bogstavkode i `series`, modeller og
  udstyrsregler i `equipment`).
- **Modeller:** `Models.<spawnnavn> = { label = "Navn", price = 425000, image = "config/images/navn.png" }`. Læg
  billedet i `config/images/` (png, jpg eller webp). Mappen bevares ved opdatering. Dine `Models` flettes med
  standardmodellerne (din linje vinder for samme spawnnavn). Med `Purchase.DefaultModels = false` viser kataloget
  kun modellerne i dine `Models`. `Categories` og `Departments` flettes ikke: skriver du
  dem, gælder kun dine. En afdeling, der nævner en ukendt kategori, og en model uden pris giver en advarsel ved
  start. En model uden pris kan ikke købes, når økonomien er slået til.
- **Extras:** flådekøretøjer leveres og indlæses med alle extras slået fra (`Purchase.ExtrasOff = true`). Udstyr kan
  knyttes til en extra i modellen, fx `Models.bfvector24_politi = { extras = { anpg = 12 } }`: extra 12 er slået
  til, når ANPG er monteret. Extras, der altid skal være slået til, står i `standardExtras`, fx `{ 1, 3 }`. Med
  `ExtrasOff = false` rører Fleet kun de extras, der står i `extras` og `standardExtras`.
- **Køretøjstype:** Fleet måler modellernes type hos en spiller. Et køretøj, der er skabt med forkert type, skabes
  igen på sin plads. Udleverede, flyttede og besatte køretøjer røres ikke (de rettes ved næste indlæsning).
- **Vognnumre:** `Numbering.Format` (standard `{series} {district}-{n}`, fx Bravo 11-01). Med `PerDistrict = true`
  skal formatet indeholde `{district}`. Et ugyldigt format blokerer kun nye køb. Eksisterende vognnumre ændres ikke
  af sig selv. `sx-fleet:vehicle renumber` viser, hvad de ville hedde i det nuværende format (og med kredsen fra
  stationen nu), og `sx-fleet:vehicle renumber apply` ændrer dem. Kun serverkonsollen eller `admin.vehicles`.
- **Vognnummeret på bilen:** en flådebil har sit vognnummer i den replikerede statebag `sxFleet` (tekst, fx
  `"Bravo 11-01"`). Andre produkter må læse den. sx-bifrost bruger den som patruljens kaldenavn (`Callsign.fleet`).
- **Udstyret på bilen:** statebaggen `sxFleetEquip` (fx `{ bifrost = true, anpg = true }`) med det monterede udstyr.
  sx-bifrost (`Vehicles.fleet`) og sx-anpg (`Anpg.fleet`) bruger den: en flådebil uden udstyret `bifrost` kan ikke
  åbne Bifrost, og en uden `anpg` har ikke ANPG, uanset modellisterne i de to produkter.
- **Samlet bestilling:** en bestilling kan indeholde mange køretøjer, højst `Purchase.MaxPerOrder` (standard 5).
- **Udstyrskrav:** `Equipment.<id>.requires`, fx `anpg = { label = "ANPG", price = 45000, requires = { "bifrost" } }`.
  Skriver du din egen `Equipment`, skal du selv tage `requires` med.
- **Levering:** `Purchase.DeliveryMinutes` (0 = straks). Køretøjet registreres og får en ledig, kompatibel plads og
  en krog i nøgleskabet. Helikoptere kræver en plads med `categories = { "foxtrot" }`.

## Portalen

Chatkommandoen er `/fleet` (kan ændres i `UI.Command`). Serveren kontrollerer adgangen, før portalen åbnes.

## Organisation og adgang (F11)

- **Roller** (job og mindste grad i `Access.roles`): Betjent (ingen portal), Flådeansvarlig (police 3), Politidirektør
  (`management`, police 4) og Rigspolitichef (`chief`, police 6). Administrator er ACE `sx-fleet.admin` og er en
  separat, teknisk rolle: kun administratoren ser Indstillinger, Garage Creator og saldojusteringer.
- **Område:** `Org.Model = "org"` (standard): Rigspolitichefen ser alt, Politidirektøren sin politikreds og
  Flådeansvarlig sin station. `Org.Model = "global"`: alle med en portalrolle ser hele organisationen.
- **Tilknytning:** i portalen under Indstillinger → Adgang knytter administratoren en karakter til en politikreds
  (Politidirektør) eller en station (Flådeansvarlig). Uden tilknytning ser personen ingen data. Efter opdatering
  fra 0.11.0 skal eksisterende ledelse og flådeansvarlige tilknyttes, eller `Org.Model` sættes til `"global"`.
- **Siderne** Overblik, Stationer, Køretøjer, Udleveringer, Indkøb, Økonomi og Historik viser kun stationer, køretøjer
  og konti i personens område. Organisationsvælgeren øverst til højre indsnævrer visningen.
- **Stationer:** pladserne tegnes automatisk ud fra Garage Creators koordinater, retning og størrelse (fanen Garage,
  "Plan"), eller som kort ("Pladser"). Etager fra Garage Creator bruges som faner. Nøgleskabet vises kun til
  orientering.
- **Kapacitet:** "Plads til flere" er det laveste af kompatible pladser (minus blokerede, tilknyttede og bestilte
  køretøjer) og ledige nøglekroge. Pladser til køretøjer på patrulje eller andre steder regnes som reserverede.
  Blokeret betyder, at noget andet står på pladsen, så køretøjet ikke kan indlæses, eller at det er uafklaret.
