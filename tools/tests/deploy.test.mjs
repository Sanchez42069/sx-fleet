// Tests af test-server/tools/sx-deploy.sh (fase 0.8). Kører scriptet med --from mod en fiktiv server.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  symlinkSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, test } from "node:test";
import { fileURLToPath } from "node:url";
import { sha256 } from "../build/lib/files.mjs";
import { createZip } from "../build/lib/zip.mjs";

const script = fileURLToPath(new URL("../../test-server/tools/sx-deploy.sh", import.meta.url));
const haveTools = ["bash", "unzip", "sha256sum"].every((c) => !spawnSync(c, ["--version"]).error);
const havePython = !spawnSync("python3", ["--version"]).error;

let dir;
const paths = () => ({
  target: join(dir, "server-data/resources/[sx]"),
  backups: join(dir, "sx-backups"),
  artifacts: join(dir, "artifacts"),
  env: join(dir, "sx-deploy.env"),
});

const writePackage = (product, version, files, { badHash = false } = {}) => {
  const { artifacts } = paths();
  mkdirSync(artifacts, { recursive: true });
  const zip = createZip(
    Object.entries(files).map(([path, data]) => ({ path, data: Buffer.from(data) })),
  );
  const name = `${product}-${version}.zip`;
  writeFileSync(join(artifacts, name), zip);
  writeFileSync(
    join(artifacts, `${name}.sha256`),
    `${badHash ? "0".repeat(64) : sha256(zip)}  ${name}\n`,
  );
};

const product = (name, version) => ({
  [`${name}/fxmanifest.lua`]: `fx_version 'cerulean'\nversion '${version}'\n`,
  [`${name}/README.md`]: "Intern udviklingspakke",
});

const run = (...args) => runWith({}, ...args);
const runWith = (extraEnv, ...args) => {
  const r = spawnSync("bash", [script, ...args], {
    env: { ...process.env, SX_DEPLOY_ENV: paths().env, ...extraEnv },
    encoding: "utf8",
  });
  return { code: r.status, out: r.stdout + r.stderr };
};

// PATH uden de navngivne programmer: symlinks til alle andre programmer i systemets standardmapper.
const systemDirs = ["/usr/local/sbin", "/usr/local/bin", "/usr/sbin", "/usr/bin", "/sbin", "/bin"];
const pathWithout = (...missing) => {
  const bin = join(dir, "bin-uden-" + missing.join("-"));
  mkdirSync(bin);
  for (const d of systemDirs) {
    if (!existsSync(d)) continue;
    const names = readdirSync(d);
    for (const n of names) {
      if (missing.includes(n) || existsSync(join(bin, n))) continue;
      try {
        symlinkSync(join(d, n), join(bin, n));
      } catch {
        // ignoreres (fx dubletter)
      }
    }
  }
  return bin;
};

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "sx-deploy-"));
  const p = paths();
  mkdirSync(p.target, { recursive: true });
  mkdirSync(join(dir, "server-data/resources/[esx]/es_extended"), { recursive: true });
  writeFileSync(
    join(dir, "server-data/resources/[esx]/es_extended/fxmanifest.lua"),
    "-- kundens\n",
  );
  writeFileSync(
    p.env,
    `SX_TARGET_DIR="${p.target}"\nSX_BACKUP_DIR="${p.backups}"\nSX_PRODUCTS="sx-andet sx-fleet"\nSX_KEEP_BACKUPS=2\n`,
  );
});
afterEach(() => rmSync(dir, { recursive: true, force: true }));

test("nægter at køre uden markøren .sx-test-server", { skip: !haveTools }, () => {
  writePackage("sx-fleet", "0.0.1", product("sx-fleet", "0.0.1"));
  const r = run("--from", paths().artifacts, "--product", "sx-fleet");
  assert.notEqual(r.code, 0);
  assert.match(r.out, /kører kun på testservere/);
  assert.equal(existsSync(join(paths().target, "sx-fleet")), false);
});

test(
  "installerer, laver backup, logger og rører ikke andre resources",
  { skip: !haveTools },
  () => {
    const p = paths();
    writeFileSync(join(p.target, ".sx-test-server"), "test\n");
    writePackage("sx-fleet", "0.0.1", product("sx-fleet", "0.0.1"));
    writePackage("sx-andet", "0.0.1", product("sx-andet", "0.0.1"));
    let r = run("--from", p.artifacts);
    assert.equal(r.code, 0, r.out);
    assert.match(readFileSync(join(p.target, "sx-andet/fxmanifest.lua"), "utf8"), /0\.0\.1/);

    rmSync(p.artifacts, { recursive: true });
    writePackage("sx-fleet", "0.0.2", product("sx-fleet", "0.0.2"));
    r = run("--from", p.artifacts, "--product", "sx-fleet");
    assert.equal(r.code, 0, r.out);
    assert.match(readFileSync(join(p.target, "sx-fleet/fxmanifest.lua"), "utf8"), /0\.0\.2/);
    assert.match(readFileSync(join(p.target, "sx-andet/fxmanifest.lua"), "utf8"), /0\.0\.1/);
    assert.equal(readdirSync(p.backups).filter((d) => d.startsWith("sx-fleet-")).length, 1);
    assert.equal(
      readFileSync(join(dir, "server-data/resources/[esx]/es_extended/fxmanifest.lua"), "utf8"),
      "-- kundens\n",
    );
    assert.equal(readFileSync(join(p.target, ".sx-deployed"), "utf8").trim().split("\n").length, 3);

    r = run("--rollback", "sx-fleet");
    assert.equal(r.code, 0, r.out);
    assert.match(readFileSync(join(p.target, "sx-fleet/fxmanifest.lua"), "utf8"), /0\.0\.1/);
  },
);

