// Enhedstests for build-systemets dele (ADR-0038).
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { globToRegExp, matchesAny, treeChecksum } from "../../build/lib/files.mjs";
import { validateLocales } from "../../build/lib/locales.mjs";
import { readManifestVersion, renderManifest } from "../../build/lib/manifest.mjs";
import { createZip, readZip } from "../../build/lib/zip.mjs";

test("glob: ** matcher på tværs af mapper, * kun inden for et segment", () => {
  assert.ok(globToRegExp("config/**").test("config/a/b.lua"));
  assert.ok(globToRegExp("**/tests/**").test("tests/x.lua"));
  assert.ok(globToRegExp("**/tests/**").test("a/tests/b/c.lua"));
  assert.ok(globToRegExp("shared/**/*.lua").test("shared/x.lua"));
  assert.ok(globToRegExp("shared/**/*.lua").test("shared/a/b/x.lua"));
  assert.ok(!globToRegExp("interfaces/*.lua").test("interfaces/events/x.lua"));
  assert.ok(!matchesAny("README.md", ["*.lua", "docs/**"]));
});

test("treeChecksum afhænger af indhold og stier, ikke af rækkefølge", () => {
  const a = { path: "a.lua", data: Buffer.from("1") };
  const b = { path: "b.lua", data: Buffer.from("2") };
  assert.equal(treeChecksum([a, b]), treeChecksum([b, a]));
  assert.notEqual(
    treeChecksum([a, b]),
    treeChecksum([a, { path: "b.lua", data: Buffer.from("3") }]),
  );
  assert.notEqual(treeChecksum([a]), treeChecksum([{ path: "c.lua", data: Buffer.from("1") }]));
});

test("zip: samme filer giver samme bytes, uanset rækkefølge", () => {
  const files = [
    { path: "r/b.txt", data: Buffer.from("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb") },
    { path: "r/a.lua", data: Buffer.from("print('æøå')") },
    { path: "r/tom.txt", data: Buffer.alloc(0) },
  ];
  const z1 = createZip(files);
  const z2 = createZip([...files].reverse());
  assert.deepEqual(z1, z2);
  const back = readZip(z1);
  assert.deepEqual(
    back.map((f) => f.path),
    ["r/a.lua", "r/b.txt", "r/tom.txt"],
  );
  assert.equal(back[0].data.toString("utf8"), "print('æøå')");
});

test("zip: kan læses af en anden ZIP-implementering (Python zipfile)", (t) => {
  const probe = spawnSync("python3", ["--version"]);
  if (probe.error) return t.skip("python3 findes ikke");
  const dir = mkdtempSync(join(tmpdir(), "sx-zip-"));
  try {
    const file = join(dir, "x.zip");
    writeFileSync(file, createZip([{ path: "x/y.txt", data: Buffer.from("hej ".repeat(50)) }]));
    const r = spawnSync("python3", ["-m", "zipfile", "-t", file], { encoding: "utf8" });
    assert.equal(r.status, 0, r.stderr);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("locales: gyldige filer giver ingen fejl", () => {
  const da = JSON.stringify({ "a.b": "Hej", "a.c": "Velkommen, ${a.b}" });
  const en = JSON.stringify({ "a.b": "Hi", "a.c": "Welcome, ${a.b}" });
  assert.deepEqual(validateLocales({ da, en }, "da"), []);
});

test("locales: manglende, ukendte og tomme nøgler, forkerte referencer og ugyldig JSON", () => {
  const da = JSON.stringify({ x: "1", y: "${z}" });
  const en = JSON.stringify({ x: "", extra: "2" });
  const errors = validateLocales({ da, en, sv: "{ikke json" }, "da");
  assert.ok(errors.some((e) => e.includes('en.json: mangler nøglen "y"')));
  assert.ok(errors.some((e) => e.includes('en.json: ukendt nøgle "extra"')));
  assert.ok(errors.some((e) => e.includes('en.json: "x" er tom')));
  assert.ok(errors.some((e) => e.includes("da.json") && e.includes("${z}")));
  assert.ok(errors.some((e) => e.startsWith("sv.json: ugyldig JSON")));
  assert.deepEqual(validateLocales({ en: JSON.stringify({ x: "1" }) }, "da"), [
    "Referencesproget da.json mangler",
  ]);
});

test("manifest: udelader tomme blokke og escaper tekst", () => {
  const text = renderManifest({
    name: "sx-x",
    description: "Tekst med ' og \\",
    author: "a",
    version: "1.2.3",
    apiVersion: { major: 1, minor: 4 },
    bridge: { version: "0.1.0", checksum: "abc" },
    dependencies: ["oxmysql"],
    scripts: { shared: [], client: ["client/a.lua"], server: [] },
    uiPage: null,
    files: [],
    escrowIgnore: ["config/c.lua"],
  });
  assert.match(text, /^-- Genereret af tools\/build/);
  assert.match(text, /description 'Tekst med \\' og \\\\'/);
  assert.match(text, /sx_api_version '1\.4'/);
  assert.match(text, /client_scripts \{\n {4}'client\/a\.lua',\n\}/);
  assert.doesNotMatch(text, /shared_scripts|server_scripts|ui_page|^files/m);
  assert.equal(readManifestVersion(text), "1.2.3");
  assert.equal(readManifestVersion("fx_version 'cerulean'\nversion \"2.0.1\"\n"), "2.0.1");
});
