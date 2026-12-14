// Tests for CI- og release-hjælpere (fase 0.7).
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { readJson } from "../build/lib/files.mjs";
import { findSecrets } from "../lib/secrets.mjs";
import { releaseInfo } from "../release/release-info.mjs";

const root = fileURLToPath(new URL("../..", import.meta.url));
const f = (path, text) => ({ path, data: Buffer.from(text) });

test("hemmeligheder findes uden at værdien vises", () => {
  // Værdierne samles ved kørsel, så testfilen ikke selv udløser kontrollen.
  const key = "cfxk_" + "AbCdEf123456789";
  const found = findSecrets([
    f("server.cfg", "endpoint_add_tcp"),
    f("a/.env", "X=1"),
    f("b.lua", `sv_licenseKey ${key}`),
    f("c.txt", "-----BEGIN " + "PRIVATE KEY-----"),
    f("d.cfg", 'set mysql_connection_string "user=root;password=' + 'hemmelig;database=x"'),
    f("e.js", "mysql://root:" + "S3cretVal@localhost/db"),
    f("f.md", "ghp_" + "a".repeat(36)),
  ]);
  assert.deepEqual(found, [
    "a/.env: fil med hemmeligheder må ikke versioneres eller leveres",
    "b.lua: Cfx-licensnøgle",
    "b.lua: sv_licenseKey med værdi",
    "c.txt: privat nøgle",
    "d.cfg: mysql_connection_string med adgangskode",
    "e.js: databaseforbindelse med adgangskode",
    "f.md: GitHub-token",
    "server.cfg: fil med hemmeligheder må ikke versioneres eller leveres",
  ]);
  assert.ok(found.every((x) => !x.includes("S3cretVal") && !x.includes("AbCdEf")));
});

test("eksempelfiler og testdatabasens adgangskode giver ingen falske alarmer", () => {
  assert.deepEqual(
    findSecrets([
      f(".env.example", "DB_PASSWORD="),
      f("server.cfg.example", "sv_licenseKey changeme"),
      f("verify.yml", "MYSQL_ROOT_PASSWORD: sxtest\nDB_PASSWORD: sxtest"),
      f("bin.dat", "\0cfxk_" + "AbCdEf123456789"),
    ]),
    [],
  );
});

const fixture = (files) => {
  const dir = mkdtempSync(join(tmpdir(), "sx-release-"));
  for (const [path, content] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), typeof content === "string" ? content : JSON.stringify(content));
  }
  return dir;
};

test("release-tag: produkt og version skal passe med kilden og CHANGELOG", () => {
  const dir = fixture({
    "resources/sx-demo/build.json": { product: "sx-demo", mode: "build" },
    "resources/sx-demo/version.json": { version: "1.2.0" },
    "resources/sx-demo/CHANGELOG.md": "# Changelog\n\n## [1.2.0] – 2027-01-01\n",
    "resources/sx-pt/build.json": { product: "sx-pt", mode: "passthrough" },
  });
  try {
    assert.deepEqual(releaseInfo(dir, "sx-demo/v1.2.0"), {
      product: "sx-demo",
      version: "1.2.0",
      prerelease: false,
    });
    assert.throws(() => releaseInfo(dir, "sx-demo/v1.3.0"), /kilden har 1\.2\.0/);
    assert.throws(() => releaseInfo(dir, "v1.2.0"), /Ugyldigt release-tag/);
    assert.throws(() => releaseInfo(dir, "sx-demo/1.2.0"), /Ugyldigt release-tag/);
    assert.throws(() => releaseInfo(dir, "sx-andet/v1.0.0"), /Ukendt produkt/);
    assert.throws(() => releaseInfo(dir, "sx-pt/v1.0.0"), /ingen version/);
    writeFileSync(
      join(dir, "resources/sx-demo/version.json"),
      JSON.stringify({ version: "1.3.0-beta.1" }),
    );
    assert.throws(() => releaseInfo(dir, "sx-demo/v1.3.0-beta.1"), /CHANGELOG\.md mangler/);
    writeFileSync(join(dir, "resources/sx-demo/CHANGELOG.md"), "## [1.3.0-beta.1]\n");
    assert.equal(releaseInfo(dir, "sx-demo/v1.3.0-beta.1").prerelease, true);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("produkt-, API-, bridge- og databaseversioner i kilden er gyldige", () => {
  const semver = /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/;
  assert.match(readJson(join(root, "packages/bridge/version.json")).version, semver);
  for (const product of ["sx-fleet"]) {
    const v = readJson(join(root, "resources", product, "version.json"));
    assert.equal(v.product, product);
    assert.match(v.version, semver, product);
    assert.ok(
      Number.isInteger(v.apiVersion.major) && Number.isInteger(v.apiVersion.minor),
      product,
    );
    assert.ok(Number.isInteger(v.schemaVersion) && v.schemaVersion >= 1, product);
  }
});

test("workflows har mindst mulige rettigheder og låste actions", async () => {
  const { readFileSync, readdirSync } = await import("node:fs");
  const dir = join(root, ".github/workflows");
  for (const file of readdirSync(dir).filter((x) => x.endsWith(".yml"))) {
    const text = readFileSync(join(dir, file), "utf8");
    assert.match(
      text,
      /^permissions:\s*\{\}\s*$/m,
      `${file}: rettigheder skal være {} som standard`,
    );
    for (const m of text.matchAll(/uses:\s*([^\s#]+)/g)) {
      assert.match(m[1], /@[0-9a-f]{40}$/, `${file}: ${m[1]} skal være låst til en commit-SHA`);
    }
    const checkouts = (text.match(/uses:\s*actions\/checkout@/g) ?? []).length;
    const noCreds = (text.match(/persist-credentials:\s*false/g) ?? []).length;
    assert.equal(
      noCreds,
      checkouts,
      `${file}: alle checkouts skal bruge persist-credentials: false`,
    );
    assert.doesNotMatch(
      text,
      /secrets\.(?!GITHUB_TOKEN)/,
      `${file}: ingen hemmeligheder i workflows endnu`,
    );
  }
});
