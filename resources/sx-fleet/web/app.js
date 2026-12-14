// sx-fleet portal (F0): skallen fra simulation S14 uden testpanel. Viser kun det, serveren har afgjort.
// Tekster kommer fra ui:locale (ingen hårdkodede tekster). Al tekst escapes.
import { createBus } from "./shared/core/bus.js";
import { createI18n } from "./shared/core/i18n.js";
import { esc, patchHTML } from "./shared/core/dom.js";

const resource = typeof GetParentResourceName === "function" ? GetParentResourceName() : "sx-fleet";
const bus = createBus({ resource, target: window });
const t = createI18n();
const $ = (id) => document.getElementById(id);

const IC = {
  overview:
    '<rect x="3.5" y="3.5" width="7" height="7" rx="1.5"/><rect x="13.5" y="3.5" width="7" height="7" rx="1.5"/><rect x="3.5" y="13.5" width="7" height="7" rx="1.5"/><rect x="13.5" y="13.5" width="7" height="7" rx="1.5"/>',
  vehicles:
    '<path d="M5 16h14M6.5 16l1.6-5.2A2 2 0 0110 9.4h4a2 2 0 011.9 1.4l1.6 5.2M4 16v2.5h3V16M17 16v2.5h3V16"/><circle cx="8" cy="13.5" r=".6"/><circle cx="16" cy="13.5" r=".6"/>',
  workshop:
    '<path d="M14.7 6.3a4 4 0 00-5.4 5.4L3.5 17.5l3 3 5.8-5.8a4 4 0 005.4-5.4l-2.5 2.5-2.4-.6-.6-2.4z"/>',
  settings:
    '<circle cx="12" cy="12" r="3"/><path d="M12 3.5v2.2M12 18.3v2.2M3.5 12h2.2M18.3 12h2.2M6 6l1.6 1.6M16.4 16.4L18 18M6 18l1.6-1.6M16.4 7.6L18 6"/>',
  materiel: '<path d="M4 8l8-4 8 4-8 4-8-4z"/><path d="M4 8v8l8 4 8-4V8"/><path d="M12 12v8"/>',
  chev: '<path d="M9 6l6 6-6 6"/>',
  left: '<path d="M15 6l-6 6 6 6"/>',
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
};
const ic = (k) => `<svg class="i" viewBox="0 0 24 24">${IC[k]}</svg>`;
// Neutralt mærke fra S14. Ingen myndighedslogoer.
const NEUTRAL =
  '<svg viewBox="0 0 46 52" aria-hidden="true"><rect x="3" y="5" width="40" height="40" rx="10" fill="#14284b"/><path d="M13 20h20M13 26h14M13 32h20" stroke="#fff" stroke-width="2.6" stroke-linecap="round"/></svg>';

const state = {
  actions: {},
  org: {},
  page: "overview",
  theme: "light",
  vehicles: null,
  veh: null,
  catalog: null,
  mview: "catalog",
  cm: null,
};

function loadTheme() {
  try {
    return localStorage.getItem("sx-fleet:theme") === "dark" ? "dark" : "light";
  } catch {
    return "light";
  }
}
function saveTheme(v) {
  try {
    localStorage.setItem("sx-fleet:theme", v);
  } catch {
    /* lagring er en bekvemmelighed */
  }
}

