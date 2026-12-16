# ADR-0015: Organisation, adgang og stationsoversigt (F11)

Status: godkendt 16. december 2026 (prototype og ejerens oplæg "Organisationsstruktur og stationsoversigt").

## Beslutning

- **Rolle og område er adskilt.** Rollen (ESX-job og grad i `Access.roles`) afgør, hvad en person må. Tilknytningen
  afgør, hvor: hele organisationen, en politikreds eller en politistation.
- **Roller:** Rigspolitichef (`chief`, hele organisationen), Politidirektør (`management`, egen kreds), Flådeansvarlig
  (`fleet_manager`, egen station), Betjent (ingen portal) og Administrator (ACE `sx-fleet.admin`, alt og teknik).
  Organisatorisk ledelse giver ikke administratorrettigheder. Rollernes navne og områder står i `Org.Scopes` og
  `Org.Labels`.
- **Model:** `Org.Model = "org"` (standard) eller `"global"` (alle med en portalrolle ser alt).
- **Tilknytningen** gemmes på karakteren (char_id) i `sx_fleet_org_members` (migration 0013) og sættes af
  administratoren i portalen. Intet personale- eller HR-system.
- **Håndhævelse på serveren:** køretøjsregister, stamkortets handlinger (salg, flytning, nøgle), indkøb (visning, køb
  og annullering), økonomi (konti, transaktioner, overførsler), stationer og historik filtreres efter området.
  Kredskonti kan kun bruges til overførsler af den, der dækker hele kredsen. En flådeansvarlig ser kredsens konto,
  der betaler for stationen, men kan ikke flytte penge.
- **Organisationsvælgeren** i portalen indsnævrer kun visningen inden for det, serveren allerede har givet.
- **Stationsoversigten** bygger på S14. Pladskortet tegnes ud fra Garage Creators felter (koordinater, retning,
  størrelse, etage), så serverejeren ikke tegner garagen to gange.
- **Pladsstatus:** optaget (en flådebil står der), blokeret (noget andet står på pladsen, så bilen ikke kan
  indlæses, eller bilen er uafklaret) og ledig. Fleet har ingen faste pladser: pladser til køretøjer på patrulje og
  andre steder regnes som reserverede i tallene, ikke som bestemte pladser.
- **Kapacitet:** pr. køretøjstype: kompatible pladser minus blokerede, tilknyttede og bestilte køretøjer, højst de
  ledige nøglekroge. Helikopter-, båd- og flypladser skal nævne kategorien udtrykkeligt (samme regel som levering).
- Værksted og materiel forbliver skjult, mens de er på pause.

## Konsekvenser

- Efter opdatering ser eksisterende ledelse og flådeansvarlige intet, før de tilknyttes (eller modellen sættes til
  global). Det står i installationsvejledningen og i testopgaven.
- SX-produkterne virker fortsat selvstændigt. Organisationen findes kun i Fleet.
