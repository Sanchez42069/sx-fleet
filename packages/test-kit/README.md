# packages/test-kit

Rene Lua-tests (uden FiveM) og senere mocks af natives og bridge. Kun udviklingsværktøj (ADR-0029). Pakkes aldrig med i resources.

| Sti | Indhold |
|---|---|
| `run.lua` | Testkører. Startes af `npm run test:lua` |
| `vendor/luaunit.lua` | LuaUnit 3.5 (BSD), uændret. Licens: `vendor/LICENSE-luaunit.txt` |
| `sql.lua` | Lille parser til statiske tests af SQL-migrationerne |
| `tests/toolchain/` | Røgtest, der viser at værktøjskæden virker |
| `tests/sql/` | Statiske tests af alle produkters migrationer (ADR-0037) |

## Skriv en test

Læg filen som `tests/<emne>/test_<navn>.lua` (i en pakke eller resource) og returnér testklasserne:

```lua
local lu = require("luaunit")
local Modul = require("packages.bridge.shared.modul")

local TestModul = {}

function TestModul.testNoget()
    lu.assertEquals(Modul.noget(1), 2)
end

return { TestModul = TestModul }
```

Moduler hentes med sti fra repository-roden (`/` erstattes af `.`). Testklassernes navne skal starte med `Test`, og testfunktionerne med `test`.
