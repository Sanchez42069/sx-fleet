# Opgave til Claude Code: kontrollér sx-fleet F5c Garage Creator på FXServer (én spiller)

F5c: Garage Creator i spillet, stationer i databasen uden genstart, pladser uden reservation og ny nøglelyd.
Fejlmelding, værksted og udstyr testes ikke. Multiplayer testes ikke (se `aabne.md`).

Merge ikke PR #8, ret ikke produktkode, ændr ingen andre resources end `sx-fleet`. Databasen: kun læsning. Ejeren er
admin (ACE `sx-fleet.admin`). **Kræver ox_target.**

## Installation

```bash
git clone --branch feature/f5c-garage-creator https://github.com/Sanchez42069/sx-fleet
cd sx-fleet && npm ci && npm run build:fleet          # dist/sx-fleet-0.8.0.zip
bash test-server/tools/sx-deploy.sh --from dist --dry-run
bash test-server/tools/sx-deploy.sh --from dist
```

Derefter `refresh` og `restart sx-fleet`. Kundens config og `garage.lua` bevares. Notér commit og sha256.

**Nøglelyd (kun testserveren):** spørg ejeren om filen `keys.mp3`. Læg den i serverens `config/sounds/keys.mp3`, og
sæt `KeySound = "config/sounds/keys.mp3",` i `config/config.lua` under `UI` (backup først). Uden filen bruges den
indbyggede lyd. Filen må ikke lægges i repoet.

## Trin

1. `sx-fleet:status`: `sx-fleet 0.8.0`, `Database: version 8 af 8`, `Migration 8 (stations) gennemført`. Ingen ERROR.
2. **Pladser uden reservation:** tag en nøgle, kør bilen væk fra sin plads. DB: bilens `space` er `NULL`, og
   `car_state` er `away`. En anden bil kan parkeres på den tomme plads. Aflever bilen et andet sted på en ledig plads.
3. **Åbn:** `/garagecreator`. Kameraet løfter sig over stationen, menuen står til højre, og hjælpeteksten øverst
   til venstre. Vestbys felter vises som grønne zoner, med gennemsigtige prøvebiler i de ledige felter og de rigtige
   biler i de optagne. Nøgleskab og værksted vises.
4. **Kamera:** W/A/S/D, Mellemrum/C, Shift, højre mus (kig) og hjulet virker. Verden indlæses, hvor kameraet er.
5. **Ny station:** "+ Ny station", navn "Testby", politikreds "Test Politikreds". Find en tom parkeringsplads tæt
   på. Placér et garageområde, et parkeringsfelt og "Opret række" med 3 pladser. Træk et felt, rotér med Q/E, ret
   bredde og længde i menuen. Placér nøgleskab, computer og bjærgningspunkt. "Gem". Beskeden "Gemt …" vises, og
   konsollen skriver "Garage Creator: stationen testby er gemt af …".
6. **Overlap:** træk et felt ind over et andet: begge bliver røde, og "Gem" afvises med en besked. Fortryd med
   Ctrl+Z.
7. **Test parkering:** vælg en prøvebil og start. Kør lige ind i et felt, stig ud (F) og vent: "Parkeret på P0X".
   Stil den skævt: "Ret parkeringen (skæv)". Backspace går tilbage til editoren, og prøvebilen forsvinder.
8. **Uden genstart:** luk editoren. Det nye nøgleskab og computeren virker med ox_target med det samme. "Åbn Fleet"
   på computeren åbner portalen.
9. **En plads med en bil:** åbn editoren på Vestby, vælg et felt med en parkeret bil. "Slet" er ikke mulig. Flyt
   feltet 1 m og gem: bilen bliver stående, hvor den er.
10. **Eksport og import:** "Eksportér" på Testby, kopiér teksten. "Importér" den igen: stationen kan gemmes.
11. **Genstart:** `restart sx-fleet`. Testby og ændringerne på Vestby findes stadig. Ingen ERROR.
12. **Slet:** "Slet station" på Testby (ingen køretøjer): stationen forsvinder. "Slet station" på Vestby afvises.
13. **Nøglelyd:** tag og hæng en nøgle i Vestbys skab. Notér, hvilken lyd der spilles.
14. **Kontrol (kun læsning):**
    ```sql
    SELECT station_id, deleted, version, updated_name, updated_at FROM sx_fleet_station_setups;
    SELECT unit, issue_state, car_state, station, space, last_position FROM sx_fleet_register ORDER BY unit;
    SELECT event_type, subject_id, data FROM sx_fleet_history WHERE event_type LIKE 'station.%' ORDER BY at DESC;
    ```

## Rapport

OK / FEJL / IKKE TESTET for trin 1–14, FXServer-build, ox_target-version, konsollinjer ved fejl og skærmbilleder af
editoren (oversigt, valgt felt med gizmo, test af parkering) og af den nye station efter genstart.
