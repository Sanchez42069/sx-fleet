// Garage Creator (F5c) efter den godkendte prototype 2 (reference/simulation-garage-creator). Panelet ejer
// stationen, valget, fortryd og al redigering. Klienten (client/modules/creator.lua) styrer kameraet, tegner zonerne
// i verden og viser prøvebiler. Panelet får kameraets position og finder selv punktet under musen.
// Ingen koordinater skal skrives i hånden: alt placeres med musen og justeres med taster eller felter.
import { createBus } from "./shared/core/bus.js";

const rad = (d) => (d * Math.PI) / 180;
const fmt = (v, d = 2) => Number(v).toFixed(d);
const snap = (v) => Math.round(v * 20) / 20;
const copy = (v) => JSON.parse(JSON.stringify(v));

// GTA-heading: grader mod uret, 0 = nord (+y).
function toWorld2(o, lx, ly) {
  const a = rad(o.h || 0);
  const c = Math.cos(a);
  const s = Math.sin(a);
  return [o.x + lx * c - ly * s, o.y + lx * s + ly * c];
}
function toLocal(o, x, y) {
  const a = rad(o.h || 0);
  const c = Math.cos(a);
  const s = Math.sin(a);
  const dx = x - o.x;
  const dy = y - o.y;
  return [dx * c + dy * s, -dx * s + dy * c];
}
const rectPts = (o) =>
  [
    [-1, -1],
    [1, -1],
    [1, 1],
    [-1, 1],
  ].map(([a, b]) => toWorld2(o, (a * o.w) / 2, (b * o.l) / 2));
function overlap(a, b) {
  if (Math.abs(a.z - b.z) > Math.max(a.ht, b.ht)) return false;
  const A = rectPts(a);
  const B = rectPts(b);
  for (const P of [A, B])
    for (let i = 0; i < 4; i++) {
      const p1 = P[i];
      const p2 = P[(i + 1) % 4];
      const nx = p2[1] - p1[1];
      const ny = p1[0] - p2[0];
      const pa = A.map((p) => p[0] * nx + p[1] * ny);
      const pb = B.map((p) => p[0] * nx + p[1] * ny);
      if (Math.max(...pa) <= Math.min(...pb) + 1e-3 || Math.max(...pb) <= Math.min(...pa) + 1e-3)
        return false;
    }
  return true;
}
// Garageområdet er en polygon: [[x, y], ...].
const centroid = (pts) => [
  pts.reduce((a, p) => a + p[0], 0) / pts.length,
  pts.reduce((a, p) => a + p[1], 0) / pts.length,
];
function segDist(px, py, a, b) {
  const dx = b[0] - a[0];
  const dy = b[1] - a[1];
  const len = dx * dx + dy * dy || 1;
  const k = Math.max(0, Math.min(1, ((px - a[0]) * dx + (py - a[1]) * dy) / len));
  return Math.hypot(px - (a[0] + k * dx), py - (a[1] + k * dy));
}
const slug = (s) =>
  String(s)
    .toLowerCase()
    .replace(/æ/g, "ae")
    .replace(/ø/g, "oe")
    .replace(/å/g, "aa")
    .normalize("NFD")
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_|_$/g, "")
    .slice(0, 32) || "station";

// Nøgleskabe, der kan stilles som objekt (F11).
const PROPS = ["m25_1_prop_m51_key_cabinet_01a", "m25_1_prop_m51_key_cabinet_01b"];