function render() {
  $("frame").dataset.ui = state.theme;
  document.documentElement.lang = t.lang();
  const org = state.org;
  patchHTML(
    $("logo"),
    org.logo && /^[\w.-]+\.(png|svg|jpg)$/i.test(org.logo)
      ? `<img src="brand/${esc(org.logo)}" alt="">`
      : NEUTRAL,
  );
  $("orgName").textContent = org.name || t("nui.portal.title");
  $("orgUnit").textContent = org.unit || "";
  const view = state.actions["fleet.view"] === true;
  const pages = ["overview"]
    .concat(view ? ["vehicles", "materiel"] : [])
    .concat(["workshop", "settings"]);
  patchHTML(
    $("nav"),
    pages
      .map(
        (p) =>
          `<button type="button" data-page="${p}" ${p === state.page ? 'aria-current="page"' : ""}>${ic(p)}<span>${esc(t(`nui.nav.${p}`))}</span></button>`,
      )
      .join(""),
  );
  patchHTML(
    $("theme"),
    ["light", "dark"]
      .map(
        (v) =>
          `<button type="button" data-theme="${v}" aria-pressed="${v === state.theme}">${esc(t(`nui.theme.${v}`))}</button>`,
      )
      .join(""),
  );
  patchHTML($("close"), `${ic("close")}<span>${esc(t("nui.portal.close"))}</span>`);
  $("pT").textContent = t(`nui.nav.${state.page}`);
  $("pS").textContent = state.org.name || t("nui.portal.title");
  if (state.page === "vehicles") return patchHTML($("pB"), pgVehicles());
  if (state.page === "materiel") return patchHTML($("pB"), pgMateriel());
  const rows = Object.keys(state.actions)
    .sort()
    .map((a) => {
      const yes = state.actions[a] === true;
      return `<tr><td>${esc(t(`nui.action.${a}`))}</td><td><span class="allow${yes ? " yes" : ""}">${esc(t(yes ? "nui.portal.allowed" : "nui.portal.denied"))}</span></td></tr>`;
    })
    .join("");
  patchHTML(
    $("pB"),
    `<section class="card"><div class="chead"><h2>${esc(t("nui.portal.foundation"))}</h2></div>` +
      `<p style="padding:0 24px 18px;margin:0;color:var(--mut)">${esc(t("nui.portal.foundation_text"))}</p></section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.portal.access"))}</h2></div>` +
      `<div class="scroll"><table><tbody>${rows}</tbody></table></div></section>`,
  );
}

// Portalens sider (F5, kun visning) ---------------------------------------------------------------------

const DOT = {
  available: "ok",
  mine: "iss",
  issued: "iss",
  workshop: "warn",
  not_ready: "warn",
  service_due: "warn",
  equipment_required: "warn",
  destroyed: "bad",
  clarify: "bad",
};

function statusDot(v) {
  const text =
    v.status === "issued"
      ? t("nui.term.status.issued", { name: v.holder || "" })
      : t(`nui.term.status.${v.status}`);
  return `<span class="dot ${DOT[v.status] || "neu"}">${esc(text)}</span>`;
}

const kv = (rows) =>
  `<dl class="kv">${rows.map(([k, val]) => `<dt>${esc(t(k))}</dt><dd>${val}</dd>`).join("")}</dl>`;
const head = (cols) =>
  `<thead><tr>${cols.map(([k, cls]) => `<th${cls ? ` class="${cls}"` : ""}>${k ? esc(t(k)) : ""}</th>`).join("")}</tr></thead>`;
const empty = (key) => `<div class="empty"><span>${esc(t(key))}</span></div>`;
const num = (x) => esc(Number(x || 0).toLocaleString(t.lang(), { maximumFractionDigits: 1 }));

function compatKey(e) {
  if (e.compat === "fixed") return "fixed";
  return e.installed ? "retrofit" : "available";
}

function funcDot(e) {
  const f = !e.installed ? "none" : e.func;
  const cls = f === "ok" ? "ok" : f === "fault" ? "bad" : "neu";
  return (
    `<span class="dot ${cls}">${esc(t(`nui.term.eq.func.${f}`))}</span>` +
    (f === "fault" && e.text ? `<small class="fdesc">${esc(e.text)}</small>` : "")
  );
}

