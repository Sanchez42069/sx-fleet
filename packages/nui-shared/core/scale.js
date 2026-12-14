// Skalering af enheden (nui-modulplan afsnit 7): enheden er altid 1100×954 logiske pixels og skaleres som én
// helhed. Proportionerne ændres aldrig. Placeringen følger anchor.

export const DEVICE = { width: 1100, height: 954 };
const ANCHORS = ["center", "bottom-right", "bottom-left", "top-right", "top-left", "bottom", "top"];

/**
 * @param {{ width: number, height: number }} viewport
 * @param {{ maxScale?: number, userScale?: number, margin?: number, anchor?: string }} [opts]
 * @returns {{ scale: number, left: number, top: number }}
 */
export function fit(viewport, opts = {}) {
  const margin = opts.margin ?? 16;
  const availW = Math.max(1, viewport.width - margin * 2);
  const availH = Math.max(1, viewport.height - margin * 2);
  const fitScale = Math.min(availW / DEVICE.width, availH / DEVICE.height);
  // Spillerens faktor (userScale) ganges på serverens størrelse, men enheden er aldrig større end skærmen.
  const scale = Math.max(
    0.2,
    Math.min(fitScale, Math.min(fitScale, opts.maxScale ?? 1) * (opts.userScale ?? 1)),
  );
  const w = DEVICE.width * scale;
  const h = DEVICE.height * scale;
  const anchor = ANCHORS.includes(opts.anchor) ? opts.anchor : "center";
  const x = {
    left: margin,
    center: (viewport.width - w) / 2,
    right: viewport.width - w - margin,
  };
  const y = {
    top: margin,
    center: (viewport.height - h) / 2,
    bottom: viewport.height - h - margin,
  };
  const horiz = anchor.endsWith("left") ? "left" : anchor.endsWith("right") ? "right" : "center";
  const vert = anchor.startsWith("top") ? "top" : anchor.startsWith("bottom") ? "bottom" : "center";
  return {
    scale: Math.round(scale * 1000) / 1000,
    left: Math.round(x[horiz]),
    top: Math.round(y[vert]),
  };
}
