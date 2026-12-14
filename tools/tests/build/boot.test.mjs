// sx-fleet F0: den byggede pakke starter i FiveM-simulatoren (tools/tests/build/boot_fleet.lua) og
// modulerne er registreret i SX-modulindlæseren (SxModules, ADR-0044). Kræver en Lua-fortolker (LUA eller lua5.4/lua54/lua).
// I CI (miljøvariablen CI) fejler testen, hvis Lua mangler. Lokalt springes den over med en besked.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { fileURLToPath } from "node:url";
import { buildProduct, moduleName, wrapModule } from "../../build/lib/build.mjs";

const root = fileURLToPath(new URL("../../..", import.meta.url));
const tmp = mkdtempSync(join(tmpdir(), "sx-boot-"));
after(() => rmSync(tmp, { recursive: true, force: true }));

function findLua() {
  const candidates = process.env.LUA ? [process.env.LUA] : ["lua5.4", "lua54", "lua"];
  return candidates.find((cmd) => !spawnSync(cmd, ["-v"]).error) ?? null;
}

test("modulnavne og indpakning bevarer linjenumre", () => {
  assert.equal(moduleName("bridge/core/log.lua"), "packages.bridge.core.log");
  assert.equal(moduleName("shared/product.lua"), "shared.product");
  assert.throws(() => moduleName("shared/My-File.lua"), /ugyldigt modulnavn/);
  const wrapped = wrapModule("a.b", "-- kommentar\nlocal x = 1\nreturn x");
  assert.equal(
    wrapped,
    "SxModules.define('a.b', function(require, ...) -- kommentar\nlocal x = 1\nreturn x\nend)\n",
  );
  assert.equal(wrapped.split("\n")[1], "local x = 1", "linje 2 er stadig linje 2");
});

test("pakkerne bruger SX-modulindlæseren: bootstrap først, moduler registreret, config åben", () => {
  for (const product of ["sx-fleet"]) {
    buildProduct({ root, product, outDir: tmp, zip: false });
    const dir = join(tmp, product);
    const manifest = readFileSync(join(dir, "fxmanifest.lua"), "utf8");
    const shared = /shared_scripts \{\n {4}'([^']+)'/.exec(manifest)?.[1];
    assert.equal(
      shared,
      "bridge/core/bootstrap.lua",
      `${product}: bootstrap skal være første script`,
    );
    assert.match(manifest, /server_scripts \{[^}]*'server\/main\.lua',\n\}/, "main sidst");
    assert.match(manifest, /client_scripts \{[^}]*'client\/main\.lua',\n\}/, "klient-main sidst");
    const sharedBlock = /shared_scripts \{([^}]*)\}/.exec(manifest)[1];
    assert.doesNotMatch(sharedBlock, /core\/server/, "servermoduler sendes ikke til klienterne");
    assert.match(manifest, /server_scripts \{[^}]*'bridge\/core\/server\/migrate\.lua'/);
    assert.match(manifest, /files \{[^}]*'config\/config\.lua'[^}]*'locales\/da\.json'/);
    assert.match(manifest, /escrow_ignore \{[^}]*'config\/config\.lua'/);
    const bootstrap = readFileSync(join(dir, "bridge/core/bootstrap.lua"), "utf8");
    assert.doesNotMatch(bootstrap, /^SxModules\.define/, "bootstrap pakkes ikke ind");
    assert.doesNotMatch(
      bootstrap,
      /package\.|rawset\(env, "require"/,
      "bootstrap rører ikke FiveMs require/package",
    );
    assert.match(
      readFileSync(join(dir, "bridge/core/startup.lua"), "utf8"),
      /^SxModules\.define\('packages\.bridge\.core\.startup', function\(require, \.\.\.\) [^]*\nend\)\n$/,
    );
    assert.match(
      readFileSync(join(dir, "shared/product.lua"), "utf8"),
      /^SxModules\.define\('shared\.product', function\(require, \.\.\.\) /,
    );
    const config = readFileSync(join(dir, "config/config.lua"), "utf8");
    assert.doesNotMatch(config, /SxModules/, "kundens config forbliver en almindelig fil");
    for (const side of ["server", "client"]) {
      assert.match(
        readFileSync(join(dir, `${side}/main.lua`), "utf8"),
        /^local require = SxModules\.require$/m,
        `${side}/main.lua bruger SX-indlæseren, ikke FiveMs require`,
      );
    }
    assert.doesNotMatch(
      readFileSync(join(dir, "server/main.lua"), "utf8"),
      /SxModules\.define/,
      "indgangen er et almindeligt script",
    );
  }
});

test("de byggede pakker starter, melder fejl og håndterer stop/genstart i FiveM-simulatoren", (t) => {
  const lua = findLua();
  if (!lua) {
    if (process.env.CI) assert.fail("Ingen Lua-fortolker i CI");
    t.skip("ingen Lua-fortolker (sæt LUA)");
    return;
  }
  for (const product of ["sx-fleet"]) {
    buildProduct({ root, product, outDir: tmp, zip: false });
  }
  const result = spawnSync(
    lua,
    ["packages/test-kit/run.lua", root, "tools/tests/build/boot_fleet.lua"],
    { cwd: root, encoding: "utf8", env: { ...process.env, SX_DIST: tmp } },
  );
  assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
  assert.match(result.stdout, /OK/);
});
