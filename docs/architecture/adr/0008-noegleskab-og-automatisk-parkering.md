# ADR-0008: Nøgleskab og automatisk parkering erstatter terminalen for betjente

- **Status:** Accepteret (projektejeren, 14. december 2026). Implementeret i F5b (0.7.0).
- **Dato:** 2026-12-14
- **Relaterede:** ADR-0007, `reference/beslutning-noegleskab-2026-12-14/beslutning.md`

## Beslutning
1. Betjente bruger et interaktivt nøgleskab på stationen (tag og aflever nøgle). At tage en nøgle udleverer det
   eksisterende køretøj. Der oprettes ingen ny bil.
2. Parkering registreres automatisk, når bilen står stille og forladt på en ledig Fleet-plads i en fast tid (ikke
   når man kører igennem). Pladsen bliver bilens aktuelle plads (`station`/`space` i registret flyttes, med
   historik). Bilen bliver stående.
3. Udleveringen afsluttes, når nøglen afleveres. Køretøjet er ledigt, når det er parkeret, nøglen afleveret og det
   ellers er driftsklart. En nøgle kan afleveres, også hvis bilen ikke er brugt (står den stadig på sin plads).
4. Flådeansvarlig og administrator kan tilbagekalde en glemt nøgle.
5. Overdragelse findes ikke. "Giv nøgler til spiller" kommer senere som target-handling.
6. Portal, værksted og bjærgning bevares. Terminalens administrative handlinger flyttes til portalen eller bliver
   i værkstedsvisningen.

## Konsekvenser for den eksisterende kode
- Garagemotoren må ikke længere fjerne og genskabe en bil ved aflevering: bilen bliver stående efter parkering.
- `sx_fleet_register.station/space` bliver bilens aktuelle plads. Hjemmepladsens unikke nøgle gælder fortsat (én bil
  pr. plads).
- Nye tilstande: udleveret og parkeret (nøgle ikke afleveret) adskilles fra udleveret og i brug.

## Implementering (F5b, 0.7.0)
- Skabet følger simulation S15 (`reference/simulation-s15/`): krog, nøgle og skilt. Kun ledige biler hænger.
  Ingen lys, navne eller årsager. Tryk på en nøgle tager den. Tryk på en tom krog med nøglen i hånden sætter den
  dér. Nøgler kan trækkes mellem kroge (byt). Hover viser model, nummerplade og plads.
- Migration 0007: `car_state` (`space`, `workshop`, `away`) og nøglens krog (`cab_station`, `cab_hook`). Navnene
  undgår `key_`, som den låste SQL-parser læser som et indeks.
- Bilen bliver stående, hvor den er (`car_state` ≠ `space`). Garagemotoren genskaber den på seneste position og
  fjerner den aldrig.
- Parkering i et værkstedsområde er indlevering. Bjærgning lægger bilen i stationens første værkstedsområde.
- Nøglelyden er genereret. Lyden fra Epidemic Sound bruges først, når licensen er afklaret.
