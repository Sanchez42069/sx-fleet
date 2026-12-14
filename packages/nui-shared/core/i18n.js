// Tekster fra ui:locale (ADR-0026). NUI har ingen hårdkodede tekster. Mangler en nøgle, vises nøglen selv.

export function createI18n() {
  let strings = {};
  let lang = "da";
  const t = (key, vars) => {
    const s = strings[key];
    if (typeof s !== "string") return key;
    if (!vars) return s;
    return s.replace(/\{(\w+)\}/g, (m, k) => (vars[k] === undefined ? m : String(vars[k])));
  };
  t.load = (next) => {
    strings = next?.strings && typeof next.strings === "object" ? next.strings : {};
    lang = typeof next?.lang === "string" ? next.lang : lang;
  };
  t.lang = () => lang;
  return t;
}
