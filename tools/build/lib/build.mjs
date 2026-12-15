// Bygning af ét produkt (ADR-0038). Læser kun fra kildetræet og skriver kun til outDir.
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve, sep } from "node:path";
import {
  canonical,
  exists,
  isSymlink,
  listFiles,
  matchesAny,
  readJson,
  sha256,
  toPosix,
  treeChecksum,
} from "./files.mjs";
import { validateLocales } from "./locales.mjs";
import { readManifestVersion, renderManifest } from "./manifest.mjs";
import { createZip } from "./zip.mjs";

const PRODUCT_NAME = /^sx-[a-z0-9]+(?:-[a-z0-9]+)*$/;

const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?$/;

// Kildemapper, som build aldrig må skrive i.
const PROTECTED_DIRS = [
  "resources",
  "packages",
  "reference",
  "tools",
  "docs",
  "test-server",
  ".github",
];

// Udelukkes altid fra kildefilerne, uanset build.json.
const ALWAYS_EXCLUDE = [
  "build.json",
  "**/tests/**",
  "**/test_*.lua",
  "**/*.test.*",
  "**/.DS_Store",
  "bridge/**",
];

// Må aldrig findes i en distributionspakke (kontrolleres efter samling).
const FORBIDDEN_PATHS = [
  "**/tests/**",
  "**/test_*.lua",
  "**/*.test.*",
  "**/*_spec.lua",
  "**/node_modules/**",
  "**/test-kit/**",
  "**/vendor/luaunit.lua",
  "reference/**",
  "tools/**",
  "packages/**",
  "test-server/**",
  "docs/architecture/**",
  "docs/research/**",
  "**/.luarc.json",
  "**/.luacheckrc",
  "**/eslint.config.*",
  "**/package.json",
  "**/package-lock.json",
  "**/build.json",
];

// Indholdsmarkører fra udviklingsmiljøet. window.SIM er simulationens testpanel/test-hook.
const FORBIDDEN_CONTENT = [/window\.SIM\b/, /window\.simServer\b/, /sxfleet-sim-v\d+/];

export class BuildError extends Error {}

const rejectLink = (where) => (path) => {
  throw new BuildError(`${where}: symbolsk link i kilden (${path}) er ikke tilladt`);
};

/**
 * @param {string} root
 * @param {string} outDir
 */
function assertSafeOutDir(root, outDir) {
  // Symbolske links opløses, så et link ikke kan føre output ind i kilden.
  const realRoot = canonical(root);
  const realOut = canonical(outDir);
  const rel = toPosix(relative(realRoot, realOut));
  if (rel === "" || rel === ".") throw new BuildError("Output må ikke være repository-roden");
  const outside = rel === ".." || rel.startsWith("../") || /^[a-zA-Z]:/.test(rel);
  if (!outside) {
    for (const dir of PROTECTED_DIRS) {
      if (rel === dir || rel.startsWith(`${dir}/`)) {
        throw new BuildError(`Output må ikke ligge i kildemappen ${dir}/`);
      }
    }
  }
  // Output må heller ikke indeholde repositoryet (oprydning i output ville ramme kilden).
  const up = toPosix(relative(realOut, realRoot));
  if (!(up === ".." || up.startsWith("../") || /^[a-zA-Z]:/.test(up))) {
    throw new BuildError("Output må ikke være en mappe, der indeholder repositoryet");
  }
}

/**
 * En sti i pakken: relativ, uden "..", uden tomme segmenter, uden "\\" og uden drevbogstav.
 * @param {string} path
 */
export function assertSafeRelative(path) {
  if (
    typeof path !== "string" ||
    path === "" ||
    path.startsWith("/") ||
    path.includes("\\") ||
    /^[a-zA-Z]:/.test(path) ||
    path.split("/").some((seg) => seg === "" || seg === "." || seg === "..")
  ) {
    throw new BuildError(`Ugyldig sti i pakken: ${JSON.stringify(path)}`);
  }
}

/**
 * Kontrollerer, at ingen fil er udviklingsværktøj, test, intern dokumentation eller simulationens testpanel.
 * @param {Map<string, Buffer>} files
 * @param {string} referenceHash SHA-256 for simulation S14
 */
