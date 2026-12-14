# Tredjepartskomponenter

| Komponent | Version | Licens | Kilde | Placering | Distribueres til kunder |
|---|---|---|---|---|---|
| LuaUnit | 3.5 (tag `LUAUNIT_V3_5`) | BSD | https://github.com/bluebird75/luaunit | `packages/test-kit/vendor/luaunit.lua` (uændret) | Nej – kun tests |

Udviklingsafhængigheder via npm (ESLint, Prettier og deres afhængigheder) står i `package-lock.json`. De installeres kun hos udviklere og distribueres ikke.

Når en tredjepartskomponent tilføjes, registreres den her med navn, version, licens, kilde og om den distribueres til kunder.

Regel (ADR-0008): kode fra LGPL-licenserede biblioteker (fx ox_lib) kopieres **ikke** ind i escrow-beskyttede filer.