function equipmentTable(list) {
  if (!list.length) return empty("nui.term.eq.none");
  return (
    `<div class="scroll"><table class="plain">${head([["nui.term.eq.item"], ["nui.term.eq.compat"], ["nui.term.eq.func"]])}<tbody>` +
    list
      .map(
        (e) =>
          `<tr><td>${esc(e.label)}${e.required ? `<small class="fdesc">${esc(t("nui.term.eq.req_yes"))}</small>` : ""}</td>` +
          `<td>${esc(t(`nui.term.eq.compat.${compatKey(e)}`))}</td><td>${funcDot(e)}</td></tr>`,
      )
      .join("") +
    `</tbody></table></div>`
  );
}

function kitTable(list) {
  if (!list.length) return empty("nui.term.kit.none");
  return (
    `<div class="scroll"><table class="plain">${head([["nui.term.kit.item"], ["nui.term.kit.quantity", "r"], ["nui.term.kit.damaged", "r"], ["nui.term.kit.standard", "r"]])}<tbody>` +
    list
      .map(
        (k) =>
          `<tr><td>${esc(k.label)}</td><td class="r num">${num(k.quantity)}</td>` +
          `<td class="r num">${num(k.damaged)}</td><td class="r num">${num(k.standard)}</td></tr>`,
      )
      .join("") +
    `</tbody></table></div>`
  );
}

async function load(name, key) {
  const reply = await bus.send(name);
  state[key] = reply.ok ? reply.data?.[key] || [] : [];
  render();
}

function pgVehicles() {
  if (!state.vehicles) {
    load("portal:vehicles", "vehicles");
    return empty("nui.p.loading");
  }
  const v = state.veh && state.vehicles.find((x) => x.unit === state.veh);
  if (v) return pgRecord(v);
  if (!state.vehicles.length)
    return `<section class="card">${empty("nui.p.no_vehicles")}</section>`;
  return (
    `<section class="card"><div class="scroll"><table>${head([["nui.term.unit"], ["nui.p.model"], ["nui.p.category"], ["nui.term.plate"], ["nui.p.station"], ["nui.term.status"], [""]])}<tbody>` +
    state.vehicles
      .map(
        (x) =>
          `<tr data-veh="${esc(x.unit)}" tabindex="0"><td class="vn">${esc(x.unit)}</td><td>${esc(x.model)}</td>` +
          `<td>${esc(x.category)}</td><td class="num">${esc(x.plate)}</td><td>${esc(x.station || "–")}</td>` +
          `<td>${statusDot(x)}</td><td class="go">${ic("chev")}</td></tr>`,
      )
      .join("") +
    `</tbody></table></div></section>`
  );
}

function pgRecord(v) {
  const base = kv([
    ["nui.term.unit", esc(v.unit)],
    ["nui.p.vin", `<span class="mono">${esc(v.vin)}</span>`],
    ["nui.term.plate", `<span class="num">${esc(v.plate)}</span>`],
    ["nui.p.category", esc(v.category)],
    ["nui.p.model", esc(v.model)],
    ["nui.p.station", esc(v.station || "–") + (v.space ? " · " + esc(v.space) : "")],
    ["nui.p.km", `<span class="num">${num(v.odometerKm)} km</span>`],
    [
      "nui.p.fuel",
      typeof v.fuel === "number" ? `<span class="num">${num(Math.round(v.fuel))} %</span>` : "–",
    ],
  ]);
  const kitFoot =
    v.kitShort > 0
      ? t("nui.term.note.kit_short", { n: v.kitShort })
      : (v.kit || []).length
        ? t("nui.p.kit_ok")
        : "";
  return (
    `<button type="button" class="back" data-back="vehicles">${ic("left")} ${esc(t("nui.nav.vehicles"))}</button>` +
    `<section class="card"><div class="vhead"><div><h2>${esc(v.unit)}</h2><p>${esc(v.model)} · ${esc(v.plate)}</p></div>${statusDot(v)}</div></section>` +
    `<div class="cols"><section class="card"><div class="chead"><h2>${esc(t("nui.p.base"))}</h2></div>${base}</section>` +
    `<div class="stack2"><section class="card"><div class="chead"><h2>${esc(t("nui.term.eq.item"))}</h2></div>${equipmentTable(v.equipment || [])}</section>` +
    `<section class="card"><div class="chead"><h2>${esc(t("nui.term.kit.item"))}</h2></div>${kitTable(v.kit || [])}` +
    (kitFoot ? `<div class="tfoot">${esc(kitFoot)}</div>` : "") +
    `</section></div></div>`
  );
}

