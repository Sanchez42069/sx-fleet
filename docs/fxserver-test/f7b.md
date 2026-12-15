# Opgave til Claude Code: FXServer-kontrol af F7b Samlet bestilling (én spiller)

Byg `feature/f7b-samlet-bestilling` (0.11.0) og installér som sidst. Behold kunde-config og database fra F7.
Merge ikke, ret ikke produktkode, ændr ingen andre resources. Notér commit og sha256. Kun kritiske fejl (start
fejler, data går tabt, penge eller køretøjer registreres forkert eller to gange, et køretøj spawner oven i et
andet) er FEJL. Resten er "mindre" (ADR-0012).

## Forberedelse (kun testserveren)

- `Purchase = { DeliveryMinutes = 1 }` i kunde-config.
- Har kunde-config sin egen `Equipment`, så tilføj `requires = { "bifrost" }` på `anpg`.
- Kontrollér, at migration 12 kører ved start ("Databasen er opdateret (version 12)").
- Notér saldo og reserveret på den kredskonto, der betaler for Vestby (Økonomi → Konti).

## Trin

1. **Bestilling med flere linjer.** I Indkøb: læg 3 × en patruljevogn til Vestby i bestillingen, derefter 2 × en
   færdselsvogn med ANPG til Vestby, og 1 køretøj til en anden station. Forventet: tre linjer til højre, antal
   køretøjer og beløb stemmer, og vognnumrene er fortløbende pr. kreds (vejledende).
2. **ANPG kræver Bifrost.** Når ANPG vælges, vælges Bifrost med og kan ikke fravælges. Hvis Bifrost er standard i
   kategorien, er det inkluderet og lægges ikke til prisen.
3. **Ret og fjern.** Ret linje 1 (fx antal 3 → 4), og fjern linje 3. Forventet: linjerne og summen opdateres.
4. **For lidt penge.** Gør bestillingen større end det disponible beløb (fx antal 50). Forventet: Bestil er spærret
   med en besked. Ret tilbage.
5. **Bekræft.** Bestil. Forventet: reserveret på kontoen stiger med hele beløbet, saldoen er uændret, og
   Bestillinger viser én bestilling med alle køretøjer. Konsollen: "Indkøb: bestilling … – N køretøjer …".
6. **Genstart under klargøringen.** Genstart serveren inden for minuttet. Forventet: bestillingen og de enkelte
   køretøjer står der stadig, og de leveres efter klargøringstiden.
7. **Levering hver for sig.** Køretøjerne leveres ét ad gangen, så længe der er en ledig plads og krog. Resten står
   som "venter på plads eller krog". Hvert leveret køretøj betales for sig (Transaktioner), og reservationen falder
   tilsvarende. Ingen køretøjer oven i hinanden.
8. **Annullér resten.** Mens nogle venter: Annullér resten. Forventet: kun de ventende annulleres, og kun deres
   reservation frigives. De leverede køretøjer, nøgler og betalinger er uændrede.
9. **Montering (kun hvis Udstyr er slået til).** Afmontér Bifrost på en bil med ANPG: afvist. Montér ANPG på en
   bil uden Bifrost: afvist.
10. **ESX-konto (hvis betalingskilden er ESX-society).** Gentag en lille bestilling (2 køretøjer). Hver levering
    trækker beløbet fra society for sig. Ingen dobbelte træk.

## Rapport

`OK`, `FEJL` eller `MINDRE` pr. trin med saldo og reserveret før og efter trin 5, 7 og 8. Commit og sha256.
