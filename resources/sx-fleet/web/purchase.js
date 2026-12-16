// Portalens indkøbsside (F7, prototype godkendt 15. december 2026): fire trin (afdeling, køretøj, udstyr,
// levering) med købsoversigten til højre, bestillinger og opsætning. Desuden salg og flytning fra stamkortet.
// Serveren afgør alt. Vognnummeret i oversigten er vejledende: det endelige tildeles ved registreringen.
// F7b: trinene sammensætter én linje ad gangen, og linjerne samles i en bestilling til højre (antal, udstyr og
// station pr. linje). Linjerne kan rettes og fjernes, før hele bestillingen bekræftes.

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
    qty: 1,
    cart: [],
    edit: null,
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
      item: d.item || "",
      needs: d.needs || "",
      max: d.max || "",
    });
    if (text !== key) return d.line ? t("nui.pur.line_err", { n: d.line, text }) : text;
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
  const reqs = (e) => (Array.isArray(e?.requires) ? e.requires : []);
  const maxQty = () => s.data?.maxPerOrder || 50;
  const qtyOf = (v) => Math.max(1, Math.min(maxQty(), parseInt(v, 10) || 1));
  const count = () => s.cart.reduce((n, l) => n + l.qty, 0);

  function fmtUnit(format, slot, n) {
    const num = String(n).padStart(slot.digits || 2, "0");
    return String(format || "")
      .replace(/{series}/g, slot.series || "")
      .replace(/{district}/g, slot.district || "")
      .replace(/{n}/g, num)
      .replace(/\s+/g, " ")
      .trim();
  }

  // Den aktuelle linje fra trinene.
  function current() {
    const m = modelOf();
    if (!m) return null;
    const c = catOf(s.cat);
    const chosen = options().filter((e) => s.opts[e.id]);
    return {
      dept: s.dept,
      deptLabel: dep().label,
      cat: s.cat,
      catLabel: c.label,
      model: s.model,
      label: m.label,
      station: s.station,
      opts: chosen.map((e) => e.id),
      optLabels: chosen.map((e) => e.label),
      each: m.price + chosen.reduce((n, e) => n + e.price, 0),
      qty: qtyOf(s.qty),
    };
  }

  // Linjerne med vejledende vognnumre (fortløbende pr. tæller) og konti.
  function lines() {
    const used = {};
    return s.cart.map((l) => {
      const st = stationOf(l.station);
      const slot = st?.slots?.[l.cat];
      let units = "";
      if (slot) {
        const from = slot.n + (used[slot.key] || 0);
        used[slot.key] = (used[slot.key] || 0) + l.qty;
        units = fmtUnit(s.data.format, slot, from);
        if (l.qty > 1) units += " – " + String(from + l.qty - 1).padStart(slot.digits || 2, "0");
      }
      return { ...l, st, units, total: l.each * l.qty };
    });
  }

  function accounts(list) {
    const per = new Map();
    for (const l of list) {
      const a = l.st?.account;
      if (!a) continue;
      const x = per.get(a.id) || { label: a.label, disposable: a.disposable, total: 0 };
      x.total += l.total;
      per.set(a.id, x);
    }
    return [...per.values()];
  }
  const options = () => (modelOf()?.equipment || []).filter((e) => e.state === "option");
  const included = () => (modelOf()?.equipment || []).filter((e) => e.state !== "option");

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
          ? `<div class="opts">${opt
              .map((e) => {
                const lock = opt.some((o) => s.opts[o.id] && reqs(o).includes(e.id));
                const need = reqs(e)
                  .map((id) => opt.concat(inc).find((x) => x.id === id)?.label || id)
                  .join(", ");
                return `<label class="opt ${s.opts[e.id] ? "on" : ""}"><input type="checkbox" data-pur-opt="${esc(e.id)}" ${s.opts[e.id] ? "checked" : ""} ${lock ? "disabled" : ""}><span><b>${esc(e.label)}</b><small class="num">${kr(e.price)}${need ? " · " + esc(t("nui.pur.requires", { list: need })) : ""}</small></span></label>`;
              })
              .join("")}</div>`
          : `<div class="empty"><span>${esc(t("nui.pur.options_none"))}</span></div>`) +
        `</section>`
      );
    }
    const st = stationOf(s.station);
    const cur = current();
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
      `<dt>${esc(t("nui.pur.delivery"))}</dt><dd>${esc(delivery)}</dd></dl></div>` +
      `<div><div class="fld"><label for="purQty">${esc(t("nui.pur.qty"))}</label><div class="qty">` +
      `<button type="button" class="btn sec" data-pur-qty="-1" aria-label="−">−</button>` +
      `<input id="purQty" class="ctl num" inputmode="numeric" data-pur-f="qty" value="${esc(s.qty)}">` +
      `<button type="button" class="btn sec" data-pur-qty="1" aria-label="+">+</button></div></div>` +
      (cur
        ? `<dl class="kv"><dt>${esc(cur.qty)} × ${esc(cur.label)}</dt><dd class="num">${kr(cur.each * cur.qty)}</dd></dl>`
        : "") +
      `</div></div></section>`
    );
  }

  function summary() {
    const list = lines();
    const accs = accounts(list);
    const total = list.reduce((n, l) => n + l.total, 0);
    const short = accs.some((a) => a.disposable - a.total < 0);
    const noPrice = s.data.economy && list.some((l) => l.each <= 0);
    const noDistrict = list.some((l) => !l.st?.district);
    const n = count();
    const blocked = !n || s.data.problem || noDistrict || noPrice || short || n > maxQty();
    const rows = list
      .map(
        (l, i) =>
          `<li class="${s.edit === i ? "on" : ""}"><div><b>${esc(l.qty)} × ${esc(l.label)}</b>` +
          `<small>${esc(l.st?.label || "–")}${l.optLabels.length ? " · " + esc(l.optLabels.join(", ")) : ""}</small>` +
          (l.units ? `<small>${esc(l.units)}</small>` : "") +
          `</div><div class="r"><span class="num">${kr(l.total)}</span>` +
          `<span><button type="button" class="lnk" data-pur-edit="${i}">${esc(t("nui.pur.edit"))}</button>` +
          `<button type="button" class="lnk" data-pur-rm="${i}">${esc(t("nui.pur.remove"))}</button></span></div></li>`,
      )
      .join("");
    return (
      `<aside class="card sum"><div class="chead"><h2>${esc(t("nui.pur.cart"))}</h2><small>${esc(t("nui.pur.vehicles_n", { n }))}</small></div>` +
      (rows
        ? `<ul class="cart">${rows}</ul>`
        : `<div class="empty"><span>${esc(t("nui.pur.cart_empty"))}</span></div>`) +
      `<div class="sumb">` +
      (s.data.economy && accs.length
        ? `<dl class="kv">${accs.map((a) => `<dt>${esc(a.label)}</dt><dd class="num ${a.disposable - a.total < 0 ? "neg" : ""}">${esc(t("nui.pur.after_acc", { amount: kr(a.disposable - a.total) }))}</dd>`).join("")}</dl>`
        : "") +
      `<div class="total"><span>${esc(t("nui.pur.total"))}</span><b class="num">${kr(total)}</b></div>` +
      (n ? `<p class="hint">${esc(t("nui.pur.units_hint"))}</p>` : "") +
      (can("purchase.buy")
        ? `<button type="button" class="btn wide" data-pur-buy="1" ${blocked || s.busy ? "disabled" : ""}>${esc(t(n === 1 ? "nui.pur.confirm_one" : "nui.pur.confirm_n", { n }))}</button>`
        : "") +
      (short ? `<p class="err tl0">${esc(t("nui.pur.short"))}</p>` : "") +
      (noPrice ? `<p class="err tl0">${esc(t("nui.pur.err.model_without_price"))}</p>` : "") +
      (n > maxQty()
        ? `<p class="err tl0">${esc(t("nui.pur.err.order_too_large", { max: maxQty() }))}</p>`
        : "") +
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
      (s.step === 4 && can("purchase.buy")
        ? `<span class="row">${s.edit !== null ? `<button type="button" class="btn sec" data-pur-noedit="1">${esc(t("nui.pur.cancel_edit"))}</button>` : ""}` +
          `<button type="button" class="btn" data-pur-add="1" ${modelOf() ? "" : "disabled"}>${esc(t(s.edit !== null ? "nui.pur.save_line" : "nui.pur.add"))}</button></span>`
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

  function batches() {
    const map = new Map();
    for (const o of s.data.orders || []) {
      const k = o.batch || o.no;
      const b = map.get(k) || { no: k, at: o.at, list: [] };
      b.list.push(o);
      b.at = Math.min(b.at, o.at);
      map.set(k, b);
    }
    return [...map.values()].sort((a, b) => b.no - a.no);
  }

  function batchStatus(b) {
    const open = b.list.filter((o) => o.state === "preparing" || o.state === "waiting");
    const done = b.list.filter((o) => o.state === "delivered").length;
    if (b.list.length === 1) return orderStatus(b.list[0]);
    if (!open.length)
      return done
        ? `<span class="dot ok">${esc(t("nui.pur.o_done", { done }))}</span>`
        : `<span class="dot">${esc(t("nui.pur.o_cancelled"))}</span>`;
    const waiting = open.filter((o) => o.state === "waiting").length;
    return `<span class="dot warn">${esc(t("nui.pur.o_counts", { done, open: open.length }))}</span>${waiting ? `<small class="fdesc">${esc(t("nui.pur.o_waiting_n", { n: waiting }))}</small>` : ""}`;
  }

  function pgOrders() {
    const list = batches();
    const th = (k, r) => `<th${r ? ' class="r"' : ""}>${esc(t(k))}</th>`;
    return (
      tabs() +
      `<section class="card"><div class="chead"><h2>${esc(t("nui.pur.v_orders"))}</h2></div>` +
      (list.length
        ? `<div class="scroll"><table><thead><tr>${th("nui.pur.h_no")}${th("nui.pur.h_at")}${th("nui.pur.h_vehicle")}${th("nui.pur.unit")}${th("nui.pur.station")}${th("nui.pur.h_amount", 1)}${th("nui.pur.h_status")}<th></th></tr></thead><tbody>` +
          list
            .map((b) => {
              const groups = new Map();
              for (const o of b.list) {
                const k = o.model + "|" + o.equipment.join(", ");
                const g = groups.get(k) || { o, n: 0 };
                g.n += 1;
                groups.set(k, g);
              }
              const units = b.list.filter((o) => o.unit).map((o) => o.unit);
              const stations = [...new Set(b.list.map((o) => o.station))];
              const open = b.list.some((o) => o.state === "preparing" || o.state === "waiting");
              const sum = b.list.reduce((n, o) => n + (o.state === "cancelled" ? 0 : o.price), 0);
              return (
                `<tr><td class="mono">K-${String(b.no).padStart(4, "0")}</td><td class="num">${esc(when(b.at))}</td>` +
                `<td>${[...groups.values()].map((g) => `<b>${g.n > 1 ? `${g.n} × ` : ""}${esc(g.o.model)}</b><small class="fdesc">${esc(g.o.category)}${g.o.equipment.length ? " · " + esc(g.o.equipment.join(", ")) : ""}</small>`).join("")}</td>` +
                `<td>${esc(units.slice(0, 2).join(", ") || "–")}${units.length > 2 ? ` <small class="fdesc">${esc(t("nui.pur.more_n", { n: units.length - 2 }))}</small>` : ""}</td><td>${esc(stations.join(", "))}</td><td class="r num">${kr(sum)}</td><td>${batchStatus(b)}</td>` +
                `<td class="r">${open && can("purchase.buy") ? `<button type="button" class="btn sec sm" data-pur-cancel="${esc(b.no)}">${esc(t(b.list.length > 1 ? "nui.pur.cancel_rest" : "nui.pur.cancel"))}</button>` : ""}</td></tr>`
              );
            })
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

  function addLine() {
    const l = current();
    if (!l) return;
    if (s.edit !== null && s.cart[s.edit]) s.cart[s.edit] = l;
    else s.cart.push(l);
    Object.assign(s, {
      step: 1,
      dept: null,
      cat: null,
      model: null,
      opts: {},
      qty: 1,
      edit: null,
      err: "",
    });
  }

  function editLine(i) {
    const l = s.cart[i];
    if (!l) return;
    const opts = {};
    for (const id of l.opts) opts[id] = true;
    Object.assign(s, {
      edit: i,
      dept: l.dept,
      cat: l.cat,
      model: l.model,
      opts,
      station: l.station,
      qty: l.qty,
    });
    s.step = modelOf() ? 4 : 1;
    s.err = "";
  }

  async function buy() {
    if (s.busy || !s.cart.length) return;
    s.busy = true;
    s.err = "";
    renderPortal();
    const r = await bus.send("purchase:buy", {
      lines: s.cart.map((l) => ({
        department: l.dept,
        category: l.cat,
        model: l.model,
        station: l.station,
        options: l.opts.join(","), // tekst: broen tillader højst dybde 4
        qty: l.qty,
      })),
    });
    s.busy = false;
    if (!r.ok) {
      s.err = errText(r);
      renderPortal();
      return;
    }
    const n = r.data?.count || count();
    s.data = r.data?.purchase || s.data;
    Object.assign(s, {
      step: 1,
      dept: null,
      cat: null,
      model: null,
      opts: {},
      qty: 1,
      cart: [],
      edit: null,
      view: "orders",
    });
    showToast(n === 1 ? t("nui.pur.ok_bought") : t("nui.pur.ok_bought_n", { n }));
    if (onChanged) onChanged();
    renderPortal();
  }

  async function cancel(no) {
    const r = await bus.send("purchase:cancel", { batch: Number(no) });
    if (!r.ok) return showToast(errText(r));
    s.data = r.data?.purchase || s.data;
    showToast(
      r.data?.skipped
        ? t("nui.pur.ok_cancelled_skip", { n: r.data.cancelled, m: r.data.skipped })
        : t("nui.pur.ok_cancelled"),
    );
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
    else if (d.purQty) s.qty = qtyOf(qtyOf(s.qty) + Number(d.purQty));
    else if (d.purAdd) addLine();
    else if (d.purEdit) editLine(Number(d.purEdit));
    else if (d.purNoedit)
      Object.assign(s, {
        step: 1,
        dept: null,
        cat: null,
        model: null,
        opts: {},
        qty: 1,
        edit: null,
      });
    else if (d.purRm) {
      const i = Number(d.purRm);
      s.cart.splice(i, 1);
      if (s.edit === i)
        Object.assign(s, { edit: null, step: 1, dept: null, cat: null, model: null, opts: {} });
      else if (s.edit !== null && s.edit > i) s.edit -= 1;
      s.err = "";
    } else if (d.purBuy) {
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
      // Udstyr, der kræver andet udstyr (fx ANPG kræver Bifrost), vælger det med.
      if (e.target.checked)
        for (const id of reqs(options().find((x) => x.id === d.purOpt)))
          if (options().some((x) => x.id === id)) s.opts[id] = true;
      renderPortal();
      return true;
    }
    if (d.purF === "qty") {
      s.qty = e.target.value; // gemmes som skrevet, så feltet beholder fokus; tallet kontrolleres ved tilføjelse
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
      qty: 1,
      cart: [],
      edit: null,
      err: "",
      error: "",
      modal: null,
    });
    paintModal();
  }

  const hasModal = () => s.modal !== null;

  return { page, onClick, onInput, onKey, reset, recordRows, recordButtons, openRecord, hasModal };
}
