// Portalens indkøbsside (F7, prototype godkendt 15. december 2026): fire trin (afdeling, køretøj, udstyr,
// levering) med købsoversigten til højre, bestillinger og opsætning. Desuden salg og flytning fra stamkortet.
// Serveren afgør alt. Vognnummeret i oversigten er vejledende: det endelige tildeles ved registreringen.

const IMG = /^config\/images\/[\w.-]+\.(png|jpe?g|webp)$/i;
const DEFAULT_IMG = { bike: "img/vehicle-bike.svg", heli: "img/vehicle-heli.svg" };

export function createPurchase({ bus, t, esc, $, ic, rerender: renderPortal, onChanged }) {
  const s = {
    data: null,
    view: "buy",
    step: 1,
    dept: null,
    cat: null,
    model: null,
    opts: {},
    station: "",
    busy: false,
    err: "",
    error: "",
    modal: null,
    toast: "",
  };
  let toastTimer = 0;
  let loading = false;

  const kr = (n) => `${Number(n || 0).toLocaleString(t.lang())} kr`;
  const time = (ms) =>
    new Date(ms).toLocaleTimeString(t.lang(), { hour: "2-digit", minute: "2-digit" });
  const when = (ms) =>
    new Date(ms).toLocaleString(t.lang(), {
      day: "numeric",
      month: "short",
      hour: "2-digit",
      minute: "2-digit",
    });
  const can = (k) => s.data?.rights?.[k] === true;
  const dep = () => (s.data?.departments || []).find((d) => d.id === s.dept);
  const catOf = (id) => dep()?.categories.find((c) => c.id === id);
  const modelOf = () => catOf(s.cat)?.models.find((m) => m.id === s.model);
  const stationOf = (id) => (s.data?.stations || []).find((x) => x.id === id);

  function imageOf(m, type) {
    const src = String(m.image || "");
    if (src.startsWith("https://")) return src;
    if (IMG.test(src)) return `../${src}`;
    return DEFAULT_IMG[type] || "img/vehicle-car.svg";
  }

  function errText(reply) {
    const d = reply?.err?.details || {};
    const key = `nui.pur.err.${d.reason || reply?.err?.code || "generic"}`;
    const text = t(key, {
      station: d.station || "",
      district: d.district || "",
      account: d.account || "",
      disposable: kr(d.disposable),
    });
    if (text !== key) return text;
    const eco = t(`nui.eco.err.${d.reason}`, {
      account: d.account || "",
      disposable: kr(d.disposable),
    });
    if (eco !== `nui.eco.err.${d.reason}`) return eco;
    return t("nui.pur.err.generic", { code: reply?.err?.code || "?" });
  }

  function showToast(text) {
    s.toast = text;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      s.toast = "";
      paintToast();
    }, 2600);
    paintToast();
  }
  function paintToast() {
    const el = $("purToast");
    if (!el) return;
    el.hidden = !s.toast;
    el.textContent = s.toast;
  }

  async function load() {
    if (loading) return;
    loading = true;
    const r = await bus.send("purchase:view");
    loading = false;
    s.data = r.ok ? r.data?.purchase || null : null;
    s.error = r.ok ? "" : errText(r);
    if (s.data && !stationOf(s.station)) {
      const first = s.data.stations.find((x) => x.district) || s.data.stations[0];
      s.station = first ? first.id : "";
    }
    renderPortal();
    paintModal();
  }

  // Beregninger ------------------------------------------------------------------------------------------

  const maxStep = () => (!s.dept ? 1 : !s.model ? 2 : 4);
  const options = () => (modelOf()?.equipment || []).filter((e) => e.state === "option");
  const included = () => (modelOf()?.equipment || []).filter((e) => e.state !== "option");
  function price() {
    const m = modelOf();
    if (!m) return { base: 0, total: 0, chosen: [] };
    const chosen = options().filter((e) => s.opts[e.id]);
    return { base: m.price, chosen, total: m.price + chosen.reduce((n, e) => n + e.price, 0) };
  }

  // Sider ------------------------------------------------------------------------------------------------

  function tabs() {
    const active = (s.data.orders || []).filter(
      (o) => o.state === "preparing" || o.state === "waiting",
    ).length;
    const v = [
      ["buy", "nui.pur.v_buy"],
      ["orders", "nui.pur.v_orders"],
    ].concat(can("admin.settings") ? [["setup", "nui.pur.v_setup"]] : []);
    return (
      `<div class="wtabs"><div class="seg lg" role="tablist">` +
      v
        .map(
          ([k, l]) =>
            `<button type="button" role="tab" data-pur-view="${k}" aria-pressed="${s.view === k}">${esc(t(l))}${k === "orders" && active ? ` <span class="cnt">${active}</span>` : ""}</button>`,
        )
        .join("") +
      `</div></div>`
    );
  }

  function steps() {
    const list = [
      [1, "nui.pur.s_dept"],
      [2, "nui.pur.s_vehicle"],
      [3, "nui.pur.s_equipment"],
      [4, "nui.pur.s_delivery"],
    ];
    return (
      `<ol class="steps">` +
      list
        .map(
          ([n, l]) =>
            `<li class="${s.step === n ? "cur" : s.step > n ? "done" : ""}"><button type="button" data-pur-step="${n}" ${n > maxStep() ? "disabled" : ""}><span class="sn">${s.step > n ? ic("check") : n}</span>${esc(t(l))}</button></li>`,
        )
        .join("") +
      `</ol>`
    );
  }

  function stepBody() {
    if (s.step === 1) {
      return (
        `<section class="card"><div class="chead"><h2>${esc(t("nui.pur.choose_dept"))}</h2></div><div class="tiles">` +
        s.data.departments
          .map((d) => {
            const n = d.categories.reduce((x, c) => x + c.models.length, 0);
            return `<button type="button" class="tile ${s.dept === d.id ? "on" : ""}" data-pur-dept="${esc(d.id)}"><b>${esc(d.label)}</b><span>${d.categories.map((c) => esc(c.label)).join(" · ")}</span><small>${esc(t(n === 1 ? "nui.pur.model_one" : "nui.pur.models", { n }))}</small></button>`;
          })
          .join("") +
        `</div></section>`
      );
    }
    if (s.step === 2) {
      return dep()
        .categories.map(
          (c) =>
            `<section class="card"><div class="chead"><h2>${esc(c.label)}</h2><span class="chip">${esc(c.series || t("nui.pur.no_series"))}</span></div><div class="mgrid">` +
            c.models
              .map((m) => {
                const inc = m.equipment.filter((e) => e.state !== "option").map((e) => e.label);
                return (
                  `<button type="button" class="mcard ${s.model === m.id && s.cat === c.id ? "on" : ""}" data-pur-cat="${esc(c.id)}" data-pur-model="${esc(m.id)}">` +
                  `<span class="mimg"><img src="${esc(imageOf(m, c.type))}" alt="" loading="lazy"></span>` +
                  `<b>${esc(m.label)}</b><span class="mprice num">${kr(m.price)}</span>` +
                  `<small>${inc.length ? esc(t("nui.pur.included_list", { list: inc.join(", ") })) : esc(t("nui.pur.included_none"))}</small></button>`
                );
              })
              .join("") +
            `</div></section>`,
        )
        .join("");
    }
    if (s.step === 3) {
      const inc = included();
      const opt = options();
      return (
        `<section class="card"><div class="chead"><h2>${esc(t("nui.pur.included"))}</h2></div>` +
        (inc.length
          ? `<div class="eqlist">${inc.map((e) => `<div class="eqrow"><span class="eqk">${ic("check")}</span><b>${esc(e.label)}</b><span class="eqs">${esc(t(e.state === "fixed" ? "nui.pur.fixed" : "nui.pur.standard"))}</span></div>`).join("")}</div>`
          : `<div class="empty"><span>${esc(t("nui.pur.included_none"))}</span></div>`) +
        `</section><section class="card"><div class="chead"><h2>${esc(t("nui.pur.options"))}</h2></div>` +
        (opt.length
          ? `<div class="opts">${opt.map((e) => `<label class="opt ${s.opts[e.id] ? "on" : ""}"><input type="checkbox" data-pur-opt="${esc(e.id)}" ${s.opts[e.id] ? "checked" : ""}><span><b>${esc(e.label)}</b><small class="num">${kr(e.price)}</small></span></label>`).join("")}</div>`
          : `<div class="empty"><span>${esc(t("nui.pur.options_none"))}</span></div>`) +
        `</section>`
      );
    }
    const st = stationOf(s.station);
    const delivery = s.data.delivery
      ? t("nui.pur.delivery_in", { n: s.data.delivery })
      : t("nui.pur.delivery_now");
    return (
      `<section class="card"><div class="chead"><h2>${esc(t("nui.pur.s_delivery"))}</h2></div><div class="dgrid"><div>` +
      `<div class="fld"><label for="purSt">${esc(t("nui.pur.station"))}</label><select id="purSt" class="ctl" data-pur-f="station">` +
      s.data.stations
        .map(
          (x) =>
            `<option value="${esc(x.id)}" ${x.id === s.station ? "selected" : ""}>${esc(x.label)}</option>`,
        )
        .join("") +
      `</select></div><dl class="kv"><dt>${esc(t("nui.pur.district"))}</dt><dd>${st?.district ? `${esc(st.district.label)} (${esc(st.district.number)})` : `<span class="neg">${esc(t("nui.pur.no_district"))}</span>`}</dd>` +
      `<dt>${esc(t("nui.pur.delivery"))}</dt><dd>${esc(delivery)}</dd></dl></div></div></section>`
    );
  }

  function summary() {
    const m = modelOf();
    if (!m) {
      return `<aside class="card sum"><div class="chead"><h2>${esc(t("nui.pur.summary"))}</h2></div><div class="empty"><span>${esc(t(s.dept ? "nui.pur.pick_vehicle" : "nui.pur.pick_dept"))}</span></div></aside>`;
    }
    const c = catOf(s.cat);
    const p = price();
    const st = stationOf(s.station);
    const acc = st?.account;
    const after = acc ? acc.disposable - p.total : null;
    const unit = st?.next?.[s.cat];
    const noPrice = s.data.economy && p.total <= 0;
    const blocked = s.data.problem || !st?.district || noPrice || (after !== null && after < 0);
    return (
      `<aside class="card sum"><div class="chead"><h2>${esc(m.label)}</h2></div><div class="sumb">` +
      `<p class="sub">${esc(dep().label)} · ${esc(c.label)}</p>` +
      `<dl class="kv"><dt>${esc(t("nui.pur.base"))}</dt><dd class="num">${kr(p.base)}</dd>` +
      p.chosen.map((e) => `<dt>${esc(e.label)}</dt><dd class="num">${kr(e.price)}</dd>`).join("") +
      `</dl><div class="total"><span>${esc(t("nui.pur.total"))}</span><b class="num">${kr(p.total)}</b></div>` +
      `<dl class="kv"><dt>${esc(t("nui.pur.unit"))}</dt><dd><b>${esc(unit || "–")}</b></dd>` +
      `<dt>${esc(t("nui.pur.district"))}</dt><dd>${esc(st?.district?.label || "–")}</dd>` +
      (s.data.economy
        ? `<dt>${esc(t("nui.pur.payer"))}</dt><dd>${esc(acc?.label || "–")}</dd>` +
          `<dt>${esc(t("nui.pur.after"))}</dt><dd class="num ${after !== null && after < 0 ? "neg" : ""}">${after === null ? "–" : kr(after)}</dd>`
        : `<dt>${esc(t("nui.pur.payer"))}</dt><dd>${esc(t("nui.pur.economy_off"))}</dd>`) +
      `</dl>` +
      (s.step === 4 && can("purchase.buy")
        ? `<button type="button" class="btn wide" data-pur-buy="1" ${blocked || s.busy ? "disabled" : ""}>${esc(t("nui.pur.confirm"))}</button>`
        : "") +
      (noPrice ? `<p class="err tl0">${esc(t("nui.pur.err.model_without_price"))}</p>` : "") +
      (s.err ? `<p class="err tl0" role="alert">${esc(s.err)}</p>` : "") +
      `</div></aside>`
    );
  }

  function pgBuy() {
    const nav =
      `<div class="stepnav">${s.step > 1 ? `<button type="button" class="btn sec" data-pur-step="${s.step - 1}">${ic("left")} ${esc(t("nui.pur.back"))}</button>` : "<span></span>"}` +
      (s.step < 4 && s.step + 1 <= maxStep()
        ? `<button type="button" class="btn" data-pur-step="${s.step + 1}">${esc(t("nui.pur.next"))} ${ic("chev")}</button>`
        : "") +
      `</div>`;
    const problem = s.data.problem
      ? `<div class="tstate warn">${ic("info")}<span>${esc(t("nui.pur.problem"))}<small>${esc(t(`nui.pur.problem.${s.data.problem}`))}</small></span></div>`
      : "";
    return (
      tabs() +
      problem +
      steps() +
      `<div class="buy"><div class="buymain">${stepBody()}${nav}</div>${summary()}</div>`
    );
  }

  function orderStatus(o) {
    if (o.state === "preparing")
      return `<span class="dot warn">${esc(t("nui.pur.o_preparing", { time: time(o.readyAt) }))}</span>`;
    if (o.state === "waiting")
      return `<span class="dot warn">${esc(t(`nui.pur.o_wait.${o.reason || "no_space"}`))}</span>`;
    if (o.state === "delivered")
      return `<span class="dot ok">${esc(t("nui.pur.o_delivered"))}</span>`;
    return `<span class="dot">${esc(t(`nui.pur.o_${o.state}`))}</span>`;
  }

  function pgOrders() {
    const list = s.data.orders || [];
    const th = (k, r) => `<th${r ? ' class="r"' : ""}>${esc(t(k))}</th>`;
    return (
      tabs() +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.pur.v_orders"))}</h2></div>` +
      (list.length
        ? `<div class="scroll"><table><thead><tr>${th("nui.pur.h_no")}${th("nui.pur.h_at")}${th("nui.pur.h_vehicle")}${th("nui.pur.unit")}${th("nui.pur.station")}${th("nui.pur.h_amount", 1)}${th("nui.pur.h_status")}<th></th></tr></thead><tbody>` +
          list
            .map(
              (o) =>
                `<tr><td class="mono">K-${String(o.no).padStart(4, "0")}</td><td class="num">${esc(when(o.at))}</td>` +
                `<td><b>${esc(o.model)}</b><small class="fdesc">${esc(o.category)}${o.equipment.length ? " · " + esc(o.equipment.join(", ")) : ""}</small></td>` +
                `<td>${esc(o.unit || "–")}</td><td>${esc(o.station)}</td><td class="r num">${kr(o.price)}</td><td>${orderStatus(o)}</td>` +
                `<td class="r">${(o.state === "preparing" || o.state === "waiting") && can("purchase.buy") ? `<button type="button" class="btn sec sm" data-pur-cancel="${esc(o.id)}">${esc(t("nui.pur.cancel"))}</button>` : ""}</td></tr>`,
            )
            .join("") +
          `</tbody></table></div>`
        : `<div class="empty"><span>${esc(t("nui.pur.no_orders"))}</span></div>`) +
      `</section>`
    );
  }

  function pgSetup() {
    const eq = {};
    for (const d of s.data.departments)
      for (const c of d.categories)
        for (const m of c.models) for (const e of m.equipment) eq[e.id] = e.label;
    const items = Object.keys(eq).sort();
    const rule = (c, id) => {
      const states = new Set(
        c.models.map((m) => m.equipment.find((e) => e.id === id)?.state).filter(Boolean),
      );
      if (!states.size) return "–";
      return [...states].map((x) => t(`nui.pur.rule.${x}`)).join(" / ");
    };
    const used = new Map();
    for (const st of s.data.stations)
      if (st.district)
        used.set(st.district.number, (used.get(st.district.number) || []).concat(st.label));
    return (
      tabs() +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.pur.numbers"))}</h2></div><dl class="kv pad">` +
      `<dt>${esc(t("nui.pur.format"))}</dt><dd class="mono">${esc(s.data.format)}</dd>` +
      `<dt>${esc(t("nui.pur.counter"))}</dt><dd>${esc(t(s.data.perDistrict ? "nui.pur.counter_district" : "nui.pur.counter_series"))}</dd>` +
      `<dt>${esc(t("nui.pur.delivery"))}</dt><dd>${esc(s.data.delivery ? t("nui.pur.delivery_in", { n: s.data.delivery }) : t("nui.pur.delivery_now"))}</dd></dl></section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.pur.districts"))}</h2></div><div class="scroll"><table class="plain"><thead><tr><th>${esc(t("nui.pur.h_nr"))}</th><th>${esc(t("nui.pur.district"))}</th><th>${esc(t("nui.pur.h_stations"))}</th></tr></thead><tbody>` +
      (s.data.districts || [])
        .map(
          (d) =>
            `<tr class="${d.active ? "" : "off"}"><td class="mono">${esc(d.number)}</td><td>${esc(d.label)}</td><td>${esc((used.get(d.number) || []).join(", ") || "–")}</td></tr>`,
        )
        .join("") +
      `</tbody></table></div></section>` +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.pur.rules"))}</h2></div><div class="scroll"><table class="plain"><thead><tr><th>${esc(t("nui.pur.s_dept"))}</th><th>${esc(t("nui.pur.h_category"))}</th><th>${esc(t("nui.pur.h_code"))}</th>${items.map((id) => `<th>${esc(eq[id])}</th>`).join("")}</tr></thead><tbody>` +
      s.data.departments
        .map((d) =>
          d.categories
            .map(
              (c, i) =>
                `<tr><td>${i === 0 ? `<b>${esc(d.label)}</b>` : ""}</td><td>${esc(c.label)}</td><td>${esc(c.series || "–")}</td>${items.map((id) => `<td>${esc(rule(c, id))}</td>`).join("")}</tr>`,
            )
            .join(""),
        )
        .join("") +
      `</tbody></table></div><p class="hint pad">${esc(t("nui.pur.setup_hint"))}</p></section>`
    );
  }

  function page() {
    if (!s.data) {
      if (!s.error) load();
      return s.error
        ? `<p class="err tl0" role="alert">${esc(s.error)}</p>`
        : `<div class="empty"><span>${esc(t("nui.p.loading"))}</span></div>`;
    }
    if (s.view === "setup" && !can("admin.settings")) s.view = "buy";
    return { buy: pgBuy, orders: pgOrders, setup: pgSetup }[s.view]();
  }

  // Køb og annullering -----------------------------------------------------------------------------------

  async function buy() {
    if (s.busy) return;
    s.busy = true;
    s.err = "";
    renderPortal();
    const r = await bus.send("purchase:buy", {
      department: s.dept,
      category: s.cat,
      model: s.model,
      station: s.station,
      options: options()
        .filter((e) => s.opts[e.id])
        .map((e) => e.id),
    });
    s.busy = false;
    if (!r.ok) {
      s.err = errText(r);
      renderPortal();
      return;
    }
    s.data = r.data?.purchase || s.data;
    Object.assign(s, { step: 1, dept: null, cat: null, model: null, opts: {}, view: "orders" });
    showToast(t("nui.pur.ok_bought"));
    if (onChanged) onChanged();
    renderPortal();
  }

  async function cancel(id) {
    const r = await bus.send("purchase:cancel", { order: id });
    if (!r.ok) return showToast(errText(r));
    s.data = r.data?.purchase || s.data;
    showToast(t("nui.pur.ok_cancelled"));
    renderPortal();
  }

  // Stamkortet: salg og flytning ---------------------------------------------------------------------------

  function recordRows(v) {
    return [
      ["nui.pur.radio", v.radio ? `<span class="mono">${esc(v.radio)}</span>` : "–"],
      ["nui.pur.district", esc(v.district || "–")],
      ["nui.pur.installed", esc((v.installed || []).join(", ") || "–")],
      ["nui.pur.price", v.price ? `<span class="num">${kr(v.price)}</span>` : "–"],
      ["nui.pur.funding", esc(v.funding || "–")],
    ];
  }

  function recordButtons(v, actions) {
    if (v.status === "issued") return "";
    const b = [];
    if (actions["vehicle.move"] === true)
      b.push(
        `<button type="button" class="btn sec" data-pur-rec="move" data-uid="${esc(v.uid)}">${esc(t("nui.pur.move"))}</button>`,
      );
    if (actions["vehicle.sell"] === true)
      b.push(
        `<button type="button" class="btn sec" data-pur-rec="sell" data-uid="${esc(v.uid)}">${esc(t("nui.pur.sell"))}</button>`,
      );
    return b.join("");
  }

  function openRecord(type, v) {
    s.modal = {
      type,
      v,
      price: v.price ? String(Math.round((v.price * (s.data?.saleShare ?? 60)) / 100)) : "",
      to: "",
      err: "",
      busy: false,
    };
    if (type === "move" && !s.data) load();
    paintModal();
  }

  function paintModal() {
    const el = $("purModal");
    if (!el) return;
    const m = s.modal;
    el.hidden = !m;
    if (!m) {
      el.innerHTML = "";
      return;
    }
    const v = m.v;
    let head;
    let body;
    let go;
    if (m.type === "sell") {
      head = `<h2 id="purT">${esc(t("nui.pur.sell_t", { unit: v.unit }))}</h2><p>${esc(t("nui.pur.sell_p"))}</p>`;
      body =
        `<div class="fld"><label for="purPr">${esc(t("nui.pur.sale_price"))}</label><input id="purPr" inputmode="numeric" data-pur-m="price" value="${esc(m.price)}"></div>` +
        `<dl class="kv"><dt>${esc(t("nui.pur.income_to"))}</dt><dd>${esc(v.funding || t("nui.pur.station_account"))}</dd></dl>`;
      go = "nui.pur.sell";
    } else {
      const list = (s.data?.stations || []).filter((x) => x.id !== v.stationId);
      if (!m.to && list[0]) m.to = list[0].id;
      head = `<h2 id="purT">${esc(t("nui.pur.move_t", { unit: v.unit }))}</h2><p>${esc(t("nui.pur.move_p"))}</p>`;
      body = list.length
        ? `<div class="fld"><label for="purTo">${esc(t("nui.pur.to_station"))}</label><select id="purTo" class="ctl" data-pur-m="to">${list.map((x) => `<option value="${esc(x.id)}" ${x.id === m.to ? "selected" : ""}>${esc(x.label)}</option>`).join("")}</select></div>`
        : `<div class="empty"><span>${esc(t("nui.p.loading"))}</span></div>`;
      go = "nui.pur.move";
    }
    el.innerHTML =
      `<div class="dlg sm" role="dialog" aria-modal="true" aria-labelledby="purT"><header>${head}</header>` +
      (m.err ? `<p class="err" role="alert">${esc(m.err)}</p>` : "") +
      `<div class="dgrid"><div>${body}</div></div><footer><span class="fsp"></span>` +
      `<button type="button" class="btn sec" data-pur-mclose="1">${esc(t("nui.eco.cancel"))}</button>` +
      `<button type="button" class="btn" data-pur-go="1" ${m.busy ? "disabled" : ""}>${esc(t(go))}</button></footer></div>`;
  }

  async function submitRecord() {
    const m = s.modal;
    if (!m || m.busy) return;
    let r;
    m.busy = true;
    m.err = "";
    paintModal();
    if (m.type === "sell") {
      const price = parseInt(String(m.price).replace(/\D/g, ""), 10);
      if (!Number.isFinite(price)) {
        m.busy = false;
        m.err = t("nui.pur.err.amount");
        return paintModal();
      }
      r = await bus.send("vehicle:sell", { uid: m.v.uid, price });
    } else {
      r = await bus.send("vehicle:move", { uid: m.v.uid, station: m.to });
    }
    m.busy = false;
    if (!r.ok) {
      m.err = errText(r);
      return paintModal();
    }
    const unit = m.v.unit;
    const type = m.type;
    s.modal = null;
    s.data = null;
    paintModal();
    showToast(
      t(
        type === "sell"
          ? r.data?.unknown
            ? "nui.pur.ok_sold_unknown"
            : "nui.pur.ok_sold"
          : "nui.pur.ok_moved",
        {
          unit,
        },
      ),
    );
    if (onChanged) onChanged(type === "sell");
  }

  // Hændelser --------------------------------------------------------------------------------------------

  function onClick(e) {
    const modalEl = $("purModal");
    if (modalEl && e.target === modalEl) {
      s.modal = null;
      paintModal();
      return true;
    }
    const b = e.target.closest?.("button");
    if (!b) return false;
    const d = b.dataset;
    if (d.purView) {
      s.view = d.purView;
      if (s.view === "orders") load();
    } else if (d.purStep) s.step = Math.min(Number(d.purStep), maxStep());
    else if (d.purDept)
      Object.assign(s, { dept: d.purDept, cat: null, model: null, opts: {}, step: 2, err: "" });
    else if (d.purModel)
      Object.assign(s, { cat: d.purCat, model: d.purModel, opts: {}, step: 3, err: "" });
    else if (d.purBuy) {
      buy();
      return true;
    } else if (d.purCancel) {
      cancel(d.purCancel);
      return true;
    } else if (d.purMclose) {
      s.modal = null;
      paintModal();
      return true;
    } else if (d.purGo) {
      submitRecord();
      return true;
    } else return false;
    renderPortal();
    return true;
  }

  function onInput(e) {
    const d = e.target.dataset || {};
    if (d.purOpt) {
      s.opts[d.purOpt] = e.target.checked;
      renderPortal();
      return true;
    }
    if (d.purF) {
      s[d.purF] = e.target.value;
      s.err = "";
      renderPortal();
      return true;
    }
    if (d.purM && s.modal) {
      s.modal[d.purM] = e.target.value;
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
    if (e.key === "Enter" && s.modal && e.target.matches?.("#purModal input")) {
      submitRecord();
      return true;
    }
    return false;
  }

  function reset() {
    Object.assign(s, {
      data: null,
      view: "buy",
      step: 1,
      dept: null,
      cat: null,
      model: null,
      opts: {},
      err: "",
      error: "",
      modal: null,
    });
    paintModal();
  }

  const hasModal = () => s.modal !== null;

  return { page, onClick, onInput, onKey, reset, recordRows, recordButtons, openRecord, hasModal };
}
