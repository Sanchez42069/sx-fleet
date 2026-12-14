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

## Udlevering, aflevering og nøgler (F2)

Hver station har en eller flere udleveringsterminaler (`terminals` i `config/garage.lua`). Betjente trykker
**E** ved terminalen og ser stationens køretøjer:

- **Udlever:** betjenten får køretøjet og nøglen. Bilen låses op. Én udlevering pr. betjent.
- **Aflever:** bilen skal stå tom ved stationen (`Issue.ReturnDistance`). Kilometertal og stand gemmes, og bilen
  vender tilbage til sin plads.
- **Værkstedsadgang / Bjærgningsadgang:** mekanikere (og flådeansvarlige) får midlertidig adgang
  (`Keys.TempAccessMinutes`). Det logges.

Tryk **L** ved eller i en flådebil for at låse eller låse op. Det kræver Fleet-adgang: egen udlevering, patruljens
udlevering (med sx-bifrost som patruljekilde), mekaniker-/bjærgningsadgang eller ACE `sx-fleet.admin`. Begge
taster kan ændres i FiveMs tastindstillinger.

## Stand, fejl og service (F3)

- **Brændstof:** `Fuel.adapter = "auto"` bruger ox_fuel eller LegacyFuel, hvis de kører, ellers GTA's eget niveau.
  Niveauet gemmes og sættes igen. Fleet optanker aldrig.
- **Fysisk tilstand** (intakt, beskadiget, ødelagt) måles af bilens netværksejer. Et ødelagt køretøj kan ikke
  udleveres. Grænserne står i `Condition`.
- **Fejlmelding ved aflevering:** "Fejl" er en bemærkning. "Spærrende fejl" gør køretøjet "ikke klar", til en
  mekaniker eller flådeansvarlig trykker **Ophæv fejl** i terminalen.
- **Service:** `Service.IntervalKm` (standard 15.000 km). `Service.Mode = "auto"` følger profilen: simple = fra,
  balanced = påmindelse, realistic = spærring. **Service udført** i terminalen (mekaniker eller flådeansvarlig).

## Værksted og bjærgning (F4)

Værkstedet er på stationen: køretøjet står på sin plads, mens det er "På værksted", og kan ikke udleveres.

- **Indlever til værksted** (betjent, mekaniker, flådeansvarlig): et parkeret, beskadiget køretøj får en
  arbejdsordre med overslag.
- **Reparér** (mekaniker, flådeansvarlig): skader væk, brændstof og kilometer uændret. Over
  `Workshop.RepairLimit` kræves flådeansvarlig eller ledelse (ikke i Simpel). I Simpel er "Reparér" én handling
  direkte på et parkeret køretøj.
- **Frigiv**: køretøjet er klar igen, åbne fejl lukkes. I Realistisk (ordrens profil) kun flådeansvarlig og
  administrator.
- **Bjærg** (mekaniker, flådeansvarlig): et udleveret eller tabt køretøj fjernes, hvor det står, udleveringen
  afsluttes (km, brændstof, stand, nøgle, historik), og køretøjet kommer på værksted på sin plads. Køretøjer med
  personer i bjærges aldrig. Gebyret (`Workshop.TowFee`) registreres og bogføres med økonomien (F6).

Intet repareres eller optankes automatisk, heller ikke ved aflevering eller genstart.

## Udstyr og materiel (F5)

Kataloget står i konfigurationen: `Equipment` (udstyr, fx SINE-radio og ANPG), `Kit` (løst materiel, fx
trafikkegler) og `Models` (udstyrsprofil pr. FiveM-model, ellers profilen `default`). Udstyr er fastmonteret
(`fixed`), kan eftermonteres (`retrofit`) eller er ikke kompatibelt (`none`), og `required = true` gør det påkrævet.
Egne add-on-biler får deres profil i `Models` i kundens config.

Profilen kopieres til køretøjet, når det oprettes. Senere ændringer i kataloget ændrer aldrig eksisterende
køretøjer. Køretøjer fra før F5 får deres models profil én gang ved første start (logges).

Interaktionen ved bilen kræver **ox_target**. Uden ox_target virker resten af Fleet, men valgene ved bilen findes ikke.

- **Materiel og udstyr** (ox_target på en flådebil, betjente og mekanikere): registrér optælling af materiel og
  meld fejl på udstyr, også på et udleveret køretøj. Fejl på påkrævet udstyr gør køretøjet "Ikke driftsklar", og
  det kan ikke udleveres. Manglende materiel er en bemærkning.
- **Værksted** (ox_target på en flådebil i et værkstedsområde, mekaniker og flådeansvarlig): eftermontér, afmontér,
  meld udstyr fungerende og genopfyld materiel. Kun når køretøjet ikke er udleveret. Fastmonteret udstyr kan ikke
  fjernes. Værkstedsområderne står pr. station i `config/garage.lua` (`workshops = { { id, x, y, z, radius } }`).
- **Portalen** (`/fleet`, flådeansvarlig, ledelse, mekaniker, admin): *Køretøjer* med stamkort (stamdata, udstyr,
  materiel) og *Materiel* med katalog og udstyrsprofiler. Kun visning. Redigering kommer i F11.

## Portalen

Chatkommandoen er `/fleet` (kan ændres i `UI.Command`). Serveren kontrollerer adgangen, før portalen åbnes.
