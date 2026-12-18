// Nøgleskabet (F5b) efter simulation S15: skilt, krog og nøgle. Kun nøgler til biler, der er til rådighed, hænger
// på krogene. Ingen lys, navne eller årsager. Tryk på en nøgle = tag den. Tryk på en tom krog med en nøgle i hånden =
// hæng den der. Træk en nøgle til en anden krog = flyt den. Hold musen over en nøgle = model, nummerplade og plads.
// Serveren afgør alt. Afvises en handling, sker der ingenting (skabet viser ingen tekst).

// Nøglelyd (F5c): egne lydfiler i web/sounds (genereret med tools/sounds/make_key.py, ingen optagelser). Kunden kan
// bruge sin egen fil med UI.KeySound i config/config.lua (fx "config/sounds/keys.mp3").
let custom = "";
const cache = {};
function keySound(kind) {
  try {
    const src = custom ? `../${custom}` : `sounds/key-${kind === "take" ? "take" : "hang"}.ogg`;
    const base = (cache[src] = cache[src] ?? new Audio(src));
    const a = base.cloneNode();
    a.volume = 0.8;
    a.play().catch(() => {});
  } catch {
    // Ingen lyd i miljøet. Det er ikke en fejl.
  }
}

// Kort mærke på nøglebrikken: forbogstaverne og alle tal ("Mike Kilo 01" → "MK01", "Bravo 11 01" → "B1101").
function code(unit) {
  const parts = String(unit).trim().split(/\s+/);
  const letters = parts.filter((p) => !/^\d+$/.test(p)).map((p) => p[0] || "");
  const digits = parts.filter((p) => /^\d+$/.test(p));
  return letters.join("").toUpperCase() + digits.join("");
}

export function keySvg(esc, label) {
  return `<svg viewBox="0 0 96 150" aria-hidden="true">
<g transform="translate(42.5 34.5) rotate(7)">
 <circle cx="0" cy="2" r="4" fill="none" stroke="url(#gMetal)" stroke-width="2"/>
 <rect x="-4.5" y="4.5" width="9" height="5" rx="2" fill="#24282d" stroke="#4a5058" stroke-width=".6"/>
 <rect x="-15" y="8" width="30" height="58" rx="11" fill="url(#gFob)" stroke="url(#gEdge)" stroke-width="1.2"/>
 <rect x="-15" y="8" width="30" height="58" rx="11" fill="url(#gGloss)"/>
 <circle cx="0" cy="13" r="1.3" fill="#c2382f"/>
 <rect x="-10" y="17" width="20" height="10" rx="4" fill="url(#gBtn)" stroke="#3d434a" stroke-width=".7"/>
 <path d="M-2.5 20.5v-1.2a2.5 2.5 0 0 1 5 0v1.2M-3.5 20.5h7v4h-7z" fill="none" stroke="#9aa3ad" stroke-width=".9"/>
 <rect x="-10" y="30" width="20" height="10" rx="4" fill="url(#gBtn)" stroke="#3d434a" stroke-width=".7"/>
 <path d="M-2.5 33.5v-1.2a2.5 2.5 0 0 1 5-.8M-3.5 33.5h7v4h-7z" fill="none" stroke="#9aa3ad" stroke-width=".9"/>
 <rect x="-10" y="43" width="20" height="9" rx="4" fill="url(#gBtn)" stroke="#3d434a" stroke-width=".7"/>
 <path d="M-4 48.5h8M-2 46l-2 2.5 2 2.5" fill="none" stroke="#9aa3ad" stroke-width=".9"/>
 <rect x="-4" y="64" width="8" height="6" rx="1.5" fill="#24282d" stroke="#4a5058" stroke-width=".6"/>
 <path d="M-3 70h6v32l-3 6h-3z" fill="url(#gBlade)" stroke="#5f666e" stroke-width=".6"/>
 <path d="M3 76l-2 3 2 3-2 3 2 3-2 3 2 3" fill="none" stroke="#5f666e" stroke-width=".7"/>
</g>
<g transform="translate(55 33.5) rotate(-6)">
 <circle cx="0" cy="3" r="4.2" fill="none" stroke="url(#gMetal)" stroke-width="1.8"/>
 <rect x="-10" y="3.5" width="20" height="70" rx="5" fill="url(#gTag)" stroke="#0e2147" stroke-width="1"/>
 <rect x="-10" y="3.5" width="20" height="70" rx="5" fill="url(#gGloss)"/>
 <circle cx="0" cy="9.5" r="3.2" fill="#0b1224" stroke="url(#gMetal)" stroke-width="1.5"/>
 <text x="0" y="43" text-anchor="middle" dominant-baseline="middle" transform="rotate(90 0 43)">${esc(label)}</text>
</g>
<circle cx="48" cy="20" r="15" fill="none" stroke="url(#gMetal)" stroke-width="3.2"/>
<circle cx="48" cy="20" r="11.6" fill="none" stroke="#2a2e33" stroke-width=".8" opacity=".55"/>
</svg>`;
}

