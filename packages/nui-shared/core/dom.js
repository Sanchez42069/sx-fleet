// Små DOM-hjælpere. Al tekst fra tilstand og locales escapes, før den kommer i HTML.

const ENT = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" };

/** Escaper tekst til HTML. */
export function esc(value) {
  return String(value ?? "").replace(/[&<>"']/g, (c) => ENT[c]);
}

/** Sætter innerHTML kun, når den har ændret sig (ingen unødvendig gentegning). */
export function patchHTML(el, html) {
  if (el && el.__sxHtml !== html) {
    el.innerHTML = html;
    el.__sxHtml = html;
    return true;
  }
  return false;
}
