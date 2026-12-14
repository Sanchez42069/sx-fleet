// Build af det rigtige repository (ADR-0038): alle produkter, reproducerbart, uden ulovligt indhold
// og uden at ændre kilden eller de låste referencer.
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { fileURLToPath } from "node:url";
import { buildProduct } from "../../build/lib/build.mjs";
import { listFiles, sha256, treeChecksum } from "../../build/lib/files.mjs";
import { readZip } from "../../build/lib/zip.mjs";

const root = fileURLToPath(new URL("../../..", import.meta.url));
const tmp = mkdtempSync(join(tmpdir(), "sx-repo-build-"));
after(() => rmSync(tmp, { recursive: true, force: true }));

const sourceTree = () => {
  const dirs = ["resources", "packages", "reference"];
  return treeChecksum(
    dirs.flatMap((d) =>
      listFiles(join(root, d)).map((p) => ({
        path: `${d}/${p}`,
        data: readFileSync(join(root, d, p)),
      })),
    ),
  );
};

test("sx-fleet bygges reproducerbart og uden at ændre kilden", () => {
  const before = sourceTree();
  for (const product of ["sx-fleet"]) {
    const a = buildProduct({ root, product, outDir: join(tmp, "a") });
    const b = buildProduct({ root, product, outDir: join(tmp, "b") });
    assert.equal(a.status, "built");
    assert.equal(
      a.report.package.sha256,
      b.report.package.sha256,
      `${product}: pakken er ikke reproducerbar`,
    );

    const zip = readZip(readFileSync(join(tmp, "a", a.zipName)));
    const paths = zip.map((f) => f.path.slice(product.length + 1));
    for (const required of [
      "fxmanifest.lua",
      "version.json",
      "LICENSE",
      "THIRD-PARTY-NOTICES.md",
      "README.md",
      "bridge/VERSION",
      "sql/migrations/0001_init.sql",
      "sql/migrations/manifest.lua",
    ]) {
      assert.ok(paths.includes(required), `${product}: ${required} mangler`);
    }
    for (const p of paths) {
      assert.doesNotMatch(
        p,
        /(^|\/)tests?\/|test_|\.test\.|models\.lua$|build\.json$|^docs\/architecture/,
        `${product}: ${p}`,
      );
    }
  }
  assert.equal(sourceTree(), before, "kildefilerne er ændret");
});

test("sx-fleet indeholder ingen filer fra andre SX-produkter og ingen referencer", () => {
  const r = buildProduct({ root, product: "sx-fleet", outDir: join(tmp, "fleet") });
  for (const [path, data] of r.files) {
    if (path.endsWith(".sql")) {
      assert.doesNotMatch(data.toString("utf8"), /sx_(bifrost|anpg|pacetrack)_/, path);
    }
  }
  assert.ok(![...r.files.keys()].some((p) => /bifrost|anpg|pacetrack|reference\//.test(p)));
});

test("de låste referencer er uændrede efter build", () => {
  for (const dir of ["simulation-s14", "specifikation-v1.0"]) {
    const sums = readFileSync(join(root, "reference", dir, "SHA256SUMS"), "utf8");
    for (const line of sums.trim().split("\n")) {
      const [hash, file] = line.trim().split(/\s+/);
      assert.equal(
        sha256(readFileSync(join(root, "reference", dir, file))),
        hash,
        `${dir}/${file}`,
      );
    }
  }
});

// Fase 1.9b: produkterne kører aldrig fuld GC af sig selv. Kun `<produkt>:perf gc` i serverkonsollen gør det.
test("fuld GC findes kun i målekommandoen", () => {
  const offenders = ["resources/sx-fleet", "packages/bridge"].flatMap((dir) =>
    listFiles(join(root, dir))
      .filter((p) => p.endsWith(".lua"))
      .filter((p) =>
        /collectgarbage\s*\(\s*["'](collect|step|restart|incremental|generational)/.test(
          readFileSync(join(root, dir, p), "utf8"),
        ),
      )
      .map((p) => `${dir}/${p}`),
  );
  assert.deepEqual(offenders, ["packages/bridge/core/server/perf.lua"]);
});