function pgMateriel() {
  if (!state.catalog) {
    load("portal:catalog", "catalog");
    return empty("nui.p.loading");
  }
  const c = state.catalog;
  const views = [
    ["catalog", "nui.p.mv_catalog"],
    ["equip", "nui.p.mv_equip"],
    ["kit", "nui.p.mv_kit"],
  ];
  const bar =
    `<div class="wtabs"><div class="seg lg" role="tablist">` +
    views
      .map(
        ([k, l]) =>
          `<button type="button" role="tab" data-mview="${k}" aria-pressed="${state.mview === k}">${esc(t(l))}</button>`,
      )
      .join("") +
    `</div></div>`;
  const foot = `<div class="tfoot">${esc(t("nui.p.cat_hint"))}</div>`;
  if (state.mview === "equip" || state.mview === "kit") {
    const list = state.mview === "equip" ? c.equipment || [] : c.kit || [];
    return (
      bar +
      `<section class="card"><div class="scroll"><table class="plain">${head([[state.mview === "equip" ? "nui.term.eq.item" : "nui.term.kit.item"], ["nui.p.id"]])}<tbody>` +
      list
        .map((x) => `<tr><td>${esc(x.label)}</td><td class="mono">${esc(x.id)}</td></tr>`)
        .join("") +
      `</tbody></table></div>${foot}</section>`
    );
  }
  const m = state.cm && (c.models || []).find((x) => x.model === state.cm);
  if (m) return pgProfile(c, m);
  return (
    bar +
    `<section class="card"><div class="scroll"><table>${head([["nui.p.model"], ["nui.p.category"], ["nui.p.profile"], ["nui.p.count", "r"], [""]])}<tbody>` +
    (c.models || [])
      .map(
        (x) =>
          `<tr data-cm="${esc(x.model)}" tabindex="0"><td class="mono"><b>${esc(x.model)}</b></td>` +
          `<td>${esc((x.categories || []).join(", ") || "–")}</td>` +
          `<td>${esc(t(x.profile === "default" ? "nui.p.profile_default" : "nui.p.profile_own"))}</td>` +
          `<td class="r num">${num(x.vehicles)}</td><td class="go">${ic("chev")}</td></tr>`,
      )
      .join("") +
    `</tbody></table></div>${foot}</section>`
  );
}

function pgProfile(c, m) {
  const p = (c.profiles || {})[m.profile] || { equipment: [], kit: [] };
  const label = (list, id) => (list.find((x) => x.id === id) || { label: id }).label;
  const fit = {};
  for (const e of p.equipment) fit[e.id] = e;
  const eqRows = (c.equipment || [])
    .map((e) => {
      const f = fit[e.id];
      const compat = !f
        ? "nui.p.compat.none"
        : f.mode === "fixed"
          ? "nui.term.eq.compat.fixed"
          : "nui.term.eq.compat.available";
      return (
        `<tr${f ? "" : ' class="off"'}><td>${esc(e.label)}</td><td>${esc(t(compat))}</td>` +
        `<td>${f && f.required ? esc(t("nui.term.eq.req_yes")) : "–"}</td></tr>`
      );
    })
    .join("");
  const kitRows = p.kit
    .slice()
    .sort((a, b) => label(c.kit || [], a.id).localeCompare(label(c.kit || [], b.id)))
    .map(
      (k) =>
        `<tr><td>${esc(label(c.kit || [], k.id))}</td><td class="r num">${num(k.quantity)}</td></tr>`,
    )
    .join("");
  return (
    `<button type="button" class="back" data-back="materiel">${ic("left")} ${esc(t("nui.p.mv_catalog"))}</button>` +
    `<section class="card"><div class="vhead"><div><h2 class="mono">${esc(m.model)}</h2>` +
    `<p>${esc((m.categories || []).join(", ") || "–")} · ${esc(t(m.profile === "default" ? "nui.p.profile_default" : "nui.p.profile_own"))}</p></div></div></section>` +
    `<div class="cols"><section class="card"><div class="chead"><h2>${esc(t("nui.p.sec_eq"))}</h2></div>` +
    `<div class="scroll"><table class="plain">${head([["nui.term.eq.item"], ["nui.term.eq.compat"], ["nui.term.eq.required"]])}<tbody>${eqRows}</tbody></table></div></section>` +
    `<section class="card"><div class="chead"><h2>${esc(t("nui.p.sec_kit"))}</h2></div>` +
    (kitRows
      ? `<div class="scroll"><table class="plain">${head([["nui.term.kit.item"], ["nui.p.std_qty", "r"]])}<tbody>${kitRows}</tbody></table></div>`
      : empty("nui.term.kit.none")) +
    `${`<div class="tfoot">${esc(t("nui.p.cat_hint"))}</div>`}</section></div>`
  );
}

