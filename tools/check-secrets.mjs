// Søger efter hemmeligheder i alle versionerede filer (fase 0.7).
// Kundedata, licensnøgler, databaseadgangskoder og tokens må ikke være i repositoryet.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { findSecrets } from "./lib/secrets.mjs";

const root = fileURLToPath(new URL("..", import.meta.url));
const tracked = execFileSync("git", ["ls-files", "-z"], { cwd: root, encoding: "utf8" })
  .split("\0")
  .filter(Boolean);

const files = tracked.map((path) => ({ path, data: readFileSync(join(root, path)) }));
const found = findSecrets(files);
if (found.length) {
  console.error("Mulige hemmeligheder i repositoryet:");
  for (const f of found) console.error(`  ${f}`);
  process.exit(1);
}
console.log(`OK   ingen hemmeligheder i ${files.length} versionerede filer`);