export function findForbidden(files, referenceHash) {
  const problems = [];
  for (const [path, data] of files) {
    if (matchesAny(path, FORBIDDEN_PATHS))
      problems.push(`${path}: udviklings- eller internt indhold`);
    if (sha256(data) === referenceHash) problems.push(`${path}: kopi af simulation S14`);
    if (/\.(lua|js|mjs|html|css|json|md|txt)$/.test(path)) {
      const text = data.toString("utf8");
      for (const re of FORBIDDEN_CONTENT) {
        if (re.test(text))
          problems.push(`${path}: indeholder ${re.source} (simulationens testpanel)`);
      }
    }
  }
  return problems.sort();
}

/** @param {string} root */
function referenceHash(root) {
  const sums = readFileSync(join(root, "reference/simulation-s14/SHA256SUMS"), "utf8");
  return sums.split(/\s+/)[0];
}

/**
 * @param {object} cfg
 * @param {string} product
 */
function validateConfig(cfg, product) {
  if (cfg.product !== product) throw new BuildError(`build.json: product skal være "${product}"`);
  if (!["build", "passthrough"].includes(cfg.mode))
    throw new BuildError(`${product}: ukendt mode "${cfg.mode}"`);
  if (cfg.mode === "build") {
    for (const key of [
      "description",
      "author",
      "include",
      "scripts",
      "dependencies",
      "escrowIgnore",
    ]) {
      if (cfg[key] === undefined) throw new BuildError(`${product}/build.json: mangler "${key}"`);
    }
  }
}

/**
 * Tredjepartskomponenter, der faktisk leveres med produktet.
 * @param {string} root
 * @param {string} product
 */
function renderNotices(root, product) {
  const { components } = readJson(join(root, "tools/build/third-party.json"));
  const shipped = components.filter((c) => c.products.includes(product));
  const lines = ["# Tredjepartskomponenter", ""];
  if (shipped.length === 0) {
    lines.push(`${product} indeholder ingen tredjepartskomponenter.`);
  } else {
    lines.push("| Komponent | Version | Licens | Kilde |", "|---|---|---|---|");
    for (const c of shipped)
      lines.push(`| ${c.name} | ${c.version} | ${c.license} | ${c.source} |`);
    lines.push("", "Licensteksterne står i mappen `licenses/`.");
  }
  return lines.join("\n") + "\n";
}

function renderReadme(cfg, stamp) {
  const lines = [`# ${cfg.product}`, ""];
  if (stamp.status !== "stable") {
    lines.push(
      "> **Intern udviklingspakke – ikke et færdigt produkt.** Må ikke leveres til kunder.",
      `> Status: ${stamp.status ?? "ukendt"}.`,
      "",
    );
  }
  lines.push(
    cfg.description,
    "",
    `- Version: ${stamp.version}`,
    `- API-version: ${stamp.apiVersion.major}.${stamp.apiVersion.minor}`,
  );
  if (stamp.bridgeVersion)
    lines.push(`- Bridge: ${stamp.bridgeVersion} (sha256:${stamp.bridgeChecksum})`);
  lines.push("", "## Krav", "");
  for (const d of cfg.requirements ?? cfg.dependencies) lines.push(`- ${d}`);
  if (cfg.optionalDependencies?.length) {
    lines.push("", "Valgfrie integrationer:", "");
    for (const d of cfg.optionalDependencies) lines.push(`- \`${d}\``);
  }
  lines.push(
    "",
    "## Åbne filer",
    "",
    "Konfiguration, sprogfiler, SQL, adapters og NUI er åbne og kan tilpasses. Listen står i `escrow_ignore` i `fxmanifest.lua`.",
    "",
    "## Licens",
    "",
    "Se `LICENSE`. Tredjepartskomponenter står i `THIRD-PARTY-NOTICES.md`. Ændringer står i `CHANGELOG.md`.",
  );
  return lines.join("\n") + "\n";
}

/**
 * Samler et produkt i hukommelsen. Skriver intet.
 * @param {string} root
 * @param {string} product
 * @returns {{ status: "built"|"skipped", reason?: string, files?: Map<string, Buffer>, stamp?: object }}
 */
