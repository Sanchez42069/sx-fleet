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

## F6 Økonomi (én spiller, samles til en senere testrunde)

- Portalen: Økonomi vises for flådeansvarlig, ledelse og administrator, ikke for en betjent.
- Indbetal, tildel budget, overfør og tilbagefør. Ingen konto går i minus. Historikken med søgning og filtre.
- `Economy.Source = "esx"` med esx_addonaccount: saldoen svarer til `society_police`. Penge brugt i chefmenuen
  vises som ekstern saldoændring. Stop esx_addonaccount: "Ikke tilgængelig", intet bogføres.
- Indstillinger i portalen: stationsbudgetter til og fra, kilde for kredsen. Gælder efter genstart.
