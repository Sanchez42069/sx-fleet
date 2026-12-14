# Produktbeslutning: nøgleskab og automatisk aflevering (14. december 2026)

Godkendt af projektejeren 14. december 2026. Ændrer specifikation v1.0 afsnit 4 (Udlevering, Nøgler) og afsnit 7
(Udleveringsterminal) for betjentenes daglige brug. Administrationsportalen og værkstedsfunktionerne bevares.

## Nøgleskab

- Et fysisk, interaktivt nøgleskab på politistationen erstatter den almindelige udleveringsterminal for betjente.
- Betjenten åbner nøgleskabet og vælger en ledig nøgle. Nøglerne er de faktiske køretøjer i stationens flåde og
  viser vognnummer, model og tilgængelighed. Udleverede køretøjers nøgler er ikke tilgængelige.
- Når en nøgle tages, registreres køretøjet som udleveret. Betjenten går ud til den eksisterende fysiske bil.
  Der oprettes ingen ny bil.
- Nøgler kan både tages og afleveres manuelt i nøgleskabet, også hvis bilen ikke er brugt.

## Automatisk parkering

- Parkeres bilen korrekt på en ledig Fleet-plads, holder stille og er forladt, gemmes placering og tilstand
  automatisk. At køre gennem en plads registrerer intet.
- Pladsen behøver ikke være bilens oprindelige. Den nye plads gemmes som bilens aktuelle plads.
- Skader, brændstof, kilometer, udstyr og øvrig tilstand bevares. Intet repareres eller optankes. Bilen bliver
  fysisk stående.

## To separate handlinger

- Automatisk parkering af bilen og aflevering af nøglen er to separate handlinger. Betjenten beholder nøglen, til
  den afleveres i nøgleskabet.
- Køretøjet bliver først tilgængeligt for en ny betjent, når bilen er parkeret på en Fleet-plads, nøglen er
  afleveret, og bilen ellers er driftsklar.
- Den flådeansvarlige kan tilbagekalde en glemt nøgle (fx når en spiller er logget af).

## Nøgledeling

Senere: en enkel target-handling "Giv nøgler til spiller". Intet overdragelsessystem.

## Planlægning

Implementeres som F5b efter F5 (katalog og udstyr) og før F6 (økonomi). Blokerer ikke F5.