// Køretøjsinteraktion og værksted via ox_target (F5) ------------------------------------------------------

const veh = { panel: null, error: "", busy: false };

function renderVeh() {
  const p = veh.panel;
  if (!p) return;
  const can = p.can || {};
  const workshop = p.mode === "workshop";
  const dis = veh.busy ? "disabled" : "";
  const b = (action, label, item = "", cls = "btn sec sm") =>
    `<button type="button" class="${cls}" data-veh-act="${action}" data-item="${esc(item)}" ${dis}>${esc(t(label))}</button>`;
  patchHTML($("vlogo"), NEUTRAL);
  $("vOrg").textContent = state.org.name || t("nui.portal.title");
  $("vName").textContent = t(workshop ? "nui.target.workshop" : "nui.target.check");
  $("vLoc").textContent = `${p.unit} · ${p.model}`;
  const eqRows = (p.equipment || [])
    .map((e) => {
      const acts = [];
      if (workshop) {
        if (e.compat === "retrofit" && can["equipment.install"])
          acts.push(
            b(
              e.installed ? "eq_remove" : "eq_install",
              `nui.term.eq.${e.installed ? "remove" : "install"}`,
              e.item,
            ),
          );
        if (e.func === "fault" && can["equipment.install"])
          acts.push(b("eq_repair", "nui.term.eq.ok", e.item));
      } else if (e.installed && e.func === "ok" && can["equipment.report"]) {
        acts.push(b("eq_fault", "nui.term.eq.fault", e.item));
      }
      return (
        `<tr><td>${esc(e.label)}${e.required ? `<small class="fdesc">${esc(t("nui.term.eq.req_yes"))}</small>` : ""}</td>` +
        `<td>${esc(t(`nui.term.eq.compat.${compatKey(e)}`))}</td><td>${funcDot(e)}</td>` +
        `<td class="r">${acts.join("")}</td></tr>`
      );
    })
    .join("");
  const counting = !workshop && can["kit.count"];
  const field = (k, f) =>
    counting
      ? `<input class="knum" type="number" min="0" max="99" step="1" data-kit="${esc(k.item)}" data-f="${f}" value="${esc(k[f])}" aria-label="${esc(k.label)}">`
      : num(k[f]);
  const kitRows = (p.kit || [])
    .map(
      (k) =>
        `<tr><td>${esc(k.label)}</td><td class="r num">${field(k, "quantity")}</td>` +
        `<td class="r num">${field(k, "damaged")}</td><td class="r num">${num(k.standard)}</td></tr>`,
    )
    .join("");
  const needsRefill = (p.kit || []).some((k) => k.quantity !== k.standard || k.damaged > 0);
  const acts = [];
  if (counting && kitRows) acts.push(b("kit_count", "nui.term.kit.count", "", "btn"));
  if (workshop && can["kit.refill"] && needsRefill)
    acts.push(b("kit_refill", "nui.term.kit.refill", "", "btn"));
  acts.push(
    `<button type="button" class="btn sec" data-veh-act="close">${esc(t("nui.portal.close"))}</button>`,
  );
  patchHTML(
    $("vB"),
    (veh.error ? `<p class="terr" role="alert">${esc(veh.error)}</p>` : "") +
      (workshop && p.issued ? `<p class="hint">${esc(t("nui.veh.issued"))}</p>` : "") +
      (eqRows
        ? `<div class="scroll"><table class="plain">${head([["nui.term.eq.item"], ["nui.term.eq.compat"], ["nui.term.eq.func"], [""]])}<tbody>${eqRows}</tbody></table></div>`
        : empty("nui.term.eq.none")) +
      (kitRows
        ? `<div class="scroll"><table class="plain">${head([["nui.term.kit.item"], ["nui.term.kit.quantity", "r"], ["nui.term.kit.damaged", "r"], ["nui.term.kit.standard", "r"]])}<tbody>${kitRows}</tbody></table></div>`
        : empty("nui.term.kit.none")) +
      `<div class="acts">${acts.join("")}</div>`,
  );
}

