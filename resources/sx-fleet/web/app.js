// sx-fleet portal (F0): skallen fra simulation S14 uden testpanel. Viser kun det, serveren har afgjort.
// Tekster kommer fra ui:locale (ingen hårdkodede tekster). Al tekst escapes.
import { createBus } from "./shared/core/bus.js";
import { createI18n } from "./shared/core/i18n.js";
import { esc, patchHTML } from "./shared/core/dom.js";
import { createCabinet, keySvg } from "./cabinet.js";
import { createCreator } from "./creator.js";
import { createEconomy } from "./economy.js";
import { createPurchase } from "./purchase.js";
import { createOrg } from "./org.js";

const resource = typeof GetParentResourceName === "function" ? GetParentResourceName() : "sx-fleet";
const bus = createBus({ resource, target: window });
const t = createI18n();
const $ = (id) => document.getElementById(id);
const { closeCabinet } = createCabinet({ bus, t, esc, $ });
createCreator({ resource, t, esc, $ });

const IC = {
  overview:
    '<rect x="3.5" y="3.5" width="7" height="7" rx="1.5"/><rect x="13.5" y="3.5" width="7" height="7" rx="1.5"/><rect x="3.5" y="13.5" width="7" height="7" rx="1.5"/><rect x="13.5" y="13.5" width="7" height="7" rx="1.5"/>',
  vehicles:
    '<path d="M5 16h14M6.5 16l1.6-5.2A2 2 0 0110 9.4h4a2 2 0 011.9 1.4l1.6 5.2M4 16v2.5h3V16M17 16v2.5h3V16"/><circle cx="8" cy="13.5" r=".6"/><circle cx="16" cy="13.5" r=".6"/>',
  workshop:
    '<path d="M14.7 6.3a4 4 0 00-5.4 5.4L3.5 17.5l3 3 5.8-5.8a4 4 0 005.4-5.4l-2.5 2.5-2.4-.6-.6-2.4z"/>',
  settings:
    '<circle cx="12" cy="12" r="3"/><path d="M12 3.5v2.2M12 18.3v2.2M3.5 12h2.2M18.3 12h2.2M6 6l1.6 1.6M16.4 16.4L18 18M6 18l1.6-1.6M16.4 7.6L18 6"/>',
  economy: '<rect x="3.5" y="6" width="17" height="13" rx="2"/><path d="M3.5 10h17M15.5 14.5h2"/>',
  info: '<circle cx="12" cy="12" r="8.5"/><path d="M12 11v5M12 8h.01"/>',
  purchase:
    '<path d="M3.5 4.5h2.2l2.1 10.2h10.4l2-7.2H7"/><circle cx="9.5" cy="19" r="1.4"/><circle cx="17" cy="19" r="1.4"/>',
  check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  materiel: '<path d="M4 8l8-4 8 4-8 4-8-4z"/><path d="M4 8v8l8 4 8-4V8"/><path d="M12 12v8"/>',
  chev: '<path d="M9 6l6 6-6 6"/>',
  down: '<path d="M6 9l6 6 6-6"/>',
  globe:
    '<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c3 3 3 14 0 17M12 3.5c-3 3-3 14 0 17"/>',
  ban: '<circle cx="12" cy="12" r="8.5"/><path d="M6 6l12 12"/>',
  stations: '<path d="M4 20.5V8.5l8-5 8 5v12M9 20.5v-6h6v6"/>',
  issues: '<circle cx="8" cy="12" r="3.5"/><path d="M11.5 12H20v3M17 12v2.5"/>',
  history: '<path d="M3.5 12a8.5 8.5 0 102.5-6L3.5 8.5M3.5 3.5v5h5M12 8v4l3 2"/>',
  left: '<path d="M15 6l-6 6 6 6"/>',
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
};
const ic = (k) => `<svg class="i" viewBox="0 0 24 24">${IC[k]}</svg>`;
const eco = createEconomy({ bus, t, esc, $, ic, rerender: () => render() });
// Indkøb (F7). Efter salg eller flytning hentes køretøjslisten igen. Et solgt køretøj forlader stamkortet.
const pur = createPurchase({
  bus,
  t,
  esc,
  $,
  ic,
  rerender: () => render(),
  onChanged: (sold) => {
    state.vehicles = null;
    if (sold) state.veh = null;
    render();
  },
});
// Politi-inspireret skjold fra S14 (intet myndighedslogo). Kundens eget logo lægges i web/brand/.
const NEUTRAL =
  '<svg viewBox="0 0 46 52" aria-hidden="true"><path d="M23 2l19 6v15c0 13-8.4 22.5-19 27C12.4 45.5 4 36 4 23V8z" fill="#14284b" stroke="#f2c230" stroke-width="2.4"/><path d="M23 9l12.5 4v10c0 8.8-5.4 15.7-12.5 19-7.1-3.3-12.5-10.2-12.5-19V13z" fill="none" stroke="#fff" stroke-width="1.6" opacity=".55"/><path d="M23 15.5l2.4 5.6 6 .5-4.6 3.9 1.4 5.9-5.2-3.2-5.2 3.2 1.4-5.9-4.6-3.9 6-.5z" fill="#f2c230"/></svg>';

