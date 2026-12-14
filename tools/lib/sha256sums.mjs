// Læser og kontrollerer SHA256SUMS-filer i samme format som `sha256sum`.
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";

/**
 * @param {string} text Indholdet af en SHA256SUMS-fil.
 * @returns {{ hash: string, file: string }[]}
 */
export function parseSha256Sums(text) {
  return text
    .split(/\r?\n/)
    .filter((line) => line.trim() !== "")
    .map((line, index) => {
      const match = /^([0-9a-f]{64}) [ *](.+)$/.exec(line);
      if (!match) throw new Error(`Ugyldig linje ${index + 1} i SHA256SUMS: ${line}`);
      return { hash: match[1], file: match[2] };
    });
}

/**
 * @param {Buffer | string} data
 * @returns {string}
 */
export function sha256(data) {
  return createHash("sha256").update(data).digest("hex");
}

/**
 * Kontrollerer alle filer i en mappes SHA256SUMS.
 * @param {string} dir
 * @returns {{ file: string, expected: string, actual: string, ok: boolean }[]}
 */
export function verifyDirectory(dir) {
  const entries = parseSha256Sums(readFileSync(join(dir, "SHA256SUMS"), "utf8"));
  return entries.map(({ hash, file }) => {
    const actual = sha256(readFileSync(join(dir, file)));
    return { file, expected: hash, actual, ok: actual === hash };
  });
}
