// Generering af fxmanifest.lua (ADR-0038).

const luaString = (s) => `'${String(s).replace(/\\/g, "\\\\").replace(/'/g, "\\'")}'`;

const block = (key, values) =>
  values.length === 0 ? [] : [`${key} {`, ...values.map((v) => `    ${luaString(v)},`), "}", ""];

/**
 * @param {object} p
 * @param {string} p.name
 * @param {string} p.description
 * @param {string} p.author
 * @param {string} p.version
 * @param {{ major: number, minor: number }} p.apiVersion
 * @param {{ version: string, checksum: string } | null} p.bridge
 * @param {string[]} p.dependencies
 * @param {{ shared: string[], client: string[], server: string[] }} p.scripts
 * @param {string | null} p.uiPage
 * @param {string[]} p.files Filer, klienten skal downloade (NUI).
 * @param {string[]} p.escrowIgnore
 * @returns {string}
 */
export function renderManifest(p) {
  const lines = [
    "-- Genereret af tools/build (sx-police). Redigér ikke denne fil manuelt.",
    "fx_version 'cerulean'",
    "game 'gta5'",
    "lua54 'yes'",
    "",
    `name ${luaString(p.name)}`,
    `author ${luaString(p.author)}`,
    `description ${luaString(p.description)}`,
    `version ${luaString(p.version)}`,
    `sx_api_version ${luaString(`${p.apiVersion.major}.${p.apiVersion.minor}`)}`,
  ];
  if (p.bridge) {
    lines.push(`sx_bridge_version ${luaString(p.bridge.version)}`);
    lines.push(`sx_bridge_checksum ${luaString(`sha256:${p.bridge.checksum}`)}`);
  }
  lines.push("");
  lines.push(...block("dependencies", p.dependencies));
  lines.push(...block("shared_scripts", p.scripts.shared));
  lines.push(...block("client_scripts", p.scripts.client));
  lines.push(...block("server_scripts", p.scripts.server));
  if (p.uiPage) lines.push(`ui_page ${luaString(p.uiPage)}`, "");
  lines.push(...block("files", p.files));
  lines.push(...block("escrow_ignore", p.escrowIgnore));
  while (lines[lines.length - 1] === "") lines.pop();
  return lines.join("\n") + "\n";
}

/**
 * Læser `version '…'` fra en eksisterende fxmanifest.lua (bruges til passthrough-produkter).
 * @param {string} text
 */
export function readManifestVersion(text) {
  const m = /^\s*version\s*\(?\s*['"]([^'"]+)['"]/m.exec(text);
  return m ? m[1] : null;
}
