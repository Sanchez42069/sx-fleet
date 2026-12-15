# ADR-0013: Økonomi – konti, posteringer og serverens økonomi

- **Status:** Accepteret (projektejeren, 15. december 2026)
- **Dato:** 2026-12-15
- **Relaterede:** ADR-0012

## Beslutning
1. **Konti.** Én konto pr. politikreds (`district:<kreds>`, navnet fra stationerne) og, når stationsbudgetter
   er slået til, én pr. station (`station:<id>`). Kontoerne oprettes automatisk, også når Garage Creator opretter
   en station. Konti slettes aldrig.
2. **Kilde.** Kredsens konto er intern (`fleet`) eller en ESX society-konto (`esx`). Stationernes konti er altid
   interne. Med `esx` er saldoen de rigtige penge, og Fleet bruger kun esx_addonaccounts eget API. To kredse kan
   ikke dele én society-konto. Svarer serverens økonomi ikke, flyttes ingen penge, og Fleet skifter aldrig til
   intern økonomi.
3. **Posteringer.** Hver handling har et operations-id. (operation, konto) er unik, og posteringer ændres og
   slettes aldrig. Alle ændringer kører i én kø, og databasen skrives i én transaktion pr. handling.
4. **Højst én konto i serverens økonomi pr. handling.** Før serverens økonomi kaldes, registreres en betaling som
   `pending`. Udfaldet kontrolleres ved at læse saldoen før og efter. Ukendt udfald (eller en genstart midt i)
   giver `unknown`: intet gentages eller tilbagebetales automatisk, kontoens eksterne ændringer bogføres ikke, og
   en administrator afstemmer betalingen (gennemført: bogføres; ikke gennemført: intet bogføres).
5. **Eksterne ændringer** (fx chefmenuen) bogføres som `external` uden årsag og afsender.
6. **Rettigheder** er handlinger (`economy.view`, `.transfer`, `.adjust`, `.reconcile`, `.settings`), som kunden
   kan ændre.
7. **F7.** Reservationer (`reserved` → betalt eller frigivet), betalende konto (stationen med stationsbudgetter,
   ellers kredsen) og `sx_fleet_register.funding_account`. Salg indtægtsføres som udgangspunkt på den konto.
