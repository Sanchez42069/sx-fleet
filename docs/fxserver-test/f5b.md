# Opgave til Claude Code: kontrollér sx-fleet F5b på FXServer (én spiller)

F5b: nøgleskab, udlevering og aflevering af nøgler, lås, automatisk aflevering med parkeringsfelter og bevarelse af
bilens placering og tilstand. Fejlmelding, værksted og udstyr testes ikke (sat på pause). Multiplayer testes ikke.

Merge ikke PR #7, ret ikke produktkode, ændr ingen andre resources end `sx-fleet`. Databasen: kun læsning. Ejeren er
admin. **Kræver ox_target.** Kører den ikke, så skriv det i rapporten og stop efter trin 1.

## Installation

```bash
git clone --branch feature/f5b-keycabinet https://github.com/Sanchez42069/sx-fleet
cd sx-fleet && npm ci && npm run build:fleet          # dist/sx-fleet-0.7.0.zip
bash test-server/tools/sx-deploy.sh --from dist --dry-run
bash test-server/tools/sx-deploy.sh --from dist
```

Derefter `refresh` og `restart sx-fleet`. Kundens config og `garage.lua` bevares. Notér commit og sha256.

## Forberedelse: parkeringsfelter og nøgleskab (kundefil)

Pladserne er nu felter (rektangler), så de skal måles præcist. Tag en backup af serverens `config/garage.lua` først.
For hver plads på Vestby (p01, p02, p03, p04):

1. Stil en patruljevogn (`police`) lige og midt i båsen, og bliv siddende.
2. Skriv `/fleetpos`. F8-konsollen viser en linje som
   `{ id = "pXX", coords = { x = …, y = …, z = …, h = … }, size = { w = …, l = … } },`
3. Erstat pladsens `coords` i `garage.lua` med den nye linje (behold `id` og eventuelle `categories`).

Tilføj nøgleskabet ved en væg inde på stationen (stå foran væggen, brug `/fleetpos` uden bil):

```lua
cabinet = { x = 0.0, y = 0.0, z = 0.0, hooks = 20 },
```

Kontrollér filen med `luac -p`, kør `restart sx-fleet`, og notér de nye linjer i rapporten. Konsollen må højst vise
advarsler om ukendte felter i kundens `config.lua` (fx `Issue.ReturnDistance`). Ingen ERROR.

## Trin

1. `sx-fleet:status`: `sx-fleet 0.7.0`, `Status: klar`, `Database: version 7 af 7`, `ox_target (valgfri): kører`.
2. **Nøgleskab:** gå hen til skabet. Target viser "Åbn nøgleskab". Skabet viser kroge, og kun ledige biler har en
   nøgle. Hover over en nøgle viser model, nummerplade og plads. Der er ingen navne, lys eller årsager.
3. **Tag nøglen** til den bil, der står på p01: nøglen forsvinder med en nøglelyd. Tag en nøgle mere: afvises (én pr.
   betjent).
4. **Find bilen og lås:** gå til p01. Bilen er låst op for dig. Tryk **L**: låst. Tryk **L** igen: låst op.
5. **Patrulje:** kør en tur på mindst 2 km. Kør let ind i noget, så bilen får synlige skader. Notér omtrent km,
   brændstof og skader (skærmbillede).
6. **Skæv parkering:** kør tilbage, stil bilen skævt i den ledige p03 (tydeligt på skrå eller over stregen), stig ud
   og vent 6 sekunder. Beskeden "Ret parkeringen." vises, og bilen er ikke parkeret (skabet viser ingen krog med den).
7. **Korrekt parkering på en anden plads:** stig ind, stil bilen lige i p03 (prøv gerne baglæns), stig ud og vent 6
   sekunder. Ingen besked. Bilen står præcis, hvor du stillede den: den flyttes ikke og rettes ikke op.
8. **Aflever nøglen:** gå til skabet og tryk på en tom krog: nøglen hænger der (nøglelyd). Hover viser "Plads p03".
   Flyt nøglen til en anden krog med musen: den bliver hængende der.
9. **Bevaret efter genstart:** `restart sx-fleet`. Bilen står stadig på p03, i samme position og retning, med samme
   skader. p01 er tom.
10. **Ud igen:** tag nøglen til samme bil. Bilen står på p03. Kilometer og brændstof er som efter turen (fx i
    `/fleet` → Køretøjer → stamkortet), og skaderne er de samme.
11. **Aflever uden kørsel:** tag en nøgle til en anden ledig bil og hæng den straks tilbage: den er ledig igen.
12. **Portal:** `/fleet` → Køretøjer viser bilen med plads p03.
13. **Kontrol (kun læsning):**
    ```sql
    SELECT unit, issue_state, car_state, station, space, cab_hook, odometer_m, last_position, vehicle_condition
      FROM sx_fleet_register ORDER BY unit;
    SELECT event_type, data FROM sx_fleet_history ORDER BY at DESC LIMIT 15;
    ```

## Rapport

OK / FEJL / IKKE TESTET for trin 1–13, FXServer-build, ox_target-version, de nye linjer i `garage.lua`, km og
brændstof fra trin 5 og 10, konsollinjer ved fejl, og skærmbilleder af nøgleskabet (med hover), af den skæve
parkering med beskeden og af bilen på p03 før og efter genstarten.

## Resultat 15. december 2026 (def5f8b)

Hele forløbet virkede med én spiller: nøgle, lås, patrulje, "Ret parkeringen.", parkering på en anden plads (p04,
baglæns), aflevering, genstart og ud igen med samme placering, km (4835 m), brændstof og skader. Rettet bagefter:
en bil på værksted blokerede sin plads (p03), rettede pladser flyttede ikke allerede indlæste biler, portalens liste
viste ikke pladsen, og `condition.physical` manglede `unit`. Åbent: nøglelyden (ejeren: ikke en nøglelyd).