export function assembleProduct(root, product) {
  if (!PRODUCT_NAME.test(product))
    throw new BuildError(`Ugyldigt produktnavn: ${JSON.stringify(product)}`);
  const srcDir = join(root, "resources", product);
  const cfgPath = join(srcDir, "build.json");
  if (!exists(cfgPath)) throw new BuildError(`${product}: build.json mangler`);
  const cfg = readJson(cfgPath);
  validateConfig(cfg, product);
  const files = new Map();
  const add = (path, data) => {
    assertSafeRelative(path);
    if (files.has(path)) throw new BuildError(`${product}: ${path} findes to gange i pakken`);
    files.set(path, Buffer.isBuffer(data) ? data : Buffer.from(data, "utf8"));
  };

  // --- Passthrough (sx-pacetrack, ADR-0019): kopieres uændret, ingen bridge og intet nyt manifest ---
  if (cfg.mode === "passthrough") {
    if (!exists(join(srcDir, "fxmanifest.lua"))) {
      return { status: "skipped", reason: cfg.pendingReason ?? "kilden er ikke importeret endnu" };
    }
    const exclude = [...ALWAYS_EXCLUDE, ...(cfg.exclude ?? [])];
    for (const path of listFiles(srcDir, { onSymlink: rejectLink(product) })) {
      if (!matchesAny(path, exclude)) add(path, readFileSync(join(srcDir, path)));
    }
    const version = readManifestVersion(files.get("fxmanifest.lua").toString("utf8"));
    if (!version) throw new BuildError(`${product}: fxmanifest.lua har ingen version`);
    const stamp = {
      product,
      version,
      mode: "passthrough",
      sourceChecksum: treeChecksum(toList(files)),
    };
    return { status: "built", files, stamp };
  }

  // --- Versioner ---
  const ver = readJson(join(srcDir, "version.json"));
  if (!SEMVER.test(ver.version ?? ""))
    throw new BuildError(`${product}: ugyldig produktversion "${ver.version}"`);
  const api = ver.apiVersion;
  if (!Number.isInteger(api?.major) || !Number.isInteger(api?.minor)) {
    throw new BuildError(`${product}: apiVersion skal være { major, minor } som heltal`);
  }

  // --- Databaseversion: schemaVersion skal svare til sidste migration (ADR-0037) ---
  const migManifest = join(srcDir, "sql/migrations/manifest.lua");
  if (exists(migManifest)) {
    const versions = [...readFileSync(migManifest, "utf8").matchAll(/version\s*=\s*(\d+)/g)].map(
      (m) => Number(m[1]),
    );
    const latest = versions.length ? Math.max(...versions) : 0;
    if (ver.schemaVersion !== latest) {
      throw new BuildError(
        `${product}: version.json schemaVersion (${ver.schemaVersion}) ≠ sidste migration (${latest})`,
      );
    }
  }

  // --- Produktets egne kildefiler ---
  const exclude = [...ALWAYS_EXCLUDE, ...(cfg.exclude ?? [])];
  for (const path of listFiles(srcDir, { onSymlink: rejectLink(product) })) {
    if (matchesAny(path, cfg.include) && !matchesAny(path, exclude))
      add(path, readFileSync(join(srcDir, path)));
  }

  // --- Locales ---
  if (cfg.locales) {
    const langs = {};
    for (const path of listFiles(join(srcDir, cfg.locales.dir), {
      onSymlink: rejectLink(product),
    })) {
      if (path.endsWith(".json"))
        langs[path.slice(0, -5)] = readFileSync(join(srcDir, cfg.locales.dir, path), "utf8");
    }
    if (Object.keys(langs).length > 0 || cfg.locales.required) {
      const errors = validateLocales(langs, cfg.locales.reference);
      if (errors.length) throw new BuildError(`${product}: locale-fejl\n  ${errors.join("\n  ")}`);
    }
  }

  // --- Bridge (vendoring fra packages/bridge, ADR-0002) ---
  let bridge = null;
  if (cfg.bridge) {
    const bridgeDir = join(root, "packages/bridge");
    const bridgeVersion = readJson(join(bridgeDir, "version.json")).version;
    if (!SEMVER.test(bridgeVersion ?? ""))
      throw new BuildError(`packages/bridge: ugyldig version "${bridgeVersion}"`);
    const selected = listFiles(bridgeDir, { onSymlink: rejectLink("packages/bridge") }).filter(
      (p) =>
        matchesAny(p, cfg.bridge.include) &&
        !matchesAny(p, ["tests/**", "**/README.md", "version.json"]),
    );
    for (const pattern of cfg.bridge.include) {
      if (!selected.some((p) => matchesAny(p, [pattern]))) {
        throw new BuildError(`${product}: bridge-mønsteret "${pattern}" matcher ingen filer`);
      }
    }
    const vendored = selected.map((p) => ({ path: p, data: readFileSync(join(bridgeDir, p)) }));
    const checksum = treeChecksum(vendored);
    for (const f of vendored) add(`bridge/${f.path}`, f.data);
    add("bridge/VERSION", `${bridgeVersion}\nsha256:${checksum}\n`);
    bridge = { version: bridgeVersion, checksum };
  }

  // --- Moduler (ADR-0044): Lua-moduler registreres i SxModules og listes som scripts ---
  if (cfg.modules) wrapModules(files, cfg.modules, product);

  // --- NUI-komponenter (vendoring fra packages/nui-shared) ---
  if (cfg.nui?.include?.length) {
    const nuiDir = join(root, "packages/nui-shared");
    const selected = listFiles(nuiDir, { onSymlink: rejectLink("packages/nui-shared") }).filter(
      (p) => matchesAny(p, cfg.nui.include) && !matchesAny(p, ["tests/**", "**/README.md"]),
    );
    for (const p of selected) add(`${cfg.nui.target}/${p}`, readFileSync(join(nuiDir, p)));
  }

  // --- Licenstekster og dokumentation ---
  add("LICENSE", readFileSync(join(root, cfg.license ?? "LICENSE")));
  add("THIRD-PARTY-NOTICES.md", renderNotices(root, product));
  for (const doc of cfg.docs ?? []) {
    if (matchesAny(doc.from, ["docs/architecture/**", "docs/research/**", "reference/**"])) {
      throw new BuildError(`${product}: ${doc.from} er intern dokumentation og må ikke leveres`);
    }
    const from = join(root, doc.from);
    if (isSymlink(from)) throw new BuildError(`${product}: ${doc.from} er et symbolsk link`);
    if (exists(from)) add(doc.to, readFileSync(from));
    else if (!doc.optional) throw new BuildError(`${product}: dokumentet ${doc.from} mangler`);
  }

  // --- Version, manifest og README ---
  const sourceChecksum = treeChecksum(toList(files));
  const stamp = {
    product,
    version: ver.version,
    apiVersion: { major: api.major, minor: api.minor },
    status: ver.status,
    schemaVersion: ver.schemaVersion,
    bridgeVersion: bridge?.version ?? null,
    bridgeChecksum: bridge?.checksum ?? null,
    sourceChecksum,
  };
  add("version.json", JSON.stringify(stamp, null, 2) + "\n");
  add("README.md", renderReadme(cfg, stamp));

  const all = [...files.keys(), "fxmanifest.lua"].sort();
  const pick = (patterns) => (patterns ?? []).flatMap((p) => all.filter((f) => matchesAny(f, [p])));
  const unique = (list) => [...new Set(list)];
  const manifest = renderManifest({
    name: product,
    description: cfg.description,
    author: cfg.author,
    version: ver.version,
    apiVersion: api,
    bridge,
    dependencies: cfg.dependencies,
    scripts: {
      shared: unique(pick(cfg.scripts.shared)),
      client: unique(pick(cfg.scripts.client)),
      server: unique(pick(cfg.scripts.server)),
    },
    uiPage: cfg.uiPage && files.has(cfg.uiPage) ? cfg.uiPage : null,
    // clientFilesLiteral: mønstre, der skrives uændret i fxmanifest (filer, kunden selv lægger ind, fx en lyd).
    files: unique([...pick(cfg.clientFiles), ...(cfg.clientFilesLiteral ?? [])]),
    escrowIgnore: all.filter((f) => f.endsWith(".lua") && matchesAny(f, cfg.escrowIgnore)),
  });
  add("fxmanifest.lua", manifest);

  return { status: "built", files, stamp };
}

