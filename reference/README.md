# Låste udviklingsreferencer

Mapperne her er låste referencer for udviklingen af SX Fleet Management. De ændres aldrig. `npm run check:reference`
kontrollerer dem mod `SHA256SUMS` i hver mappe, og build afviser en kundepakke, der indeholder dem.

| Mappe | Indhold | Status |
|---|---|---|
| `simulation-s14/` | Den endelige browsersimulation S14 (én HTML-fil, kører uden server) | Godkendt 14. december 2026 som visuel og funktionel reference |
| `specifikation-v1.0/` | Produktspecifikation v1.0, teknisk arkitektur og udviklingsplan F0–F14, beslutningslog S0–S13 og godkendelsen af 14. december 2026 | Godkendt 14. december 2026 |

Den levende dokumentation (ADR'er, API, installation, faseplan) ligger i `docs/`. Ved uoverensstemmelse går en nyere
ADR forud for referencen, og ADR'en skal nævne afvigelsen.
