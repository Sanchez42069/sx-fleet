# Åbne testopgaver på FXServer

Samles til en senere testrunde. **Blokerer ikke udviklingen** (projektejerens beslutning 14. december 2026). Alle
punkter er dækket af automatiske tests i FiveM-simulatoren.

## Kræver flere spillere (F2)

Se `f2.md`, afsnittet "Fremtidige testopgaver": afslag ved terminalen, bil allerede udleveret, lås uden nøgle,
uvedkommende fører, patruljeadgang, mekaniker- og bjærgningsadgang, andre nøgler bevares.

## Ikke verificeret på FXServer

| Fase | Punkt | Kontrol |
|---|---|---|
| F3 | Ruder og døre, som modellen ikke har, tælles ikke som skader | En uskadt bil går fra `damaged` til `intact` ved næste måling, når nogen står ved den. Ikke set i F4-kontrollen (Bravo 03 blev indleveret først) |
| F3 | Brændstofadapter med et rigtigt brændstofscript | Kræver ox_fuel eller LegacyFuel på serveren |
| F4 | Reparation fjerner buler visuelt (`SetVehicleFixed`) | Ruder og dæk er bekræftet hele. Buler ikke observeret |
| F4 | Bjærgning af egen udleveret bil (én spiller, efter rettelsen) | Udlever, kør væk, "Bjærg til værksted" ved terminalen |
| F4 | Bjærgning med en mekaniker uden admin | Kræver en spiller mere |
| F4 | Frigivelse i Realistisk afvises for mekaniker | Kræver `Profile = "realistic"` og en mekaniker uden admin |
