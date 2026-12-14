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
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
};
const ic = (k) => `<svg class="i" viewBox="0 0 24 24">${IC[k]}</svg>`;
// Neutralt mærke fra S14. Ingen myndighedslogoer.
const NEUTRAL =
  '<svg viewBox="0 0 46 52" aria-hidden="true"><rect x="3" y="5" width="40" height="40" rx="10" fill="#14284b"/><path d="M13 20h20M13 26h14M13 32h20" stroke="#fff" stroke-width="2.6" stroke-linecap="round"/></svg>';

const state = { actions: {}, org: {}, page: "overview", theme: "light" };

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
  const pages = ["overview", "vehicles", "workshop", "settings"];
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

// Udleveringsterminalen (F2) ---------------------------------------------------------------------------
const term = { view: null, org: {}, error: "", busy: false, open: null };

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
  for (const e of v.equipment || [])
    if (e.func === "fault" && !e.required)
      parts.push(t("nui.term.note.eq_fault", { item: e.label }) + (e.text ? ": " + e.text : ""));
  if (v.kitShort > 0) parts.push(t("nui.term.note.kit_short", { n: v.kitShort }));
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
  if ((v.equipment || []).length || (v.kit || []).length)
    out.push(
      b("eq_toggle", "nui.term.equipment", `aria-expanded="${term.open === v.unit}"`, "btn sec"),
    );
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

// Udstyr og materiel (F5) vises på en egen linje under køretøjet, når det er foldet ud.
function equipmentRow(v, view) {
  if (term.open !== v.unit) return "";
  const can = view.can || {};
  const dis = term.busy ? "disabled" : "";
  const b = (action, label, item = "", cls = "btn sec") =>
    `<button type="button" class="${cls}" data-term="${action}" data-unit="${esc(v.unit)}" data-item="${esc(item)}" ${dis}>${esc(t(label))}</button>`;
  const eqRows = (v.equipment || [])
    .map((e) => {
      const compat = e.compat === "fixed" ? "fixed" : e.installed ? "retrofit" : "available";
      const func = !e.installed ? "none" : e.func;
      const acts = [];
      if (e.compat === "retrofit" && can["equipment.install"])
        acts.push(
          b(
            e.installed ? "eq_remove" : "eq_install",
            `nui.term.eq.${e.installed ? "remove" : "install"}`,
            e.item,
          ),
        );
      if (e.installed && e.func === "ok" && can["equipment.report"])
        acts.push(b("eq_fault", "nui.term.eq.fault", e.item));
      if (e.func === "fault" && can["equipment.install"])
        acts.push(b("eq_repair", "nui.term.eq.ok", e.item));
      return (
        `<tr><td>${esc(e.label)}</td><td>${esc(t(`nui.term.eq.compat.${compat}`))}</td>` +
        `<td><span class="allow${func === "ok" ? " yes" : func === "fault" ? " bad" : ""}">${esc(t(`nui.term.eq.func.${func}`))}</span>` +
        `${func === "fault" && e.text ? `<small class="fdesc">${esc(e.text)}</small>` : ""}</td>` +
        `<td>${e.required ? esc(t("nui.term.eq.req_yes")) : "–"}</td><td><div class="tact">${acts.join("")}</div></td></tr>`
      );
    })
    .join("");
  const counting = can["kit.count"];
  const num = (k, f, value) =>
    counting
      ? `<input class="knum" type="number" min="0" max="99" step="1" data-kit="${esc(k.item)}" data-f="${f}" value="${esc(value)}" aria-label="${esc(k.label)}">`
      : esc(value);
  const kitRows = (v.kit || [])
    .map(
      (k) =>
        `<tr><td>${esc(k.label)}</td><td class="num">${num(k, "quantity", k.quantity)}</td>` +
        `<td class="num">${num(k, "damaged", k.damaged)}</td><td class="num">${esc(k.standard)}</td></tr>`,
    )
    .join("");
  const needsRefill = (v.kit || []).some((k) => k.quantity !== k.standard || k.damaged > 0);
  const kitActs = [];
  if (counting && kitRows) kitActs.push(b("kit_count", "nui.term.kit.count", "", "btn"));
  if (can["kit.refill"] && needsRefill) kitActs.push(b("kit_refill", "nui.term.kit.refill"));
  const head = (cols) =>
    `<thead><tr>${cols.map((c) => `<th>${esc(t(c))}</th>`).join("")}</tr></thead>`;
  return (
    `<tr class="tsub teq"><td colspan="5"><div class="teqg">` +
    (eqRows
      ? `<table>${head(["nui.term.eq.item", "nui.term.eq.compat", "nui.term.eq.func", "nui.term.eq.required"]).replace("</tr></thead>", "<th></th></tr></thead>")}<tbody>${eqRows}</tbody></table>`
      : `<p class="hint">${esc(t("nui.term.eq.none"))}</p>`) +
    (kitRows
      ? `<table>${head(["nui.term.kit.item", "nui.term.kit.quantity", "nui.term.kit.damaged", "nui.term.kit.standard"])}<tbody>${kitRows}</tbody></table>`
      : `<p class="hint">${esc(t("nui.term.kit.none"))}</p>`) +
    (kitActs.length ? `<div class="tact">${kitActs.join("")}</div>` : "") +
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
        returnRow(v, view) +
        equipmentRow(v, view),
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
  if (action === "eq_toggle") {
    term.open = term.open === el.dataset.unit ? null : el.dataset.unit;
    renderTerm();
    return;
  }
  const data = { action, unit: el.dataset.unit };
  if (action === "grant") data.kind = el.dataset.kind;
  if (el.dataset.item) data.item = el.dataset.item;
  if (action === "kit_count") {
    const rows = {};
    for (const input of document.querySelectorAll("input[data-kit]")) {
      const r = (rows[input.dataset.kit] ||= { item: input.dataset.kit });
      r[input.dataset.f] = Number(input.value);
    }
    data.counts = Object.values(rows);
  }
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
  });

document.addEventListener("click", (e) => {
  const el = typeof e.target?.closest === "function" ? e.target.closest("button") : null;
  if (!el) return;
  if (el.dataset.term) {
    termAction(el);
    return;
  }
  if (el.dataset.page) {
    state.page = el.dataset.page;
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
  if (e.key === "Escape" && !$("tframe").hidden) {
    $("tframe").hidden = true;
    bus.send("term:close");
  }
});

state.theme = loadTheme();