export function createCabinet({ bus, t, esc, $ }) {
  const cab = { data: null, busy: false };
  const byHook = () => {
    const m = {};
    for (const k of cab.data?.keys || []) m[k.hook] = k;
    return m;
  };

  function render(drop) {
    const d = cab.data;
    if (!d) return;
    $("cTitle").textContent = t("nui.cab.title");
    $("cStation").textContent = d.station?.label || "";
    const keys = byHook();
    const holding = !!d.holding;
    let html = "";
    for (let h = 1; h <= d.hooks; h++) {
      const k = keys[h];
      const cls = k ? "take" : holding ? "ret" : "";
      html +=
        `<button type="button" class="hook ${cls}${drop === h ? " drop" : ""}" data-h="${h}" aria-label="${k ? esc(k.unit) : esc(t("nui.cab.empty"))}">` +
        `<span class="plate">${k ? esc(k.unit) : "&nbsp;"}</span><span class="peg"></span>` +
        `<span class="slot">${k ? `<span class="key">${keySvg(esc, code(k.unit))}</span>` : ""}</span></button>`;
    }
    $("cBoard").innerHTML = html;
    $("cTip").hidden = true;
    renderLog(d);
  }

  // Nøgleloggen på lågen: dagens udleveringer, skrevet automatisk. Tomme linjer fylder papiret ud.
  const ROWS = 15;
  const hm = (ms) =>
    ms
      ? new Date(Number(ms)).toLocaleTimeString(t.lang(), { hour: "2-digit", minute: "2-digit" })
      : "";
  const short = (name) => {
    const p = String(name || "")
      .trim()
      .split(/\s+/);
    return p.length > 1 ? `${p[0][0]}. ${p[p.length - 1]}` : p[0] || "";
  };
  function renderLog(d) {
    $("lTitle").textContent = t("nui.cab.log");
    $("lStation").textContent = d.station?.label || "";
    $("lDate").textContent = new Date().toLocaleDateString(t.lang(), {
      day: "2-digit",
      month: "2-digit",
      year: "numeric",
    });
    $("lHead").innerHTML = ["vehicle", "holder", "out", "in"]
      .map((k) => `<th>${esc(t(`nui.cab.log_${k}`))}</th>`)
      .join("");
    const log = (d.log || []).slice(-ROWS);
    let rows = log
      .map(
        (r) =>
          `<tr class="${r.back ? "" : "open"}"><td>${esc(r.unit)}</td><td>${esc(short(r.name))}</td><td>${r.out ? esc(hm(r.out)) : "–"}</td><td>${esc(hm(r.back))}</td></tr>`,
      )
      .join("");
    for (let i = log.length; i < ROWS; i++) rows += "<tr><td></td><td></td><td></td><td></td></tr>";
    $("lRows").innerHTML = rows;
  }

  async function send(action, data, el) {
    if (cab.busy) return;
    cab.busy = true;
    const reply = await bus.send("cab:action", Object.assign({ action }, data));
    cab.busy = false;
    if (!reply.ok || !reply.data?.cabinet) return; // afvist: der sker ingenting
    keySound(action === "cab_take" ? "take" : "hang");
    if (action === "cab_take" && el) {
      el.classList.add("lift");
      await new Promise((r) => setTimeout(r, 260));
    }
    cab.data = reply.data.cabinet;
    render(action === "cab_take" ? null : action === "cab_move" ? data.to : data.hook);
  }

  function press(h, el) {
    const k = byHook()[h];
    if (k) {
      if (!cab.data.holding) send("cab_take", { hook: h }, el);
    } else if (cab.data.holding) {
      send("cab_return", { hook: h });
    }
  }

  // Info ved musen: model, nummerplade og plads (ved siden af nøglen, så skiltet stadig kan ses).
  function showTip(hookEl) {
    const tip = $("cTip");
    const k = hookEl && byHook()[Number(hookEl.dataset.h)];
    if (!k || drag) {
      tip.hidden = true;
      return;
    }
    const place =
      k.place === "workshop"
        ? t("nui.cab.workshop")
        : k.place === "away" || !k.space
          ? t("nui.cab.away")
          : t("nui.cab.space", { space: k.space }) + (k.station ? ` · ${k.station}` : "");
    tip.innerHTML = `<b>${esc(k.modelLabel || k.model)}</b>${esc(k.plate)}<br><span>${esc(place)}</span>`;
    tip.hidden = false;
    const c = $("cab").getBoundingClientRect();
    const r = hookEl.querySelector(".key").getBoundingClientRect();
    const w = tip.offsetWidth;
    const right = r.right - c.left - 14;
    tip.style.left = (right + w > c.width - 12 ? r.left - c.left - w + 14 : right) + "px";
    tip.style.top = r.top - c.top + 44 + "px";
  }

  // Træk og slip mellem krogene (mus og berøring).
  let drag = null;
  const hookAt = (x, y) => document.elementFromPoint(x, y)?.closest?.(".hook") || null;
  const board = $("cBoard");
  board.addEventListener("pointerdown", (e) => {
    const h = e.target.closest(".hook");
    if (!h || e.button > 0) return;
    drag = { src: Number(h.dataset.h), el: h, x: e.clientX, y: e.clientY, moved: false };
    board.setPointerCapture(e.pointerId);
  });
  board.addEventListener("pointermove", (e) => {
    if (!drag) {
      if (e.pointerType !== "touch") showTip(e.target.closest(".hook.take"));
      return;
    }
    if (!drag.moved) {
      if (Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < 8 || !byHook()[drag.src]) return;
      drag.moved = true;
      $("cTip").hidden = true;
      drag.ghost = drag.el.querySelector(".key").cloneNode(true);
      drag.ghost.classList.add("ghost");
      document.body.appendChild(drag.ghost);
      drag.el.classList.add("src");
    }
    drag.ghost.style.left = e.clientX + "px";
    drag.ghost.style.top = e.clientY + "px";
    const target = hookAt(e.clientX, e.clientY);
    if (drag.over && drag.over !== target) drag.over.classList.remove("over");
    drag.over = target && Number(target.dataset.h) !== drag.src ? target : null;
    drag.over?.classList.add("over");
  });
  function end(e, cancel) {
    if (!drag) return;
    const d = drag;
    drag = null;
    d.ghost?.remove();
    d.over?.classList.remove("over");
    d.el.classList.remove("src");
    if (cancel) return;
    if (!d.moved) return press(d.src, d.el);
    const target = hookAt(e.clientX, e.clientY);
    const to = target ? Number(target.dataset.h) : 0;
    if (to && to !== d.src) send("cab_move", { from: d.src, to });
  }
  board.addEventListener("pointerup", (e) => end(e, false));
  board.addEventListener("pointercancel", (e) => end(e, true));
  board.addEventListener("pointerleave", () => {
    if (!drag) $("cTip").hidden = true;
  });
  board.addEventListener("keydown", (e) => {
    const h = e.target.closest?.(".hook");
    if (h && (e.key === "Enter" || e.key === " ")) {
      e.preventDefault();
      press(Number(h.dataset.h), h);
    }
  });

  function closeCabinet() {
    $("cframe").hidden = true;
    bus.send("cab:close");
  }
  $("cClose").addEventListener("click", closeCabinet);

  bus
    .on("cab:open", (d) => {
      cab.data = d.cabinet;
      custom =
        typeof d.sound === "string" && /^config\/sounds\/[\w.-]+\.(ogg|mp3|wav)$/.test(d.sound)
          ? d.sound
          : "";
      cab.busy = false;
      render();
      $("cClose").textContent = t("nui.portal.close");
      $("cframe").hidden = false;
    })
    .on("cab:close", () => {
      $("cframe").hidden = true;
    });

  return { closeCabinet };
}
