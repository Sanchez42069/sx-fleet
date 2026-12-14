// Build af et lille fiktivt repository (ADR-0038). Dækker vendoring, manifest, escrow, locales,
// passthrough, ulovligt indhold, reproducerbarhed og at kilden ikke ændres.
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { afterEach, beforeEach, test } from "node:test";
import { buildProduct } from "../../build/lib/build.mjs";
import { listFiles, sha256, treeChecksum } from "../../build/lib/files.mjs";
import { readZip } from "../../build/lib/zip.mjs";

let root;
const write = (path, content) => {
  const full = join(root, path);
  mkdirSync(dirname(full), { recursive: true });
  writeFileSync(full, typeof content === "string" ? content : JSON.stringify(content, null, 2));
};
const sourceChecksum = () =>
  treeChecksum(listFiles(root).map((p) => ({ path: p, data: readFileSync(join(root, p)) })));

const demoConfig = {
  product: "sx-demo",
  mode: "build",
  description: "Demo",
  author: "test",
  dependencies: ["oxmysql"],
  include: ["shared/**/*.lua", "config/**", "locales/*.json", "sql/**", "web/**", "CHANGELOG.md"],
  scripts: { shared: ["shared/**/*.lua"], client: [], server: ["bridge/core/*.lua"] },
  uiPage: "web/index.html",
  clientFiles: ["web/**"],
  locales: { dir: "locales", reference: "da" },
  bridge: { include: ["core/*.lua", "adapters/**"] },
  nui: { include: ["theme.css"], target: "web/shared" },
  escrowIgnore: ["config/**", "sql/**", "bridge/adapters/**", "web/**"],
};

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "sx-build-"));
  write("LICENSE", "Licens\n");
  write("reference/simulation-s14/index.html", "<html>sim</html>");
  write("reference/simulation-s14/SHA256SUMS", `${sha256("<html>sim</html>")}  index.html\n`);
  write("tools/build/third-party.json", {
    components: [
      { name: "Lib", version: "1.0", license: "MIT", source: "x", products: ["sx-demo"] },
    ],
  });
  write("packages/bridge/version.json", { version: "0.2.0" });
  write("packages/bridge/core/log.lua", "local Log = {}\nreturn Log\n");
  write("packages/bridge/adapters/radio/none.lua", "return {}\n");
  write("packages/bridge/tests/test_log.lua", "-- test\n");
  write("packages/bridge/README.md", "intern\n");
  write("packages/nui-shared/theme.css", ":root{}\n");
  write("packages/nui-shared/README.md", "intern\n");
  write("resources/sx-demo/build.json", demoConfig);
  write("resources/sx-demo/version.json", {
    version: "1.2.3",
    apiVersion: { major: 1, minor: 0 },
    schemaVersion: 1,
  });
  write("resources/sx-demo/README.md", "Intern udviklerdokumentation\n");
  write("resources/sx-demo/CHANGELOG.md", "# Changelog\n");
  write("resources/sx-demo/shared/main.lua", "print('hej')\n");
  write("resources/sx-demo/shared/models.lua", "---@meta\n");
  write("resources/sx-demo/config/config.lua", "Config = {}\n");
  write("resources/sx-demo/locales/da.json", { hello: "Hej" });
  write("resources/sx-demo/locales/en.json", { hello: "Hi" });
  write(
    "resources/sx-demo/sql/migrations/manifest.lua",
    "return { migrations = { { version = 1 } } }\n",
  );
  write(
    "resources/sx-demo/sql/migrations/0001_init.sql",
    "CREATE TABLE IF NOT EXISTS sx_demo_x (id INT);\n",
  );
  write("resources/sx-demo/web/index.html", "<html></html>");
  write("resources/sx-demo/tests/test_main.lua", "-- test\n");
  write("resources/sx-pt/build.json", {
    product: "sx-pt",
    mode: "passthrough",
    exclude: ["README.md"],
  });
  write("resources/sx-pt/README.md", "intern\n");
});

afterEach(() => rmSync(root, { recursive: true, force: true }));

