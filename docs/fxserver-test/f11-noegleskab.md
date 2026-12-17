# Opgave til Claude Code: FXServer-kontrol af nøgleskabets låge og nøgleskab som objekt (F11)

Byg `feature/f11-portal-rework` (0.12.0, seneste commit) og installér som sidst. Behold kunde-config og database.
Merge ikke, ret ikke produktkode, ændr ingen andre resources. Notér commit og sha256. Kun kritiske fejl (start
fejler, data går tabt, nøgler eller udleveringer registreres forkert, skabet kan ikke åbnes) er FEJL. Resten er
"mindre" (ADR-0012). Ingen ny migration.

## Trin

1. **Lågen.** Gå til Vestbys nøgleskab og åbn det. Forventet: lågen står åben til venstre for skabet med et
   clipboard og papiret "Nøglelog", stationens navn og dagens dato. Tomme linjer fylder papiret ud.
2. **Auto-checkind.** Tag en nøgle. Forventet: en ny linje med vognnummer, navnet forkortet ("J. Holm") og
   tidspunktet under "Ud". Linjen er svagt blå, så længe nøglen er ude. "Ind" er tom.
3. **Aflevering.** Aflever nøglen igen. Forventet: samme linje får tidspunktet under "Ind", og den blå baggrund
   forsvinder.
4. **Flere betjente.** To betjente tager hver en nøgle. Begge linjer står i loggen i rækkefølge, den ældste øverst.
   Loggen viser kun køretøjer fra dette skab, ikke fra andre stationer.
5. **Genstart.** Genstart resourcen og åbn skabet igen. Dagens linjer står der stadig.
6. **Garage Creator: target.** Åbn Garage Creator, vælg nøgleskabet. Inspektøren viser "Placering" med Target og
   Objekt. Standard er Target. Gem uden ændring: skabet virker som før (kun zone, intet objekt).
7. **Garage Creator: objekt.** Vælg "Objekt". Feltet "Nøgleskab" kommer frem med
   `m25_1_prop_m51_key_cabinet_01a` og `m25_1_prop_m51_key_cabinet_01b`. Vælg 01a, sæt retningen, gem.
   Forventet: et nøgleskab står på punktet med den valgte retning, og ox_target på det åbner skabet. Skift til 01b
   og gem: proppen skiftes ud, der står ikke to.
8. **Model findes ikke.** Hvis serverens spil-build ikke har `m25_1_prop_m51_*`: konsollen (F8) skriver
   "[sx-fleet] Nøgleskabet … findes ikke i spillets build. Skabet bruges som target." og zonen virker stadig.
   Notér gamebuild.
9. **Relog og stop.** Relog: proppen står der igen, én gang. `stop sx-fleet`: proppen forsvinder.
10. **Lille skærm.** Ved en opløsning under 1100 px bred skjules lågen, og skabet vises som før.

## Rapport

`OK`, `FEJL` eller `MINDRE` pr. trin, skærmbilleder af trin 1, 3 og 7. Commit, sha256 og gamebuild.
