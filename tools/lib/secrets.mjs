// Søgning efter hemmeligheder i filer (fase 0.7). Kun mønstre med høj sikkerhed, så kontrollen
// ikke giver falske alarmer på fx testdatabasens adgangskode i CI.

/** @type {{ id: string, re: RegExp }[]} */
export const SECRET_PATTERNS = [
  { id: "privat nøgle", re: /-----BEGIN (?:RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----/ },
  { id: "Cfx-licensnøgle", re: /\bcfxk_[A-Za-z0-9_]{10,}/ },
  { id: "sv_licenseKey med værdi", re: /\bsv_licenseKey\s+["']?[A-Za-z0-9_]{16,}/ },
  { id: "Steam Web API-nøgle", re: /\bsteam_webApiKey\s+["']?[A-Fa-f0-9]{32}\b/ },
  { id: "databaseforbindelse med adgangskode", re: /\bmysql:\/\/[^:/\s"'@]+:[^@\s"']+@/ },
  {
    id: "mysql_connection_string med adgangskode",
    re: /mysql_connection_string\s+["'][^"']*password=[^;"']+/i,
  },
  { id: "GitHub-token", re: /\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})/ },
  {
    id: "Discord-webhook",
    re: /https:\/\/(?:ptb\.|canary\.)?discord(?:app)?\.com\/api\/webhooks\/\d+\/[\w-]{20,}/,
  },
  { id: "AWS-adgangsnøgle", re: /\bAKIA[0-9A-Z]{16}\b/ },
];

// Filer, der aldrig må være i repositoryet eller en pakke.
export const SECRET_FILES = [
  /(^|\/)\.env(\.[^/]*)?$/,
  /(^|\/)server\.cfg$/,
  /\.(pem|key|p12|pfx)$/,
  /(^|\/)license_key[^/]*$/,
];

const ALLOWED_FILES = [/(^|\/)\.env\.example$/, /(^|\/)server\.cfg\.example$/];

/**
 * @param {{ path: string, data: Buffer }[]} files
 * @returns {string[]} Fund som "sti: beskrivelse" (uden selve værdien).
 */
export function findSecrets(files) {
  const found = [];
  for (const { path, data } of files) {
    if (SECRET_FILES.some((re) => re.test(path)) && !ALLOWED_FILES.some((re) => re.test(path))) {
      found.push(`${path}: fil med hemmeligheder må ikke versioneres eller leveres`);
    }
    if (data.includes(0)) continue; // binær fil
    const text = data.toString("utf8");
    for (const { id, re } of SECRET_PATTERNS) {
      if (re.test(text)) found.push(`${path}: ${id}`);
    }
  }
  return found.sort();
}