test("bygger produktet med bridge, NUI, manifest, escrow, licenser og versioner", () => {
  const before = sourceChecksum();
  const out = join(root, "dist");
  const r = buildProduct({ root, product: "sx-demo", outDir: out });
  assert.equal(r.status, "built");
  const files = listFiles(join(out, "sx-demo"));
  assert.deepEqual(files, [
    "CHANGELOG.md",
    "LICENSE",
    "README.md",
    "THIRD-PARTY-NOTICES.md",
    "bridge/VERSION",
    "bridge/adapters/radio/none.lua",
    "bridge/core/log.lua",
    "config/config.lua",
    "fxmanifest.lua",
    "locales/da.json",
    "locales/en.json",
    "shared/main.lua",
    "shared/models.lua",
    "sql/migrations/0001_init.sql",
    "sql/migrations/manifest.lua",
    "version.json",
    "web/index.html",
    "web/shared/theme.css",
  ]);
  const manifest = readFileSync(join(out, "sx-demo/fxmanifest.lua"), "utf8");
  assert.match(manifest, /version '1\.2\.3'/);
  assert.match(manifest, /sx_api_version '1\.0'/);
  assert.match(manifest, /sx_bridge_version '0\.2\.0'/);
  assert.match(
    manifest,
    /shared_scripts \{\n {4}'shared\/main\.lua',\n {4}'shared\/models\.lua',\n\}/,
  );
  assert.match(manifest, /server_scripts \{\n {4}'bridge\/core\/log\.lua',\n\}/);
  assert.match(manifest, /ui_page 'web\/index\.html'/);
  assert.match(manifest, /files \{\n {4}'web\/index\.html',\n {4}'web\/shared\/theme\.css',\n\}/);
  const escrow = manifest.slice(manifest.indexOf("escrow_ignore"));
  assert.match(escrow, /'config\/config\.lua'/);
  assert.match(escrow, /'bridge\/adapters\/radio\/none\.lua'/);
  assert.match(escrow, /'sql\/migrations\/manifest\.lua'/);
  assert.doesNotMatch(escrow, /shared\/main\.lua|bridge\/core/, "kernen skal escrow-beskyttes");

  const bridgeVersion = readFileSync(join(out, "sx-demo/bridge/VERSION"), "utf8").split("\n");
  const expected = treeChecksum([
    { path: "adapters/radio/none.lua", data: Buffer.from("return {}\n") },
    { path: "core/log.lua", data: Buffer.from("local Log = {}\nreturn Log\n") },
  ]);
  assert.deepEqual(bridgeVersion, ["0.2.0", `sha256:${expected}`, ""]);
  const stamp = JSON.parse(readFileSync(join(out, "sx-demo/version.json"), "utf8"));
  assert.equal(stamp.bridgeChecksum, expected);
  assert.match(
    readFileSync(join(out, "sx-demo/THIRD-PARTY-NOTICES.md"), "utf8"),
    /\| Lib \| 1\.0 \| MIT/,
  );
  assert.match(readFileSync(join(out, "sx-demo/README.md"), "utf8"), /^# sx-demo/);

  const zip = readZip(readFileSync(join(out, "sx-demo-1.2.3.zip")));
  assert.equal(zip.length, files.length);
  assert.ok(zip.every((f) => f.path.startsWith("sx-demo/")));
  const hashLine = readFileSync(join(out, "sx-demo-1.2.3.zip.sha256"), "utf8");
  assert.equal(
    hashLine,
    `${sha256(readFileSync(join(out, "sx-demo-1.2.3.zip")))}  sx-demo-1.2.3.zip\n`,
  );

  assert.equal(sourceChecksum().length, before.length);
  rmSync(out, { recursive: true, force: true });
  assert.equal(sourceChecksum(), before, "build må ikke ændre kildefilerne");
});

test("reproducerbar: to builds giver identiske pakker", () => {
  buildProduct({ root, product: "sx-demo", outDir: join(root, "dist1") });
  buildProduct({ root, product: "sx-demo", outDir: join(root, "dist2") });
  assert.deepEqual(
    readFileSync(join(root, "dist1/sx-demo-1.2.3.zip")),
    readFileSync(join(root, "dist2/sx-demo-1.2.3.zip")),
  );
});

test("manglende locale-nøgle stopper build", () => {
  write("resources/sx-demo/locales/en.json", {});
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /mangler nøglen "hello"/,
  );
});

test("simulationens testpanel og kopier af simulationen afvises", () => {
  write("resources/sx-demo/web/app.js", "window.SIM = {};\n");
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /window\\\.SIM/,
  );
  write("resources/sx-demo/web/app.js", "");
  write("resources/sx-demo/web/sim.html", "<html>sim</html>");
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /kopi af simulation S14/,
  );
});

test("interne dokumenter kan ikke leveres", () => {
  write("docs/architecture/x.md", "intern");
  write("resources/sx-demo/build.json", {
    ...demoConfig,
    docs: [{ from: "docs/architecture/x.md", to: "x.md" }],
  });
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /intern dokumentation/,
  );
});

test("output i en kildemappe afvises", () => {
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "resources/sx-demo/out") }),
    /kildemappen resources/,
  );
  assert.throws(() => buildProduct({ root, product: "sx-demo", outDir: root }), /repository-roden/);
  assert.deepEqual(
    listFiles(join(root, "resources/sx-demo/out")),
    [],
    "intet må oprettes i kilden",
  );
});

