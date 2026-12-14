# Ændringslog – sx-fleet

## 0.2.0 (pre-alpha) – F1 Register, stationer og garagemotor

- Migration 0002: `sx_fleet_register` (vehicleUid, stelnr., vognnr., plade, kategori, model, plads, status,
  stand) og `sx_fleet_series` (tællere). Unikke nøgler for stelnr., vognnr. og hjemmeplads.
- Kategorier og vognnummerserier (Lima, Foxtrot, Bravo, Hotel, Mike Kilo, Mike, Reaktionspatruljen, Kilo,
  Kilo Lima) i `config/config.lua`. Stelnumre SXQ + år + 10 cifre. Automatiske plader (`Register.PlateFormat`).
- `config/garage.lua`: stationer, pladser, afstande og garagemodel (dynamic, classic, permanent som
  eksperimentel bag `Experimental.Permanent`).
- Garagemotor: højst ét fysisk køretøj pr. vehicleUid, ingen efterladte entities, forsinkede entityRemoved
  rammer ikke nye køretøjer, NetID er aldrig en nøgle, uklar status giver afklaring, udleverede og besatte
  køretøjer fjernes aldrig, standen gemmes før fjernelse og genskabes uden reparation.
- Administration: `sx-fleet:vehicle` og `sx-fleet:garage` (ACE `sx-fleet.admin`), `/fleetpos`.

## 0.1.0 (pre-alpha) – F0 Fundament

- Resource-struktur med bridge fra sx-police (bridge 0.6.1, commit 0049c45) og ESX-adapter.
- Konfiguration (`config/config.lua`) med profil, organisation, integrationer, patruljekilde, adgang, opbevaring.
- Databasemigrationer med kernetabeller samt `sx_fleet_settings` og `sx_fleet_history` (kun tilføjelser).
- Dansk og engelsk.
- Statuskommando `sx-fleet:status`, adgangskommando `sx-fleet:access`, outbox-kommando `sx-fleet:outbox`.
- Adminrettighed `sx-fleet.admin` kontrolleret på serveren.
- Databasevagt: kun egne tabeller, kernens Bifrost-SQL kan ikke køres.
- Portalens skal fra simulation S14, åbnes efter serverens adgangskontrol (`/fleet`).
- Rettet: mørkt tema gjorde spillet mørkt efter lukning (temaet sidder nu på vinduet, ikke på `<html>`).