// Organisation og stationer (F11).
const orgUi = createOrg({
  bus,
  t,
  esc,
  $,
  ic,
  keySvg,
  rerender: (page) => {
    if (page) {
      state.page = page;
      state.veh = null;
    }
    render();
  },
  openVehicle: (unit) => {
    state.page = "vehicles";
    state.veh = unit;
    render();
  },
  vehicles: () => {
    if (!state.vehicles && !state.loadingVehicles) {
      state.loadingVehicles = true;
      load("portal:vehicles", "vehicles").then(() => {
        state.loadingVehicles = false;
      });
    }
    return state.vehicles;
  },
});

const state = {
  actions: {},
  org: {},
  page: "overview",
  theme: "light",
  vehicles: null,
  veh: null,
  catalog: null,
  equipment: false,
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
  // Værksted og materiel er på pause og vises ikke (F11).
  const pages = (view ? ["overview", "stations", "vehicles", "issues"] : [])
    .concat(state.actions["purchase.view"] === true ? ["purchase"] : [])
    .concat(state.actions["economy.view"] === true ? ["economy"] : [])
    .concat(view ? ["history"] : [])
    .concat(state.actions["admin.settings"] === true ? ["settings"] : []);
  if (!pages.includes(state.page)) state.page = pages[0] || "none";
  patchHTML($("orgPick"), orgUi.picker());
  const me = orgUi.who();
  patchHTML(
    $("meBox"),
    me
      ? `<span class="av">${esc(me.ini)}</span><span><strong>${esc(me.name)}</strong><small>${esc(me.role)}</small></span>`
      : "",
  );
  const [orgA] = orgUi.pickLabel();
  $("orgUnit").textContent = orgA || state.org.unit || "";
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
  $("pS").textContent = orgUi.pickLabel()[0] || state.org.name || t("nui.portal.title");
  if (state.page === "none") {
    $("pT").textContent = t("nui.org.no_access");
    $("pS").textContent = "";
    return patchHTML($("pB"), `<section class="card">${empty("nui.org.no_access_d")}</section>`);
  }
  if (orgUi.view() && !orgUi.view().all && !orgUi.view().tree.length && state.page !== "settings") {
    $("pT").textContent = t("nui.org.unassigned_t");
    return patchHTML($("pB"), `<section class="card">${empty("nui.org.unassigned_d")}</section>`);
  }
  if (state.page === "overview") return patchHTML($("pB"), orgUi.overview());
  if (state.page === "stations") {
    const h = orgUi.head();
    if (h) {
      $("pT").textContent = h.title;
      $("pS").textContent = h.sub;
    }
    return patchHTML($("pB"), orgUi.stations());
  }
  if (state.page === "issues")
    return patchHTML($("pB"), orgUi.issues(state.actions["issue.revoke"] === true));
  if (state.page === "history") return patchHTML($("pB"), orgUi.history());
  if (state.page === "settings") return patchHTML($("pB"), orgUi.access());
  if (state.page === "economy") {
    const h = eco.head();
    if (h) {
      $("pT").textContent = h.title;
      $("pS").textContent = h.sub;
    } else $("pS").textContent = t("nui.eco.sub");
    return patchHTML($("pB"), eco.page());
  }
  if (state.page === "purchase") {
    $("pS").textContent = t("nui.pur.sub");
    return patchHTML($("pB"), pur.page());
  }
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
    `<div class="scroll"><table class="plain">${head([["nui.term.kit.item"], ["nui.p.std_qty", "r"]])}<tbody>` +
    list
      .map((k) => `<tr><td>${esc(k.label)}</td><td class="r num">${num(k.standard)}</td></tr>`)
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
  const list = state.vehicles.filter((x) => orgUi.inPick(x.stationId));
  if (!list.length) return `<section class="card">${empty("nui.p.no_vehicles")}</section>`;
  return (
    `<section class="card"><div class="scroll"><table>${head([["nui.term.unit"], ["nui.p.model"], ["nui.p.category"], ["nui.term.plate"], ["nui.p.station"], ["nui.term.status"], [""]])}<tbody>` +
    list
      .map(
        (x) =>
          `<tr data-veh="${esc(x.unit)}" tabindex="0"><td class="vn">${esc(x.unit)}</td><td>${esc(x.model)}</td>` +
          `<td>${esc(x.category)}</td><td class="num">${esc(x.plate)}</td><td>${esc(x.station || "–")}${x.space ? " · " + esc(x.space) : ""}</td>` +
          `<td>${statusDot(x)}</td><td class="go">${ic("chev")}</td></tr>`,
      )
      .join("") +
    `</tbody></table></div></section>`
  );
}

