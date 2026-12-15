# F5c – Garage Creator (kort fasebeskrivelse)

Mål: serverejeren opretter stationer, parkeringsfelter og nøgleskabe i spillet uden koordinater eller
konfigurationsfiler. Fremrykket fra F12 (ADR-0010, ADR-0011). Vi bruger selv værktøjet til testserveren resten af
udviklingen. Først en visuel prototype til godkendelse.

**Prototype:** godkendt af projektejeren 14. december 2026 (version 2, in-game visning): frit kamera over
pladsen, gennemsigtige zoner i verden (felter, garageområde, værksted), gennemsigtig prøvebil i hvert felt,
gizmo til flytning og rotation, menu i siden og test af parkering med en prøvebil. Første version (set oppefra)
blev afvist: værktøjet skal vise zonerne i spillet.

**Åbning:** `/fleet` → Stationer → "Rediger i spillet", eller kommandoen `/garagecreator`. Kun ACE `sx-fleet.admin`.

**Editoren** (map editor-stil: frit kamera, objekter ses i verden, panel i siden)
- Politikredse og stationer: opret, omdøb, slet (kun uden køretøjer).
- Garageområde: polygon eller rektangel, der viser stationens grænse (bruges til indlæsning og oversigt).
- Parkeringsfelt: rektangel med gennemsigtig prøvebil (valgfri model). Position, rotation, højde, bredde, længde
  og højdetolerance. Pile, mus og hjul. Fastgør til jorden.
- Kopiér plads, opret række (antal og afstand), automatisk nummerering (præfiks og start, fx P01–P12), rediger og
  slet. Valgfri køretøjskategorier pr. plads.
- Nøgleskab (antal kroge), administrationscomputer, værkstedsområde og bjærgningspunkt.
- Etager: felter med forskellig højde vises pr. etage. Underjordiske garager og parkeringshuse understøttes.
- Test før gemning: prøvebilen placeres og parkeringskontrollen vises (grøn/rød pr. hjørne og retning).
- Fortryd, gentag og annullér. Gem gælder med det samme uden genstart.
- Import og eksport af en station som JSON.

**Regler**
- Prøvebiler er lokale entities (ikke netværk, ikke flådekøretøjer).
- Køretøjer og historik går aldrig tabt. En optaget plads kan flyttes, men ikke slettes.
- Serveren validerer alt (rettighed, dubletter, størrelser) og gemmer i Fleets egne tabeller.
- `config/garage.lua` virker fortsat og kan importeres én gang.

**Database:** `sx_fleet_station_setups` (migration 0008): én række pr. station med stationen som JSON, samme felter
som i `config/garage.lua`. Stationen sendes til serveren i dele (net-payloads er højst 8 KB).
