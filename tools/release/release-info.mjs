#!/usr/bin/env node
// Kontrollerer et release-tag og udleder produkt og version (fase 0.7, ADR-0039).
// Bruges af .github/workflows/release.yml. Udgiver intet.
//
//   node tools/release/release-info.mjs sx-fleet/v1.2.0
//
// Tag-format: <produkt>/v<SemVer>. Versionen skal stå i produktets version.json (eller fxmanifest.lua for
// passthrough-produkter), og produktets CHANGELOG.md skal have afsnittet "## [<version>]".
import { appendFileSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { exists, readJson } from "../build/lib/files.mjs";
import { readManifestVersion } from "../build/lib/manifest.mjs";

const TAG =
  /^(sx-[a-z0-9]+(?:-[a-z0-9]+)*)\/v((0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?)$/;

/**
 * @param {string} root
 * @param {string} tag
 * @returns {{ product: string, version: string, prerelease: boolean }}
 */
export function releaseInfo(root, tag) {
  const m = TAG.exec(tag ?? "");
  if (!m)
    throw new Error(
      `Ugyldigt release-tag "${tag}". Forventet <produkt>/v<SemVer>, fx sx-fleet/v1.2.0`,
    );
  const [, product, version, major] = m;
  const dir = join(root, "resources", product);
  if (!exists(join(dir, "build.json"))) throw new Error(`Ukendt produkt "${product}"`);

  const cfg = readJson(join(dir, "build.json"));
  const source =
    cfg.mode === "passthrough"
      ? exists(join(dir, "fxmanifest.lua"))
        ? readManifestVersion(readFileSync(join(dir, "fxmanifest.lua"), "utf8"))
        : null
      : readJson(join(dir, "version.json")).version;
  if (source !== version) {
    throw new Error(
      `${product}: tagget siger ${version}, men kilden har ${source ?? "ingen version"}`,
    );
  }

  const changelog = exists(join(dir, "CHANGELOG.md"))
    ? readFileSync(join(dir, "CHANGELOG.md"), "utf8")
    : "";
  const escaped = version.replace(/[.+]/g, "\\$&");
  if (!new RegExp(`^## \\[${escaped}\\]`, "m").test(changelog)) {
    throw new Error(`${product}: CHANGELOG.md mangler afsnittet "## [${version}]"`);
  }
  return { product, version, prerelease: version.includes("-") || major === "0" };
}

const isMain = process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1];
if (isMain) {
  const root = fileURLToPath(new URL("../..", import.meta.url));
  try {
    const info = releaseInfo(root, process.argv[2] ?? process.env.GITHUB_REF_NAME);
    console.log(JSON.stringify(info));
    if (process.env.GITHUB_OUTPUT) {
      appendFileSync(
        process.env.GITHUB_OUTPUT,
        `product=${info.product}\nversion=${info.version}\nprerelease=${info.prerelease}\n`,
      );
    }
  } catch (e) {
    console.error(e.message);
    process.exit(1);
  }
}