test("forkert SHA-256 afvises, og intet ændres", { skip: !haveTools }, () => {
  const p = paths();
  writeFileSync(join(p.target, ".sx-test-server"), "test\n");
  writePackage("sx-fleet", "0.0.1", product("sx-fleet", "0.0.1"), { badHash: true });
  const r = run("--from", p.artifacts, "--product", "sx-fleet");
  assert.notEqual(r.code, 0);
  assert.match(r.out, /SHA-256 passer ikke/);
  assert.equal(existsSync(join(p.target, "sx-fleet")), false);
});

test("pakker med filer uden for produktmappen afvises", { skip: !haveTools }, () => {
  const p = paths();
  writeFileSync(join(p.target, ".sx-test-server"), "test\n");
  writePackage("sx-fleet", "0.0.1", {
    ...product("sx-fleet", "0.0.1"),
    "es_extended/server.lua": "ondt",
  });
  let r = run("--from", p.artifacts, "--product", "sx-fleet");
  assert.notEqual(r.code, 0);
  assert.match(r.out, /uden for sx-fleet/);
  rmSync(p.artifacts, { recursive: true });
  writePackage("sx-fleet", "0.0.1", {
    ...product("sx-fleet", "0.0.1"),
    "sx-fleet/../../x.lua": "ondt",
  });
  r = run("--from", p.artifacts, "--product", "sx-fleet");
  assert.notEqual(r.code, 0);
  assert.match(r.out, /ugyldig sti/);
});

test("ukendte produkter og backup i målmappen afvises", { skip: !haveTools }, () => {
  const p = paths();
  writeFileSync(join(p.target, ".sx-test-server"), "test\n");
  let r = run("--from", p.artifacts, "--product", "es_extended");
  assert.match(r.out, /Ugyldigt produktnavn/);
  r = run("--from", p.artifacts, "--product", "sx-pacetrack");
  assert.match(r.out, /står ikke i SX_PRODUCTS/);
  writeFileSync(
    p.env,
    `SX_TARGET_DIR="${p.target}"\nSX_BACKUP_DIR="${join(p.target, "backup")}"\n`,
  );
  r = run("--from", p.artifacts);
  assert.match(r.out, /Backupmappen må ikke ligge i målmappen/);
});

test(
  "uden unzip bruges python3 med samme kontroller (testserveren har ikke unzip)",
  { skip: !haveTools || !havePython },
  () => {
    const p = paths();
    writeFileSync(join(p.target, ".sx-test-server"), "test\n");
    writePackage("sx-fleet", "0.0.3", product("sx-fleet", "0.0.3"));
    const env = { PATH: pathWithout("unzip") };
    let r = runWith(env, "--from", p.artifacts, "--product", "sx-fleet");
    assert.equal(r.code, 0, r.out);
    assert.match(readFileSync(join(p.target, "sx-fleet/fxmanifest.lua"), "utf8"), /0\.0\.3/);

    rmSync(p.artifacts, { recursive: true });
    writePackage("sx-fleet", "0.0.4", {
      ...product("sx-fleet", "0.0.4"),
      "es_extended/server.lua": "ondt",
    });
    r = runWith(env, "--from", p.artifacts, "--product", "sx-fleet");
    assert.notEqual(r.code, 0);
    assert.match(r.out, /uden for sx-fleet/);
    assert.match(readFileSync(join(p.target, "sx-fleet/fxmanifest.lua"), "utf8"), /0\.0\.3/);
  },
);

test("uden unzip og python3 stopper scriptet med en klar besked", { skip: !haveTools }, () => {
  const p = paths();
  writeFileSync(join(p.target, ".sx-test-server"), "test\n");
  writePackage("sx-fleet", "0.0.1", product("sx-fleet", "0.0.1"));
  const r = runWith({ PATH: pathWithout("unzip", "python3") }, "--from", p.artifacts);
  assert.notEqual(r.code, 0);
  assert.match(r.out, /Hverken unzip eller python3/);
  assert.equal(existsSync(join(p.target, "sx-fleet")), false);
});

