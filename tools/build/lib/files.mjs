// Filhjælpere til build (ADR-0038). Ingen eksterne afhængigheder.
import { createHash } from "node:crypto";
import { lstatSync, readdirSync, readFileSync, realpathSync, statSync } from "node:fs";
import { dirname as pathDirname, resolve as pathResolve } from "node:path";
import { join, posix, relative, sep } from "node:path";

/** Konverterer en sti til POSIX-form (samme på Windows og Linux). */
export const toPosix = (p) => p.split(sep).join("/");

/**
 * Oversætter et simpelt glob-mønster til et regulært udtryk.
 * Understøtter `**` (vilkårligt antal mapper), `*` (inden for et segment) og `?`.
 * @param {string} pattern
 */
export function globToRegExp(pattern) {
  let re = "";
  for (let i = 0; i < pattern.length; i++) {
    const c = pattern[i];
    if (c === "*" && pattern[i + 1] === "*") {
      const slash = pattern[i + 2] === "/";
      re += slash ? "(?:.*/)?" : ".*";
      i += slash ? 2 : 1;
    } else if (c === "*") re += "[^/]*";
    else if (c === "?") re += "[^/]";
    else re += c.replace(/[.+^${}()|[\]\\]/g, "\\$&");
  }
  return new RegExp(`^${re}$`);
}

/**
 * @param {string} path POSIX-sti
 * @param {string[]} patterns
 */
export function matchesAny(path, patterns) {
  return patterns.some((p) => globToRegExp(p).test(path));
}

/**
 * Lister alle filer under `dir` som sorterede POSIX-stier relativt til `dir`.
 * Symbolske links følges aldrig. Med `onSymlink` rapporteres de (build afviser dem).
 * @param {string} dir
 * @param {{ onSymlink?: (path: string) => void }} [opts]
 * @returns {string[]}
 */
export function listFiles(dir, opts = {}) {
  const out = [];
  const walk = (d) => {
    let entries;
    try {
      entries = readdirSync(d, { withFileTypes: true });
    } catch {
      return;
    }
    for (const e of entries) {
      const full = join(d, e.name);
      if (e.isSymbolicLink()) opts.onSymlink?.(toPosix(relative(dir, full)));
      else if (e.isDirectory()) walk(full);
      else if (e.isFile()) out.push(toPosix(relative(dir, full)));
    }
  };
  walk(dir);
  return out.sort();
}

/** @param {Buffer|string} data */
export const sha256 = (data) => createHash("sha256").update(data).digest("hex");

/**
 * Checksum for et sæt filer: SHA-256 over sorterede linjer "<sti>\0<sha256>\n".
 * Uafhængig af filsystemets rækkefølge og tidsstempler.
 * @param {{ path: string, data: Buffer }[]} files
 */
export function treeChecksum(files) {
  const lines = files
    .map((f) => `${f.path}\0${sha256(f.data)}\n`)
    .sort()
    .join("");
  return sha256(lines);
}

/**
 * Den kanoniske sti med symbolske links opløst. Findes stien ikke, opløses nærmeste eksisterende forælder.
 * @param {string} path
 */
export function canonical(path) {
  let p = pathResolve(path);
  const rest = [];
  for (;;) {
    try {
      return pathResolve(realpathSync(p), ...rest.reverse());
    } catch {
      const parent = pathDirname(p);
      if (parent === p) return pathResolve(path);
      rest.push(p.slice(parent.length).replace(/^[\\/]/, ""));
      p = parent;
    }
  }
}

/** @param {string} path */
export const isSymlink = (path) => {
  try {
    return lstatSync(path).isSymbolicLink();
  } catch {
    return false;
  }
};

/** @param {string} path */
export const exists = (path) => {
  try {
    statSync(path);
    return true;
  } catch {
    return false;
  }
};

/** @param {string} path */
export const readJson = (path) => JSON.parse(readFileSync(path, "utf8"));

export { posix };
