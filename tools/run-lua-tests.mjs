// Finder rene Lua-tests (test_*.lua i en tests/-mappe) og kører dem med LuaUnit (ADR-0029).
// Lua-fortolkeren vælges med miljøvariablen LUA, ellers den første af lua5.4, lua54 og lua.
import { spawnSync } from "node:child_process";
import { readdirSync } from "node:fs";
import { join, relative, sep } from "node:path";
import { fileURLToPath } from "node:url";
import { SKIPPED_TESTS } from "./sync-shared.mjs";

const root = fileURLToPath(new URL("..", import.meta.url));
const searchRoots = ["packages", "resources", "tools", "test-server"];
const skipDirs = new Set(["node_modules", "vendor", "reference"]);
// Genereret bridge-kode i resources (ADR-0002). Kilden i packages/bridge testes.
const isGeneratedBridge = (path) =>
  /^resources\/[^/]+\/bridge$/.test(relative(root, path).split(sep).join("/"));

function findTests(dir, insideTests = false, found = []) {
  let entries;
  try {
    entries = readdirSync(dir, { withFileTypes: true });
  } catch {
    return found;
  }
  for (const entry of entries) {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) {
      if (!skipDirs.has(entry.name) && !isGeneratedBridge(path)) {
        findTests(path, insideTests || entry.name === "tests", found);
      }
    } else if (insideTests && /^test_.+\.lua$/.test(entry.name)) {
      const rel = relative(root, path).split(sep).join("/");
      if (!SKIPPED_TESTS.includes(rel)) found.push(rel);
    }
  }
  return found;
}

function findLua() {
  const candidates = process.env.LUA ? [process.env.LUA] : ["lua5.4", "lua54", "lua"];
  for (const cmd of candidates) {
    const probe = spawnSync(cmd, ["-v"], { encoding: "utf8" });
    if (!probe.error) return cmd;
  }
  return null;
}

const tests = searchRoots.flatMap((dir) => findTests(join(root, dir))).sort();
if (tests.length === 0) {
  console.error("Ingen Lua-tests fundet (test_*.lua i en tests/-mappe).");
  process.exit(1);
}

const lua = findLua();
if (!lua) {
  console.error(
    "Ingen Lua-fortolker fundet. Installér Lua 5.4 (fx `lua5.4`) eller sæt miljøvariablen LUA.",
  );
  process.exit(1);
}

console.log(`Kører ${tests.length} Lua-testfil(er) med ${lua}:`);
for (const test of tests) console.log(`  ${test}`);

const result = spawnSync(lua, ["packages/test-kit/run.lua", root, ...tests], {
  cwd: root,
  stdio: "inherit",
});
process.exit(result.status ?? 1);
