# F5b – Nøgleskab og automatisk aflevering (kort fasebeskrivelse)

Mål: den daglige brug er "tag en nøgle, kør, parkér, hæng nøglen på plads". Grundlag: ADR-0008, ADR-0009 og
simulation S15 (`reference/simulation-s15/`).

**Nøgleskabet** (erstatter udleveringsterminalen helt)
- ox_target på skabet. Skabene står pr. station i `garage.lua` (`cabinets = { { x, y, z, hooks = 20 } }`).
- Som S15: skilt, krog og nøgle. Kun nøgler til biler, der er til rådighed, hænger på krogen. Ellers er krogen tom.
  Ingen lys, navne eller årsager.
- Tryk på en nøgle = tag bilen. Tryk på en tom krog med en nøgle i hånden = hæng den der. Træk en nøgle til en
  anden krog = flyt den. Hold musen over en nøgle = bilmodel, nummerplade, parkeringsplads.
- Nøglelyd ved tag, aflever og flyt (genereret lyd, indtil licensen til Epidemic-lyden er afklaret).
- Nøglen hører til det skab, den hænges i (station og krog gemmes).

**Automatisk parkering**
- En udleveret bil, der står stille og er forladt i 5 sekunder på en ledig Fleet-plads, er parkeret. Pladsen bliver
  bilens plads, også på en anden station. Stand, brændstof og kilometer gemmes. Intet repareres eller optankes.
- At køre gennem en plads registrerer intet.
- Parkeret og forladt i et værkstedsområde = indleveret til værkstedet (arbejdsordre som i F4).
- Bilen er til rådighed, når den står på en plads eller er frigivet på værkstedet, nøglen hænger i skabet, og den
  ellers er driftsklar. Holder bilen ude i byen, er nøglen ikke synlig, før bilen er bjærget hjem.

**Parkeringsfelter (ADR-0011, tilføjet 14. december 2026)**
- Hver plads er et roteret rektangel: `coords = { x, y, z, h }`, `size = { w, l }` (standard 2,8 × 5,6 m) og
  `heightTolerance` (standard 1,5 m). Pladser uden `size` bruger standarden, så kundens config virker.
- Modellens grundflade måles af bilens netværksejer (`GetModelDimensions`) og sendes med standmålingerne. Indtil
  da regnes med 2,0 × 5,0 m.
- Pladser er ikke tildelt bestemte biler. Alle kompatible, ledige pladser på stationen kan bruges (`categories`).
- Præciseret 15. december 2026: pladsen tilhører stationen, og en bil har kun en aktuel plads, når den er
  parkeret der. Biler bytter aldrig plads, og en bil på værksted reserverer ingen plads (gennemført i F5c).
- Parkeret, når: alle fire hjørner af modellens grundflade ligger i feltet (`Parking.Tolerance`, standard 0,3 m),
  retningen afviger højst `Parking.MaxAngle` (standard 15°) fra feltet, forlæns eller baglæns, højden er inden for
  feltets tolerance, bilen holder stille og er forladt i `Parking.Seconds`, og pladsen er ledig og ikke reserveret.
- Står bilen stille og forladt i et felt uden at opfylde kravene, får føreren beskeden "Ret parkeringen".
- Bilens faktiske position og rotation, pladsen og standen gemmes. Bilen flyttes eller rettes aldrig op.
- Den gamle plads frigives, når bilen forlader den.
- Sekundære funktioner står ikke i vejen: uden værkstedsområder vises ingen værkstedshandlinger, og Udstyr er
  slået fra som standard.

**Ved bilen (ox_target, altid)**
- "Meld fejl": "Kan køre" eller "Kan ikke køre" (spærrer). Udstyr som knapper, hvis modulet Udstyr er slået til.
- Mekaniker og flådeansvarlig: "Bjærg til værksted" på en flådebil hvor som helst.

**Værksted (ox_target i værkstedsområdet)**
- F4's reparation, frigivelse, ryd fejl og service udført flyttes hertil (sammen med F5's udstyr).

**Portalen**
- Stamkortet: "Tilbagekald nøgle" for flådeansvarlig og administrator (glemt nøgle, spiller logget af).

**Fjernes**
- Udleveringsterminalen (NUI, kommandoer og punkter i `garage.lua`). Midlertidige nøgler til mekaniker og
  bjærgning (F4) udgår. Mekanikeren arbejder via target og har ikke brug for at køre bilen.

**Database:** migration 0007: `car_state` (plads, værksted, ude), `cab_station` og `cab_hook` i registret.