export function createCreator({ resource, t, esc, $ }) {
  const bus = createBus({ resource, target: window, timeoutMs: 30000 });
  let uid = 0;
  const nid = () => `o${++uid}`;
  const gc = {
    open: false,
    stations: [], // { id, setup, source }
    occupied: {},
    models: ["police"],
    categories: [],
    rules: {
      tolerance: 0.3,
      maxAngle: 15,
      spaceWidth: 2.8,
      spaceLength: 5.6,
      heightTolerance: 1.5,
    },
    pose: null,
    here: { x: 0, y: 0, z: 0 },
    cur: null, // station-id
    work: null, // { id, label, district, prefix, floors, objects, extra, isNew }
    saved: "",
    floor: 0,
    sel: null,
    tool: null,
    hist: [],
    hi: 0,
    busy: false,
    testing: false,
    ghostModel: {}, // plads-oid → model (kun prøvebilen)
  };

  // Station ↔ objekter -------------------------------------------------------------------------------------
  function fromSetup(id, setup, isNew) {
    const s = copy(setup || {});
    const floors =
      Array.isArray(s.floors) && s.floors.length
        ? s.floors.map((f) => ({ ...f, label: f.label?.startsWith("nui.") ? t(f.label) : f.label }))
        : [{ id: 0, label: t("nui.gc.floor_ground"), z: gc.here.z }];
    const nearestFloor = (z) =>
      floors.reduce((best, f) => (Math.abs(f.z - z) < Math.abs(best.z - z) ? f : best), floors[0])
        .id;
    const objects = [];
    for (const sp of s.spaces || []) {
      const c = sp.coords || {};
      const o = {
        oid: nid(),
        type: "space",
        num: sp.id,
        x: c.x,
        y: c.y,
        z: c.z,
        h: c.h || 0,
        w: sp.size?.w ?? gc.rules.spaceWidth,
        l: sp.size?.l ?? gc.rules.spaceLength,
        ht: sp.heightTolerance ?? gc.rules.heightTolerance,
        floor: Number.isInteger(sp.floor) ? sp.floor : nearestFloor(c.z),
        cats: Array.isArray(sp.categories) ? sp.categories : [],
      };
      objects.push(o);
    }
    const point = (type, p, extra) =>
      objects.push({
        oid: nid(),
        type,
        x: p.x,
        y: p.y,
        z: p.z,
        h: p.h || 0,
        floor: nearestFloor(p.z),
        ...extra,
      });
    if (s.area) {
      const pts = Array.isArray(s.area.points)
        ? s.area.points.map((p) => [p.x, p.y])
        : [
            [-1, -1],
            [1, -1],
            [1, 1],
            [-1, 1],
          ].map(([a, b]) => toWorld2(s.area, (a * s.area.w) / 2, (b * s.area.l) / 2));
      const c = centroid(pts);
      point("area", { x: c[0], y: c[1], z: s.area.z }, { pts });
    }
    if (s.cabinet)
      point("cabinet", s.cabinet, {
        hooks: s.cabinet.hooks || 20,
        mode: s.cabinet.mode === "object" ? "object" : "target",
        prop: s.cabinet.prop || PROPS[0],
      });
    for (const c of s.computers || []) point("computer", c);
    for (const w of s.workshops || []) point("workshop", w, { r: w.radius || 6, wid: w.id });
    for (const tw of s.tows || []) point("tow", tw);
    // Felter, Garage Creator ikke selv redigerer, bevares uændret (fx gamle terminaler).
    const extra = {};
    for (const k of ["terminals", "LoadDistance", "UnloadDistance"]) if (k in s) extra[k] = s[k];
    if ("center" in s && !s.area) extra.center = s.center;
    const prefix = (s.spaces || [])[0]?.id?.match(/^[A-Za-z]+/)?.[0] || "P";
    return {
      id,
      label: s.label || id,
      district: s.district || "",
      prefix,
      floors,
      objects,
      extra,
      isNew: !!isNew,
    };
  }

  function toSetup(w) {
    const r2 = (v) => Math.round(v * 100) / 100;
    const xyz = (o) => ({
      x: r2(o.x),
      y: r2(o.y),
      z: r2(o.z),
      h: Math.round((o.h || 0) * 10) / 10,
    });
    const s = { label: w.label, district: w.district, ...copy(w.extra) };
    s.floors = w.floors.map((f) => ({ id: f.id, label: f.label, z: r2(f.z) }));
    s.spaces = w.objects
      .filter((o) => o.type === "space")
      .map((o) => {
        const sp = {
          id: o.num,
          coords: xyz(o),
          size: { w: r2(o.w), l: r2(o.l) },
          heightTolerance: r2(o.ht),
          floor: o.floor,
        };
        if (o.cats.length) sp.categories = [...o.cats];
        return sp;
      });
    const of = (type) => w.objects.filter((o) => o.type === type);
    const area = of("area")[0];
    if (area)
      s.area = { z: r2(area.z), points: area.pts.map(([x, y]) => ({ x: r2(x), y: r2(y) })) };
    const cab = of("cabinet")[0];
    if (cab)
      s.cabinet = {
        ...xyz(cab),
        hooks: cab.hooks,
        mode: cab.mode === "object" ? "object" : "target",
        prop: cab.prop || PROPS[0],
      };
    s.computers = of("computer").map(xyz);
    s.tows = of("tow").map(xyz);
    s.workshops = of("workshop").map((o, i) => ({
      id: o.wid || `v${i + 1}`,
      x: r2(o.x),
      y: r2(o.y),
      z: r2(o.z),
      radius: r2(o.r),
    }));
    return s;
  }

  // Hjælpere -------------------------------------------------------------------------------------------------
  const send = (name, data) => bus.send(name, data);
  const byOid = (oid) => gc.work?.objects.find((o) => o.oid === oid);
  const floorZ = (id = gc.floor) =>
    (gc.work?.floors.find((f) => f.id === id) || { z: gc.here.z }).z;
  const occupiedBy = (o) =>
    o.type === "space" && gc.work && !gc.work.isNew ? gc.occupied[gc.work.id]?.[o.num] : undefined;
  const onFloor = (o) =>
    o.type === "space"
      ? o.floor === gc.floor
      : Math.abs(o.z - floorZ()) < 2.5 || o.floor === gc.floor;
  const dirty = () => gc.work && JSON.stringify(toSetup(gc.work)) !== gc.saved;
  const typeLabel = (type) => t(`nui.gc.type.${type}`);

  let clash = new Set();
  function findClashes() {
    clash = new Set();
    const sp = (gc.work?.objects || []).filter((o) => o.type === "space");
    for (let i = 0; i < sp.length; i++)
      for (let j = i + 1; j < sp.length; j++)
        if (overlap(sp[i], sp[j])) {
          clash.add(sp[i].oid);
          clash.add(sp[j].oid);
        }
  }

  function modelFor(o) {
    if (gc.ghostModel[o.oid]) return gc.ghostModel[o.oid];
    return gc.models[0] || "police";
  }

  // Scenen til klienten (tegnes i verden). Kun den valgte etage.
  let sceneQueued = false;
  let cursor = null;
  function pushScene() {
    if (sceneQueued) return;
    sceneQueued = true;
    requestAnimationFrame(() => {
      sceneQueued = false;
      if (!gc.open || !gc.work) return;
      findClashes();
      const items = gc.work.objects.filter(onFloor).map((o) => {
        const it = {
          id: o.oid,
          type: o.type,
          x: o.x,
          y: o.y,
          z: o.z,
          h: o.h || 0,
          selected: o.oid === gc.sel,
          clash: clash.has(o.oid),
        };
        if (o.type === "space") {
          Object.assign(it, { w: o.w, l: o.l, label: o.num, model: modelFor(o) });
          if (occupiedBy(o)) it.occupied = true;
        }
        if (o.type === "area") it.pts = o.pts;
        if (o.type === "workshop") Object.assign(it, { r: o.r, label: typeLabel("workshop") });
        if (o.type === "cabinet" || o.type === "computer" || o.type === "tow")
          it.label = typeLabel(o.type);
        return it;
      });
      if (gc.poly)
        items.push({ id: "poly", type: "poly", pts: gc.poly.pts, z: gc.poly.z, x: 0, y: 0, h: 0 });
      send("gc:scene", { items, cursor: gc.tool ? cursor : null });
    });
  }

  // Fortryd: hele stationen som JSON pr. trin.
  function snapshot() {
    return JSON.stringify({ w: gc.work, gm: gc.ghostModel });
  }
  function commit() {
    const s = snapshot();
    if (s === gc.hist[gc.hi]) return render();
    gc.hist.splice(gc.hi + 1);
    gc.hist.push(s);
    gc.hi = gc.hist.length - 1;
    render();
  }
  function restore(s) {
    const d = JSON.parse(s);
    gc.work = d.w;
    gc.ghostModel = d.gm;
    if (gc.sel && !byOid(gc.sel)) gc.sel = null;
    render();
  }
  const undo = () => gc.hi > 0 && restore(gc.hist[--gc.hi]);
  const redo = () => gc.hi < gc.hist.length - 1 && restore(gc.hist[++gc.hi]);

  function load(id, setup, isNew) {
    gc.work = fromSetup(id, setup, isNew);
    gc.saved = isNew ? "" : JSON.stringify(toSetup(gc.work));
    gc.cur = id;
    gc.sel = null;
    gc.tool = null;
    gc.floor = gc.work.floors[0].id;
    gc.ghostModel = {};
    gc.hist = [snapshot()];
    gc.hi = 0;
    const first = gc.work.objects.find((o) => o.type === "area") || gc.work.objects[0];
    if (first) send("gc:focus", { x: first.x, y: first.y, z: first.z });
    render();
  }

  // Kamera: punktet på et vandret plan under musen -------------------------------------------------------------
  function ray(px, py, planeZ) {
    const p = gc.pose;
    if (!p) return null;
    const pitch = rad(p.pitch);
    const yaw = rad(p.yaw);
    const f = [-Math.sin(yaw) * Math.cos(pitch), Math.cos(yaw) * Math.cos(pitch), Math.sin(pitch)];
    const r = [Math.cos(yaw), Math.sin(yaw), 0];
    const u = [r[1] * f[2] - r[2] * f[1], r[2] * f[0] - r[0] * f[2], r[0] * f[1] - r[1] * f[0]];
    const tv = Math.tan(rad(p.fov / 2));
    const dx = ((2 * px) / window.innerWidth - 1) * tv * p.aspect;
    const dy = (1 - (2 * py) / window.innerHeight) * tv;
    const d = [
      f[0] + r[0] * dx + u[0] * dy,
      f[1] + r[1] * dx + u[1] * dy,
      f[2] + r[2] * dx + u[2] * dy,
    ];
    if (Math.abs(d[2]) < 1e-6) return null;
    const k = (planeZ - p.z) / d[2];
    if (k <= 0 || k > 500) return null;
    return [p.x + d[0] * k, p.y + d[1] * k];
  }

  function pick(x, y) {
    const on = gc.work.objects.filter(onFloor);
    for (const o of on)
      if (["cabinet", "computer", "tow"].includes(o.type) && Math.hypot(x - o.x, y - o.y) < 0.9)
        return o;
    for (const o of on)
      if (o.type === "space") {
        const l = toLocal(o, x, y);
        if (Math.abs(l[0]) <= o.w / 2 && Math.abs(l[1]) <= o.l / 2) return o;
      }
    for (const o of on) if (o.type === "workshop" && Math.hypot(x - o.x, y - o.y) <= o.r) return o;
    for (const o of on)
      if (o.type === "area")
        for (let i = 0; i < o.pts.length; i++)
          if (segDist(x, y, o.pts[i], o.pts[(i + 1) % o.pts.length]) < 0.8) return o;
    return null;
  }

  // Handlinger ---------------------------------------------------------------------------------------------
  function nextNum() {
    const used = new Set(gc.work.objects.filter((o) => o.type === "space").map((o) => o.num));
    for (let n = 1; ; n++) {
      const s = gc.work.prefix + String(n).padStart(2, "0");
      if (!used.has(s)) return s;
    }
  }
  function renumber() {
    const sp = gc.work.objects.filter((o) => o.type === "space");
    sp.sort((a, b) => b.floor - a.floor || Math.round(b.y) - Math.round(a.y) || a.x - b.x);
    const taken = new Set(sp.filter((o) => occupiedBy(o)).map((o) => o.num));
    let n = 1;
    for (const o of sp) {
      if (occupiedBy(o)) continue; // en plads med en bil beholder sit nummer
      let num;
      do num = gc.work.prefix + String(n++).padStart(2, "0");
      while (taken.has(num));
      o.num = num;
    }
  }
  async function groundAt(x, y, z) {
    const r = await send("gc:ground", { x, y, z });
    return r.ok && typeof r.data?.z === "number" ? r.data.z : z;
  }
  // Garageområdet tegnes hjørne for hjørne. Et klik på det første hjørne lukker området.
  function polyClick(x, y) {
    if (!gc.poly) gc.poly = { pts: [], z: floorZ() };
    const pts = gc.poly.pts;
    if (pts.length >= 3 && Math.hypot(x - pts[0][0], y - pts[0][1]) < 0.8) {
      const c = centroid(pts);
      const o = {
        oid: nid(),
        type: "area",
        x: c[0],
        y: c[1],
        z: gc.poly.z,
        h: 0,
        floor: gc.floor,
        pts,
      };
      gc.poly = null;
      gc.tool = null;
      gc.work.objects.push(o);
      gc.sel = o.oid;
      return commit();
    }
    pts.push([snap(x), snap(y)]);
    render();
  }

  // Overfladen under musen (væg, gulv eller genstand) fra klienten: position og retning ud fra væggen.
  const POINTS = ["cabinet", "computer", "tow"];
  async function surface(px, py) {
    const r = await send("gc:hit", { px, py });
    if (!r.ok || !r.data) return null;
    const d = r.data;
    const wall = Math.abs(d.nz) < 0.7;
    const h = wall
      ? ((Math.round((Math.atan2(-d.nx, d.ny) * 180) / Math.PI) % 360) + 360) % 360
      : null;
    return { x: d.x, y: d.y, z: d.z, ...(h === null ? {} : { h }), wall };
  }
  let surfaceBusy = false;
  function followSurface(px, py, apply) {
    if (surfaceBusy) return;
    surfaceBusy = true;
    surface(px, py).then((hit) => {
      surfaceBusy = false;
      if (hit) apply(hit);
    });
  }

  async function place(type, x, y, px, py) {
    if (type === "area" && gc.work.objects.some((o) => o.type === "area"))
      return toast(t("nui.gc.one_area"));
    if (type === "area") return polyClick(x, y);
    // Nøgleskab, computer og bjærgningspunkt sidder, hvor man klikker, også på en væg (vender ud fra væggen).
    if (type === "cabinet" || type === "computer" || type === "tow") {
      const hit = await surface(px, py);
      if (hit) {
        // Stationen har ét nøgleskab: et nyt klik flytter det.
        let o = type === "cabinet" && gc.work.objects.find((x) => x.type === "cabinet");
        if (!o) {
          o = { oid: nid(), type, floor: gc.floor };
          if (type === "cabinet") o.hooks = 20;
          gc.work.objects.push(o);
        }
        Object.assign(o, hit);
        delete o.wall;
        gc.sel = o.oid;
        gc.tool = null;
        cursor = null;
        return commit();
      }
      if (type === "cabinet" && gc.work.objects.some((x) => x.type === "cabinet"))
        return toast(t("nui.gc.one_cabinet"));
    }
    const z = await groundAt(x, y, floorZ());
    const o = {
      oid: nid(),
      type,
      x: snap(x),
      y: snap(y),
      z,
      h: gc.pose ? Math.round(gc.pose.yaw / 90) * 90 : 0,
    };
    o.h = ((o.h % 360) + 360) % 360;
    o.floor = gc.floor;
    if (type === "space")
      Object.assign(o, {
        num: nextNum(),
        w: gc.rules.spaceWidth,
        l: gc.rules.spaceLength,
        ht: gc.rules.heightTolerance,
        cats: [],
      });
    if (type === "workshop") o.r = 5;
    if (type === "cabinet") o.hooks = 20;
    gc.work.objects.push(o);
    gc.sel = o.oid;
    gc.tool = null;
    commit();
  }
  function duplicate() {
    const o = byOid(gc.sel);
    if (!o) return;
    const c = copy(o);
    c.oid = nid();
    if (o.type === "area" || o.type === "cabinet") return toast(t(`nui.gc.one_${o.type}`));
    const d = o.type === "space" ? o.w : o.type === "workshop" ? o.r * 2 + 1 : 2;
    const p = toWorld2(o, d, 0);
    c.x = p[0];
    c.y = p[1];
    if (c.type === "space") {
      c.num = nextNum();
      gc.ghostModel[c.oid] = gc.ghostModel[o.oid];
    }
    gc.work.objects.push(c);
    gc.sel = c.oid;
    commit();
  }
  function del() {
    const o = byOid(gc.sel);
    if (!o) return;
    const unit = occupiedBy(o);
    if (unit) return toast(t("nui.gc.in_use", { unit }));
    gc.work.objects.splice(gc.work.objects.indexOf(o), 1);
    gc.sel = null;
    commit();
  }
  function makeRow(count, gap, dir) {
    const o = byOid(gc.sel);
    if (!o) return;
    let last = o;
    for (let i = 1; i <= count; i++) {
      const c = copy(o);
      c.oid = nid();
      const p = toWorld2(o, gap * i * dir, 0);
      c.x = p[0];
      c.y = p[1];
      c.num = nextNum();
      gc.ghostModel[c.oid] = gc.ghostModel[o.oid];
      gc.work.objects.push(c);
      last = c;
    }
    gc.sel = last.oid;
    commit();
    toast(t("nui.gc.row_done", { n: count }));
  }

  async function save() {
    if (gc.busy || !gc.work) return;
    findClashes();
    if (clash.size) return toast(t("nui.gc.err.overlap"));
    gc.busy = true;
    render();
    const doc = { id: gc.work.id, setup: toSetup(gc.work) };
    const r = await send("gc:save", { text: JSON.stringify(doc) });
    gc.busy = false;
    if (r.ok && r.data) {
      applyServer(r.data);
      gc.work.isNew = false;
      gc.saved = JSON.stringify(toSetup(gc.work));
      toast(t("nui.gc.saved"));
    } else toast(errorText(r));
    render();
  }
  async function deleteStation() {
    if (!gc.work) return;
    if (gc.work.isNew) {
      gc.work = null;
      gc.cur = null;
      pickFirst();
      return;
    }
    const r = await send("gc:save", { text: JSON.stringify({ id: gc.work.id, deleted: true }) });
    if (r.ok && r.data) {
      applyServer(r.data);
      gc.work = null;
      gc.cur = null;
      pickFirst();
      toast(t("nui.gc.deleted"));
    } else toast(errorText(r));
  }
  function errorText(r) {
    const d = r.err?.details || {};
    const reason = d.reason || r.err?.code || "unknown";
    if (reason === "invalid" && Array.isArray(d.problems)) return d.problems[0];
    if (Array.isArray(d.units)) return t(`nui.gc.err.${reason}`, { units: d.units.join(", ") });
    const key = `nui.gc.err.${reason}`;
    const text = t(key);
    return text === key ? t("nui.gc.err.generic", { code: reason }) : text;
  }
  function applyServer(d) {
    if (Array.isArray(d.stations)) gc.stations = d.stations;
    if (d.occupied && typeof d.occupied === "object") gc.occupied = d.occupied;
  }
  function pickFirst() {
    const s = gc.stations[0];
    if (s) load(s.id, s.setup, false);
    else render();
  }

  function testParking() {
    if (!gc.work) return;
    findClashes();
    const fields = gc.work.objects
      .filter((o) => o.type === "space")
      .map((o) => ({
        x: o.x,
        y: o.y,
        z: o.z,
        h: o.h,
        w: o.w,
        l: o.l,
        ht: o.ht,
        label: o.num,
        occupied: !!occupiedBy(o),
        categories: o.cats,
      }));
    const model = $("gcTestModel").value || gc.models[0];
    gc.testing = true;
    hide("gcTestDlg");
    render();
    send("gc:test", { model, fields, rules: gc.rules, z: floorZ() });
  }

  // Panel ---------------------------------------------------------------------------------------------------
  let tt = 0;
  function toast(m) {
    const el = $("gcToast");
    el.textContent = m;
    el.hidden = false;
    clearTimeout(tt);
    tt = setTimeout(() => (el.hidden = true), 3800);
  }
  const show = (id) => ($(id).hidden = false);
  const hide = (id) => ($(id).hidden = true);

  function numField(label, key, o, step, unit, min) {
    const d = step < 0.1 ? 2 : step < 1 ? 1 : 0;
    return `<div class="gcf"><label>${esc(t(label))}</label><div class="gcnum"><input type="number" step="${step}" ${min !== undefined ? `min="${min}"` : ""} data-k="${key}" value="${fmt(o[key], d)}"><span>${esc(unit)}</span></div></div>`;
  }

  function renderHelp() {
    const k = (s) => `<kbd>${esc(s)}</kbd>`;
    let h;
    if (gc.testing)
      h = `${k("↑")}${k("↓")}${k("←")}${k("→")} ${esc(t("nui.gc.help.drive"))}<br>${k("F")} ${esc(t("nui.gc.help.exit"))} · ${k("Backspace")} ${esc(t("nui.gc.help.back"))}`;
    else if (gc.tool === "area")
      h = `${k(t("nui.gc.key.lmb"))} ${esc(t("nui.gc.help.corner"))}<br>${esc(t("nui.gc.help.close"))}<br>${k("Backspace")} ${esc(t("nui.gc.help.undo_corner"))} · ${k("Esc")} ${esc(t("nui.gc.help.cancel"))}`;
    else if (gc.tool)
      h = `${k(t("nui.gc.key.lmb"))} ${esc(t("nui.gc.help.place", { what: typeLabel(gc.tool).toLowerCase() }))}<br>${k("Esc")} ${esc(t("nui.gc.help.cancel"))}`;
    else if (gc.sel)
      h = `${k(t("nui.gc.key.drag"))} ${esc(t("nui.gc.help.move"))} · ${k("Q")}${k("E")} ${esc(t("nui.gc.help.rotate"))}<br>${k("PgUp")}${k("PgDn")} ${esc(t("nui.gc.help.height"))} · ${k("Ctrl")}+${k("D")} ${esc(t("nui.gc.help.copy"))}<br>${k("Del")} ${esc(t("nui.gc.help.delete"))} · ${k("Esc")} ${esc(t("nui.gc.help.deselect"))}`;
    else
      h = `${k("W")}${k("A")}${k("S")}${k("D")} ${esc(t("nui.gc.help.fly"))} · ${k(t("nui.gc.key.space"))}${k("C")} ${esc(t("nui.gc.help.updown"))}<br>${k(t("nui.gc.key.rmb"))} ${esc(t("nui.gc.help.look"))} · ${k(t("nui.gc.key.wheel"))} ${esc(t("nui.gc.help.zoom"))}<br>${k(t("nui.gc.key.lmb"))} ${esc(t("nui.gc.help.select"))}`;
    $("gcHelp").innerHTML = h;
  }

  // Stationerne grupperet efter politikreds.
  function renderSelects() {
    const groups = new Map();
    const add = (district, html) => {
      if (!groups.has(district)) groups.set(district, []);
      groups.get(district).push(html);
    };
    for (const s of gc.stations)
      add(
        s.setup.district || "",
        `<option value="${esc(s.id)}" ${s.id === gc.cur ? "selected" : ""}>${esc(s.setup.label || s.id)}</option>`,
      );
    if (gc.work?.isNew)
      add(
        gc.work.district || "",
        `<option value="${esc(gc.work.id)}" selected>${esc(gc.work.label)} (${esc(t("nui.gc.unsaved"))})</option>`,
      );
    const keys = [...groups.keys()].sort();
    $("gcStation").innerHTML = keys.length
      ? keys
          .map((d) =>
            d
              ? `<optgroup label="${esc(d)}">${groups.get(d).join("")}</optgroup>`
              : groups.get(d).join(""),
          )
          .join("")
      : `<option>${esc(t("nui.gc.no_stations"))}</option>`;
    $("gcDistricts").innerHTML = keys
      .filter(Boolean)
      .map((d) => `<option value="${esc(d)}"></option>`)
      .join("");
  }

  function renderFloors() {
    const f = $("gcFloors");
    if (!gc.work) {
      f.innerHTML = "";
      return;
    }
    f.innerHTML =
      gc.work.floors
        .slice()
        .sort((a, b) => b.id - a.id)
        .map(
          (fl) =>
            `<button type="button" class="gcb sm ${fl.id === gc.floor ? "on" : ""}" data-floor="${fl.id}">${esc(fl.label)}</button>`,
        )
        .join("") +
      `<button type="button" class="gcb sm" data-floor-add="up">${esc(t("nui.gc.floor_up"))}</button>` +
      `<button type="button" class="gcb sm" data-floor-add="down">${esc(t("nui.gc.floor_down"))}</button>`;
  }

  function renderInsp() {
    const p = $("gcInsp");
    const w = gc.work;
    if (!w) {
      p.innerHTML = `<p class="gcnote">${esc(t("nui.gc.no_stations"))}</p>`;
      return;
    }
    const o = gc.sel && byOid(gc.sel);
    if (!o) {
      const fl = w.floors.find((f) => f.id === gc.floor);
      p.innerHTML =
        `<h3>${esc(t("nui.gc.station"))}</h3>` +
        `<div class="gcf"><label>${esc(t("nui.gc.name"))}</label><input data-w="label" value="${esc(w.label)}"></div>` +
        `<div class="gcf"><label>${esc(t("nui.gc.district"))}</label><input data-w="district" list="gcDistricts" value="${esc(w.district)}"></div>` +
        `<div class="gcf"><label>${esc(t("nui.gc.prefix"))}</label><input data-w="prefix" maxlength="3" value="${esc(w.prefix)}"></div>` +
        `<div class="gcacts"><button type="button" class="gcb sm" data-act="renumber">${esc(t("nui.gc.renumber"))}</button><button type="button" class="gcb sm" data-act="delstation">${esc(t("nui.gc.delete_station"))}</button></div>` +
        (fl
          ? `<h3>${esc(t("nui.gc.floor"))}</h3><div class="gcf"><label>${esc(t("nui.gc.name"))}</label><input data-fl="label" value="${esc(fl.label)}"></div>` +
            `<div class="gcf"><label>${esc(t("nui.gc.height"))}</label><div class="gcnum"><input type="number" step="0.1" data-fl="z" value="${fmt(fl.z)}"><span>m</span></div></div>`
          : "");
      return;
    }
    const unit = occupiedBy(o);
    let h = `<h3>${esc(o.type === "space" ? t("nui.gc.space", { id: o.num }) : typeLabel(o.type))}</h3>`;
    if (clash.has(o.oid)) h += `<div class="gcwarn">${esc(t("nui.gc.overlaps"))}</div>`;
    if (unit) h += `<div class="gcinfo">${esc(t("nui.gc.occupied", { unit }))}</div>`;
    if (o.type === "space")
      h += `<div class="gcf"><label>${esc(t("nui.gc.number"))}</label><input data-k="num" value="${esc(o.num)}" ${unit ? "disabled" : ""}></div>`;
    if (o.type !== "workshop" && o.type !== "area")
      h += numField("nui.gc.rotation", "h", o, 1, "°");
    h += numField("nui.gc.height", "z", o, 0.05, "m");
    if (o.type === "area")
      h += `<p class="gcnote">${esc(t("nui.gc.area_note", { n: o.pts.length }))}</p>`;
    if (o.type === "space") {
      h += numField("nui.gc.width", "w", o, 0.1, "m", 0.8);
      h += numField("nui.gc.length", "l", o, 0.1, "m", 1.5);
    }
    if (o.type === "space") h += numField("nui.gc.height_tol", "ht", o, 0.1, "m", 0.3);
    if (o.type === "workshop") h += numField("nui.gc.radius", "r", o, 0.5, "m", 1);
    if (o.type === "cabinet") {
      h += numField("nui.gc.hooks", "hooks", o, 1, "", 1);
      // Nøgleskabet som target (kun zone) eller som objekt (Fleet stiller et nøgleskab på punktet).
      const mode = o.mode === "object" ? "object" : "target";
      h += `<div class="gcf"><label>${esc(t("nui.gc.cab_mode"))}</label><select data-k="mode">${["target", "object"].map((m) => `<option value="${m}" ${m === mode ? "selected" : ""}>${esc(t(`nui.gc.cab_mode.${m}`))}</option>`).join("")}</select></div>`;
      if (mode === "object")
        h += `<div class="gcf"><label>${esc(t("nui.gc.cab_prop"))}</label><select data-k="prop">${PROPS.map((m) => `<option value="${m}" ${m === (o.prop || PROPS[0]) ? "selected" : ""}>${esc(m)}</option>`).join("")}</select></div>`;
    }
    if (o.type === "space") {
      h += `<div class="gcf"><label>${esc(t("nui.gc.preview_car"))}</label><select data-ghost>${gc.models.map((m) => `<option ${m === modelFor(o) ? "selected" : ""}>${esc(m)}</option>`).join("")}</select></div>`;
      h += `<h3>${esc(t("nui.gc.categories"))}</h3><div class="gccats">${gc.categories.map((c) => `<label><input type="checkbox" data-cat="${esc(c.key)}" ${o.cats.includes(c.key) ? "checked" : ""}>${esc(c.label)}</label>`).join("")}</div><p class="gcnote">${esc(t(o.cats.length ? "nui.gc.cats_some" : "nui.gc.cats_all"))}</p>`;
    }
    h += `<div class="gcacts"><button type="button" class="gcb sm" data-act="ground">${esc(t("nui.gc.to_ground"))}</button><button type="button" class="gcb sm" data-act="dup">${esc(t("nui.gc.copy"))}</button>`;
    if (o.type === "space")
      h += `<button type="button" class="gcb sm" data-act="row">${esc(t("nui.gc.row"))}</button>`;
    h += `<button type="button" class="gcb sm" data-act="del" ${unit ? "disabled" : ""}>${esc(t("nui.gc.delete"))}</button></div>`;
    p.innerHTML = h;
  }

  function render() {
    if (!gc.open) return;
    $("gcframe").classList.toggle("testing", gc.testing);
    renderSelects();
    renderFloors();
    renderInsp();
    renderHelp();
    for (const b of document.querySelectorAll("#gcTools [data-tool]"))
      b.classList.toggle("on", b.dataset.tool === gc.tool);
    $("gcUndo").disabled = gc.hi === 0;
    $("gcRedo").disabled = gc.hi >= gc.hist.length - 1;
    const d = dirty();
    $("gcDirty").textContent = d ? t("nui.gc.unsaved") : "";
    $("gcSave").disabled = !d || gc.busy;
    $("gcCancel").disabled = !d;
    $("gcTest").classList.toggle("on", gc.testing);
    $("gcStage").classList.toggle("place", !!gc.tool);
    pushScene();
  }

  // Inputfelter i panelet --------------------------------------------------------------------------------------
  $("gcInsp").addEventListener("change", async (e) => {
    const el = e.target;
    const w = gc.work;
    if (!w) return;
    if (el.dataset.w) {
      const v = el.value.trim();
      if (el.dataset.w === "prefix") w.prefix = v.replace(/[^A-Za-z]/g, "").slice(0, 3) || w.prefix;
      else if (v || el.dataset.w === "district") w[el.dataset.w] = v;
      return commit();
    }
    if (el.dataset.fl) {
      const fl = w.floors.find((f) => f.id === gc.floor);
      if (fl)
        fl[el.dataset.fl] = el.dataset.fl === "z" ? Number(el.value) : el.value.trim() || fl.label;
      return commit();
    }
    const o = byOid(gc.sel);
    if (!o) return;
    if (el.dataset.k) {
      const k = el.dataset.k;
      let v = el.type === "number" ? Number(el.value) : el.value.trim();
      if (k === "num") {
        if (!v || w.objects.some((x) => x !== o && x.type === "space" && x.num === v)) {
          toast(t("nui.gc.num_taken", { id: v }));
          return renderInsp();
        }
      }
      if (el.type === "number" && el.min !== "") v = Math.max(Number(el.min), v);
      if (k === "h") v = ((v % 360) + 360) % 360;
      o[k] = v;
      return commit();
    }
    if (el.dataset.ghost !== undefined) {
      gc.ghostModel[o.oid] = el.value;
      return commit();
    }
    if (el.dataset.cat) {
      o.cats = [...$("gcInsp").querySelectorAll("[data-cat]:checked")].map((c) => c.dataset.cat);
      return commit();
    }
  });

  document.addEventListener("click", async (e) => {
    if (!gc.open) return;
    const b = e.target.closest?.("button");
    if (!b || !$("gcframe").contains(b)) return;
    const w = gc.work;
    if (b.dataset.tool) {
      if (!w) return;
      gc.tool = gc.tool === b.dataset.tool ? null : b.dataset.tool;
      gc.poly = null;
      if (gc.tool) gc.sel = null;
      return render();
    }
    if (b.dataset.floor !== undefined) {
      gc.floor = Number(b.dataset.floor);
      gc.sel = null;
      return render();
    }
    if (b.dataset.floorAdd) {
      const ids = w.floors.map((f) => f.id);
      const up = b.dataset.floorAdd === "up";
      const edge = up ? Math.max(...ids) : Math.min(...ids);
      const base = w.floors.find((f) => f.id === edge);
      const id = up ? edge + 1 : edge - 1;
      w.floors.push({
        id,
        label: id < 0 ? t("nui.gc.floor_below", { n: -id }) : t("nui.gc.floor_above", { n: id }),
        z: Math.round((base.z + (up ? 3.6 : -3.6)) * 100) / 100,
      });
      gc.floor = id;
      gc.sel = null;
      return commit();
    }
    const act = b.dataset.act;
    if (act === "renumber") {
      renumber();
      commit();
      return toast(t("nui.gc.renumbered"));
    }
    if (act === "delstation") return show("gcDelDlg");
    if (act === "ground") {
      const o = byOid(gc.sel);
      if (o) {
        o.z = await groundAt(o.x, o.y, o.z);
        commit();
      }
      return;
    }
    if (act === "dup") return duplicate();
    if (act === "del") return del();
    if (act === "row") {
      $("gcRowGap").value = fmt(byOid(gc.sel).w, 1);
      return show("gcRowDlg");
    }
  });

  $("gcRowOk").addEventListener("click", () => {
    const n = Math.min(40, Math.max(1, Math.floor(Number($("gcRowCount").value)) || 1));
    hide("gcRowDlg");
    makeRow(n, Number($("gcRowGap").value) || 2.8, Number($("gcRowDir").value));
  });
  $("gcDelOk").addEventListener("click", () => {
    hide("gcDelDlg");
    deleteStation();
  });
  for (const el of document.querySelectorAll("#gcframe [data-close]"))
    el.addEventListener("click", () => el.closest(".gcmodal").setAttribute("hidden", ""));

  $("gcStation").addEventListener("change", (e) => {
    const s = gc.stations.find((x) => x.id === e.target.value);
    if (!s) return;
    if (dirty()) {
      gc.pending = s;
      return show("gcDiscardDlg");
    }
    load(s.id, s.setup, false);
  });
  $("gcDiscardOk").addEventListener("click", () => {
    hide("gcDiscardDlg");
    const s = gc.pending;
    gc.pending = null;
    if (s === "close") return doClose();
    if (s) load(s.id, s.setup, false);
  });
  $("gcNew").addEventListener("click", () => {
    $("gcNewName").value = "";
    $("gcNewDistrict").value = gc.work?.district || "";
    show("gcNewDlg");
    $("gcNewName").focus();
  });
  $("gcNewOk").addEventListener("click", () => {
    const name = $("gcNewName").value.trim();
    if (!name) return;
    let id = slug(name);
    const ids = new Set(gc.stations.map((s) => s.id));
    for (let i = 2; ids.has(id); i++) id = `${slug(name).slice(0, 29)}_${i}`;
    hide("gcNewDlg");
    load(id, { label: name, district: $("gcNewDistrict").value.trim() }, true);
    gc.saved = "";
    send("gc:focus", gc.here);
    toast(t("nui.gc.new_hint"));
    render();
  });
  $("gcUndo").addEventListener("click", undo);
  $("gcRedo").addEventListener("click", redo);
  $("gcSave").addEventListener("click", save);
  $("gcCancel").addEventListener("click", () => {
    if (!gc.work) return;
    const s = gc.stations.find((x) => x.id === gc.work.id);
    if (s) load(s.id, s.setup, false);
    else {
      gc.work = null;
      pickFirst();
    }
    toast(t("nui.gc.cancelled"));
  });
  $("gcTest").addEventListener("click", () => {
    if (!gc.work) return;
    $("gcTestModel").innerHTML = gc.models.map((m) => `<option>${esc(m)}</option>`).join("");
    show("gcTestDlg");
  });
  $("gcTestOk").addEventListener("click", testParking);
  $("gcExport").addEventListener("click", () => {
    if (!gc.work) return;
    $("gcJsonTitle").textContent = t("nui.gc.export");
    $("gcJson").value = JSON.stringify(
      { format: "sx-fleet.station", version: 1, id: gc.work.id, setup: toSetup(gc.work) },
      null,
      2,
    );
    $("gcJsonOk").hidden = true;
    show("gcJsonDlg");
    $("gcJson").select();
  });
  $("gcImport").addEventListener("click", () => {
    $("gcJsonTitle").textContent = t("nui.gc.import");
    $("gcJson").value = "";
    $("gcJsonOk").hidden = false;
    show("gcJsonDlg");
    $("gcJson").focus();
  });
  $("gcJsonOk").addEventListener("click", () => {
    let j;
    try {
      j = JSON.parse($("gcJson").value);
    } catch {
      return toast(t("nui.gc.err.json"));
    }
    if (
      !j ||
      j.format !== "sx-fleet.station" ||
      typeof j.id !== "string" ||
      typeof j.setup !== "object"
    )
      return toast(t("nui.gc.err.not_station"));
    hide("gcJsonDlg");
    const exists = gc.stations.some((s) => s.id === j.id);
    load(slug(j.id), j.setup, !exists);
    gc.saved = "";
    toast(t("nui.gc.imported"));
    render();
  });
  function doClose() {
    gc.open = false;
    hide("gcframe");
    send("gc:close");
  }
  $("gcClose").addEventListener("click", () => {
    if (dirty()) {
      gc.pending = "close";
      return show("gcDiscardDlg");
    }
    doClose();
  });

  // Mus og taster over verden -------------------------------------------------------------------------------
  const stage = $("gcStage");
  let drag = null;
  let lookQueued = null;
  stage.addEventListener("contextmenu", (e) => e.preventDefault());
  stage.addEventListener("pointerdown", (e) => {
    if (!gc.work || gc.testing) return;
    stage.setPointerCapture(e.pointerId);
    if (e.button === 2 || e.button === 1) {
      drag = { look: true, x: e.clientX, y: e.clientY };
      return;
    }
    const w = ray(e.clientX, e.clientY, floorZ());
    if (!w) return;
    if (gc.tool)
      return place(
        gc.tool,
        w[0],
        w[1],
        e.clientX / window.innerWidth,
        e.clientY / window.innerHeight,
      );
    // Et hjørne af det valgte garageområde trækkes for sig.
    const sel = byOid(gc.sel);
    if (sel?.type === "area") {
      const i = sel.pts.findIndex((p) => Math.hypot(w[0] - p[0], w[1] - p[1]) < 0.6);
      if (i >= 0) {
        drag = { o: sel, vertex: i };
        return;
      }
    }
    // Punkter (fx et nøgleskab på væggen) vælges i deres egen højde.
    let o = gc.work.objects.find((p) => {
      if (!POINTS.includes(p.type) || !onFloor(p)) return false;
      const at = ray(e.clientX, e.clientY, p.z);
      return at && Math.hypot(at[0] - p.x, at[1] - p.y) < 0.6;
    });
    o = o || pick(w[0], w[1]);
    if (o) {
      gc.sel = o.oid;
      drag = { o, dx: w[0] - o.x, dy: w[1] - o.y, last: w };
      return render();
    }
    if (gc.sel) {
      gc.sel = null;
      render();
    }
  });
  stage.addEventListener("pointermove", (e) => {
    const w = gc.work && ray(e.clientX, e.clientY, drag?.o ? drag.o.z : floorZ());
    if (w) {
      $("gcCoords").textContent =
        `x ${fmt(w[0])}  y ${fmt(w[1])}  z ${fmt(drag?.o ? drag.o.z : floorZ())}`;
      if (gc.tool && POINTS.includes(gc.tool)) {
        followSurface(e.clientX / window.innerWidth, e.clientY / window.innerHeight, (hit) => {
          cursor = { x: hit.x, y: hit.y, z: hit.z };
          $("gcCoords").textContent =
            `x ${fmt(hit.x)}  y ${fmt(hit.y)}  z ${fmt(hit.z)}${hit.wall ? `  · ${t("nui.gc.wall")}` : ""}`;
          pushScene();
        });
      } else if (gc.tool) {
        cursor = { x: w[0], y: w[1], z: floorZ() };
        pushScene();
      }
    }
    if (!drag) return;
    if (drag.look) {
      const dx = e.clientX - drag.x;
      const dy = e.clientY - drag.y;
      drag.x = e.clientX;
      drag.y = e.clientY;
      if (!lookQueued) {
        lookQueued = { x: 0, y: 0 };
        requestAnimationFrame(() => {
          send("gc:input", { look: lookQueued });
          lookQueued = null;
        });
      }
      lookQueued.x += dx;
      lookQueued.y += dy;
      return;
    }
    if (w) {
      const o = drag.o;
      if (o.type === "area") {
        if (drag.vertex !== undefined) o.pts[drag.vertex] = [snap(w[0]), snap(w[1])];
        else {
          const dx = w[0] - drag.last[0];
          const dy = w[1] - drag.last[1];
          o.pts = o.pts.map((p) => [p[0] + dx, p[1] + dy]);
          drag.last = w;
        }
        [o.x, o.y] = centroid(o.pts);
      } else if (POINTS.includes(o.type)) {
        // Punkter trækkes hen over vægge og gulve.
        followSurface(e.clientX / window.innerWidth, e.clientY / window.innerHeight, (hit) => {
          Object.assign(o, hit);
          delete o.wall;
          pushScene();
        });
      } else {
        o.x = snap(w[0] - drag.dx);
        o.y = snap(w[1] - drag.dy);
      }
      drag.moved = true;
      pushScene();
    }
  });
  stage.addEventListener("pointerup", () => {
    if (drag?.moved) commit();
    drag = null;
  });
  stage.addEventListener(
    "wheel",
    (e) => {
      e.preventDefault();
      send("gc:input", { dolly: e.deltaY < 0 ? 2 : -2 });
    },
    { passive: false },
  );

  const MOVE = { w: "w", a: "a", s: "s", d: "d", " ": "space", c: "c", shift: "shift" };
  const held = {};
  const sendKeys = () => send("gc:input", { keys: { ...held } });
  window.addEventListener("keydown", (e) => {
    if (!gc.open || gc.testing) return;
    if (e.target.closest?.("input,select,textarea")) return;
    const key = e.key.toLowerCase();
    const mod = e.ctrlKey || e.metaKey;
    if (mod && key === "z") return (e.preventDefault(), undo());
    if (mod && key === "y") return (e.preventDefault(), redo());
    if (mod && key === "d") return (e.preventDefault(), duplicate());
    if (gc.poly && e.key === "Backspace") {
      gc.poly.pts.pop();
      if (!gc.poly.pts.length) gc.poly = null;
      return render();
    }
    if (key === "escape") {
      gc.poly = null;
      gc.tool = null;
      gc.sel = null;
      cursor = null;
      return render();
    }
    const o = byOid(gc.sel);
    if (o && (key === "q" || key === "e")) {
      o.h = ((((o.h || 0) + (key === "q" ? 1 : -1) * (e.shiftKey ? 15 : 1)) % 360) + 360) % 360;
      return commit();
    }
    if (o && (e.key === "PageUp" || e.key === "PageDown")) {
      e.preventDefault();
      o.z = Math.round((o.z + (e.key === "PageUp" ? 0.05 : -0.05)) * 100) / 100;
      return commit();
    }
    if (o && (e.key === "Delete" || e.key === "Backspace")) return del();
    const m = MOVE[key];
    if (m && !held[m]) {
      held[m] = true;
      e.preventDefault();
      sendKeys();
    }
  });
  window.addEventListener("keyup", (e) => {
    const m = MOVE[e.key.toLowerCase()];
    if (m && held[m]) {
      delete held[m];
      sendKeys();
    }
  });
  window.addEventListener("blur", () => {
    for (const k of Object.keys(held)) delete held[k];
    if (gc.open) sendKeys();
  });

  // Beskeder fra klienten ---------------------------------------------------------------------------------------
  // Faste tekster i panelet (data-t) fra ui:locale.
  function texts() {
    for (const el of $("gcframe").querySelectorAll("[data-t]")) el.textContent = t(el.dataset.t);
    for (const el of $("gcframe").querySelectorAll("[data-t-title]"))
      el.title = t(el.dataset.tTitle);
  }

  bus
    .on("gc:open", (d) => {
      gc.open = true;
      texts();
      gc.testing = false;
      gc.stations = Array.isArray(d.stations) ? d.stations : [];
      gc.occupied = d.occupied || {};
      gc.models = Array.isArray(d.models) && d.models.length ? d.models : ["police"];
      gc.categories = Array.isArray(d.categories) ? d.categories : [];
      gc.rules = { ...gc.rules, ...(d.rules || {}) };
      gc.pose = d.pose || null;
      gc.here = d.here || gc.here;
      show("gcframe");
      if (gc.work && gc.stations.some((s) => s.id === gc.work.id)) render();
      else pickFirst();
    })
    .on("gc:pose", (d) => {
      gc.pose = d;
    })
    .on("gc:close", () => {
      gc.open = false;
      hide("gcframe");
    })
    .on("gc:test:start", () => {
      gc.testing = true;
      render();
      $("gcTestRes").textContent = t("nui.gc.test.drive");
      $("gcTestRes").className = "gcres wait";
    })
    .on("gc:test:state", (d) => {
      const res = $("gcTestRes");
      if (!d.field) {
        res.className = "gcres wait";
        res.textContent = t(d.out ? "nui.gc.test.none" : "nui.gc.test.drive");
        return;
      }
      if (!d.out) {
        res.className = "gcres wait";
        res.textContent = t("nui.gc.space", { id: d.field });
      } else if (d.wait > 0) {
        res.className = "gcres wait";
        res.textContent = t("nui.gc.test.wait", { s: Math.ceil(d.wait / 1000) });
      } else if (d.ok) {
        res.className = "gcres ok";
        res.textContent = t("nui.gc.test.ok", { id: d.field });
      } else {
        res.className = "gcres bad";
        res.textContent = `${t("nui.park.fix")} (${t(`nui.gc.why.${d.why || "outside"}`)})`;
      }
    })
    .on("gc:test:end", () => {
      gc.testing = false;
      render();
    });
}
