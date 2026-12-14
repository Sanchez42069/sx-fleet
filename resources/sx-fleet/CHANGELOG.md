# Ændringslog – sx-fleet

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