test("som standard slettes ingen backups (SX_KEEP_BACKUPS ikke sat)", { skip: !haveTools }, () => {
  const p = paths();
  writeFileSync(p.env, `SX_TARGET_DIR="${p.target}"\nSX_BACKUP_DIR="${p.backups}"\n`);
  writeFileSync(join(p.target, ".sx-test-server"), "test\n");
  for (const v of ["0.0.1", "0.0.2", "0.0.3", "0.0.4", "0.0.5"]) {
    rmSync(p.artifacts, { recursive: true, force: true });
    writePackage("sx-fleet", v, product("sx-fleet", v));
    const r = run("--from", p.artifacts, "--product", "sx-fleet");
    assert.equal(r.code, 0, r.out);
    assert.doesNotMatch(r.out, /backup fjernet/);
  }
  assert.equal(readdirSync(p.backups).filter((d) => d.startsWith("sx-fleet-")).length, 4);
});

test(
  "den installerede config bevares ved opdatering (ADR-0053), --reset-config erstatter den",
  { skip: !haveTools },
  () => {
    const p = paths();
    writeFileSync(join(p.target, ".sx-test-server"), "test\n");
    const withConfig = (version, config) => ({
      ...product("sx-andet", version),
      "sx-andet/config/config.lua": config,
    });
    writePackage("sx-andet", "0.0.1", withConfig("0.0.1", "return { pakke = 1 }\n"));
    let r = run("--from", p.artifacts, "--product", "sx-andet");
    assert.equal(r.code, 0, r.out);
    const cfg = join(p.target, "sx-andet/config/config.lua");
    writeFileSync(cfg, "return { min = true }\n");
    rmSync(p.artifacts, { recursive: true });
    writePackage("sx-andet", "0.0.2", withConfig("0.0.2", "return { pakke = 2 }\n"));
    r = run("--from", p.artifacts, "--product", "sx-andet");
    assert.equal(r.code, 0, r.out);
    assert.match(r.out, /config\/config\.lua bevaret/);
    assert.equal(readFileSync(cfg, "utf8"), "return { min = true }\n");
    assert.equal(
      readFileSync(join(p.target, "sx-andet/config/config.default.lua"), "utf8"),
      "return { pakke = 2 }\n",
    );
    assert.match(readFileSync(join(p.target, "sx-andet/fxmanifest.lua"), "utf8"), /0\.0\.2/);
    r = run("--from", p.artifacts, "--product", "sx-andet", "--reset-config");
    assert.equal(r.code, 0, r.out);
    assert.equal(readFileSync(cfg, "utf8"), "return { pakke = 2 }\n");
  },
);

test(
  "alle kundens konfigurationsfiler bevares, også egne filer (sx-fleet ADR-0006)",
  { skip: !haveTools },
  () => {
    const p = paths();
    writeFileSync(join(p.target, ".sx-test-server"), "test\n");
    const pkg = (version) => ({
      ...product("sx-fleet", version),
      "sx-fleet/config/config.lua": `return { pakke = "${version}" }\n`,
      "sx-fleet/config/access_custom.lua": `return { pakke = "${version}" }\n`,
      "sx-fleet/config/garage.lua": `return { pakke = "${version}" }\n`,
    });
    writePackage("sx-fleet", "0.0.1", pkg("0.0.1"));
    let r = run("--from", p.artifacts, "--product", "sx-fleet");
    assert.equal(r.code, 0, r.out);
    const dir = join(p.target, "sx-fleet/config");
    writeFileSync(join(dir, "config.lua"), "return { kunde = 1 }\n");
    writeFileSync(join(dir, "garage.lua"), "return { kunde = 2 }\n");
    writeFileSync(join(dir, "adapters_custom.lua"), "return { kunde = 3 }\n");
    mkdirSync(join(dir, "sounds"), { recursive: true });
    writeFileSync(join(dir, "sounds", "keys.mp3"), "lyd");
    rmSync(p.artifacts, { recursive: true });
    writePackage("sx-fleet", "0.0.2", pkg("0.0.2"));
    r = run("--from", p.artifacts, "--product", "sx-fleet");
    assert.equal(r.code, 0, r.out);
    assert.equal(readFileSync(join(dir, "config.lua"), "utf8"), "return { kunde = 1 }\n");
    assert.equal(readFileSync(join(dir, "garage.lua"), "utf8"), "return { kunde = 2 }\n");
    assert.equal(readFileSync(join(dir, "adapters_custom.lua"), "utf8"), "return { kunde = 3 }\n");
    assert.equal(
      readFileSync(join(dir, "sounds", "keys.mp3"), "utf8"),
      "lyd",
      "config/sounds/ bevares",
    );
    assert.equal(
      readFileSync(join(dir, "access_custom.lua"), "utf8"),
      'return { pakke = "0.0.1" }\n',
    );
    assert.equal(
      readFileSync(join(dir, "garage.default.lua"), "utf8"),
      'return { pakke = "0.0.2" }\n',
    );
    assert.equal(
      readFileSync(join(dir, "config.default.lua"), "utf8"),
      'return { pakke = "0.0.2" }\n',
    );
  },
);
