// Versionsfastlåst genbrug fra sx-police (sx-fleet ADR-0002).
//
//   node tools/sync-shared.mjs --from <sti til en sx-police-checkout>   kopierer de delte pakker ind og
//                                                                       skriver packages/VENDOR.json
//   node tools/sync-shared.mjs --check                                  kontrollerer, at kopien er uændret
//
// Kopien ændres aldrig i sx-fleet. En rettelse laves i sx-police og hentes med en ny synkronisering.
// Under kørsel deler sx-fleet ingen kode med andre resources: build vendorer kopien ind i resourcen (ADR-0002).
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { listFiles, sha256 } from "./build/lib/files.mjs";

const root = fileURLToPath(new URL("..", import.meta.url));
const manifestPath = join(root, "packages/VENDOR.json");

// De delte dele. Stierne er de samme i begge repositories, så build- og testværktøjerne virker uændret.
export const SHARED = [
  "packages/bridge",
  "packages/nui-shared",
  "packages/test-kit",
  "test-server/resources/[sx-test]/tests/fivem_mock.lua",
  "test-server/resources/[sx-test]/sx-test-harness/harness/corestore_contract.lua",
];

// Delte tests, der afprøver sx-polices egne produkter (sx-bifrost og sx-anpg) og derfor kun kører i sx-police.
// sx-fleet har sine egne tilsvarende tests (tools/tests/sql, resources/sx-fleet/tests, boot_fleet.lua).
export const SKIPPED_TESTS = [
  "packages/bridge/tests/core/test_migrate.lua",
  "packages/test-kit/tests/sql/test_migrations.lua",
];

/** @param {string} base */
function collect(base) {
  const out = {};
  for (const entry of SHARED) {
    const abs = join(base, entry);
    if (!existsSync(abs)) throw new Error(`${entry} findes ikke i ${base}`);
    const files = entry.endsWith(".lua") ? [""] : listFiles(abs);
    for (const rel of files) {
      const path = rel ? `${entry}/${rel}` : entry;
      out[path] = sha256(readFileSync(join(base, path)));
    }
  }
  return Object.fromEntries(Object.entries(out).sort(([a], [b]) => (a < b ? -1 : 1)));
}

/** @param {Record<string, string>} files */
const treeSum = (files) =>
  sha256(
    Object.entries(files)
      .map(([p, h]) => `${p}\0${h}`)
      .join("\n"),
  );

function git(cwd, ...args) {
  const r = spawnSync("git", args, { cwd, encoding: "utf8" });
  if (r.status !== 0) throw new Error(`git ${args.join(" ")}: ${r.stderr.trim()}`);
  return r.stdout.trim();
}

export function check() {
  const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
  const actual = collect(root);
  const problems = [];
  for (const [path, hash] of Object.entries(manifest.files)) {
    if (!(path in actual)) problems.push(`mangler: ${path}`);
    else if (actual[path] !== hash) problems.push(`ændret: ${path}`);
  }
  for (const path of Object.keys(actual)) {
    if (!(path in manifest.files)) problems.push(`ny fil: ${path}`);
  }
  if (treeSum(manifest.files) !== manifest.treeSha256)
    problems.push("VENDOR.json: treeSha256 passer ikke");
  return { manifest, problems };
}

function sync(from) {
  const status = git(from, "status", "--porcelain");
  if (status)
    throw new Error(
      `${from} har ændringer, der ikke er committet. Synkronisér kun fra en ren checkout.`,
    );
  const commit = git(from, "rev-parse", "HEAD");
  for (const entry of SHARED) {
    rmSync(join(root, entry), { recursive: true, force: true });
    cpSync(join(from, entry), join(root, entry), { recursive: true });
  }
  const files = collect(root);
  const bridge = JSON.parse(
    readFileSync(join(root, "packages/bridge/version.json"), "utf8"),
  ).version;
  const manifest = {
    source: "Sanchez42069/sx-police",
    commit,
    commitDate: git(from, "log", "-1", "--format=%cI"),
    branch: git(from, "rev-parse", "--abbrev-ref", "HEAD"),
    bridgeVersion: bridge,
    adaptations: [],
    treeSha256: treeSum(files),
    files,
  };
  writeFileSync(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
  console.log(
    `Synkroniseret ${Object.keys(files).length} filer fra sx-police ${commit.slice(0, 7)}.`,
  );
}

if (process.argv[1] && relative(process.argv[1], fileURLToPath(import.meta.url)) === "") {
  const args = process.argv.slice(2);
  try {
    if (args[0] === "--check") {
      const { manifest, problems } = check();
      if (problems.length) {
        for (const p of problems) console.error(`FEJL ${p}`);
        console.error(
          "Den delte kode fra sx-police må ikke ændres i sx-fleet. Gendan den eller synkronisér igen.",
        );
        process.exit(1);
      }
      console.log(
        `OK   ${Object.keys(manifest.files).length} delte filer fra sx-police ${manifest.commit.slice(0, 7)} ` +
          `(bridge ${manifest.bridgeVersion}) er uændrede`,
      );
    } else if (args[0] === "--from" && args[1]) {
      sync(args[1]);
    } else {
      console.error("Brug: node tools/sync-shared.mjs --from <sx-police-checkout> | --check");
      process.exit(2);
    }
  } catch (e) {
    console.error(`FEJL ${e.message}`);
    process.exit(1);
  }
}