async function vehAction(el) {
  const action = el.dataset.vehAct;
  if (action === "close") {
    $("vframe").hidden = true;
    bus.send("veh:close");
    return;
  }
  const data = { action };
  if (el.dataset.item) data.item = el.dataset.item;
  if (action === "kit_count") {
    const rows = {};
    for (const input of document.querySelectorAll("#vB input[data-kit]")) {
      const r = (rows[input.dataset.kit] ||= { item: input.dataset.kit });
      r[input.dataset.f] = Number(input.value);
    }
    data.counts = Object.values(rows);
  }
  veh.busy = true;
  veh.error = "";
  renderVeh();
  const reply = await bus.send("veh:action", data);
  veh.busy = false;
  if (reply.ok && reply.data?.panel) veh.panel = reply.data.panel;
  else veh.error = reply.err?.text || t("nui.term.err.generic", { code: reply.err?.code || "?" });
  renderVeh();
}

// Udleveringsterminalen (F2) ---------------------------------------------------------------------------
const term = { view: null, org: {}, error: "", busy: false };

function statusText(v) {
  const parts = [
    v.status === "issued"
      ? t("nui.term.status.issued", { name: v.holder || "" })
      : t(`nui.term.status.${v.status}`),
  ];
  if (v.workorder) {
    parts.push(
      v.workorder.state === "repaired"
        ? t("nui.term.wo.repaired")
        : t("nui.term.wo.estimate", { amount: v.workorder.estimate.toLocaleString(t.lang()) }),
    );
    if (v.workorder.tow) parts.push(t("nui.term.wo.tow"));
  }
  if (v.physical === "damaged") parts.push(t("nui.term.physical.damaged"));
  for (const f of v.faults || []) parts.push(t(`nui.term.fault.${f.kind}`) + ": " + f.text);
  if (v.equipmentBlock) parts.push(t("nui.term.note.eq_required", { item: v.equipmentBlock }));
  return parts.join(" · ");
}

function serviceText(v) {
  if (typeof v.serviceKm !== "number") return "";
  return (
    " · " +
    (v.serviceKm <= 0
      ? t("nui.term.service_due")
      : t("nui.term.service_in", { km: v.serviceKm.toLocaleString(t.lang()) }))
  );
}

