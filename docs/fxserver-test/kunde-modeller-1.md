# Opgave til Claude Code: fire nye flådebiler i kunde-config

Kun kunde-config på testserveren (`resources/[sx]/sx-fleet/config/config.lua` eller hvor den ligger). Tag backup
før. Ret ikke produktkode, ændr ingen andre resources, merge ikke. Notér backup-sti og den endelige config-diff.

## Ændringer

Ejerens beslutning (18. december 2026):

| Model | Kategori | Bifrost | ANPG | Pace Track |
|---|---|---|---|---|
| `bfTorner22` | Bravo **og** Uniformeret færdselsvogn (`faerdsel`) | ja | ja | ja |
| `VX9Civil` | Mike Kilo (`mikekilo`) | ja | nej | ja |
| `ef4politi` | Bravo (`bravo`) | ja | nej | ja |
| `transitgruppevogn` | Reaktionspatruljen (`rp`), serie **Romeo** | ja | nej | nej |

1. **Kategorier.** Tilføj spawnnavnet i `models` på de kategorier, tabellen nævner. Fjern ingen eksisterende
   modeller. Står kategorien ikke i kunde-config, så kopiér produktets standard for den (se
   `shared/product.lua`, `fields.Categories`) og tilføj modellen.
   - `rp`: sæt `series = "Romeo"`. Eksisterende køretøjer i kategorien beholder deres vognnumre. Nye får
     "Romeo NN". Notér, hvor mange køretøjer der allerede findes i `rp`.
2. **Udstyr.** Udstyret skrives i modellens profil som fastmonteret, så det følger bilen uanset kategori. Tilføj i
   `Models` (behold eksisterende modeller som `bfVector24_politi` med `extras = { anpg = 12 }`). Navn og pris er
   foreløbige og kan rettes af ejeren:

```lua
Models = {
    -- (eksisterende modeller bevares)
    bfTorner22 = { label = "Torner 22 (politi)", price = 450000,
        equipment = { sine = { mode = "fixed", required = true }, emergency = { mode = "fixed" },
            bifrost = { mode = "fixed" }, anpg = { mode = "fixed" }, pacetrack = { mode = "fixed" },
            video = { mode = "retrofit" } } },
    VX9Civil = { label = "VX9 (civil)", price = 650000,
        equipment = { sine = { mode = "fixed", required = true }, emergency = { mode = "retrofit" },
            bifrost = { mode = "fixed" }, pacetrack = { mode = "fixed" }, video = { mode = "retrofit" } } },
    ef4politi = { label = "EF4 (politi)", price = 420000,
        equipment = { sine = { mode = "fixed", required = true }, emergency = { mode = "fixed" },
            bifrost = { mode = "fixed" }, pacetrack = { mode = "fixed" }, video = { mode = "retrofit" } } },
    transitgruppevogn = { label = "Transit gruppevogn", price = 550000,
        equipment = { sine = { mode = "fixed", required = true }, emergency = { mode = "fixed" },
            bifrost = { mode = "fixed" }, video = { mode = "retrofit" } } },
},
```

   Udstyr, der ikke står i profilen (ANPG på tre af dem, Pace Track på transitgruppevognen), kan hverken købes
   eller monteres på modellen. Materiel (kit) arves fra standardprofilen.
3. **ANPG-extra.** Har `bfTorner22` en vehicle extra til ANPG-kameraerne, så tilføj `extras = { anpg = <nr> }` på
   modellen. Kendes nummeret ikke, så kør i spillet `diagc bfTorner22` (fra `f7-3.md`) eller se modellens
   `carvariations.meta`, og notér fundet. Uden extras er alle extras slået fra ved køb.

## Kontrol

1. Genstart `sx-fleet`. Ingen advarsler om ukendt model, manglende pris eller ukendt kategori.
2. Portalen → Indkøb: de fire modeller står under de rigtige kategorier (`bfTorner22` under både Bravo og
   Uniformeret færdselsvogn) med navn og pris.
3. Køb én af hver (eller vis købsoversigten uden at bekræfte, hvis kontoen ikke rækker):
   - Udstyret i oversigten passer med tabellen. ANPG kan ikke vælges på `VX9Civil`, `ef4politi` og
     `transitgruppevogn`. Pace Track kan ikke vælges på `transitgruppevogn`.
   - `transitgruppevogn` får vognnummer "Romeo NN".
4. Bilen kommer frem på pladsen og er synlig (samme kontrol som VX9Hund). Stamkortet viser det monterede udstyr.
5. Er en model usynlig eller forkert type, så notér det (mindre fejl, ADR-0012) og fortsæt med resten.

## Rapport

Config-diff, `OK`/`FEJL`/`MINDRE` pr. kontrol, ANPG-extra-nummeret for `bfTorner22` og et skærmbillede af Indkøb.
