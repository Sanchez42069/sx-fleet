// Røgtest af JS-værktøjskæden (ADR-0029) med Node.js' indbyggede testkører.
import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { parseSha256Sums, sha256, verifyDirectory } from "../lib/sha256sums.mjs";

test("sha256 giver den kendte hash for 'abc'", () => {
  assert.equal(sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
});

test("parseSha256Sums læser tekst- og binærformat og springer tomme linjer over", () => {
  const hash = "a".repeat(64);
  assert.deepEqual(parseSha256Sums(`${hash}  index.html\n\n${hash} *billede.png\n`), [
    { hash, file: "index.html" },
    { hash, file: "billede.png" },
  ]);
});

test("parseSha256Sums afviser ugyldige linjer", () => {
  assert.throws(() => parseSha256Sums("ikke-en-hash  fil.txt"), /Ugyldig linje 1/);
});

test("verifyDirectory opdager en ændret fil", () => {
  const dir = mkdtempSync(join(tmpdir(), "sx-police-"));
  try {
    writeFileSync(join(dir, "fil.txt"), "original");
    writeFileSync(join(dir, "SHA256SUMS"), `${sha256("original")}  fil.txt\n`);
    assert.equal(verifyDirectory(dir)[0].ok, true);

    writeFileSync(join(dir, "fil.txt"), "ændret");
    assert.equal(verifyDirectory(dir)[0].ok, false);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

for (const ref of ["simulation-s14", "specifikation-v1.0"]) {
  test(`den låste reference (${ref}) er uændret`, () => {
    const dir = fileURLToPath(new URL(`../../reference/${ref}/`, import.meta.url));
    const results = verifyDirectory(dir);
    assert.ok(results.length > 0);
    for (const result of results) assert.equal(result.ok, true, `${result.file} er ændret`);
  });
}