function termActions(v, view) {
  const can = view.can || {};
  const b = (action, label, extra = "", cls = "btn") =>
    `<button type="button" class="${cls}" data-term="${action}" data-unit="${esc(v.unit)}" ${extra} ${term.busy ? "disabled" : ""}>${esc(t(label))}</button>`;
  const out = [];
  if (v.status === "available" && can["vehicle.issue"] && !view.mine)
    out.push(b("issue", "nui.term.issue"));
  const damaged = v.physical === "damaged" || (v.faults || []).length > 0;
  if ((v.status === "available" || v.status === "not_ready") && damaged) {
    if (view.profile === "simple" && can["vehicle.repair"])
      out.push(b("repair", "nui.term.repair"));
    else if (can["vehicle.workshop"]) out.push(b("checkin", "nui.term.checkin", "", "btn sec"));
  }
  if (v.status === "workshop" && v.workorder) {
    if (v.workorder.state === "open" && can["vehicle.repair"])
      out.push(b("repair", "nui.term.repair"));
    if (v.workorder.state === "repaired" && can["vehicle.release"])
      out.push(b("release", "nui.term.release"));
  }
  if (
    (v.status === "issued" || v.status === "mine" || v.status === "clarify") &&
    can["vehicle.tow"]
  )
    out.push(b("tow", "nui.term.tow_vehicle", "", "btn sec"));
  if ((v.faults || []).length && can["vehicle.fault.clear"] && v.status !== "workshop")
    out.push(b("clear", "nui.term.clear", "", "btn sec"));
  if (typeof v.serviceKm === "number" && v.serviceKm <= 0 && can["vehicle.service"])
    out.push(b("service", "nui.term.service", "", "btn sec"));
  if (can["access.mechanic"])
    out.push(b("grant", "nui.term.mechanic", 'data-kind="mechanic"', "btn sec"));
  if (can["access.tow"]) out.push(b("grant", "nui.term.tow", 'data-kind="tow"', "btn sec"));
  return out.join("");
}

// Aflevering med valgfri fejlmelding vises på en egen linje under ens egen bil.
function returnRow(v, view) {
  if (v.status !== "mine" || !(view.can || {})["vehicle.return"]) return "";
  return (
    `<tr class="tsub"><td colspan="5"><div class="tact">` +
    `<select id="fKind" aria-label="${esc(t("nui.term.fault"))}">` +
    `<option value="">${esc(t("nui.term.fault.none"))}</option>` +
    `<option value="normal">${esc(t("nui.term.fault.normal"))}</option>` +
    `<option value="blocking">${esc(t("nui.term.fault.blocking"))}</option></select>` +
    `<input id="fText" maxlength="200" placeholder="${esc(t("nui.term.fault.text"))}">` +
    `<button type="button" class="btn" data-term="return" data-unit="${esc(v.unit)}" ${term.busy ? "disabled" : ""}>${esc(t("nui.term.return"))}</button>` +
    `</div></td></tr>`
  );
}

function renderTerm() {
  const view = term.view;
  if (!view) return;
  patchHTML($("tlogo"), NEUTRAL);
  $("tOrg").textContent = term.org.name || t("nui.portal.title");
  $("tName").textContent = t("nui.term.title");
  $("tLoc").textContent = view.station.label;
  const rows = view.vehicles
    .map(
      (v) =>
        `<tr${v.status === "mine" ? ' class="sel"' : ""}><td><b class="vn">${esc(v.unit)}</b><small class="fdesc">${esc(v.model)}</small></td>` +
        `<td class="num">${esc(v.plate)}</td><td class="tst">${esc(statusText(v))}</td>` +
        `<td class="num">${typeof v.fuel === "number" ? esc(Math.round(v.fuel)) + " %" : "–"} · ${esc(Number(v.odometerKm || 0).toLocaleString(t.lang(), { maximumFractionDigits: 1 }))} km${esc(serviceText(v))}</td>` +
        `<td><div class="tact">${termActions(v, view)}</div></td></tr>` +
        returnRow(v, view),
    )
    .join("");
  patchHTML(
    $("tB"),
    (term.error ? `<p class="terr" role="alert">${esc(term.error)}</p>` : "") +
      (view.vehicles.length
        ? `<div class="scroll"><table><thead><tr><th>${esc(t("nui.term.unit"))}</th><th>${esc(t("nui.term.plate"))}</th>` +
          `<th>${esc(t("nui.term.status"))}</th><th>${esc(t("nui.term.fuel_km"))}</th><th></th></tr></thead><tbody>${rows}</tbody></table></div>`
        : `<p class="hint">${esc(t("nui.term.empty"))}</p>`) +
      `<div class="acts"><button type="button" class="btn sec" data-term="close">${esc(t("nui.portal.close"))}</button></div>`,
  );
}

