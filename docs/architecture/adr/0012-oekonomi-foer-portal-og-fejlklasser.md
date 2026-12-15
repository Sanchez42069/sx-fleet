# ADR-0012: Økonomi som F6, køb og salg som F7, og to klasser af fejl

- **Status:** Accepteret (projektejeren, 15. december 2026)
- **Dato:** 2026-12-15
- **Relaterede:** ADR-0010, ADR-0011

## Baggrund
F5c (Garage Creator) er godkendt. Projektejeren vil holde fremdriften og prioritere administrationsportalen og de
funktioner, der gør Fleet til et egentligt flådestyringssystem.

## Beslutning
1. **F6 Økonomi.** Politiets budgetter, konti på politikreds- og stationsniveau, tildeling og overførsel,
   integration med serverens økonomi (ESX society) hvor det er relevant, transaktionshistorik og økonomisiden i
   portalen. Fundamentet for køb og salg i F7 (reservation, betalende konto, idempotente posteringer) lægges her.
   Siden laves først som visuel og funktionel prototype til gennemgang.
2. **F7 Køb og salg af køretøjer** (tidligere F8 Indkøb). Øvrige portalsider designes side for side undervejs.
3. **To klasser af fejl.**
   - *Kritisk:* forhindrer kerneloopet eller systemets grundlæggende funktion (nøgleskab, udlevering og
     aflevering, lås, parkering, placering og stand, Garage Creator, data der går tabt). Rettes med det samme og
     kontrolleres på FXServer.
   - *Mindre:* alt andet. Rettes løbende, registreres i `docs/fxserver-test/aabne.md` og testes i en samlet runde
     senere. Ingen separat testrunde for hver mindre rettelse.
4. Værksted, materiel og avancerede udstyrsfunktioner forbliver på pause.
