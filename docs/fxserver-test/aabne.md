# Åbne testopgaver på FXServer

Samles til en senere testrunde. Kun kritiske fejl testes med det samme (ADR-0012). **Blokerer ikke udviklingen** (projektejerens beslutning 14. december 2026). Alle
punkter er dækket af automatiske tests i FiveM-simulatoren.

## Kræver flere spillere (F2)

Se `f2.md`, afsnittet "Fremtidige testopgaver". Terminalen og den midlertidige mekaniker- og bjærgningsadgang
findes ikke længere efter F5b. Tilbage: lås uden nøgle, uvedkommende fører, patruljeadgang, andre nøgler bevares.
Nyt i F5b: to betjente ved skabet samtidig og tilbagekald af en andens nøgle.

## Ikke verificeret på FXServer

| Fase | Punkt | Kontrol |
|---|---|---|
| F3 | Ruder og døre, som modellen ikke har, tælles ikke som skader | En uskadt bil går fra `damaged` til `intact` ved næste måling, når nogen står ved den. Ikke set i F4-kontrollen (Bravo 03 blev indleveret først) |
| F3 | Brændstofadapter med et rigtigt brændstofscript | Kræver ox_fuel eller LegacyFuel på serveren |
| F4 | Reparation fjerner buler visuelt (`SetVehicleFixed`) | Ruder og dæk er bekræftet hele. Buler ikke observeret |
| F4 | Bjærgning af egen udleveret bil (én spiller, efter rettelsen) | Afløst af F5b: "Bjærg til værksted" på bilen |
| F4 | Bjærgning med en mekaniker uden admin | Kræver en spiller mere |
| F4 | Frigivelse i Realistisk afvises for mekaniker | Kræver `Profile = "realistic"` og en mekaniker uden admin |
| F5 | Modulet Udstyr slået til: trin 4–8 i `f5`-kontrollen | Afbrudt 14. december 2026 efter trin 3. Modulet er nu slået fra som standard og forenklet (kun "Meld fejl" ved bilen, ingen blokering, ingen optælling). Testes igen, hvis modulet slås til |

## F5c Garage Creator (én spiller, mindre rettelser efter godkendelsen 15. december 2026)

Opgaven står i `f5c-3.md`: punkter følger væggen under musen, nyt klik flytter nøgleskabet, træk langs væggen,
`config/sounds/` bevares ved deploy, Vestbys etagenavn vises som "Gade", og om den grå flade ses igen.

## F5c Garage Creator (multiplayer, senere testrunde)

- To administratorer gemmer den samme station næsten samtidig: den sidste gemning gælder, og ingen fejl.
- En anden spiller ser nøgleskabet og computeren flytte sig med det samme, når en station gemmes.
- En betjent parkerer, mens en administrator flytter pladsen: bilen bliver stående, og pladsen følger med.

## F6 Økonomi (kontrolleret 15. december 2026, én spiller: OK)

Mindre rettelser og de resterende trin kontrolleret samme dag (`f6-2.md`): OK. Står tilbage til testen med flere
spillere: Økonomi er skjult for en betjent, og ledelsen kan flytte penge, men ikke justere eller afstemme.

## F7 Køb og salg (én spiller, ikke testet endnu)

- Køb af helikopter til en station med heliplads (`categories = { "foxtrot" }`), og uden heliplads (ordren venter).
- Radio ID til eksisterende køretøjer efter opdatering fra 0.9.0.
- Genstart af serveren med en ventende ordre: ordren leveres efter genstart.
- Garage Creator: markøren er lille og svær at se (mindre fejl).
- Gentests af de mindre F7-rettelser (godkendt 15. december 2026 uden særskilt testrunde): standardmodeller bevares
  ved egne `Models`, `DefaultModels = false`, model uden pris (advarsel og spærret køb), extras (alle fra, ANPG
  extra 12, `standardExtras`), stamkortets udstyr, nøglebrikkens kode, advarsel ved ukendt kategori i en afdeling.
- Forkert køretøjstype på et udleveret eller besat køretøj: røres ikke, rettes ved næste indlæsning.

## F7 Køb og salg (multiplayer, senere testrunde)

- En betjent ser ikke Indkøb. En flådeansvarlig ser Indkøb, men kan ikke købe eller sælge.
- To ledere køber samtidig til samme station med én ledig plads: kun én levering, den anden ordre venter.

## F11 Nøgleskab og Garage Creator (kontrolleret 18. december 2026, én spiller)

Rettet med det samme (kritisk, `f11-noegleskab-2.md`): anden parkering i samme udlevering (`uq_history_operation`)
og NaN-position ved gem i Garage Creator (`conflict_db`). Nøgleloggen uden spam og højere parkeringstolerance er
lavet efter ejerens ønske.

Mindre, ikke rettet endnu:

- Biler kommer ikke frem på nogle pladser: pladsen gemmes med etagens højde, og hvor jorden ligger højere, skabes
  bilen inde i jorden. Forslag: mål jordhøjden pr. plads, brug etagehøjden som udgangspunkt.
- Etager i Garage Creator har låst højde. Ejeren vil styre højden frit pr. element.
- Uforståelig fejl ved for bred plads (`spaces[25].size.w: max (6.0)`). Bør være "P25 er for bred (højst 6 m)", og
  feltet bør ikke kunne trækkes bredere.
- En ny politikreds fra Garage Creator kræver en post i `Districts`. Garage Creator bør advare eller oprette den.
- ANPG extra 12 på `bfVector24_politi` (kunde-config): ikke kontrolleret i spillet, heller ikke for biler, der
  allerede har ANPG.
- Ønske: garageområdet som en lang lige bjælke i stedet for en cirkel (højden varierer).
- Nøgleskab som objekt: `m25_1_prop_m51_*` findes ikke i build 3258. Testes igen på et nyere build.
- Ikke testet: flere betjente i nøgleloggen, lågen skjult på smal skærm.
