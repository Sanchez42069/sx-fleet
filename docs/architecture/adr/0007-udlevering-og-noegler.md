# ADR-0007: Udlevering, aflevering, overdragelse og virtuelle nøgler (F2)

- **Status:** Accepteret (projektejeren, 14. december 2026, med ændringen i punkt 2)
- **Dato:** 2026-12-14
- **Beslutningstager:** Projektejer
- **Relaterede:** spec v1.0 afsnit 4 (Udlevering, Nøgler), ADR-0002 (databasevagt), ADR-0005 (integrationer)

## Beslutning
1. **Udlevering** (`sx_fleet_issues`): én aktiv udlevering pr. køretøj og pr. betjent, håndhævet af unikke nøgler
   på genererede kolonner (varig beskyttelse ud over idempotensvinduet). Rækken gemmer betjent, navn, tidspunkt,
   kilometertal og brændstof ved start og slut.
2. **Ingen overdragelse** (projektejerens beslutning 14. december 2026). F2 dækker kun den grundlæggende
   arbejdsgang: tag en ledig bil ud, lås, kør, parkér og aflever. Skal en anden spiller have adgang, kommer det
   senere som en særskilt, enkel funktion (`Giv nøgler til spiller`, fx som target-handling), der kun giver en
   nøgle og ikke flytter udleveringen eller ansvaret. Kolonnerne `chain_id`, `previous_issue_id` og tilstanden
   `transferred` står i tabellen, men bruges ikke.
3. **Aflevering** sker ved stationens terminal, når køretøjet står inden for `Issue.ReturnDistance` af stationen og
   er tomt. Kilometertal, stand og historik gemmes i én transaktion, og senest gyldige position nulstilles (et
   parkeret køretøj står på sin plads). Køretøjet fjernes efter plan og indlæses igen
   på sin plads af garagemotoren. En administrator kan afslutte en udlevering uden køretøjet
   (`sx-fleet:vehicle end`).
4. **Virtuelle nøgler** (`sx_fleet_access_grants`) er knyttet til `vehicle_uid`. Typer: `issue` (følger
   udleveringen og tilbagekaldes med den), `mechanic` og `tow` (særskilte, udløber efter `Keys.TempAccessMinutes`,
   logget i historik og revisionsspor, også ved brug), `admin` (ACE `sx-fleet.admin`). Nøgler tilbagekaldes,
   aldrig slettes.
5. **Patruljeadgang**: patruljens øvrige medlemmer må bruge og aflevere patruljens udleverede køretøj
   (`Keys.PatrolAccess`, standard til). Patruljen læses med sx-bifrosts eksisterende export
   `GetUnitForPlayer` (kun læsning, ingen ændring af sx-bifrost). omik_polititablet får adapter i F13.
6. **Lås** er hele køretøjets dørlås (GTA), styret af serveren ud fra Fleet-adgangen. Parkerede køretøjer er låst.
   Ved udlevering låses køretøjet op. En fører uden Fleet-adgang (fx i en ulåst bil) registreres ikke som tyv og
   fjernes ikke fra bilen. Fleet registrerer intet om ham.
7. **Kilometertæller** (grundlæggende, F3 udvider): kun mens udleveret og med en fører, kun skridt med mulig
   hastighed (højst 90 m/s). Teleport og administrativ flytning tæller ikke. Gemmes hvert minut og ved
   aflevering sammen med senest gyldige position.
8. **Genskabelse**: et udleveret køretøj uden entity efter en servergenstart genskabes én gang på senest gyldige
   position, når en spiller er i nærheden, og er låst. Forsvinder et udleveret køretøj under brug, oprettes intet
   nyt automatisk: det kræver afklaring (`sx-fleet:vehicle clarify`).

## Verifikation
`tools/tests/build/boot_fleet.lua` (TestFleetIssue, fem spillere), `tools/db/fleet_db_test.lua` (MariaDB 10.11,
11.4, MySQL 8.4) og FXServer-kontrollen med mindst to spillere.
