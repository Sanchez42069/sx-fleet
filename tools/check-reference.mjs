// Kontrollerer, at de låste referencer (simulation S14 og specifikation v1.0) er uændrede.
// Hver mappe i reference/ med en SHA256SUMS kontrolleres.
import { existsSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { verifyDirectory } from "./lib/sha256sums.mjs";

const root = fileURLToPath(new URL("../reference/", import.meta.url));
const versions = readdirSync(root).filter((name) => existsSync(`${root}${name}/SHA256SUMS`));
if (versions.length === 0) {
  console.error("Ingen låste referencer fundet i reference/.");
  process.exit(1);
}
let failed = false;

for (const version of versions) {
  for (const { file, ok, actual } of verifyDirectory(`${root}${version}/`)) {
    console.log(`${ok ? "OK  " : "FEJL"} reference/${version}/${file}${ok ? "" : ` (${actual})`}`);
    if (!ok) failed = true;
  }
}

if (failed) {
  console.error("En låst reference er ændret. Gendan filen fra git.");
  process.exit(1);
}
