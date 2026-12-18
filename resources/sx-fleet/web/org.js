// Organisation og stationer i portalen (F11): organisationsvælgeren, Overblik, Stationer (garage, nøgleskab og
// køretøjer), Udleveringer, Historik og Indstillinger → Adgang. Serveren har allerede filtreret alt efter
// brugerens område. Vælgeren indsnævrer kun visningen. Al tekst escapes.

const CAR =
  '<rect x="3" y="2" width="38" height="76" rx="12" class="cb"/><rect x="8" y="14" width="28" height="14" rx="4" class="cw"/><rect x="8" y="54" width="28" height="12" rx="4" class="cw"/><rect x="7" y="36" width="30" height="6" rx="2" class="cl"/>';
const BIKE =
  '<rect x="16" y="6" width="12" height="68" rx="6" class="cb"/><rect x="9" y="24" width="26" height="5" rx="2.5" class="cw"/><rect x="18" y="40" width="8" height="6" rx="2" class="cl"/>';
const HELI =
  '<path class="cb" d="M14 18h16a9 9 0 019 9v14a9 9 0 01-9 9H14a9 9 0 01-9-9V27a9 9 0 019-9zM20 50h4v26h-4z"/><rect class="cw" x="11" y="22" width="22" height="9" rx="4"/><path d="M-6 34h56M22 4v62" stroke="currentColor" stroke-width="2.5" opacity=".45"/>';
const SHAPE = { automobile: CAR, bike: BIKE, quadbike: BIKE, heli: HELI };
const cartop = (kind, cls = "") =>
  `<svg class="cartop ${cls}" viewBox="0 0 44 80" aria-hidden="true">${SHAPE[kind] || CAR}</svg>`;

