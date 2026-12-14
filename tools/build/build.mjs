#!/usr/bin/env node
// Build-system for sx-police (ADR-0038).
//
//   node tools/build/build.mjs                 alle produkter til dist/
//   node tools/build/build.mjs sx-fleet        ét produkt
//   node tools/build/build.mjs --out /tmp/x    andet output
//   node tools/build/build.mjs --no-zip        kun resource-mapper
//
// Build læser kun fra kildetræet og skriver kun til output-mappen.
import { readdirSync } from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { BuildError, buildProduct } from "./lib/build.mjs";
import { exists } from "./lib/files.mjs";

const root = fileURLToPath(new URL("../..", import.meta.url));

const args = process.argv.slice(2);
let outDir = join(root, "dist");
let zip = true;
const requested = [];
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--out") outDir = resolve(args[++i]);
  else if (args[i] === "--no-zip") zip = false;
  else if (args[i].startsWith("--")) {
    console.error(`Ukendt flag: ${args[i]}`);
    process.exit(2);
  } else requested.push(args[i]);
}

const available = readdirSync(join(root, "resources"), { withFileTypes: true })
  .filter((d) => d.isDirectory() && exists(join(root, "resources", d.name, "build.json")))
  .map((d) => d.name)
  .sort();
const products = requested.length ? requested : available;
for (const p of products) {
  if (!available.includes(p)) {
    console.error(`Ukendt produkt: ${p}. Kendte: ${available.join(", ")}`);
    process.exit(2);
  }
}

let failed = false;
for (const product of products) {
  try {
    const r = buildProduct({ root, product, outDir, zip });
    if (r.status === "skipped") {
      console.log(`SPRUNGET OVER  ${product}: ${r.reason}`);
    } else {
      const s = r.stamp;
      const extra = s.bridgeVersion
        ? `, bridge ${s.bridgeVersion} (${s.bridgeChecksum.slice(0, 12)})`
        : "";
      console.log(`BYGGET         ${product} ${s.version}: ${r.files.size} filer${extra}`);
      if (r.zipName) console.log(`               ${r.zipName}  sha256:${r.report.package.sha256}`);
    }
  } catch (e) {
    failed = true;
    console.error(`FEJL           ${product}: ${e instanceof BuildError ? e.message : e.stack}`);
  }
}
process.exit(failed ? 1 : 0);