async function termAction(el) {
  const action = el.dataset.term;
  if (action === "close") {
    $("tframe").hidden = true;
    bus.send("term:close");
    return;
  }
  const data = { action, unit: el.dataset.unit };
  if (action === "grant") data.kind = el.dataset.kind;
  if (action === "return" && $("fKind")?.value) {
    data.faultKind = $("fKind").value;
    data.faultText = ($("fText")?.value || "").trim();
  }
  term.busy = true;
  term.error = "";
  renderTerm();
  const reply = await bus.send("term:action", data);
  term.busy = false;
  if (reply.ok && reply.data?.view) term.view = reply.data.view;
  else term.error = reply.err?.text || t("nui.term.err.generic", { code: reply.err?.code || "?" });
  renderTerm();
}

function close() {
  $("frame").hidden = true;
  bus.send("ui:close");
}

bus
  .on("ui:locale", (d) => {
    t.load(d);
    render();
  })
  .on("ui:open", (d) => {
    state.actions = d.actions && typeof d.actions === "object" ? d.actions : {};
    state.org = d.org && typeof d.org === "object" ? d.org : {};
    state.page = "overview";
    state.vehicles = null;
    state.catalog = null;
    state.veh = null;
    state.cm = null;
    render();
    $("frame").hidden = false;
  })
  .on("ui:close", () => {
    $("frame").hidden = true;
  })
  .on("term:open", (d) => {
    term.view = d.view;
    term.org = d.org && typeof d.org === "object" ? d.org : {};
    term.error = "";
    term.busy = false;
    renderTerm();
    $("tframe").hidden = false;
  })
  .on("term:close", () => {
    $("tframe").hidden = true;
  })
  .on("veh:open", (d) => {
    veh.panel = d.panel;
    veh.error = "";
    veh.busy = false;
    renderVeh();
    $("vframe").hidden = false;
  })
  .on("veh:close", () => {
    $("vframe").hidden = true;
  });

document.addEventListener("click", (e) => {
  const row =
    typeof e.target?.closest === "function" ? e.target.closest("tr[data-veh],tr[data-cm]") : null;
  if (row) {
    if (row.dataset.veh) state.veh = row.dataset.veh;
    else state.cm = row.dataset.cm;
    render();
    return;
  }
  const el = typeof e.target?.closest === "function" ? e.target.closest("button") : null;
  if (!el) return;
  if (el.dataset.term) {
    termAction(el);
    return;
  }
  if (el.dataset.vehAct) {
    vehAction(el);
    return;
  }
  if (el.dataset.back) {
    state.veh = null;
    state.cm = null;
    render();
  } else if (el.dataset.mview) {
    state.mview = el.dataset.mview;
    state.cm = null;
    render();
  } else if (el.dataset.page) {
    state.page = el.dataset.page;
    state.veh = null;
    state.cm = null;
    if (el.dataset.page === "vehicles") state.vehicles = null; // frisk liste ved hvert besøg
    render();
  } else if (el.dataset.theme) {
    state.theme = el.dataset.theme;
    saveTheme(state.theme);
    render();
  } else if (el.id === "close") {
    close();
  }
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && !$("frame").hidden) close();
  if (e.key === "Escape" && !$("vframe").hidden) {
    $("vframe").hidden = true;
    bus.send("veh:close");
  }
  if (e.key === "Escape" && !$("tframe").hidden) {
    $("tframe").hidden = true;
    bus.send("term:close");
  }
});

state.theme = loadTheme();