export function createOrg({ bus, t, esc, $, ic, rerender, openVehicle, vehicles, keySvg }) {
  const s = {
    view: null,
    pick: null,
    stations: null,
    st: null,
    detail: null,
    tab: "overview",
    floor: null,
    gview: "plan",
    history: null,
    hq: "",
    hf: "",
    modal: null,
    busy: false,
    err: "",
  };

  const num = (x) => Number(x || 0).toLocaleString(t.lang());
  const kr = (x) => `${num(x)} kr`;
  const when = (ms) => {
    if (!ms) return "–";
    const d = new Date(Number(ms));
    return d.toLocaleString(t.lang(), {
      day: "numeric",
      month: "short",
      hour: "2-digit",
      minute: "2-digit",
    });
  };
  const empty = (k) => `<div class="empty"><span>${esc(t(k))}</span></div>`;

  // Organisationen --------------------------------------------------------------------------------------

  async function load() {
    const r = await bus.send("org:view");
    s.view = r.ok ? r.data?.org || null : null;
    if (s.view && !s.pick) s.pick = defaultPick();
    rerender();
  }

  function defaultPick() {
    const v = s.view;
    if (!v) return "all";
    if (v.all) return "all";
    if (v.level === "district" && v.tree.length === 1) return `d:${v.tree[0].id}`;
    const one = v.tree.length === 1 && v.tree[0].stations.length === 1;
    return one ? `s:${v.tree[0].stations[0].id}` : "all";
  }

  const stationsIn = () =>
    (s.view?.tree || []).flatMap((d) => d.stations.map((x) => ({ ...x, d: d.id })));

  // Er stationen med i den valgte del af organisationen?
  function inPick(stationId) {
    const p = s.pick || "all";
    if (p === "all") return true;
    const st = stationsIn().find((x) => x.id === stationId);
    if (!st) return false;
    return p.startsWith("d:") ? st.d === p.slice(2) : st.id === p.slice(2);
  }

  function pickLabel(p = s.pick) {
    if (!p || p === "all")
      return [t("nui.org.everything"), s.view?.all ? t("nui.org.national") : ""];
    if (p.startsWith("d:")) {
      const d = (s.view?.tree || []).find((x) => x.id === p.slice(2));
      return [d?.label || "", d?.number ? t("nui.org.district_n", { n: d.number }) : ""];
    }
    const st = stationsIn().find((x) => x.id === p.slice(2));
    const d = (s.view?.tree || []).find((x) => x.id === st?.d);
    return [st?.label || "", d?.label || ""];
  }

  function picker() {
    if (!s.view || !s.view.tree.length) return "";
    const items = [];
    if (s.view.all) items.push(["all", t("nui.org.everything"), 0]);
    for (const d of s.view.tree) {
      if (s.view.all || s.view.level === "district")
        items.push([`d:${d.id}`, d.label, s.view.all ? 1 : 0]);
      const lvl = s.view.all ? 2 : s.view.level === "district" ? 1 : 0;
      for (const st of d.stations) items.push([`s:${st.id}`, st.label, lvl]);
    }
    const [a, b] = pickLabel();
    const many = items.length > 1;
    return (
      `<button type="button" class="orgbtn" data-org-dd="1" aria-haspopup="true" ${many ? "" : "disabled"}>${ic("globe")}<span>${esc(a)}<small>${esc(b)}</small></span>${many ? ic("down") : ""}</button>` +
      `<div class="orgdd" id="orgDD" hidden>${items.map(([k, l, lvl]) => `<button type="button" class="l${lvl}" data-org-pick="${esc(k)}" aria-current="${k === s.pick}">${esc(l)}</button>`).join("")}</div>`
    );
  }

  function who() {
    if (!s.view) return null;
    const place = s.view.at
      ? stationsIn().find((x) => x.id === s.view.at)?.label ||
        (s.view.tree || []).find((d) => d.id === s.view.at)?.label ||
        ""
      : "";
    const ini = (s.view.name || "?")
      .split(" ")
      .map((p) => p[0] || "")
      .join("")
      .slice(0, 2)
      .toUpperCase();
    return {
      name: s.view.name || "",
      ini,
      role: [s.view.roleLabel, place].filter(Boolean).join(" · "),
    };
  }

  // Data ------------------------------------------------------------------------------------------------

  async function loadStations() {
    const r = await bus.send("portal:stations");
    s.stations = r.ok ? r.data?.stations || [] : [];
    rerender();
  }
  async function loadStation(id) {
    s.detail = null;
    const r = await bus.send("portal:station", { id });
    s.detail = r.ok ? r.data?.station || null : null;
    if (!s.detail) s.st = null;
    rerender();
  }
  async function loadHistory(more) {
    const before = more && s.history?.before ? s.history.before : undefined;
    const r = await bus.send("portal:history", before ? { before } : {});
    const list = r.ok ? r.data?.history || [] : [];
    s.history = {
      list: more ? (s.history?.list || []).concat(list) : list,
      before: r.data?.before,
      more: r.data?.more === true,
    };
    rerender();
  }

  const shown = () => (s.stations || []).filter((x) => inPick(x.id));

  // Overblik --------------------------------------------------------------------------------------------

  function overview() {
    if (!s.stations) {
      loadStations();
      return empty("nui.p.loading");
    }
    if (!s.history) loadHistory(false);
    const list = shown();
    const sum = (k) => list.reduce((n, x) => n + (x.cap?.[k] || 0), 0);
    const accs = new Map();
    for (const x of list) if (x.account) accs.set(x.account.id, x.account);
    const disp = [...accs.values()].reduce((n, a) => n + (a.disposable || 0), 0);
    const kpis = [
      ["nui.ov.vehicles", sum("vehicles"), t("nui.ov.stations_n", { n: list.length })],
      ["nui.ov.parked", sum("parked"), ""],
      ["nui.ov.patrol", sum("patrol"), ""],
      ["nui.ov.free", sum("free"), t("nui.ov.of_n", { n: sum("spaces") })],
      ["nui.ov.pending", sum("pending"), ""],
    ];
    if (accs.size)
      kpis.push([
        "nui.ov.disposable",
        kr(disp),
        accs.size === 1 ? [...accs.values()][0].label : t("nui.ov.accounts_n", { n: accs.size }),
      ]);
    const vs = (vehicles() || []).filter((v) => inPick(v.stationId));
    const tasks = [];
    for (const v of vs)
      if (v.status === "clarify" || v.status === "not_ready")
        tasks.push([
          "bad",
          t(`nui.ov.task.${v.status}`, { unit: v.unit }),
          v.station,
          `data-org-veh="${esc(v.unit)}"`,
        ]);
    for (const x of list) {
      if (x.cap.pending > 0 && x.cap.room === 0)
        tasks.push([
          "warn",
          t("nui.ov.task.no_room", { station: x.label }),
          t("nui.ov.task.no_room_d", { n: x.cap.pending }),
          `data-org-st="${esc(x.id)}"`,
        ]);
      else if (x.cap.hooks > 0 && x.cap.hooksFree === 0)
        tasks.push([
          "warn",
          t("nui.ov.task.hooks", { station: x.label }),
          "",
          `data-org-st="${esc(x.id)}"`,
        ]);
    }
    const hist = (s.history?.list || [])
      .filter((h) => !h.stationId || inPick(h.stationId))
      .slice(0, 6);
    return (
      `<div class="kpis">${kpis.map(([k, v, sub]) => `<div class="kpi${String(v).length > 7 ? " money" : ""}"><span>${esc(t(k))}</span><b class="num">${esc(v)}</b>${sub ? `<small>${esc(sub)}</small>` : ""}</div>`).join("")}</div>` +
      `<div class="cols">` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.ov.tasks"))}</h2><small>${tasks.length}</small></div>` +
      (tasks.length
        ? `<div class="msgs">${tasks.map(([k, a, b, attr]) => `<button type="button" class="msg ${k}" ${attr}>${ic("info")}<span class="grow"><strong>${esc(a)}</strong>${b ? `<span>${esc(b)}</span>` : ""}</span>${ic("chev")}</button>`).join("")}</div>`
        : empty("nui.ov.no_tasks")) +
      `</section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.nav.stations"))}</h2><button type="button" class="link" data-page="stations">${esc(t("nui.ov.all_stations"))} ${ic("chev")}</button></div>` +
      (list.length
        ? `<div class="scroll"><table><thead><tr><th>${esc(t("nui.p.station"))}</th><th class="r">${esc(t("nui.ov.vehicles"))}</th><th class="r">${esc(t("nui.ov.free"))}</th><th class="r">${esc(t("nui.st.room"))}</th></tr></thead><tbody>${list.map((x) => `<tr data-org-st="${esc(x.id)}"><td class="vn">${esc(x.label)}</td><td class="r num">${num(x.cap.vehicles)}</td><td class="r num">${num(x.cap.free)}</td><td class="r num">${num(x.cap.room)}</td></tr>`).join("")}</tbody></table></div>`
        : empty("nui.org.no_stations")) +
      `</section></div>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.ov.recent"))}</h2><button type="button" class="link" data-page="history">${esc(t("nui.nav.history"))} ${ic("chev")}</button></div>` +
      (hist.length
        ? `<ul class="tl">${hist.map((h) => `<li><time>${esc(when(h.at))}</time><i></i><span>${esc(h.text)}</span></li>`).join("")}</ul>`
        : empty("nui.hist.none")) +
      `</section>`
    );
  }

  // Stationer -------------------------------------------------------------------------------------------

  const legend = () =>
    `<div class="legend">${[
      ["free", "nui.st.free"],
      ["occ", "nui.st.occupied"],
      ["res", "nui.st.reserved"],
      ["blk", "nui.st.blocked"],
    ]
      .map(([c, k]) => `<span><i class="sw ${c}"></i>${esc(t(k))}</span>`)
      .join("")}</div>`;

  function capBar(c) {
    const n = Math.max(1, c.spaces);
    return `<div class="cbar"><i class="b-occ" style="width:${(c.occupied / n) * 100}%"></i><i class="b-res" style="width:${(c.reserved / n) * 100}%"></i><i class="b-blk" style="width:${(c.blocked / n) * 100}%"></i></div>`;
  }

  function stations() {
    if (s.st) return station();
    if (!s.stations) {
      loadStations();
      return empty("nui.p.loading");
    }
    const list = shown();
    if (!list.length) return `<section class="card">${empty("nui.org.no_stations")}</section>`;
    return (
      legend() +
      `<div class="stgrid">${list
        .map((x) => {
          const c = x.cap;
          const cells = [
            ["nui.ov.vehicles", c.vehicles],
            ["nui.ov.parked", c.parked],
            ["nui.ov.patrol", c.patrol],
            ["nui.st.spaces", c.spaces],
            ["nui.ov.free", c.free],
            ["nui.st.blocked_reserved", `${c.blocked} · ${c.reserved}`],
            ["nui.st.room", c.room],
            ["nui.st.hooks", `${c.hooks - c.hooksFree}/${c.hooks}`],
            ["nui.ov.pending", c.pending],
          ];
          return (
            `<button type="button" class="stc" data-org-st="${esc(x.id)}"><span class="stc-h"><span><strong>${esc(x.label)}</strong><small>${esc(x.district || "")}</small></span>${ic("chev")}</span>` +
            capBar(c) +
            `<span class="stc-g">${cells.map(([k, v]) => `<span><span>${esc(t(k))}</span><b class="num">${esc(v)}</b></span>`).join("")}</span>` +
            `<span class="stc-f"><span>${esc(t("nui.ov.disposable"))}</span><b class="num">${x.account ? esc(kr(x.account.disposable)) : "–"}</b></span></button>`
          );
        })
        .join("")}</div>`
    );
  }

  function station() {
    const d = s.detail;
    if (!d) return empty("nui.p.loading");
    const tabs = ["overview", "garage", "keys", "vehicles"];
    let body = "";
    if (s.tab === "overview") body = stOverview(d);
    if (s.tab === "garage") body = garage(d);
    if (s.tab === "keys") body = keys(d);
    if (s.tab === "vehicles") body = stVehicles(d);
    return (
      `<button type="button" class="back" data-org-back="1">${ic("left")} ${esc(t("nui.st.all"))}</button>` +
      `<section class="card"><div class="tabs">${tabs.map((k) => `<button type="button" data-org-tab="${k}" aria-pressed="${s.tab === k}">${esc(t(`nui.st.tab.${k}`))}</button>`).join("")}</div>${body}</section>`
    );
  }

  function stOverview(d) {
    const c = d.cap;
    const kp = [
      ["nui.ov.vehicles", c.vehicles],
      ["nui.ov.parked", c.parked],
      ["nui.ov.patrol", c.patrol],
      ["nui.ov.free", c.free],
      ["nui.st.room", c.room],
      ["nui.ov.pending", c.pending],
    ];
    const types = c.types
      .map(
        (x) =>
          `<div class="capbox ${x.room === 0 ? "bad" : ""}"><span>${esc(t("nui.st.room_kind", { kind: x.label }))}</span><b class="num">${num(x.room)}</b><small>${esc(t("nui.st.room_d", { spaces: x.spaces, blocked: x.blocked, assigned: x.assigned, pending: x.pending }))}</small></div>`,
      )
      .join("");
    const hooks = `<div class="capbox ${c.hooksFree === 0 ? "bad" : ""}"><span>${esc(t("nui.st.hooks_free"))}</span><b class="num">${num(c.hooksFree)}</b><small>${esc(t("nui.st.hooks_d", { hooks: c.hooks, vehicles: c.vehicles, pending: c.pending }))}</small></div>`;
    const orders = d.orders.length
      ? d.orders
          .map(
            (o) =>
              `<div class="row2"><span class="grow"><b>${esc(o.model)}</b><small>${esc(t("nui.st.order_n", { n: o.no }))}</small></span><span class="dot ${o.state === "waiting" ? "warn" : "iss"}">${esc(t(o.state === "waiting" ? "nui.st.waiting" : "nui.st.preparing"))}</span></div>`,
          )
          .join("")
      : empty("nui.st.no_orders");
    const a = d.account;
    return (
      `<div class="pad"><div class="kpis">${kp.map(([k, v]) => `<div class="kpi"><span>${esc(t(k))}</span><b class="num">${num(v)}</b></div>`).join("")}</div></div>` +
      `<div class="chead"><h2>${esc(t("nui.st.capacity"))}</h2><small>${esc(t("nui.st.capacity_d"))}</small></div>` +
      `<div class="capline">${types}${hooks}</div>` +
      `<div class="cols pad2"><section class="card"><div class="chead"><h2>${esc(t("nui.st.upcoming"))}</h2></div>${orders}</section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.nav.economy"))}</h2></div>` +
      (a
        ? `<dl class="kv">${[
            ["nui.st.account", a.label],
            ["nui.st.balance", kr(a.balance)],
            ["nui.st.reserved_money", kr(a.reserved)],
            ["nui.ov.disposable", kr(a.disposable)],
          ]
            .map(([k, v]) => `<dt>${esc(t(k))}</dt><dd class="num">${esc(v)}</dd>`)
            .join("")}</dl>`
        : empty("nui.st.no_account")) +
      `</section></div>`
    );
  }

  function garage(d) {
    if (!d.spaces.length) return empty("nui.st.no_spaces");
    const floors = d.floors.length ? d.floors : [{ id: 0, label: t("nui.st.ground") }];
    if (s.floor === null || !floors.some((f) => f.id === s.floor)) {
      // Terrænet (etage 0) først, ellers den første etage med pladser.
      const has = (id) => d.spaces.some((x) => x.floor === id);
      s.floor = has(0) ? 0 : (floors.find((f) => has(f.id)) || floors[0]).id;
    }
    const sp = d.spaces.filter((x) => x.floor === s.floor);
    const fseg =
      floors.length > 1
        ? `<div class="seg">${floors.map((f) => `<button type="button" data-org-floor="${f.id}" aria-pressed="${f.id === s.floor}">${esc(f.label)} <span class="muted">${d.spaces.filter((x) => x.floor === f.id).length}</span></button>`).join("")}</div>`
        : `<b>${esc(floors[0].label)}</b>`;
    const vseg = `<div class="seg">${["plan", "list"].map((k) => `<button type="button" data-org-gview="${k}" aria-pressed="${s.gview === k}">${esc(t(`nui.st.view.${k}`))}</button>`).join("")}</div>`;
    return (
      `<div class="chead">${legend()}</div><div class="floorbar">${fseg}${vseg}</div>` +
      (sp.length ? (s.gview === "plan" ? plan(d, sp) : strip(sp)) : empty("nui.st.no_spaces_floor"))
    );
  }

  const cls = (x) => (x.state === "blocked" ? "blk" : x.state === "occupied" ? "occ" : "free");
  const code = (u) =>
    String(u || "")
      .split(" ")
      .map((p) => (/\d/.test(p) ? p : p[0] || ""))
      .join("");

  // Pladserne som kort (S14): én række pr. køretøjstype.
  function strip(sp) {
    const kinds = [...new Set(sp.map((x) => x.kind))];
    return kinds
      .map((k) => {
        const list = sp.filter((x) => x.kind === k).sort((a, b) => a.id.localeCompare(b.id));
        return `<div class="lot"><div class="psrow">${list
          .map((x) => {
            const c = cls(x);
            return `<div class="ps ${c}" ${x.unit ? `data-org-veh="${esc(x.unit)}" role="button" tabindex="0"` : ""}><span class="pid">${esc(x.id)}</span><span class="pic">${c === "occ" ? cartop(k) : c === "blk" ? ic("ban") : ""}</span><span class="plab">${x.unit ? `<strong>${esc(x.unit)}</strong>` : `<span>${esc(t(c === "blk" ? "nui.st.blocked" : "nui.st.free"))}</span>`}</span></div>`;
          })
          .join(
            "",
          )}</div>${k === "automobile" ? `<div class="lane">${esc(t("nui.st.lane"))}</div>` : ""}</div>`;
      })
      .join("");
  }

  // Planen tegnes ud fra pladsernes koordinater, retning og størrelse fra Garage Creator (nord opad).
  function plan(d, sp) {
    const k = 24;
    const rects = sp.map((x) => {
      const a = ((x.h || 0) * Math.PI) / 180;
      const c = Math.cos(a);
      const si = Math.sin(a);
      const hw = x.w / 2;
      const hl = x.l / 2;
      const pts = [
        [-hw, -hl],
        [hw, -hl],
        [hw, hl],
        [-hw, hl],
      ].map(([px, py]) => [x.x + px * c - py * si, x.y + px * si + py * c]);
      return { x, pts };
    });
    const corners = rects.flatMap((r) => r.pts);
    // Garageområdet (Garage Creator) tegnes på terrænet, ikke på andre etager.
    const area = s.floor === 0 ? (d.area || []).map((p) => [p.x, p.y]) : [];
    const all = corners.concat(area);
    const xs = all.map((p) => p[0]);
    const ys = all.map((p) => p[1]);
    const pad = 2;
    const minx = Math.min(...xs) - pad;
    const maxx = Math.max(...xs) + pad;
    const miny = Math.min(...ys) - pad;
    const maxy = Math.max(...ys) + pad;
    const X = (v) => ((v - minx) * k).toFixed(1);
    const Y = (v) => ((maxy - v) * k).toFixed(1);
    const poly = (pts) => pts.map((p) => `${X(p[0])},${Y(p[1])}`).join(" ");
    const W = ((maxx - minx) * k).toFixed(0);
    const H = ((maxy - miny) * k).toFixed(0);
    const shapes = rects
      .map(({ x, pts }) => {
        const c = cls(x);
        const icon =
          c === "occ"
            ? `<g transform="translate(${X(x.x)} ${Y(x.y)}) rotate(${-(x.h || 0)}) scale(${Math.min(x.w / 44, x.l / 80) * k * 0.85}) translate(-22 -40)">${cartop(
                x.kind,
              )
                .replace(/<svg[^>]*>/, '<g class="cartop">')
                .replace("</svg>", "</g>")}</g>`
            : "";
        return `<g class="${c}" ${x.unit ? `data-org-veh="${esc(x.unit)}" role="button" tabindex="0"` : ""}><title>${esc(x.id)}${x.unit ? ` · ${esc(x.unit)}` : ""}</title><polygon class="sp" points="${poly(pts)}"/>${icon}</g>`;
      })
      .join("");
    const labels = rects
      .map(({ x }) => {
        const fs = Math.max(10, Math.min(20, Math.min(x.w, x.l) * k * 0.26));
        const cx = Number(X(x.x));
        const cy = Number(Y(x.y));
        if (!x.unit)
          return `<text class="pid2" x="${cx}" y="${cy + fs * 0.35}" text-anchor="middle" style="font-size:${fs}px">${esc(x.id)}</text>`;
        const c = code(x.unit);
        const w = c.length * fs * 0.68 + fs;
        return `<g class="lbl" pointer-events="none"><rect x="${cx - w / 2}" y="${cy - fs * 0.8}" width="${w}" height="${fs * 1.6}" rx="${fs * 0.8}"/><text x="${cx}" y="${cy + fs * 0.35}" text-anchor="middle" style="font-size:${fs}px">${esc(c)}</text></g>`;
      })
      .join("");
    return (
      `<div class="plan"><svg viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(t("nui.st.plan_of", { station: d.label }))}">` +
      `<defs><pattern id="hatch" width="8" height="8" patternTransform="rotate(45)" patternUnits="userSpaceOnUse"><rect width="8" height="8" class="h1"/><rect width="3" height="8" class="h2"/></pattern></defs>` +
      (area.length ? `<polygon class="area" points="${poly(area)}"/>` : "") +
      shapes +
      labels +
      `</svg></div>`
    );
  }

  // Nøgleskabet som i spillet, men kun til visning: hvem har nøglen, og siden hvornår.
  function keys(d) {
    const by = new Map(d.keys.map((k) => [k.hook, k]));
    const total = Math.max(d.hooks, ...d.keys.map((k) => k.hook), 0);
    const present = d.keys.filter((k) => !k.out).length;
    const out = d.keys.filter((k) => k.out).length;
    const kp = [
      ["nui.st.hooks", d.hooks],
      ["nui.st.hooks_free", d.cap.hooksFree],
      ["nui.st.keys_in", present],
      ["nui.st.keys_out", out],
    ];
    const hooks = Array.from({ length: total }, (_, i) => {
      const k = by.get(i + 1);
      const inner = !k
        ? '<span class="slot"></span>'
        : k.out
          ? `<span class="hookout"><span><b>${esc(k.holder || "")}</b>${esc(t("nui.st.since", { at: when(k.since) }))}</span></span>`
          : `<span class="slot"><span class="key">${keySvg(esc, code(k.unit))}</span></span>`;
      return `<button type="button" class="hook" ${k ? `data-org-veh="${esc(k.unit)}"` : ""} aria-label="${esc(k ? k.unit : t("nui.cab.empty"))}"><span class="plate">${k ? esc(k.unit) : "&nbsp;"}</span><span class="peg"></span>${inner}</button>`;
    }).join("");
    return (
      `<div class="pad"><div class="kpis">${kp.map(([k, v]) => `<div class="kpi"><span>${esc(t(k))}</span><b class="num">${num(v)}</b></div>`).join("")}</div></div>` +
      (total
        ? `<div class="cabwrap"><div class="cab"><div class="ctop"><b>${esc(t("nui.st.cabinet_of", { station: d.label }))}</b><span>${esc(t("nui.st.view_only"))}</span></div><div class="board">${hooks}</div></div></div>`
        : empty("nui.st.no_cabinet")) +
      `<div class="chead"><h2>${esc(t("nui.st.keys"))}</h2></div>` +
      (d.keys.length
        ? `<div class="scroll"><table><thead><tr><th>${esc(t("nui.st.hook"))}</th><th>${esc(t("nui.term.unit"))}</th><th>${esc(t("nui.st.key"))}</th><th>${esc(t("nui.st.holder"))}</th><th>${esc(t("nui.st.since_h"))}</th></tr></thead><tbody>${d.keys.map((k) => `<tr data-org-veh="${esc(k.unit)}"><td class="num">${k.hook}</td><td class="vn">${esc(k.unit)}</td><td><span class="dot ${k.out ? "iss" : "ok"}">${esc(t(k.out ? "nui.st.key_out" : "nui.st.key_in"))}</span></td><td>${esc(k.holder || "–")}</td><td class="num">${esc(k.out ? when(k.since) : "–")}</td></tr>`).join("")}</tbody></table></div>`
        : empty("nui.st.no_keys"))
    );
  }

  function where(v) {
    if (v.where === "patrol") return t("nui.st.where.patrol", { name: v.holder || "" });
    if (v.where === "parked") return t("nui.st.where.parked", { space: v.space || "" });
    return t(`nui.st.where.${v.where || "loose"}`);
  }

  function stVehicles(d) {
    if (!d.vehicles.length) return empty("nui.p.no_vehicles");
    return `<div class="scroll"><table><thead><tr><th>${esc(t("nui.term.unit"))}</th><th>${esc(t("nui.p.model"))}</th><th>${esc(t("nui.term.plate"))}</th><th>${esc(t("nui.st.where_h"))}</th></tr></thead><tbody>${d.vehicles.map((v) => `<tr data-org-veh="${esc(v.unit)}"><td class="vn">${esc(v.unit)}</td><td>${esc(v.model)}</td><td><span class="plate">${esc(v.plate)}</span></td><td><span class="dot ${v.where === "patrol" ? "iss" : v.where === "parked" ? "ok" : "warn"}">${esc(where(v))}</span></td></tr>`).join("")}</tbody></table></div>`;
  }

  // Udleveringer ----------------------------------------------------------------------------------------

  function issues(canRevoke) {
    const vs = vehicles();
    if (!vs) return empty("nui.p.loading");
    const out = vs.filter((v) => v.status === "issued" && inPick(v.stationId));
    return (
      `<section class="card"><div class="chead"><h2>${esc(t("nui.iss.title"))}</h2><small>${esc(t("nui.iss.n", { n: out.length }))}</small></div>` +
      (out.length
        ? `<div class="scroll"><table><thead><tr><th>${esc(t("nui.term.unit"))}</th><th>${esc(t("nui.st.holder"))}</th><th>${esc(t("nui.p.station"))}</th><th></th></tr></thead><tbody>${out.map((v) => `<tr data-veh="${esc(v.unit)}"><td class="vn">${esc(v.unit)}</td><td>${esc(v.holder || "")}</td><td>${esc(v.station || "")}</td><td class="r">${canRevoke ? `<button type="button" class="btn sec sm" data-revoke="${esc(v.unit)}">${esc(t("nui.p.revoke"))}</button>` : ""}</td></tr>`).join("")}</tbody></table></div>`
        : empty("nui.iss.none")) +
      `</section>`
    );
  }

  // Historik --------------------------------------------------------------------------------------------

  function history() {
    if (!s.history) {
      loadHistory(false);
      return empty("nui.p.loading");
    }
    const q = s.hq.trim().toLowerCase();
    const groups = [...new Set(s.history.list.map((h) => h.group))].sort();
    const list = s.history.list.filter(
      (h) =>
        (!h.stationId || inPick(h.stationId)) &&
        (!s.hf || h.group === s.hf) &&
        (!q || `${h.text} ${h.unit || ""} ${h.who || ""}`.toLowerCase().includes(q)),
    );
    return (
      `<div class="tools"><input class="ctl search" type="search" data-org-hq="1" value="${esc(s.hq)}" placeholder="${esc(t("nui.hist.search"))}">` +
      `<select class="ctl" data-org-hf="1"><option value="">${esc(t("nui.hist.all"))}</option>${groups.map((g) => `<option value="${esc(g)}" ${g === s.hf ? "selected" : ""}>${esc(t(`nui.hist.group.${g}`))}</option>`).join("")}</select></div>` +
      `<section class="card">` +
      (list.length
        ? `<div class="scroll"><table><thead><tr><th>${esc(t("nui.hist.when"))}</th><th>${esc(t("nui.hist.what"))}</th><th>${esc(t("nui.p.station"))}</th><th>${esc(t("nui.hist.who"))}</th></tr></thead><tbody>${list.map((h) => `<tr ${h.unit ? `data-org-veh="${esc(h.unit)}"` : ""}><td class="num muted">${esc(when(h.at))}</td><td class="wrap">${esc(h.text)}</td><td>${esc(h.station || "–")}</td><td>${esc(h.who || "–")}</td></tr>`).join("")}</tbody></table></div>`
        : empty("nui.hist.none")) +
      (s.history.more
        ? `<div class="tfoot"><button type="button" class="link" data-org-more="1">${esc(t("nui.hist.more"))}</button></div>`
        : "") +
      `</section>`
    );
  }

  // Indstillinger → Adgang ------------------------------------------------------------------------------

  function placeLabel(level, target) {
    const a = s.view?.admin;
    if (!target) return "";
    if (level === "district") return a?.districts.find((d) => d.id === target)?.label || target;
    for (const d of a?.everything || []) {
      const st = d.stations.find((x) => x.id === target);
      if (st) return `${st.label} · ${d.label}`;
    }
    return target;
  }

  function access() {
    const a = s.view?.admin;
    if (!a) return empty("nui.p.loading");
    const scopeText = (lvl) => t(`nui.org.scope.${lvl}`);
    const people = a.people
      .map((p) => {
        const lvl = p.level || "none";
        const needs = lvl === "district" || lvl === "station";
        const place =
          s.view.model === "global" || lvl === "all"
            ? `<span class="muted">${esc(t("nui.org.everything"))}</span>`
            : !needs
              ? '<span class="muted">–</span>'
              : p.at && p.atLevel === lvl
                ? esc(placeLabel(p.atLevel, p.at))
                : `<span class="dot warn">${esc(t("nui.org.unassigned"))}</span>`;
        return `<tr><td class="vn">${esc(p.name)}${p.online ? "" : ` <small class="muted">${esc(t("nui.org.offline"))}</small>`}</td><td>${esc(p.roleLabel || "–")}</td><td>${place}</td><td class="r">${needs || p.at ? `<button type="button" class="btn sec sm" data-org-assign="${esc(p.charId)}">${esc(t("nui.org.edit"))}</button>` : ""}</td></tr>`;
      })
      .join("");
    const roles = a.roles
      .map((r) => {
        const jobs = Object.entries(r.jobs || {})
          .map(([j, g]) => t("nui.org.job_grade", { job: j, grade: g }))
          .join(", ");
        return `<tr><td class="vn">${esc(r.label)}</td><td>${esc(jobs || "–")}</td><td>${esc(scopeText(r.level))}</td></tr>`;
      })
      .join("");
    return (
      `<section class="card"><div class="chead"><h2>${esc(t("nui.org.model"))}</h2><span class="badge">${esc(t(`nui.org.model.${s.view.model}`))}</span></div><p class="hint pad0">${esc(t(`nui.org.model_d.${s.view.model}`))}</p></section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.org.assignments"))}</h2><small>${esc(t("nui.org.assign_hint"))}</small></div>` +
      (people
        ? `<div class="scroll"><table><thead><tr><th>${esc(t("nui.org.person"))}</th><th>${esc(t("nui.org.role"))}</th><th>${esc(t("nui.org.place"))}</th><th></th></tr></thead><tbody>${people}</tbody></table></div>`
        : empty("nui.org.no_people")) +
      `</section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.org.roles"))}</h2><small>${esc(t("nui.org.roles_hint"))}</small></div><div class="scroll"><table><thead><tr><th>${esc(t("nui.org.role"))}</th><th>${esc(t("nui.org.jobs"))}</th><th>${esc(t("nui.org.scope"))}</th></tr></thead><tbody>${roles}</tbody></table></div></section>`
    );
  }

  function openAssign(charId) {
    const p = s.view?.admin?.people.find((x) => x.charId === charId);
    if (!p) return;
    const lvl = p.level === "district" || p.level === "station" ? p.level : p.atLevel || "station";
    s.modal = { charId, name: p.name, level: lvl, target: p.atLevel === lvl ? p.at : "" };
    s.err = "";
    drawModal();
  }

  function drawModal() {
    const m = s.modal;
    const el = $("orgModal");
    if (!m) {
      el.hidden = true;
      el.innerHTML = "";
      return;
    }
    const a = s.view.admin;
    const opts =
      m.level === "district"
        ? a.districts.map((d) => [d.id, d.label])
        : a.everything.flatMap((d) => d.stations.map((st) => [st.id, `${st.label} · ${d.label}`]));
    el.innerHTML =
      `<div class="dlg" role="dialog" aria-modal="true"><header><h2>${esc(t("nui.org.assign_t", { name: m.name }))}</h2><p>${esc(t("nui.org.assign_d"))}</p></header>` +
      `<div class="dgrid"><label class="fld">${esc(t("nui.org.level"))}<select class="ctl" data-org-m="level">${["station", "district"].map((k) => `<option value="${k}" ${m.level === k ? "selected" : ""}>${esc(t(`nui.org.level.${k}`))}</option>`).join("")}</select></label>` +
      `<label class="fld">${esc(t(m.level === "district" ? "nui.org.level.district" : "nui.org.level.station"))}<select class="ctl" data-org-m="target"><option value="">–</option>${opts.map(([k, l]) => `<option value="${esc(k)}" ${m.target === k ? "selected" : ""}>${esc(l)}</option>`).join("")}</select></label>` +
      `${s.err ? `<p class="err" role="alert">${esc(s.err)}</p>` : ""}</div>` +
      `<footer><button type="button" class="btn sec" data-org-unassign="1">${esc(t("nui.org.remove"))}</button><span class="fsp"></span><button type="button" class="btn sec" data-org-close="1">${esc(t("nui.org.cancel"))}</button><button type="button" class="btn" data-org-save="1" ${m.target && !s.busy ? "" : "disabled"}>${esc(t("nui.org.save"))}</button></footer></div>`;
    el.hidden = false;
  }

  async function saveAssign(level) {
    const m = s.modal;
    if (!m || s.busy) return;
    s.busy = true;
    drawModal();
    const r = await bus.send("org:assign", {
      char: m.charId,
      name: m.name,
      level,
      target: level === "none" ? undefined : m.target,
    });
    s.busy = false;
    if (!r.ok) {
      s.err = t(`nui.org.err.${r.err?.details?.reason || r.err?.code || "generic"}`);
      drawModal();
      return;
    }
    s.view = r.data?.org || s.view;
    s.modal = null;
    drawModal();
    rerender();
  }

  // Hændelser -------------------------------------------------------------------------------------------

  function onClick(e) {
    const el =
      typeof e.target?.closest === "function"
        ? e.target.closest(
            "[data-org-dd],[data-org-pick],[data-org-st],[data-org-back],[data-org-tab],[data-org-floor],[data-org-gview],[data-org-veh],[data-org-more],[data-org-assign],[data-org-close],[data-org-save],[data-org-unassign]",
          )
        : null;
    const dd = $("orgDD");
    if (dd && !(el && (el.dataset.orgDd || el.dataset.orgPick))) dd.hidden = true;
    if (!el) return false;
    const d = el.dataset;
    if (d.orgDd) {
      if (dd) dd.hidden = !dd.hidden;
      return true;
    }
    if (d.orgPick) {
      s.pick = d.orgPick;
      if (s.st && !inPick(s.st)) s.st = null;
      rerender();
      return true;
    }
    if (d.orgSt) {
      s.st = d.orgSt;
      s.tab = "overview";
      s.floor = null;
      loadStation(d.orgSt);
      rerender("stations");
      return true;
    }
    if (d.orgBack) {
      s.st = null;
      s.stations = null;
      rerender();
      return true;
    }
    if (d.orgTab) {
      s.tab = d.orgTab;
      rerender();
      return true;
    }
    if (d.orgFloor !== undefined) {
      s.floor = Number(d.orgFloor);
      rerender();
      return true;
    }
    if (d.orgGview) {
      s.gview = d.orgGview;
      rerender();
      return true;
    }
    if (d.orgVeh) {
      openVehicle(d.orgVeh);
      return true;
    }
    if (d.orgMore) {
      loadHistory(true);
      return true;
    }
    if (d.orgAssign) {
      openAssign(d.orgAssign);
      return true;
    }
    if (d.orgClose) {
      s.modal = null;
      drawModal();
      return true;
    }
    if (d.orgSave) {
      saveAssign(s.modal.level);
      return true;
    }
    if (d.orgUnassign) {
      saveAssign("none");
      return true;
    }
    return false;
  }

  function onInput(e) {
    const d = e.target?.dataset || {};
    if (d.orgHq) {
      s.hq = e.target.value;
      rerender();
      const n = document.querySelector("[data-org-hq]");
      if (n) {
        n.focus();
        n.setSelectionRange(n.value.length, n.value.length);
      }
      return true;
    }
    if (d.orgHf !== undefined) {
      s.hf = e.target.value;
      rerender();
      return true;
    }
    if (d.orgM && s.modal) {
      s.modal[d.orgM] = e.target.value;
      if (d.orgM === "level") s.modal.target = "";
      drawModal();
      return true;
    }
    return false;
  }

  function onKey(e) {
    if (e.key === "Escape" && s.modal) {
      s.modal = null;
      drawModal();
      return true;
    }
    if (e.key === "Enter" && e.target?.dataset?.orgVeh) {
      openVehicle(e.target.dataset.orgVeh);
      return true;
    }
    return false;
  }

  function reset() {
    Object.assign(s, {
      stations: null,
      st: null,
      detail: null,
      history: null,
      modal: null,
      tab: "overview",
    });
    drawModal();
  }

  function head() {
    if (s.st && s.detail) return { title: s.detail.label, sub: s.detail.district || "" };
    return null;
  }

  return {
    load,
    reset,
    picker,
    who,
    inPick,
    pickLabel,
    head,
    overview,
    stations,
    issues,
    history,
    access,
    onClick,
    onInput,
    onKey,
    hasModal: () => s.modal !== null,
    view: () => s.view,
    leaveStation: () => {
      s.st = null;
    },
  };
}