// En glemt nøgle tilbagekaldes af flådeansvarlig og administrator (F5b).
function revokeButton(v) {
  if (v.status !== "issued" || state.actions["issue.revoke"] !== true) return "";
  return `<button type="button" class="btn sec" data-revoke="${esc(v.unit)}">${esc(t("nui.p.revoke"))}</button>`;
}

async function revoke(unit) {
  const reply = await bus.send("portal:revoke", { unit });
  if (reply.ok) state.vehicles = null;
  render();
}

function pgRecord(v) {
  const base = kv([
    ["nui.term.unit", esc(v.unit)],
    ["nui.p.vin", `<span class="mono">${esc(v.vin)}</span>`],
    ["nui.term.plate", `<span class="num">${esc(v.plate)}</span>`],
    ["nui.p.category", esc(v.category)],
    ["nui.p.model", esc(v.model)],
    ["nui.p.station", esc(v.station || "–") + (v.space ? " · " + esc(v.space) : "")],
    ...pur.recordRows(v),
    ["nui.p.km", `<span class="num">${num(v.odometerKm)} km</span>`],
    [
      "nui.p.fuel",
      typeof v.fuel === "number" ? `<span class="num">${num(Math.round(v.fuel))} %</span>` : "–",
    ],
  ]);
  return (
    `<button type="button" class="back" data-back="vehicles">${ic("left")} ${esc(t("nui.nav.vehicles"))}</button>` +
    `<section class="card"><div class="vhead"><div><h2>${esc(v.unit)}</h2><p>${esc(v.model)} · ${esc(v.plate)}</p></div>${statusDot(v)}${revokeButton(v)}${pur.recordButtons(v, state.actions)}</div></section>` +
    `<div class="cols"><section class="card"><div class="chead"><h2>${esc(t("nui.p.base"))}</h2></div>${base}</section>` +
    (v.equipment
      ? `<div class="stack2"><section class="card"><div class="chead"><h2>${esc(t("nui.term.eq.item"))}</h2></div>${equipmentTable(v.equipment)}</section>` +
        `<section class="card"><div class="chead"><h2>${esc(t("nui.term.kit.item"))}</h2></div>${kitTable(v.kit || [])}</section></div>`
      : "") +
    `</div>`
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

function tile(action, title, sub, extra = "", cls = "eqt") {
  return `<button type="button" class="${cls}" data-veh-act="${action}" ${extra}><b>${esc(title)}</b><small>${esc(sub)}</small></button>`;
}

function renderVeh() {
  const p = veh.panel;
  if (!p) return;
  const can = p.can || {};
  const workshop = p.mode === "workshop";
  const dis = veh.busy ? "disabled" : "";
  patchHTML($("vlogo"), NEUTRAL);
  $("vOrg").textContent = state.org.name || t("nui.portal.title");
  $("vName").textContent = t(workshop ? "nui.target.workshop" : "nui.target.check");
  $("vLoc").textContent = `${p.unit} · ${p.model}`;
  const close = `<button type="button" class="btn sec" data-veh-act="close">${esc(t("nui.portal.close"))}</button>`;
  const error = veh.error ? `<p class="terr" role="alert">${esc(veh.error)}</p>` : "";
  const equipment = p.equipment || null; // kun når modulet Udstyr er slået til
  if (!workshop) {
    // Ved bilen: "Meld fejl". Bilen (kan køre / kan ikke køre) og udstyret som knapper.
    const car =
      tile("fault_normal", t("nui.veh.fault_normal"), t("nui.veh.fault_normal_sub"), dis) +
      tile("fault_blocking", t("nui.veh.fault_blocking"), t("nui.veh.fault_blocking_sub"), dis);
    const tiles = (equipment || [])
      .filter((e) => e.installed)
      .map((e) =>
        e.func === "fault"
          ? `<button type="button" class="eqt bad" disabled><b>${esc(e.label)}</b><small>${esc(t("nui.veh.reported"))}</small></button>`
          : tile(
              "eq_fault",
              e.label,
              t("nui.term.eq.fault"),
              `data-item="${esc(e.item)}" ${can["equipment.report"] ? dis : "disabled"}`,
            ),
      )
      .join("");
    patchHTML(
      $("vB"),
      error +
        `<p class="hint">${esc(t("nui.veh.pick_car"))}</p><div class="eqtiles">${car}</div>` +
        (tiles
          ? `<p class="hint">${esc(t("nui.veh.pick"))}</p><div class="eqtiles">${tiles}</div>`
          : "") +
        `<div class="acts">${close}</div>`,
    );
    return;
  }
  // Værkstedet: arbejdsordre, reparation, frigivelse, fejl, service og udstyr.
  const notes = [
    t(`nui.term.status.${p.availability === "workshop" || p.workorder ? "workshop" : "available"}`),
  ];
  if (p.workorder)
    notes.push(
      p.workorder.state === "repaired"
        ? t("nui.term.wo.repaired")
        : t("nui.term.wo.estimate", {
            amount: Number(p.workorder.estimate || 0).toLocaleString(t.lang()),
          }),
    );
  if (p.physical === "damaged") notes.push(t("nui.term.physical.damaged"));
  for (const f of p.faults || []) notes.push(t(`nui.term.fault.${f.kind}`) + ": " + f.text);
  if (p.serviceMode && p.serviceMode !== "off" && typeof p.serviceKm === "number")
    notes.push(
      p.serviceKm <= 0 ? t("nui.term.service_due") : t("nui.term.service_in", { km: p.serviceKm }),
    );
  const acts = [];
  const canRepair = p.workorder ? p.workorder.state === "open" : p.profile === "simple";
  if (can["vehicle.repair"] && canRepair)
    acts.push(tile("repair", t("nui.term.repair"), t("nui.veh.repair_sub"), dis));
  if (can["vehicle.release"] && p.workorder && p.workorder.state === "repaired")
    acts.push(tile("release", t("nui.term.release"), t("nui.veh.release_sub"), dis));
  if (can["vehicle.fault.clear"] && (p.faults || []).length)
    acts.push(tile("clear", t("nui.term.clear"), t("nui.veh.clear_sub"), dis));
  if (can["vehicle.service"] && p.serviceMode && p.serviceMode !== "off")
    acts.push(tile("service", t("nui.term.service"), t("nui.veh.service_sub"), dis));
  const b = (action, label, item) =>
    `<button type="button" class="btn sec sm" data-veh-act="${action}" data-item="${esc(item)}" ${dis}>${esc(t(label))}</button>`;
  const eqRows = (equipment || [])
    .map((e) => {
      const a = [];
      if (e.compat === "retrofit" && can["equipment.install"])
        a.push(
          b(
            e.installed ? "eq_remove" : "eq_install",
            `nui.term.eq.${e.installed ? "remove" : "install"}`,
            e.item,
          ),
        );
      if (e.func === "fault" && can["equipment.install"])
        a.push(b("eq_repair", "nui.term.eq.ok", e.item));
      return (
        `<tr><td>${esc(e.label)}</td><td>${esc(t(`nui.term.eq.compat.${compatKey(e)}`))}</td>` +
        `<td>${funcDot(e)}</td><td class="r">${a.join("")}</td></tr>`
      );
    })
    .join("");
  patchHTML(
    $("vB"),
    error +
      `<p class="hint">${esc(notes.join(" · "))}</p>` +
      (p.issued ? `<p class="hint">${esc(t("nui.veh.issued"))}</p>` : "") +
      (acts.length ? `<div class="eqtiles">${acts.join("")}</div>` : "") +
      (eqRows
        ? `<div class="scroll"><table class="plain">${head([["nui.term.eq.item"], ["nui.term.eq.compat"], ["nui.term.eq.func"], [""]])}<tbody>${eqRows}</tbody></table></div>`
        : "") +
      `<div class="acts">${close}</div>`,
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
  veh.busy = true;
  veh.error = "";
  renderVeh();
  const reply = await bus.send("veh:action", data);
  veh.busy = false;
  if (reply.ok && reply.data?.panel) veh.panel = reply.data.panel;
  else veh.error = reply.err?.text || t("nui.term.err.generic", { code: reply.err?.code || "?" });
  renderVeh();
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
    state.equipment = d.equipment === true;
    state.org = d.org && typeof d.org === "object" ? d.org : {};
    state.page = "overview";
    state.vehicles = null;
    orgUi.reset();
    orgUi.load();
    state.catalog = null;
    state.veh = null;
    state.cm = null;
    eco.reset();
    pur.reset();
    render();
    $("frame").hidden = false;
  })
  .on("ui:close", () => {
    $("frame").hidden = true;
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
  if (!$("frame").hidden && orgUi.onClick(e)) return;
  if (state.page === "economy" && !$("frame").hidden && eco.onClick(e)) return;
  if (!$("frame").hidden && (state.page === "purchase" || pur.hasModal()) && pur.onClick(e)) return;
  const rec =
    typeof e.target?.closest === "function" ? e.target.closest("button[data-pur-rec]") : null;
  if (rec) {
    const v = (state.vehicles || []).find((x) => x.uid === rec.dataset.uid);
    if (v) pur.openRecord(rec.dataset.purRec, v);
    return;
  }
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
  if (el.dataset.vehAct) {
    vehAction(el);
    return;
  }
  if (el.dataset.revoke) {
    el.disabled = true;
    revoke(el.dataset.revoke);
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
    orgUi.reset();
    if (el.dataset.page === "vehicles") state.vehicles = null; // frisk liste ved hvert besøg
    if (el.dataset.page === "economy") eco.reset();
    if (el.dataset.page === "purchase") pur.reset();
    render();
  } else if (el.dataset.theme) {
    state.theme = el.dataset.theme;
    saveTheme(state.theme);
    render();
  } else if (el.id === "close") {
    close();
  }
});
document.addEventListener("input", (e) => {
  if (orgUi.onInput(e)) return;
  if (state.page === "economy") eco.onInput(e);
  else pur.onInput(e);
});
document.addEventListener("keydown", (e) => {
  if (!$("frame").hidden && orgUi.onKey(e)) return;
  if (state.page === "economy" && !$("frame").hidden && eco.onKey(e)) return;
  if (!$("frame").hidden && pur.onKey(e)) return;
  if (e.key === "Escape" && !$("frame").hidden) close();
  if (e.key === "Escape" && !$("vframe").hidden) {
    $("vframe").hidden = true;
    bus.send("veh:close");
  }
  if (e.key === "Escape" && !$("cframe").hidden) closeCabinet();
});

state.theme = loadTheme();
