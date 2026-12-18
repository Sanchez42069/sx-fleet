# Opgave til Claude Code: FXServer-kontrol af F11-rettelserne (parkering, Garage Creator, nøglelog)

Byg `feature/f11-portal-rework` (0.12.0, seneste commit) og installér som sidst. Behold kunde-config og database.
Merge ikke, ret ikke produktkode, ændr ingen andre resources. Notér commit og sha256. Ingen ny migration (skema 13).
Kun kritiske fejl (start fejler, data går tabt, en nøgle sidder fast, en station kan ikke gemmes) er FEJL. Resten er
"mindre" (ADR-0012).

## Forberedelse (kun testserveren, backup før)

Sæt i kunde-config `Parking.Tolerance = 0.5` og `Parking.MaxAngle = 22` (de nye standarder; kunde-config beholder
ellers de gamle 0.3 og 15). Notér det.

## Trin

1. **Parkér to gange (kritisk fund).** Tag en nøgle, kør ud, parkér på en ledig plads, kør ud igen og parkér på en
   anden ledig plads. Forventet: begge parkeringer registreres (historik: to "parkeret"), og nøglen kan afleveres.
   Ingen `Duplicate entry … uq_history_operation` i konsollen. Gentag med Lima 12 01, hvis nøglen stadig er ude.
2. **Gem Vespucci (kritisk fund).** Åbn Garage Creator på Vespucci, flyt P07 (Bravo 12 03) en smule og gem.
   Forventet: gemt uden `conflict_db`. Bilen står, hvor den stod.
3. **Nøglelog uden spam.** Tag en nøgle og aflever den inden for 5 minutter. Forventet: ingen ny linje. Tag en nøgle
   og behold den over 5 minutter, aflever den: linjen står med Ud og Ind.
4. **Nøgle fra i går.** Hvis en nøgle blev taget før midnat og afleveres i dag: linjen står med "–" under Ud og
   tiden under Ind. Kan ikke testes uden at vente til efter midnat: notér "ikke testet".
5. **Parkeringstolerance.** Parkér lidt skævt (ca. 15–20 grader) og lidt ud over stregen. Forventet: godkendt. Helt
   skævt (over ca. 25 grader): stadig "find en ledig plads". Ejerens vurdering: for stramt, passende eller for løst?
6. **Nøgleskabet som før.** Åbn og brug skabet ved Vespucci: lågen og loggen ser ud som i sidste test.

## Rapport

`OK`, `FEJL` eller `MINDRE` pr. trin, skærmbillede af trin 2 og 3. Commit og sha256.
