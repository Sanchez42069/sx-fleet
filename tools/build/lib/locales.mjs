// Validering af locale-filer (ADR-0026). Samme format som ox_lib: locales/<sprog>.json,
// flade nøgler med tekstværdier og referencer som ${nøgle}.

/**
 * @param {Record<string, string>} files Sprog → filindhold.
 * @param {string} reference Referencesproget (alle sprog skal have samme nøgler).
 * @returns {string[]} Fejl. Tom liste betyder gyldige filer.
 */
export function validateLocales(files, reference) {
  const errors = [];
  const parsed = {};
  for (const [lang, text] of Object.entries(files)) {
    let data;
    try {
      data = JSON.parse(text);
    } catch (e) {
      errors.push(`${lang}.json: ugyldig JSON (${e.message})`);
      continue;
    }
    if (typeof data !== "object" || data === null || Array.isArray(data)) {
      errors.push(`${lang}.json: skal være et objekt`);
      continue;
    }
    for (const [key, value] of Object.entries(data)) {
      if (typeof value !== "string") errors.push(`${lang}.json: "${key}" skal være tekst`);
      else if (value.trim() === "") errors.push(`${lang}.json: "${key}" er tom`);
    }
    parsed[lang] = data;
  }

  if (!(reference in files)) {
    errors.push(`Referencesproget ${reference}.json mangler`);
    return errors;
  }
  const ref = parsed[reference];
  if (!ref) return errors;

  for (const [lang, data] of Object.entries(parsed)) {
    for (const key of Object.keys(ref)) {
      if (!(key in data))
        errors.push(`${lang}.json: mangler nøglen "${key}" (findes i ${reference}.json)`);
    }
    for (const key of Object.keys(data)) {
      if (!(key in ref))
        errors.push(`${lang}.json: ukendt nøgle "${key}" (findes ikke i ${reference}.json)`);
    }
    for (const [key, value] of Object.entries(data)) {
      if (typeof value !== "string") continue;
      for (const m of value.matchAll(/\$\{([^}]+)\}/g)) {
        if (!(m[1] in data))
          errors.push(`${lang}.json: "${key}" henviser til ukendt nøgle \${${m[1]}}`);
      }
    }
  }
  return errors.sort();
}
