// Portalens økonomiside (F6, prototype godkendt 15. december 2026). Serveren afgør alt: siden viser kun serverens
// data og sender ønsker. Rettighederne (economy.*) kommer fra serveren og styrer, hvilke knapper der vises.
// Tekster kommer fra ui:locale. Al tekst escapes.

const TYPE_GROUPS = [
  "",
  "alloc",
  "back",
  "tr",
  "deposit",
  "withdraw",
  "external",
  "source",
  "opening",
];

export function createEconomy({ bus, t, esc, $, ic, rerender: renderPortal }) {
  const s = {
    data: null,
    view: "overview",
    acc: null,
    tx: null,
    accTx: null,
    filter: { account: "", type: "", search: "" },
    modal: null,
    toast: "",
    loading: false,
    settings: null,
  };
  let toastTimer = 0;
  // Siden tegnes forfra. Står markøren i et filterfelt, beholdes den.
  function rerender() {
    const a = document.activeElement;
    const key = a?.dataset?.ecoF;
    const pos = a?.selectionStart;
    renderPortal();
    if (!key) return;
    const el = document.querySelector(`[data-eco-f="${key}"]`);
    if (!el) return;
    el.focus();
    try {
      if (pos !== null && pos !== undefined) el.setSelectionRange(pos, pos);
    } catch {
      /* select-felter har ingen markør */
    }
  }
  let searchTimer = 0;

  const kr = (n) => `${Number(n || 0).toLocaleString(t.lang())} kr`;
  const when = (ms) =>
    new Date(ms).toLocaleString(t.lang(), {
      day: "numeric",
      month: "short",
      year: "numeric",
      hour: "2-digit",
      minute: "2-digit",
    });
  const can = (k) => s.data?.rights?.[k] === true;
  const accOf = (id) => (s.data?.accounts || []).find((a) => a.id === id);
  const kids = (a) => (s.data?.accounts || []).filter((x) => x.parent === a.id);
  const level = (a) => t(a.level === "district" ? "nui.eco.district" : "nui.eco.station");
  const source = (a) => t(a.source === "esx" ? "nui.eco.src_esx" : "nui.eco.src_fleet");

  function errText(reply) {
    const d = reply?.err?.details || {};
    const key = `nui.eco.err.${d.reason || reply?.err?.code || "generic"}`;
    const text = t(key, {
      account: d.account || "",
      disposable: kr(d.disposable),
      society: d.society || "",
    });
    return text === key ? t("nui.eco.err.generic", { code: reply?.err?.code || "?" }) : text;
  }

  function showToast(key) {
    s.toast = t(key);
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      s.toast = "";
      paintToast();
    }, 2600);
    paintToast();
  }
  function paintToast() {
    const el = $("ecoToast");
    if (!el) return;
    el.hidden = !s.toast;
    el.textContent = s.toast;
  }

  async function load() {
    if (s.loading) return;
    s.loading = true;
    const r = await bus.send("economy:view");
    s.loading = false;
    s.data = r.ok ? r.data?.economy || null : null;
    s.error = r.ok ? "" : errText(r);
    s.settings = null;
    rerender();
  }

  async function loadTx(target, more) {
    const f = target === "acc" ? { account: s.acc } : { ...s.filter };
    const list = target === "acc" ? s.accTx : s.tx;
    if (more && list?.list?.length) f.before = list.list[list.list.length - 1].no;
    const data = {};
    for (const [k, v] of Object.entries(f))
      if (v !== "" && v !== null && v !== undefined) data[k] = v;
    const r = await bus.send("economy:tx", data);
    const page = { list: r.ok ? r.data?.tx || [] : [], more: r.ok && r.data?.more === true };
    if (more && list) page.list = list.list.concat(page.list);
    if (target === "acc") s.accTx = page;
    else s.tx = page;
    rerender();
  }

  // Tabeller -----------------------------------------------------------------------------------------------

  function accRows(list, full) {
    const ids = new Set(list.map((a) => a.id));
    const order = [];
    for (const d of list.filter((a) => a.level === "district")) {
      order.push(d);
      for (const st of list.filter((a) => a.parent === d.id)) order.push(st);
    }
    for (const st of list.filter((a) => a.level === "station" && !ids.has(a.parent)))
      order.push(st);
    return order
      .map((a) => {
        const sub = a.level === "station" && ids.has(a.parent);
        const state = !a.online
          ? `<small class="fdesc neg">${esc(t("nui.eco.offline"))}</small>`
          : a.waiting
            ? `<small class="fdesc neg">${esc(t("nui.eco.waiting"))}</small>`
            : a.shared
              ? `<small class="fdesc neg">${esc(t("nui.eco.shared"))}</small>`
              : "";
        return (
          `<tr data-acc="${esc(a.id)}" tabindex="0" class="${sub ? "sub" : ""}">` +
          `<td><b>${esc(a.label)}</b><small class="fdesc">${esc(level(a))}</small>${full ? "" : state}</td>` +
          (full
            ? `<td>${esc(source(a))}${a.source === "esx" ? `<small class="fdesc mono">${esc(a.society)}</small>` : ""}${state}</td>`
            : "") +
          `<td class="r num">${kr(a.balance)}</td><td class="r num">${kr(a.reserved)}</td>` +
          `<td class="r num"><b>${kr(a.disposable)}</b></td><td class="go">${ic("chev")}</td></tr>`
        );
      })
      .join("");
  }
  function accTable(list, full) {
    const th = (k, r) => `<th${r ? ' class="r"' : ""}>${esc(t(k))}</th>`;
    return (
      `<div class="scroll"><table><thead><tr>${th("nui.eco.h_account")}${full ? th("nui.eco.h_source") : ""}` +
      `${th("nui.eco.balance", 1)}${th("nui.eco.reserved", 1)}${th("nui.eco.disposable", 1)}<th></th></tr></thead>` +
      `<tbody>${accRows(list, full)}</tbody></table></div>`
    );
  }
  function miniTable(list) {
    return (
      `<div class="scroll"><table><thead><tr><th>${esc(t("nui.eco.station"))}</th><th class="r">${esc(t("nui.eco.disposable"))}</th><th></th></tr></thead><tbody>` +
      list
        .map(
          (a) =>
            `<tr data-acc="${esc(a.id)}" tabindex="0"><td><b>${esc(a.label)}</b></td><td class="r num"><b>${kr(a.disposable)}</b></td><td class="go">${ic("chev")}</td></tr>`,
        )
        .join("") +
      `</tbody></table></div>`
    );
  }
  function who(x) {
    if (x.actorType === "external") return t("nui.eco.actor_external");
    return x.name || t("nui.eco.actor_system");
  }
  function txTable(list, withAcc) {
    if (!list.length) return `<div class="empty"><span>${esc(t("nui.eco.no_tx"))}</span></div>`;
    const th = (k, r) => `<th${r ? ' class="r"' : ""}>${esc(t(k))}</th>`;
    return (
      `<div class="scroll"><table class="plain"><thead><tr>${th("nui.eco.h_time")}${th("nui.eco.h_no")}` +
      `${withAcc ? th("nui.eco.h_account") : ""}${th("nui.eco.h_type")}${th("nui.eco.h_text")}${th("nui.eco.h_by")}` +
      `${th("nui.eco.h_amount", 1)}${th("nui.eco.h_after", 1)}</tr></thead><tbody>` +
      list
        .map((x) => {
          const other = x.counter ? accOf(x.counter) : null;
          const acc = accOf(x.account);
          return (
            `<tr><td class="num">${esc(when(x.at))}</td><td class="mono">T-${String(x.no).padStart(6, "0")}</td>` +
            (withAcc ? `<td>${esc(acc ? acc.label : x.account)}</td>` : "") +
            `<td>${esc(t(`nui.eco.tt.${x.type}`))}${other ? `<small class="fdesc">${esc(t(x.amount < 0 ? "nui.eco.to" : "nui.eco.from", { account: other.label }))}</small>` : ""}</td>` +
            `<td class="wrap">${esc(x.text || "–")}</td><td>${esc(who(x))}</td>` +
            `<td class="r num ${x.amount < 0 ? "neg" : "pos"}">${x.amount > 0 ? "+" : "−"}${kr(Math.abs(x.amount))}</td>` +
            `<td class="r num">${kr(x.balance)}</td></tr>`
          );
        })
        .join("") +
      `</tbody></table></div>`
    );
  }
  const kpis = (rows) =>
    `<div class="kpis ekpis">${rows.map(([k, v]) => `<div class="kpi"><span>${esc(t(k))}</span><b class="num">${v}</b></div>`).join("")}</div>`;
  const more = (target, page) =>
    page?.more
      ? `<div class="tfoot"><button type="button" class="link" data-eco-more="${target}">${esc(t("nui.eco.more"))}</button></div>`
      : "";

  function actions() {
    if (!s.data.enabled) return "";
    const b = [];
    if (can("economy.transfer") && s.data.stationBudgets)
      b.push(
        `<button type="button" class="btn sm" data-eco-act="alloc">${esc(t("nui.eco.alloc"))}</button>`,
      );
    if (can("economy.transfer") && s.data.accounts.length > 1)
      b.push(
        `<button type="button" class="btn sec sm" data-eco-act="transfer">${esc(t("nui.eco.transfer"))}</button>`,
      );
    if (can("economy.adjust"))
      b.push(
        `<button type="button" class="btn sec sm" data-eco-act="adjust">${esc(t("nui.eco.adjust"))}</button>`,
      );
    return b.length ? `<div class="hacts">${b.join("")}</div>` : "";
  }
  function banners(list) {
    const out = [];
    if (!s.data.enabled) out.push(["warn", "nui.eco.off", ""]);
    if (list.some((a) => a.source === "esx" && !a.online))
      out.push(["warn", "nui.eco.offline_banner", "nui.eco.offline_banner_sub"]);
    return out
      .map(
        ([c, k, sub]) =>
          `<div class="tstate ${c}">${ic("info")}<span>${esc(t(k))}${sub ? `<small>${esc(t(sub))}</small>` : ""}</span></div>`,
      )
      .join("");
  }
  function openPayments() {
    const list = s.data.open || [];
    if (!list.length) return "";
    return (
      `<section class="card"><div class="chead"><h2>${esc(t("nui.eco.recon_title"))}</h2></div>` +
      `<p class="hint pad">${esc(t("nui.eco.recon_hint"))}</p><div class="scroll"><table class="plain"><thead><tr>` +
      `<th>${esc(t("nui.eco.h_time"))}</th><th>${esc(t("nui.eco.h_account"))}</th><th>${esc(t("nui.eco.h_type"))}</th>` +
      `<th>${esc(t("nui.eco.h_by"))}</th><th class="r">${esc(t("nui.eco.h_amount"))}</th><th></th></tr></thead><tbody>` +
      list
        .map((p) => {
          const a = accOf(p.account);
          return (
            `<tr><td class="num">${esc(when(p.at))}</td><td>${esc(a ? a.label : p.account)}</td>` +
            `<td>${esc(t(`nui.eco.pk.${p.kind}`))}</td><td>${esc(p.name || "–")}</td><td class="r num">${kr(p.amount)}</td>` +
            `<td class="r">${can("economy.reconcile") && p.state === "unknown" ? `<button type="button" class="btn sec sm" data-eco-recon="${esc(p.id)}">${esc(t("nui.eco.reconcile"))}</button>` : ""}</td></tr>`
          );
        })
        .join("") +
      `</tbody></table></div></section>`
    );
  }

  // Sider --------------------------------------------------------------------------------------------------

  function tabs() {
    const v = [
      ["overview", "nui.eco.v_overview"],
      ["accounts", "nui.eco.v_accounts"],
      ["tx", "nui.eco.v_tx"],
    ].concat(can("economy.settings") ? [["settings", "nui.eco.v_settings"]] : []);
    return (
      `<div class="wtabs"><div class="seg lg" role="tablist">` +
      v
        .map(
          ([k, l]) =>
            `<button type="button" role="tab" data-eco-view="${k}" aria-pressed="${s.view === k}">${esc(t(l))}</button>`,
        )
        .join("") +
      `</div></div>`
    );
  }

  function pgOverview() {
    const list = s.data.accounts;
    const sum = (f) => list.reduce((n, a) => n + f(a), 0);
    const rows = [
      ["nui.eco.total", kr(sum((a) => a.balance))],
      ["nui.eco.reserved", kr(sum((a) => a.reserved))],
      ["nui.eco.disposable", kr(sum((a) => a.disposable))],
    ];
    if (s.data.stationBudgets)
      rows.push(["nui.eco.allocated", kr(sum((a) => (a.level === "station" ? a.balance : 0)))]);
    return (
      banners(list) +
      kpis(rows) +
      openPayments() +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.eco.v_accounts"))}</h2>${actions()}</div>${accTable(list, false)}</section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.eco.recent"))}</h2><button type="button" class="link" data-eco-view="tx">${esc(t("nui.eco.all_tx"))} ${ic("chev")}</button></div>${txTable(s.data.recent || [], true)}</section>`
    );
  }

  function pgAccounts() {
    return (
      banners(s.data.accounts) +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.eco.v_accounts"))}</h2>${actions()}</div>${accTable(s.data.accounts, true)}</section>`
    );
  }

  function pgTx() {
    if (!s.tx) {
      loadTx("all");
      return `<section class="card"><div class="empty"><span>${esc(t("nui.p.loading"))}</span></div></section>`;
    }
    const f = s.filter;
    const opt = (v, l, cur) =>
      `<option value="${esc(v)}" ${cur === v ? "selected" : ""}>${esc(l)}</option>`;
    return (
      `<section class="card"><div class="tools"><div class="filters">` +
      `<label class="search"><input type="search" data-eco-f="search" value="${esc(f.search)}" placeholder="${esc(t("nui.eco.search"))}"></label>` +
      `<select class="ctl sm fsel" data-eco-f="account">${opt("", t("nui.eco.all_accounts"), f.account)}${s.data.accounts.map((a) => opt(a.id, a.label, f.account)).join("")}</select>` +
      `<select class="ctl sm fsel" data-eco-f="type">${TYPE_GROUPS.map((g) => opt(g, t(`nui.eco.tg.${g || "all"}`), f.type)).join("")}</select>` +
      `</div></div>${txTable(s.tx.list, true)}${more("all", s.tx)}</section>`
    );
  }

  function pgAccount(a) {
    if (!s.accTx) loadTx("acc");
    const k = kids(a);
    const facts = [
      ["nui.eco.level", esc(level(a))],
      [
        "nui.eco.h_source",
        esc(source(a)) +
          (a.source === "esx" ? ` · <span class="mono">${esc(a.society)}</span>` : ""),
      ],
    ];
    const parent = a.parent && accOf(a.parent);
    if (parent) facts.push(["nui.eco.district", esc(parent.label)]);
    if (a.source === "esx")
      facts.push([
        "nui.eco.connection",
        a.online
          ? `<span class="dot ok">${esc(t("nui.eco.online"))}</span>`
          : `<span class="dot bad">${esc(t("nui.eco.offline"))}</span>`,
      ]);
    const rows = [
      ["nui.eco.balance", kr(a.balance)],
      ["nui.eco.reserved", kr(a.reserved)],
      ["nui.eco.disposable", kr(a.disposable)],
    ];
    if (a.level === "district" && s.data.stationBudgets)
      rows.push(["nui.eco.allocated", kr(k.reduce((n, x) => n + x.balance, 0))]);
    return (
      `<button type="button" class="back" data-eco-back="1">${ic("left")} ${esc(t("nui.eco.v_accounts"))}</button>` +
      (a.source === "esx" ? banners([a]) : "") +
      kpis(rows) +
      `<div class="cols"><section class="card"><div class="chead"><h2>${esc(t("nui.eco.account"))}</h2></div>` +
      `<dl class="kv">${facts.map(([d, v]) => `<dt>${esc(t(d))}</dt><dd>${v}</dd>`).join("")}</dl></section>` +
      (k.length
        ? `<section class="card"><div class="chead"><h2>${esc(t("nui.eco.stations"))}</h2></div>${miniTable(k)}</section>`
        : "") +
      `</div><section class="card"><div class="chead"><h2>${esc(t("nui.eco.v_tx"))}</h2>${actions()}</div>` +
      (s.accTx
        ? txTable(s.accTx.list, false) + more("acc", s.accTx)
        : `<div class="empty"><span>${esc(t("nui.p.loading"))}</span></div>`) +
      `</section>`
    );
  }

  function pgSettings() {
    if (!s.settings) {
      s.settings = {
        enabled: s.data.enabled,
        stationBudgets: s.data.stationBudgets,
        districts: (s.data.districts || []).map((d) => ({
          id: d.id,
          label: d.label,
          source: d.source,
          society: d.society || "society_police",
        })),
        err: "",
        busy: false,
      };
    }
    const c = s.settings;
    const sel = (key, opts, val) =>
      `<select class="ctl" data-eco-set="${key}">${opts.map(([v, l]) => `<option value="${v}" ${val === v ? "selected" : ""}>${esc(t(l))}</option>`).join("")}</select>`;
    const onoff = [
      ["on", "nui.eco.on"],
      ["off", "nui.eco.off_opt"],
    ];
    const row = (title, desc, ctl) =>
      `<dt>${esc(t(title))}<span class="cfgdesc">${esc(t(desc))}</span></dt><dd>${ctl}</dd>`;
    return (
      (c.err ? `<p class="err tl0" role="alert">${esc(c.err)}</p>` : "") +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.eco.s_title"))}</h2></div><div class="cfg"><dl class="kv">` +
      row(
        "nui.eco.s_enabled",
        "nui.eco.s_enabled_d",
        sel("enabled", onoff, c.enabled ? "on" : "off"),
      ) +
      row(
        "nui.eco.s_stations",
        "nui.eco.s_stations_d",
        sel("stationBudgets", onoff, c.stationBudgets ? "on" : "off"),
      ) +
      `</dl></div></section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.eco.s_districts"))}</h2></div><div class="cfg"><dl class="kv">` +
      c.districts
        .map(
          (d, i) =>
            `<dt>${esc(d.label)}<span class="cfgdesc">${esc(t(d.source === "esx" ? "nui.eco.s_esx_d" : "nui.eco.s_fleet_d"))}</span></dt><dd>` +
            sel(
              `src:${i}`,
              [
                ["fleet", "nui.eco.src_fleet"],
                ["esx", "nui.eco.src_esx_long"],
              ],
              d.source,
            ) +
            (d.source === "esx"
              ? `<input class="ctlin" data-eco-set="soc:${i}" value="${esc(d.society)}" maxlength="64" aria-label="${esc(t("nui.eco.society"))}">`
              : "") +
            `</dd>`,
        )
        .join("") +
      `</dl><p class="hint">${esc(t(s.data.society ? "nui.eco.s_hint" : "nui.eco.s_no_society"))}</p></div>` +
      `<div class="tfoot r"><button type="button" class="btn" data-eco-save="1" ${c.busy ? "disabled" : ""}>${esc(t("nui.eco.save"))}</button></div></section>`
    );
  }

  function page() {
    if (!s.data) {
      if (!s.error) load();
      return s.error
        ? `<p class="err tl0" role="alert">${esc(s.error)}</p>`
        : `<div class="empty"><span>${esc(t("nui.p.loading"))}</span></div>`;
    }
    const a = s.acc && accOf(s.acc);
    if (a) return pgAccount(a);
    s.acc = null;
    return (
      tabs() +
      (
        { overview: pgOverview, accounts: pgAccounts, tx: pgTx, settings: pgSettings }[s.view] ||
        pgOverview
      )()
    );
  }

  function head() {
    const a = s.data && s.acc && accOf(s.acc);
    if (!a) return null;
    return { title: a.label, sub: `${level(a)} · ${source(a)}` };
  }

  // Dialoger -----------------------------------------------------------------------------------------------

  function openModal(type, payment) {
    const list = s.data.accounts;
    const cur = s.acc && accOf(s.acc);
    const stations = list.filter((a) => a.level === "station");
    let from = "";
    let to = "";
    if (type === "alloc") {
      const st = cur?.level === "station" ? cur : (cur ? kids(cur)[0] : null) || stations[0];
      if (!st) return;
      to = st.id;
    } else if (type === "transfer") {
      from = cur ? cur.id : list[0].id;
      const f = accOf(from);
      to =
        (f.level === "station" ? f.parent : kids(f)[0]?.id) || list.find((a) => a.id !== from).id;
    } else if (type === "adjust") {
      to = cur ? cur.id : list[0].id;
    }
    s.modal = {
      type,
      payment,
      f: { from, to, amount: "", text: "", dir: "in", outcome: "done" },
      err: "",
    };
    paintModal();
    setTimeout(
      () => document.querySelector("#ecoModal [data-m=amount],#ecoModal [data-m=text]")?.focus(),
      0,
    );
  }

  const amountOf = (v) => parseInt(String(v).replace(/\D/g, ""), 10) || 0;

  function paintModal() {
    const el = $("ecoModal");
    if (!el) return;
    const m = s.modal;
    el.hidden = !m;
    if (!m) {
      el.innerHTML = "";
      return;
    }
    const f = m.f;
    const list = s.data.accounts;
    const opts = (items, val) =>
      items
        .map(
          (a) =>
            `<option value="${esc(a.id)}" ${val === a.id ? "selected" : ""}>${esc(a.label)} · ${kr(a.disposable)}</option>`,
        )
        .join("");
    const amount = `<div class="fld"><label for="eAmt">${esc(t("nui.eco.f_amount"))}</label><input id="eAmt" inputmode="numeric" data-m="amount" value="${esc(f.amount)}" placeholder="0"></div>`;
    const text = (req) =>
      `<div class="fld"><label for="eTxt">${esc(t(req ? "nui.eco.f_reason" : "nui.eco.f_text"))}</label><input id="eTxt" data-m="text" maxlength="120" value="${esc(f.text)}" placeholder="${esc(t(req ? "nui.eco.f_required" : "nui.eco.f_text_ph"))}"><small>${esc(t("nui.eco.f_kept"))}</small></div>`;
    let title;
    let lead;
    let go;
    let body;
    const n = amountOf(f.amount);
    const changes = [];
    if (m.type === "alloc") {
      const st = accOf(f.to);
      const d = st && accOf(st.parent);
      title = "nui.eco.alloc";
      lead = "nui.eco.alloc_p";
      go = "nui.eco.alloc_go";
      body =
        `<div class="fld"><label for="eTo">${esc(t("nui.eco.station"))}</label><select id="eTo" class="ctl" data-m="to">${opts(
          list.filter((a) => a.level === "station"),
          f.to,
        )}</select></div>` +
        (d
          ? `<div class="fld"><span class="lbl">${esc(t("nui.eco.f_from"))}</span><span>${esc(d.label)} · ${esc(t("nui.eco.disposable_l"))} ${kr(d.disposable)}</span></div>`
          : "") +
        amount +
        text(false);
      if (d && n) changes.push([d, -n], [st, n]);
    } else if (m.type === "transfer") {
      title = "nui.eco.transfer";
      lead = "nui.eco.transfer_p";
      go = "nui.eco.transfer_go";
      const a = accOf(f.from);
      const b = accOf(f.to);
      const pair = a && b && (b.parent === a.id || a.parent === b.id);
      body =
        `<div class="fld"><label for="eFrom">${esc(t("nui.eco.f_from"))}</label><select id="eFrom" class="ctl" data-m="from">${opts(list, f.from)}</select></div>` +
        `<div class="fld"><label for="eTo">${esc(t("nui.eco.f_to"))}</label><select id="eTo" class="ctl" data-m="to">${opts(
          list.filter((x) => x.id !== f.from),
          f.to,
        )}</select></div>` +
        amount +
        text(!pair);
      if (a && b && n) changes.push([a, -n], [b, n]);
    } else if (m.type === "adjust") {
      title = "nui.eco.adjust";
      lead = "nui.eco.adjust_p";
      go = f.dir === "out" ? "nui.eco.withdraw_go" : "nui.eco.deposit_go";
      const a = accOf(f.to);
      body =
        `<div class="fld"><label for="eTo">${esc(t("nui.eco.h_account"))}</label><select id="eTo" class="ctl" data-m="to">${opts(list, f.to)}</select></div>` +
        `<div class="fld"><span class="lbl">${esc(t("nui.eco.f_action"))}</span>` +
        `<label class="radio"><input type="radio" name="edir" data-m="dir" value="in" ${f.dir !== "out" ? "checked" : ""}> ${esc(t("nui.eco.tt.deposit"))}</label>` +
        `<label class="radio"><input type="radio" name="edir" data-m="dir" value="out" ${f.dir === "out" ? "checked" : ""}> ${esc(t("nui.eco.tt.withdraw"))}</label></div>` +
        amount +
        text(true);
      if (a && n) changes.push([a, f.dir === "out" ? -n : n]);
    } else {
      const p = (s.data.open || []).find((x) => x.id === m.payment);
      const a = p && accOf(p.account);
      title = "nui.eco.reconcile";
      lead = "nui.eco.recon_p";
      go = "nui.eco.recon_go";
      body =
        (p
          ? `<dl class="kv sumkv"><dt>${esc(t("nui.eco.h_account"))}</dt><dd>${esc(a ? a.label : p.account)}</dd><dt>${esc(t("nui.eco.h_amount"))}</dt><dd class="num">${kr(p.amount)}</dd><dt>${esc(t("nui.eco.h_by"))}</dt><dd>${esc(p.name || "–")}</dd></dl>`
          : "") +
        `<div class="fld"><span class="lbl">${esc(t("nui.eco.f_outcome"))}</span>` +
        `<label class="radio"><input type="radio" name="eout" data-m="outcome" value="done" ${f.outcome === "done" ? "checked" : ""}> ${esc(t("nui.eco.recon_done"))}</label>` +
        `<label class="radio"><input type="radio" name="eout" data-m="outcome" value="failed" ${f.outcome === "failed" ? "checked" : ""}> ${esc(t("nui.eco.recon_failed"))}</label></div>` +
        `<div class="fld"><label for="eTxt">${esc(t("nui.eco.f_reason"))}</label><input id="eTxt" data-m="text" maxlength="120" value="${esc(f.text)}" placeholder="${esc(t("nui.eco.f_required"))}"></div>`;
    }
    const sum = changes.length
      ? `<dl class="kv sumkv">${changes.map(([a, d]) => `<dt>${esc(a.label)}</dt><dd class="num ${a.disposable + d < 0 ? "neg" : ""}">${kr(a.disposable)} → ${kr(a.disposable + d)}</dd>`).join("")}</dl>`
      : "";
    el.innerHTML =
      `<div class="dlg sm" role="dialog" aria-modal="true" aria-labelledby="ecoT"><header><h2 id="ecoT">${esc(t(title))}</h2><p>${esc(t(lead))}</p></header>` +
      (m.err ? `<p class="err" role="alert">${esc(m.err)}</p>` : "") +
      `<div class="dgrid"><div>${body}${sum}</div></div>` +
      `<footer><span class="fsp"></span><button type="button" class="btn sec" data-eco-mclose="1">${esc(t("nui.eco.cancel"))}</button>` +
      `<button type="button" class="btn" data-eco-submit="1" ${m.busy ? "disabled" : ""}>${esc(t(go))}</button></footer></div>`;
  }

  async function submit() {
    const m = s.modal;
    if (!m || m.busy) return;
    const f = m.f;
    const n = amountOf(f.amount);
    const text = f.text.trim();
    let name;
    let data;
    if (m.type === "reconcile") {
      if (!text) return fail(t("nui.eco.err.text_required"));
      name = "economy:reconcile";
      data = { payment: m.payment, outcome: f.outcome, note: text };
    } else {
      if (n <= 0) return fail(t("nui.eco.err.amount"));
      if (m.type === "adjust") {
        if (!text) return fail(t("nui.eco.err.text_required"));
        name = "economy:adjust";
        data = { account: f.to, amount: f.dir === "out" ? -n : n, text };
      } else {
        const from = m.type === "alloc" ? accOf(f.to)?.parent : f.from;
        name = "economy:transfer";
        data = { from, to: f.to, amount: n, text };
      }
    }
    m.busy = true;
    m.err = "";
    paintModal();
    const r = await bus.send(name, data);
    m.busy = false;
    if (!r.ok) return fail(errText(r));
    s.data = r.data?.economy || s.data;
    s.modal = null;
    s.tx = null;
    s.accTx = null;
    paintModal();
    showToast(
      {
        alloc: "nui.eco.ok_alloc",
        transfer: "nui.eco.ok_transfer",
        adjust: "nui.eco.ok_adjust",
        reconcile: "nui.eco.ok_recon",
      }[m.type],
    );
    rerender();
  }
  function fail(text) {
    s.modal.err = text;
    paintModal();
  }

  async function saveSettings() {
    const c = s.settings;
    c.busy = true;
    c.err = "";
    rerender();
    const r = await bus.send("economy:settings", {
      enabled: c.enabled,
      stationBudgets: c.stationBudgets,
      districts: c.districts.map((d) =>
        d.source === "esx"
          ? { id: d.id, source: d.source, society: d.society.trim() }
          : { id: d.id, source: d.source },
      ),
    });
    c.busy = false;
    if (!r.ok) {
      c.err = errText(r);
      rerender();
      return;
    }
    s.data = r.data?.economy || s.data;
    s.settings = null;
    s.tx = null;
    showToast("nui.eco.ok_settings");
    rerender();
  }

  // Hændelser ----------------------------------------------------------------------------------------------

  function onClick(e) {
    const modalEl = $("ecoModal");
    if (modalEl && e.target === modalEl) {
      s.modal = null;
      paintModal();
      return true;
    }
    const row = e.target.closest?.("tr[data-acc]");
    if (row) {
      s.acc = row.dataset.acc;
      s.accTx = null;
      rerender();
      return true;
    }
    const b = e.target.closest?.("button");
    if (!b) return false;
    const d = b.dataset;
    if (d.ecoView) {
      s.view = d.ecoView;
      s.acc = null;
      if (d.ecoView === "tx") s.tx = null;
      rerender();
    } else if (d.ecoBack) {
      s.acc = null;
      rerender();
    } else if (d.ecoAct) openModal(d.ecoAct);
    else if (d.ecoRecon) openModal("reconcile", d.ecoRecon);
    else if (d.ecoMclose) {
      s.modal = null;
      paintModal();
    } else if (d.ecoSubmit) submit();
    else if (d.ecoMore) loadTx(d.ecoMore, true);
    else if (d.ecoSave) saveSettings();
    else return false;
    return true;
  }

  function onInput(e) {
    const d = e.target.dataset || {};
    if (d.m && s.modal) {
      const f = s.modal.f;
      f[d.m] = e.target.value;
      if (d.m === "from" && f.to === f.from)
        f.to = s.data.accounts.find((a) => a.id !== f.from)?.id || "";
      s.modal.err = "";
      if (e.target.tagName === "SELECT" || e.target.type === "radio") paintModal();
      else {
        // Opsummeringen opdateres uden at miste markøren.
        const id = e.target.id;
        const pos = e.target.selectionStart;
        paintModal();
        const el = id && $(id);
        if (el) {
          el.focus();
          try {
            el.setSelectionRange(pos, pos);
          } catch {
            /* ikke alle felter har markør */
          }
        }
      }
      return true;
    }
    if (d.ecoF) {
      s.filter[d.ecoF] = e.target.value;
      clearTimeout(searchTimer);
      searchTimer = setTimeout(() => loadTx("all"), d.ecoF === "search" ? 300 : 0);
      return true;
    }
    if (d.ecoSet && s.settings) {
      const [k, i] = d.ecoSet.split(":");
      if (k === "src") s.settings.districts[i].source = e.target.value;
      else if (k === "soc") {
        s.settings.districts[i].society = e.target.value;
        return true;
      } else s.settings[k] = e.target.value === "on";
      rerender();
      return true;
    }
    return false;
  }

  function onKey(e) {
    if (e.key === "Escape" && s.modal) {
      s.modal = null;
      paintModal();
      return true;
    }
    if (e.key === "Enter" && s.modal && e.target.matches?.("#ecoModal input:not([type=radio])")) {
      submit();
      return true;
    }
    if (e.key === "Enter" && e.target.matches?.("tr[data-acc]")) {
      s.acc = e.target.dataset.acc;
      s.accTx = null;
      rerender();
      return true;
    }
    return false;
  }

  function reset() {
    Object.assign(s, {
      data: null,
      view: "overview",
      acc: null,
      tx: null,
      accTx: null,
      modal: null,
      settings: null,
      error: "",
    });
    s.filter = { account: "", type: "", search: "" };
    paintModal();
  }

  return { page, head, onClick, onInput, onKey, reset, paintToast };
}