const MODULE_NAME = /^[a-z0-9_]+(?:\.[a-z0-9_]+)*$/;
// Bootstrap-scriptet opretter selve modulindlæseren og kan derfor ikke selv være et modul.
const BOOTSTRAP = "bridge/core/bootstrap.lua";

/**
 * Modulnavnet for en fil i pakken: bridge/core/log.lua → packages.bridge.core.log (samme navn som i
 * kildetræet, så `require` virker ens i tests og på FXServer). config/config.lua → config.config.
 * @param {string} path
 */
export function moduleName(path) {
  const base = path.replace(/\.lua$/, "");
  const name = (path.startsWith("bridge/") ? `packages/${base}` : base).replaceAll("/", ".");
  if (!MODULE_NAME.test(name)) throw new BuildError(`${path}: ugyldigt modulnavn "${name}"`);
  return name;
}

/**
 * Pakker en Lua-fil ind som `SxModules.define('navn', function(require, ...) … end)` (ADR-0044).
 * Parameteren `require` er SX-indlæseren, så modulets egne `require`-kald finder de andre moduler uden at
 * bruge FiveMs globale `require`. Indpakningen står på samme linje som filens første linje, så linjenumre
 * i fejlmeldinger passer med kilden.
 * @param {string} name
 * @param {Buffer|string} source
 */
