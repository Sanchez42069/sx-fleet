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
const term = { view: null, org: {}, error: "", busy: false };

function statusText(v) {
  if (v.status === "issued") return t("nui.term.status.issued", { name: v.holder || "" });
  return t(`nui.term.status.${v.status}`);
}

function termActions(v, view) {
  const can = view.can || {};
  const b = (action, label, extra = "", cls = "btn") =>
    `<button type="button" class="${cls}" data-term="${action}" data-unit="${esc(v.unit)}" ${extra} ${term.busy ? "disabled" : ""}>${esc(t(label))}</button>`;
  const out = [];
  if (v.status === "available" && can["vehicle.issue"] && !view.mine)
    out.push(b("issue", "nui.term.issue"));
  if (v.status === "mine") {
    if (can["vehicle.return"]) out.push(b("return", "nui.term.return"));
    if (can["vehicle.transfer"] && (view.officers || []).length) {
      const opts = view.officers
        .map((o) => `<option value="${o.id}">${esc(o.name)}</option>`)
        .join("");
      out.push(
        `<select id="tTarget" aria-label="${esc(t("nui.term.transfer_to"))}">${opts}</select>`,
      );
      out.push(b("transfer", "nui.term.transfer", "", "btn sec"));
    }
  }
  if (can["access.mechanic"])
    out.push(b("grant", "nui.term.mechanic", 'data-kind="mechanic"', "btn sec"));
  if (can["access.tow"]) out.push(b("grant", "nui.term.tow", 'data-kind="tow"', "btn sec"));
  return out.join("");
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
        `<tr><td><b class="vn">${esc(v.unit)}</b><small class="fdesc">${esc(v.model)}</small></td>` +
        `<td class="num">${esc(v.plate)}</td><td>${esc(statusText(v))}</td>` +
        `<td class="num">${typeof v.fuel === "number" ? esc(Math.round(v.fuel)) + " %" : "–"} · ${esc(v.odometerKm)} km</td>` +
        `<td><div class="tact">${termActions(v, view)}</div></td></tr>`,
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
  if (action === "transfer") data.target = Number($("tTarget")?.value);
  if (action === "grant") data.kind = el.dataset.kind;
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