test("schemaVersion skal svare til sidste migration", () => {
  write("resources/sx-demo/version.json", {
    version: "1.2.3",
    apiVersion: { major: 1, minor: 0 },
    schemaVersion: 0,
  });
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /schemaVersion/,
  );
});

test("bridge-mønster uden filer stopper build", () => {
  write("resources/sx-demo/build.json", {
    ...demoConfig,
    bridge: { include: ["framework/esx/*.lua"] },
  });
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /matcher ingen filer/,
  );
});

test("passthrough uden importeret kode springes over uden at oprette noget", () => {
  const r = buildProduct({ root, product: "sx-pt", outDir: join(root, "dist") });
  assert.equal(r.status, "skipped");
  assert.deepEqual(listFiles(join(root, "dist")), []);
});

test("passthrough med importeret kode kopieres uændret uden bridge eller nyt manifest", () => {
  const manifest = "fx_version 'cerulean'\ngame 'gta5'\nversion '3.1.0'\nclient_script 'c.lua'\n";
  write("resources/sx-pt/fxmanifest.lua", manifest);
  write("resources/sx-pt/c.lua", "print(1)\n");
  const r = buildProduct({ root, product: "sx-pt", outDir: join(root, "dist") });
  assert.equal(r.status, "built");
  assert.deepEqual(listFiles(join(root, "dist/sx-pt")), ["c.lua", "fxmanifest.lua"]);
  assert.equal(readFileSync(join(root, "dist/sx-pt/fxmanifest.lua"), "utf8"), manifest);
  assert.ok(listFiles(join(root, "dist")).includes("sx-pt-3.1.0.zip"));
});

test("sikkerhed: ugyldige produktnavne og relative stier afvises", () => {
  for (const product of ["../resources/sx-demo", "sx-demo/../sx-pt", "/etc", "SX-DEMO", ""]) {
    assert.throws(
      () => buildProduct({ root, product, outDir: join(root, "dist") }),
      /Ugyldigt produktnavn/,
    );
  }
  assert.throws(
    () =>
      buildProduct({ root, product: "sx-demo", outDir: join(root, "dist/../resources/sx-demo") }),
    /kildemappen resources/,
  );
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: dirname(root) }),
    /indeholder repositoryet/,
  );
});

test("sikkerhed: stier i pakken kan ikke pege ud af output", () => {
  write("docs/install/x.md", "x");
  for (const to of ["../../evil.md", "/abs.md", "a/../../b.md", "C:/x.md", "a\\b.md"]) {
    write("resources/sx-demo/build.json", {
      ...demoConfig,
      docs: [{ from: "docs/install/x.md", to }],
    });
    assert.throws(
      () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
      /Ugyldig sti/,
      to,
    );
  }
  write("resources/sx-demo/build.json", {
    ...demoConfig,
    nui: { include: ["theme.css"], target: "../web" },
  });
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /Ugyldig sti/,
  );
});

test("sikkerhed: symbolske links kan ikke føre output ind i kilden", (t) => {
  const before = sourceChecksum();
  // Output-mappen er et link til produktets kilde.
  try {
    symlinkSync(join(root, "resources/sx-demo"), join(root, "out-link"), "dir");
  } catch {
    return t.skip("symbolske links understøttes ikke her");
  }
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "out-link") }),
    /kildemappen resources/,
  );
  // Resource-mappen i output er et link til kilden.
  mkdirSync(join(root, "dist"), { recursive: true });
  symlinkSync(join(root, "resources/sx-demo"), join(root, "dist/sx-demo"), "dir");
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /symbolsk link/,
  );
  rmSync(join(root, "dist/sx-demo"));
  // ZIP-filen i output er et link til en kildefil.
  symlinkSync(
    join(root, "resources/sx-demo/shared/main.lua"),
    join(root, "dist/sx-demo-1.2.3.zip"),
  );
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /symbolsk link/,
  );
  rmSync(join(root, "dist"), { recursive: true, force: true });
  rmSync(join(root, "out-link"));
  assert.equal(sourceChecksum(), before, "kilden må ikke være ændret");
});

test("sikkerhed: symbolske links i kilden afvises", (t) => {
  try {
    symlinkSync("/etc/hostname", join(root, "resources/sx-demo/config/link.lua"));
  } catch {
    return t.skip("symbolske links understøttes ikke her");
  }
  assert.throws(
    () => buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") }),
    /symbolsk link i kilden/,
  );
});

test("pakker markeres som interne udviklingspakker, indtil status er stable", () => {
  buildProduct({ root, product: "sx-demo", outDir: join(root, "dist") });
  assert.match(
    readFileSync(join(root, "dist/sx-demo/README.md"), "utf8"),
    /Intern udviklingspakke/,
  );
});