export function wrapModule(name, source) {
  let text = Buffer.isBuffer(source) ? source.toString("utf8") : source;
  if (text.charCodeAt(0) === 0xfeff) text = text.slice(1);
  if (text.startsWith("#"))
    throw new BuildError(`${name}: shebang-linje er ikke tilladt i et modul`);
  const end = text.endsWith("\n") ? "" : "\n";
  return `SxModules.define('${name}', function(require, ...) ${text}${end}end)\n`;
}

/**
 * @param {Map<string, Buffer>} files
 * @param {{ bridge?: boolean, product?: string[] }} modules
 * @param {string} product
 */
function wrapModules(files, modules, product) {
  for (const [path, data] of files) {
    if (!path.endsWith(".lua") || path === BOOTSTRAP) continue;
    const isBridge = path.startsWith("bridge/");
    const wanted = isBridge ? modules.bridge === true : matchesAny(path, modules.product ?? []);
    if (!wanted) continue;
    if (matchesAny(path, ["fxmanifest.lua", "sql/**"]))
      throw new BuildError(`${product}: ${path} kan ikke være et modul`);
    files.set(path, Buffer.from(wrapModule(moduleName(path), data), "utf8"));
  }
}

/** @param {Map<string, Buffer>} files */
function toList(files) {
  return [...files].map(([path, data]) => ({ path, data }));
}

/**
 * Bygger et produkt og skriver resource-mappe, ZIP, SHA-256 og rapport til outDir.
 * @param {{ root: string, product: string, outDir: string, zip?: boolean }} opts
 */
export function buildProduct({ root, product, outDir, zip = true }) {
  root = resolve(root);
  outDir = resolve(outDir);
  assertSafeOutDir(root, outDir);

  const result = assembleProduct(root, product);
  if (result.status === "skipped") return result;
  mkdirSync(outDir, { recursive: true }); // først efter kontrol af output-stien

  const problems = findForbidden(result.files, referenceHash(root));
  if (problems.length)
    throw new BuildError(`${product}: ulovligt indhold i pakken\n  ${problems.join("\n  ")}`);

  const resourceDir = join(outDir, product);
  // Eksisterende output, der er et symbolsk link, slettes eller overskrives aldrig.
  for (const target of [resourceDir, join(outDir, `${product}.build.json`)]) {
    if (isSymlink(target))
      throw new BuildError(`${target} er et symbolsk link. Build overskriver det ikke`);
  }
  rmSync(resourceDir, { recursive: true, force: true });
  for (const [path, data] of result.files) {
    const target = join(resourceDir, ...path.split("/"));
    if (!target.startsWith(resourceDir + sep)) throw new BuildError(`Ugyldig sti: ${path}`);
    mkdirSync(dirname(target), { recursive: true });
    writeFileSync(target, data);
  }

  const report = {
    ...result.stamp,
    files: [...result.files].map(([path, data]) => ({
      path,
      sha256: sha256(data),
      bytes: data.length,
    })),
  };
  let zipName = null;
  if (zip) {
    zipName = `${product}-${result.stamp.version}.zip`;
    for (const name of [zipName, `${zipName}.sha256`]) {
      if (isSymlink(join(outDir, name))) {
        throw new BuildError(`${name} er et symbolsk link. Build overskriver det ikke`);
      }
    }
    const zipData = createZip(
      [...result.files].map(([path, data]) => ({ path: `${product}/${path}`, data })),
    );
    writeFileSync(join(outDir, zipName), zipData);
    const zipHash = sha256(zipData);
    writeFileSync(join(outDir, `${zipName}.sha256`), `${zipHash}  ${zipName}\n`);
    report.package = { file: zipName, sha256: zipHash, bytes: zipData.length };
  }
  writeFileSync(join(outDir, `${product}.build.json`), JSON.stringify(report, null, 2) + "\n");
  return { status: "built", stamp: result.stamp, files: result.files, zipName, report };
}
