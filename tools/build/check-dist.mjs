#!/usr/bin/env node
// Kontrollerer byggede distributionspakker i dist/ (fase 0.7, ADR-0038, ADR-0039):
//   - alle produkter med mode = "build" er bygget, og ZIP passer med .sha256 og byggerapporten
//   - pakken er reproducerbar: en ny build i en separat mappe giver samme bytes
//   - ingen interne filer, tests, værktøjer, simulationen, testpanelet eller hemmeligheder
//   - produkt-, API-, bridge- og databaseversioner stemmer overens med kilden
//
//   node tools/build/check-dist.mjs [--dist <mappe>]
import { mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { findSecrets } from "../lib/secrets.mjs";
import { buildProduct, findForbidden } from "./lib/build.mjs";
import { exists, readJson, sha256 } from "./lib/files.mjs";
import { readManifestVersion } from "./lib/manifest.mjs";
import { readZip } from "./lib/zip.mjs";

const root = fileURLToPath(new URL("../..", import.meta.url));
const args = process.argv.slice(2);
const dist = resolve(args[0] === "--dist" ? args[1] : join(root, "dist"));

const problems = [];
const fail = (msg) => problems.push(msg);
const meta = (manifest, key) => new RegExp(`^${key}\\s+'([^']*)'`, "m").exec(manifest)?.[1] ?? null;

const refHash = readFileSync(join(root, "reference/simulation-s14/SHA256SUMS"), "utf8").split(
  /\s+/,
)[0];
const bridgeVersion = readJson(join(root, "packages/bridge/version.json")).version;
const products = readdirSync(join(root, "resources"))
  .filter((p) => exists(join(root, "resources", p, "build.json")))
  .sort();

const tmp = mkdtempSync(join(tmpdir(), "sx-check-dist-"));
try {
  for (const product of products) {
    const cfg = readJson(join(root, "resources", product, "build.json"));
    const reportPath = join(dist, `${product}.build.json`);
    if (cfg.mode === "passthrough" && !exists(join(root, "resources", product, "fxmanifest.lua"))) {
      if (exists(reportPath)) fail(`${product}: pakke findes, men produktet er ikke importeret`);
      console.log(`--   ${product}: afventer import (ingen pakke forventet)`);
      continue;
    }
    if (!exists(reportPath)) {
      fail(`${product}: ingen pakke i ${dist}`);
      continue;
    }

    // 1. ZIP, .sha256 og rapport
    const report = readJson(reportPath);
    const zipPath = join(dist, report.package.file);
    const zipData = readFileSync(zipPath);
    const zipHash = sha256(zipData);
    if (zipHash !== report.package.sha256) fail(`${product}: ZIP passer ikke med byggerapporten`);
    const sumLine = readFileSync(`${zipPath}.sha256`, "utf8");
    if (sumLine !== `${zipHash}  ${report.package.file}\n`) fail(`${product}: .sha256 passer ikke`);

    const entries = readZip(zipData);
    const files = new Map();
    for (const e of entries) {
      if (!e.path.startsWith(`${product}/`))
        fail(`${product}: ${e.path} ligger uden for ${product}/`);
      files.set(e.path.slice(product.length + 1), e.data);
    }

    // 2. Reproducerbarhed: ny build i en separat mappe
    const again = buildProduct({ root, product, outDir: join(tmp, product) });
    if (again.report.package.sha256 !== zipHash) fail(`${product}: pakken er ikke reproducerbar`);

    // 3. Indhold
    for (const p of findForbidden(files, refHash)) fail(`${product}: ${p}`);
    for (const p of findSecrets([...files].map(([path, data]) => ({ path, data }))))
      fail(`${product}: ${p}`);

    // 4. Versioner
    const manifest = files.get("fxmanifest.lua")?.toString("utf8") ?? "";
    const stamp = JSON.parse(files.get("version.json")?.toString("utf8") ?? "{}");
    if (cfg.mode === "build") {
      const src = readJson(join(root, "resources", product, "version.json"));
      const api = `${src.apiVersion.major}.${src.apiVersion.minor}`;
      const checks = [
        ["fxmanifest version", readManifestVersion(manifest), src.version],
        ["fxmanifest sx_api_version", meta(manifest, "sx_api_version"), api],
        ["fxmanifest sx_bridge_version", meta(manifest, "sx_bridge_version"), bridgeVersion],
        [
          "fxmanifest sx_bridge_checksum",
          meta(manifest, "sx_bridge_checksum"),
          `sha256:${stamp.bridgeChecksum}`,
        ],
        ["version.json version", stamp.version, src.version],
        ["version.json apiVersion", `${stamp.apiVersion?.major}.${stamp.apiVersion?.minor}`, api],
        ["version.json schemaVersion", stamp.schemaVersion, src.schemaVersion],
        [
          "bridge/VERSION",
          files.get("bridge/VERSION")?.toString("utf8"),
          `${bridgeVersion}\nsha256:${stamp.bridgeChecksum}\n`,
        ],
        ["ZIP-navn", report.package.file, `${product}-${src.version}.zip`],
      ];
      const migrations = files.get("sql/migrations/manifest.lua")?.toString("utf8");
      if (migrations) {
        const latest = Math.max(
          0,
          ...[...migrations.matchAll(/version\s*=\s*(\d+)/g)].map((m) => Number(m[1])),
        );
        checks.push(["sidste migration", latest, src.schemaVersion]);
      }
      for (const [what, got, want] of checks) {
        if (got !== want)
          fail(`${product}: ${what} er ${JSON.stringify(got)}, forventede ${JSON.stringify(want)}`);
      }
      if (
        src.status !== "stable" &&
        !/Intern udviklingspakke/.test(files.get("README.md")?.toString("utf8") ?? "")
      ) {
        fail(`${product}: README mangler markeringen som intern udviklingspakke`);
      }
    }
    console.log(
      `OK   ${product} ${stamp.version}: ${files.size} filer, sha256:${zipHash.slice(0, 16)}…`,
    );
  }
} finally {
  rmSync(tmp, { recursive: true, force: true });
}

if (problems.length) {
  console.error("Fejl i distributionspakkerne:");
  for (const p of problems) console.error(`  ${p}`);
  process.exit(1);
}
