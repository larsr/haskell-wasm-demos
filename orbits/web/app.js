"use strict";
// How well can we predict where a satellite will be? Interactive explorer.
// Data: data/meta.json, data/errors.bin, data/track.bin (see src/prep.py).

const $ = (id) => document.getElementById(id);
const DAY = 86400;

const RUN_COLOURS = {
  msis_fc: "#7fa7e6", msis_act: "#1f4fa3", dtm_fc: "#f2a56b", dtm_act: "#d9691a",
  jb_fc: "#8fd19e", jb_act: "#0f8f6f", measured: "#a03bb5", msis3h_act: "#1497b5", simple_fc: "#dcc261", simple_act: "#a88400", nodrag: "#9a9a9a", sgp4: "#d1293d", published: "#3b3b3b",
};
const PALETTE = ["#1f4fa3", "#c2570c", "#1b7f3b", "#a03bb5", "#d1293d", "#5f6b7a", "#b38f00", "#0f8a8a"];

const STATS = { median: "median", mean: "mean", p90: "90th percentile", rms: "root mean square",
  max: "largest", count: "number of points" };
const COMPS = { total: "total error", along: "along-track error (ahead/behind, size)",
  alongs: "along-track error, signed (+ = prediction ahead)", radial: "radial error (height)",
  cross: "cross-track error (sideways)" };
const XS = {
  lead: "lead time (how far ahead)",
  cutoff: "the day the prediction was made",
  valid: "the time the prediction is for",
  lat: "latitude of the satellite",
  lst: "local solar time under the satellite",
  kp: "geomagnetic activity Kp at the time",
  f107: "solar flux F10.7 on the day",
  lonlat: "a map (where the satellite was)",
  sat: "satellite",
};
const GROUPS = { run: "prediction method", sat: "satellite", model: "density model",
  weather: "kind of space-weather input", none: "everything together" };
const CONDS = { all: "All", quiet: "Quiet", active: "Active", storm: "Storm" };
const CONDHELP = "Largest Kp during the first three days of the prediction: quiet below 4, active 4 to 6, storm 6 or more.";
const MANS = { exclude: "Leave out", include: "Include", only: "Only these" };

// Questions: each sets the builder; the text says how to read the answer.
const QUESTIONS = [
  { id: "growth", title: "How fast does the error grow?",
    sub: "Error against lead time, for each method",
    set: { stat: "median", comp: "total", x: "lead", group: "run", rel: "", runs: ["msis_act", "dtm_act", "jb_act", "published", "sgp4", "nodrag"], sats: "all", cond: "all", man: "exclude", scale: "log" },
    text: "Each line is the median error of all predictions, from the moment of the cut-off (left) to 7 days ahead (right). Along-track error dominates and grows roughly with the square of time, because a small error in drag changes the orbital period, and the timing error then accumulates. The grey line without drag shows how much drag matters at these heights. The black line is what anyone can do with the published orbit elements; it starts off by several hundred metres, because those are made from radar tracking, not GPS." },
  { id: "forecast", title: "What does the space-weather forecast cost?",
    sub: "Forecast weather against the weather that actually came",
    set: { stat: "median", comp: "along", x: "lead", group: "run", rel: "", runs: ["msis_fc", "msis_act", "dtm_fc", "dtm_act", "jb_fc", "jb_act"], sats: "all", cond: "all", man: "exclude", scale: "log" },
    text: "Light lines used the forecast that was issued before the cut-off; dark lines of the same colour used the measured space weather. The gap between a light and a dark line is what a perfect space-weather forecast would have gained with that density model. Try Conditions: Storm." },
  { id: "density", title: "Would a perfect density help?",
    sub: "GRACE-FO, with the density measured on board",
    set: { stat: "median", comp: "along", x: "lead", group: "run", rel: "", runs: ["msis_fc", "msis_act", "jb_act", "measured", "sgp4"], sats: ["GRACEFO-1"], cond: "all", man: "exclude", scale: "log" },
    text: "GRACE-FO's accelerometer measures the air density along its orbit. The purple line uses that measured density instead of a model, so it shows the error that remains when density is known: what the best possible density model and space-weather forecast together could reach. Only GRACE-FO has this." },
  { id: "storm", title: "What did the May 2024 storm do?",
    sub: "1-day-ahead error, day by day",
    set: { stat: "median", comp: "along", x: "cutoff", group: "run", rel: "", runs: ["msis_fc", "msis_act", "jb_fc", "jb_act", "measured", "sgp4"], sats: "all", cond: "all", man: "exclude", scale: "log", lead: 72 },
    text: "Error one day after each cut-off, against the day the prediction was made. The great storm of 10-11 May 2024 (Kp 9) heated and lifted the upper atmosphere; predictions made just before it underestimated drag. Move the lead-time slider to see the effect a few days ahead, and compare with the space-weather chart below." },
  { id: "bias", title: "Are predictions ahead or behind?",
    sub: "Signed along-track error, day by day",
    set: { stat: "median", comp: "alongs", x: "cutoff", group: "run", rel: "", runs: ["msis_fc", "msis_act", "dtm_act", "jb_act"], sats: "all", cond: "all", man: "exclude", scale: "linear", lead: 216 },
    text: "Positive: the predicted satellite is ahead of the real one. With too much drag in the model, the predicted orbit sinks faster, and a lower orbit is faster, so the prediction runs ahead; with too little drag it falls behind. Steady drifts show when a density model is biased, for example underestimating a storm." },
  { id: "models", title: "Which density model is best, and when?",
    sub: "Each model with actual weather, over the period",
    set: { stat: "median", comp: "total", x: "cutoff", group: "run", rel: "", runs: ["msis_act", "dtm_act", "jb_act"], sats: "all", cond: "all", man: "exclude", scale: "log", lead: 216 },
    text: "Three-day-ahead error with measured space weather, so only the density model differs. Which model is best changes with conditions; look at the storm and at the quiet days." },
  { id: "simple", title: "Can a simple model do as well?",
    sub: "Our own density model, with 16 fitted numbers",
    set: { stat: "median", comp: "total", x: "lead", group: "run", rel: "", runs: ["msis_act", "msis3h_act", "dtm_act", "jb_act", "simple_act"], sats: ["GRACEFO-1", "Swarm-1", "Swarm-2"], cond: "all", man: "exclude", scale: "log" },
    text: "Our own model has 16 fitted numbers, where the others have between a hundred and a thousand. It was fitted to other satellites in 2001-2017, so it has never seen this period. NRLMSISE-00 is shown twice: with one Ap value per day, as Orekit uses it, and with a value every three hours. Only the three low satellites, where the air matters most." },
  { id: "sgp4", title: "Do we beat the published orbits?",
    sub: "Error relative to the public element sets",
    set: { stat: "median", comp: "total", x: "lead", group: "run", rel: "published", runs: ["msis_fc", "jb_fc", "simple_fc", "measured", "sgp4"], sats: "all", cond: "all", man: "exclude", scale: "log" },
    text: "Each prediction's error divided by the error of the published orbit elements for the same satellite and cut-off: the newest element set that Space-Track had published before the cut-off, run with SGP4, as everyone who uses them does. Below 1 means better than the public orbits. Our predictions start from GPS positions, which exist for few satellites, so they win at first; the question is how long the lead lasts. The red line is SGP4 with numbers we fitted ourselves to one day of precise data: far worse than the published ones, because one day is too short to find SGP4's drag number. Published orbits: data from USSPACECOM, www.space-track.org." },
  { id: "sats", title: "Which satellites are hardest?",
    sub: "3-day error for each satellite",
    set: { stat: "median", comp: "total", x: "sat", group: "run", rel: "", runs: ["msis_fc", "msis_act", "jb_act", "published", "sgp4"], sats: "all", cond: "all", man: "exclude", scale: "log", lead: 216 },
    text: "Lower satellites feel more drag, so their predictions degrade faster. Sentinel-1A also manoeuvres often to keep its ground track; with Manoeuvres: Only these, you see what a manoeuvre does to a prediction." },
  { id: "where", title: "Where on the orbit does the error build up?",
    sub: "Radial error against latitude and local time",
    set: { stat: "median", comp: "radial", x: "lst", group: "run", rel: "", runs: ["msis_fc", "msis_act", "jb_act"], sats: "all", cond: "all", man: "exclude", scale: "linear", lead: 72 },
    text: "Points within half a day of the chosen lead time, binned by the local solar time under the satellite (try latitude too). The air is densest in the early afternoon and thinnest before dawn, and storms heat the polar regions first, so the error is not the same all around the orbit." },
  { id: "map", title: "Map of the error",
    sub: "Where the satellite was when the error was largest",
    set: { stat: "median", comp: "total", x: "lonlat", group: "run", rel: "", runs: ["msis_fc", "msis_act", "jb_act"], sats: ["GRACEFO-1", "Swarm-1", "Swarm-2"], cond: "all", man: "exclude", scale: "log", lead: 72, mapfix: "fixed" },
    text: "Median error in each 10° by 5° box, from points within half a day of the chosen lead time. The colours are fixed to the range over all lead times and the chosen methods, so you can move the lead-time slider or switch 'Map shows' and compare maps directly. Only the three low satellites are chosen: mixing satellites at different heights makes boxes differ just because different satellites pass through them. Choose 'relative to' to map the ratio between two methods." },
  { id: "manoeuvres", title: "What does a manoeuvre do?",
    sub: "Only predictions with a manoeuvre inside",
    set: { stat: "median", comp: "along", x: "lead", group: "sat", rel: "", runs: ["msis_act"], sats: "all", cond: "all", man: "only", scale: "log" },
    text: "Predictions where a manoeuvre happened between the start of the fit and the point predicted. Manoeuvres were found as jumps in the orbit-averaged semi-major axis of the precise orbit; nobody told the predictor about them." },
];
let M, E, T, NS, NC, NR, NL;
let S = {};
const cutoffSec = [];   // seconds from track start to each cut-off
let condOf = [];        // condition class per cut-off
let kpAt, f107At;

// The errors in metres, from gzipped 16-bit floats in units of 16 m, stored as
// all the low bytes and then all the high ones (see src/prep.py).
async function unpackErrors(url) {
  let bytes = new Uint8Array(await (await fetch(url)).arrayBuffer());
  if (bytes[0] === 0x1f && bytes[1] === 0x8b) // unless the browser already unpacked it
    bytes = new Uint8Array(await new Response(new Blob([bytes]).stream()
      .pipeThrough(new DecompressionStream("gzip"))).arrayBuffer());
  const metres = new Float32Array(65536);
  for (let h = 0; h < 65536; h++) {
    const e = (h >> 10) & 31, f = h & 1023;
    const v = e === 31 ? NaN : e ? (1 + f / 1024) * 2 ** (e - 15) : f * 2 ** -24;
    metres[h] = (h & 32768 ? -16 : 16) * v;
  }
  const n = bytes.length / 2, out = new Float32Array(n);
  for (let i = 0; i < n; i++) out[i] = metres[bytes[i] | (bytes[n + i] << 8)];
  return out;
}

async function load() {
  $("status").textContent = "Loading…";
  M = await (await fetch("data/meta.json")).json();
  E = await unpackErrors("data/errors.bin.gz");
  T = new Float32Array(await (await fetch("data/track.bin")).arrayBuffer());
  NS = M.sats.length; NC = M.cutoffs.length; NR = M.runs.length; NL = M.leads.length;
  const t0 = Date.parse(M.track_start + "T00:00:00Z");
  for (const c of M.cutoffs) cutoffSec.push((Date.parse(c + "T00:00:00Z") - t0) / 1000);
  const sw0 = Date.parse(M.spaceweather.days[0] + "T00:00:00Z");
  const off = (t0 - sw0) / 1000;
  kpAt = (s) => { const t = s + off, d = Math.floor(t / DAY); const k = M.spaceweather.kp[d];
    return k ? k[Math.floor((t - d * DAY) / 10800)] : NaN; };
  f107At = (s) => { const d = Math.floor((s + off) / DAY); return M.spaceweather.f107[d] ?? NaN; };
  condOf = cutoffSec.map((s) => {
    let m = 0; for (let t = s; t < s + 3 * DAY; t += 10800) m = Math.max(m, kpAt(t));
    return m >= 6 ? "storm" : m >= 4 ? "active" : "quiet";
  });
  $("status").textContent = `${M.jobs_done} of ${NS * NC} predictions computed · ${M.generated}`;
  buildControls();
  fromHash() || applyQuestion(QUESTIONS[0]);
  drawSpaceWeather();
}

// ---------------------------------------------------------------- controls

function fillSelect(el, opts) {
  el.innerHTML = "";
  for (const [v, t] of Object.entries(opts)) el.add(new Option(t, v));
}

function buildControls() {
  fillSelect($("stat"), STATS); fillSelect($("comp"), COMPS); fillSelect($("x"), XS);
  fillSelect($("group"), GROUPS);
  fillSelect($("rel"), { "": "nothing (absolute values)",
    ...Object.fromEntries(M.runs.map((r) => [r.id, "the error of: " + r.label])) });
  for (const id of ["stat", "comp", "x", "group", "rel"])
    $(id).onchange = () => { S[id] = $(id).value; changed(); };
  const nav = $("questions");
  for (const q of QUESTIONS) {
    const b = document.createElement("button");
    b.innerHTML = `<b>${q.title}</b><span>${q.sub}</span>`;
    b.dataset.q = q.id;
    b.onclick = () => applyQuestion(q);
    nav.append(b);
  }
  chips($("sats"), M.sats.map((s, i) => [s.id, s.id, s.label, PALETTE[i]]), "sats");
  chips($("runs"), M.runs.map((r) => [r.id, r.label.replace(" (GRACE-FO only)", "*"), r.label, RUN_COLOURS[r.id]]), "runs");
  seg($("cond"), CONDS, "cond"); $("cond").title = CONDHELP;
  seg($("man"), MANS, "man");
  seg($("scale"), { log: "Logarithmic", linear: "Linear" }, "scale");
  seg($("mapfix"), { auto: "Rescale to each map", fixed: "Fixed: largest range over all lead times and chosen methods" }, "mapfix");
  $("maprun").onchange = () => { S.maprun = $("maprun").value; changed(); };
  $("lead").oninput = () => { S.lead = +$("lead").value; showLead(); changedSoon(); };
  $("yfix").onchange = () => freezeY($("yfix").checked);
}

function chips(el, items, key) {
  el.innerHTML = "";
  for (const [id, text, title, colour] of items) {
    const c = document.createElement("span");
    c.className = "chip"; c.dataset.id = id; c.title = title;
    c.innerHTML = `<i style="background:${colour}"></i>${text}`;
    c.onclick = () => {
      const set = new Set(S[key]);
      set.has(id) ? set.delete(id) : set.add(id);
      S[key] = [...set]; changed();
    };
    el.append(c);
  }
}

function seg(el, opts, key) {
  el.innerHTML = "";
  for (const [v, t] of Object.entries(opts)) {
    const b = document.createElement("button");
    b.textContent = t; b.dataset.v = v;
    b.onclick = () => { S[key] = v; changed(); };
    el.append(b);
  }
}

function syncControls() {
  for (const id of ["stat", "comp", "x", "group", "rel"]) $(id).value = S[id];
  for (const c of $("sats").children) c.classList.toggle("on", S.sats.includes(c.dataset.id));
  for (const c of $("runs").children) c.classList.toggle("on", S.runs.includes(c.dataset.id));
  if (!S.mapfix) S.mapfix = "auto";
  $("mapfixwrap").style.display = S.x === "lonlat" ? "" : "none";
  $("maprunwrap").style.display = S.x === "lonlat" ? "" : "none";
  const mr = $("maprun"); mr.innerHTML = "";
  for (const id of S.runs) mr.add(new Option(M.runs.find((r) => r.id === id).label, id));
  if (!S.runs.includes(S.maprun)) S.maprun = S.runs[0];
  if (S.maprun) mr.value = S.maprun;
  $("yfix").checked = !!S.yfix;
  $("yfixwrap").style.display = S.x === "lonlat" ? "none" : "";
  $("yfixnote").style.display = S.x === "lonlat" ? "none" : "";
  for (const k of ["cond", "man", "scale", "mapfix"])
    for (const b of $(k).children) b.classList.toggle("on", b.dataset.v === S[k]);
  $("lead").value = S.lead;
  $("leadwrap").style.opacity = S.x === "lead" ? 0.35 : 1;
  $("groupwrap").style.display = S.x === "lonlat" ? "none" : "";
  for (const b of $("questions").children) b.classList.toggle("on", b.dataset.q === S.q);
  showLead();
}

function showLead() {
  const s = M.leads[S.lead];
  const d = Math.floor(s / DAY), h = Math.round((s - d * DAY) / 360) / 10;
  const windowed = ["lat", "lst", "kp", "f107", "lonlat"].includes(S.x);
  $("leadout").textContent = (d ? `${d} d ` : "") + (h ? `${h} h` : d ? "" : "0 h") +
    (windowed ? " (± 12 h)" : "");
}

function applyQuestion(q) {
  const s = q.set;
  S = { q: q.id, stat: s.stat, comp: s.comp, x: s.x, group: s.group, rel: s.rel,
    runs: s.runs.slice(), sats: s.sats === "all" ? M.sats.map((x) => x.id) : s.sats.slice(),
    cond: s.cond, man: s.man, scale: s.scale, lead: s.lead ?? 72, mapfix: s.mapfix ?? "auto", maprun: s.runs[0], yfix: S.yfix ?? null };
  $("explain").textContent = q.text;
  changed(true);
}

function changed(keepQuestion) {
  if (!keepQuestion) { S.q = ""; $("explain").textContent = ""; }
  syncControls();
  location.replace("#" + encodeURIComponent(JSON.stringify(S)));
  draw();
}
let timer;
function changedSoon() { clearTimeout(timer); timer = setTimeout(() => changed(), 60); }

function fromHash() {
  if (location.hash.length < 3) return false;
  try {
    S = JSON.parse(decodeURIComponent(location.hash.slice(1)));
    const q = QUESTIONS.find((x) => x.id === S.q);
    $("explain").textContent = q ? q.text : "";
    syncControls(); draw(); return true;
  } catch (e) { return false; }
}

// ---------------------------------------------------------------- data

function value(i, j, k, l) {
  const p = (((i * NC + j) * NR + k) * NL + l) * 3;
  const r = E[p], t = E[p + 1], c = E[p + 2];
  if (Number.isNaN(r)) return NaN;
  switch (S.comp) {
    case "total": return Math.hypot(r, t, c);
    case "along": return Math.abs(t);
    case "alongs": return t;
    case "radial": return Math.abs(r);
    case "cross": return Math.abs(c);
  }
}

function manoeuvreHit(i, j, l) {
  const list = M.manoeuvres[M.sats[i].id] || [];
  const a = cutoffSec[j] - DAY, b = cutoffSec[j] + M.leads[l];
  for (const [t] of list) if (t >= a && t <= b) return true;
  return false;
}

function trackAt(i, s) {
  const n = Math.round(s / M.track_step);
  if (n < 0 || n >= M.track_len) return null;
  const p = (i * M.track_len + n) * 4;
  return Number.isNaN(T[p]) ? null : [T[p], T[p + 1], T[p + 2], T[p + 3]];
}

function seriesKey(i, k) {
  switch (S.group) {
    case "run": return M.runs[k].id;
    case "sat": return M.sats[i].id;
    case "model": return M.runs[k].model;
    case "weather": return M.runs[k].weather;
    default: return "all";
  }
}
function seriesName(key) {
  if (S.group === "run") return M.runs.find((r) => r.id === key).label;
  if (S.group === "sat") return M.sats.find((r) => r.id === key).label;
  if (S.group === "weather") return { forecast: "forecast weather", actual: "actual weather",
    measured: "measured density", none: "no weather input", published: "none: published elements" }[key];
  return key;
}
function seriesColour(key, n) {
  if (S.group === "run") return RUN_COLOURS[key];
  if (S.group === "sat") return PALETTE[M.sats.findIndex((s) => s.id === key)];
  return PALETTE[n % PALETTE.length];
}

function statistic(a) {
  if (!a.length) return NaN;
  if (S.stat === "count") return a.length;
  if (S.stat === "mean") return a.reduce((x, y) => x + y, 0) / a.length;
  if (S.stat === "rms") return Math.sqrt(a.reduce((x, y) => x + y * y, 0) / a.length);
  if (S.stat === "max") return a.reduce((x, y) => Math.max(x, y), -Infinity);
  const b = Float64Array.from(a).sort();
  const q = S.stat === "p90" ? 0.9 : 0.5;
  const pos = q * (b.length - 1), lo = Math.floor(pos);
  return b[lo] + (b[Math.min(lo + 1, b.length - 1)] - b[lo]) * (pos - lo);
}

// Walk over every point that passes the filters: f(i, j, k, l, v, s)
function each(f) {
  const sats = M.sats.map((s, i) => S.sats.includes(s.id) ? i : -1).filter((i) => i >= 0);
  const runs = M.runs.map((r, k) => S.runs.includes(r.id) ? k : -1).filter((k) => k >= 0);
  const rel = S.rel ? M.runs.findIndex((r) => r.id === S.rel) : -1;
  let leads;
  if (S.x === "lead") leads = [...Array(NL).keys()];
  else if (["lat", "lst", "kp", "f107", "lonlat"].includes(S.x)) {
    leads = []; for (let l = Math.max(0, S.lead - 36); l <= Math.min(NL - 1, S.lead + 36); l++) leads.push(l);
  } else leads = [S.lead];
  for (const i of sats) for (let j = 0; j < NC; j++) {
    if (S.cond !== "all" && condOf[j] !== S.cond) continue;
    for (const l of leads) {
      if (S.man !== "include") {
        const hit = manoeuvreHit(i, j, l);
        if ((S.man === "exclude") === hit) continue;
      }
      for (const k of runs) {
        let v = value(i, j, k, l);
        if (Number.isNaN(v)) continue;
        if (rel >= 0) {
          const r = value(i, j, rel, l);
          if (!(Math.abs(r) > 0)) continue;
          v = v / r;
        }
        f(i, j, k, l, v, cutoffSec[j] + M.leads[l]);
      }
    }
  }
}

// ---------------------------------------------------------------- charts

function yTitle() {
  const what = S.rel ? `${COMPS[S.comp].split(" (")[0]} ÷ that of ${M.runs.find((r) => r.id === S.rel).label}`
    : `${COMPS[S.comp].split(" (")[0]} (km)`;
  return `${STATS[S.stat]} of ${what}`;
}

function draw() {
  if (S.x === "lonlat") return drawMap();
  const bins = new Map();   // key -> Map(bin -> values)
  let xOf, xTitle, xType = "linear", categorical = false;
  const sc = S.rel || S.stat === "count" ? 1 : 1e-3;
  switch (S.x) {
    case "lead": xOf = (i, j, k, l) => M.leads[l] / 3600; xTitle = "hours after the cut-off"; break;
    case "cutoff": xOf = (i, j) => M.cutoffs[j]; xTitle = "cut-off (prediction made at 00:00 UTC)"; xType = "date"; break;
    case "valid": xOf = (i, j, k, l, s) => new Date(Date.parse(M.track_start) + s * 1000).toISOString().slice(0, 13) + ":00";
      xTitle = "time the prediction is for"; xType = "date"; break;
    case "lat": xOf = (i, j, k, l, s) => { const t = trackAt(i, s); return t ? Math.floor(t[0] / 10) * 10 + 5 : null; };
      xTitle = "latitude (°), 10° bins"; break;
    case "lst": xOf = (i, j, k, l, s) => { const t = trackAt(i, s); return t ? Math.floor(t[3]) + 0.5 : null; };
      xTitle = "local solar time under the satellite (h)"; break;
    case "kp": xOf = (i, j, k, l, s) => Math.round(kpAt(s)); xTitle = "Kp at the time"; break;
    case "f107": xOf = (i, j, k, l, s) => Math.floor(f107At(s) / 10) * 10 + 5; xTitle = "F10.7 on the day (sfu)"; break;
    case "sat": xOf = (i) => M.sats[i].id; xTitle = ""; categorical = true; break;
  }
  each((i, j, k, l, v, s) => {
    const x = xOf(i, j, k, l, s);
    if (x === null || x === undefined || Number.isNaN(x)) return;
    const key = seriesKey(i, k);
    if (!bins.has(key)) bins.set(key, new Map());
    const m = bins.get(key);
    if (!m.has(x)) m.set(x, []);
    m.get(x).push(S.comp === "alongs" || S.rel ? v : v);
  });
  const traces = [];
  let n = 0;
  for (const [key, m] of bins) {
    const xs = [...m.keys()].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
    const ys = xs.map((x) => statistic(m.get(x)) * (S.stat === "count" ? 1 : sc));
    const counts = xs.map((x) => m.get(x).length);
    traces.push({
      x: xs, y: ys, name: seriesName(key), customdata: counts,
      type: categorical ? "bar" : "scatter", mode: S.x === "lead" ? "lines" : "lines+markers",
      marker: { color: seriesColour(key, n), size: S.x === "lead" ? 3 : 6 },
      line: { color: seriesColour(key, n), width: 2, dash: M.runs.find((r) => r.id === key)?.weather === "forecast" ? "dot" : "solid" },
      hovertemplate: `%{y:.3~g}<br>%{x}<br>from %{customdata} points<extra>${seriesName(key)}</extra>`,
    });
    n++;
  }
  const shapes = [];
  if (S.x === "cutoff" || S.x === "valid") shapes.push(...stormShapes());
  if (S.rel) shapes.push({ type: "line", xref: "paper", x0: 0, x1: 1, y0: 1, y1: 1, line: { color: "#888", dash: "dash", width: 1 } });
  if (S.comp === "alongs") shapes.push({ type: "line", xref: "paper", x0: 0, x1: 1, y0: 0, y1: 0, line: { color: "#888", width: 1 } });
  // A frozen y axis keeps its range, as long as the kind of scale is the same.
  const yType = S.scale === "log" && S.comp !== "alongs" ? "log" : "linear";
  const frozen = S.yfix && S.yfix.type === yType ? S.yfix.range : null;
  $("yfixnote").textContent = !S.yfix ? "" : frozen ? `at ${rangeText(S.yfix)}` :
    `at ${rangeText(S.yfix)} on a ${S.yfix.type} scale; not used on a ${yType} scale`;
  const layout = {
    // the same margins as the space-weather chart, so that dates line up
    margin: { l: 70, r: 50, t: 20, b: 50 }, hovermode: "closest",
    xaxis: { title: xTitle, type: categorical ? "category" : xType,
      ...(xType === "date" ? { range: dateRange.slice() } : {}),
      ...(S.x === "lead" ? { tickvals: [0, 24, 48, 72, 96, 120, 144, 168], ticktext: ["0", "1 d", "2 d", "3 d", "4 d", "5 d", "6 d", "7 d"] } : {}) },
    yaxis: { title: yTitle(), type: yType, exponentformat: "none", ...(frozen ? { range: frozen.slice(), autorange: false } : {}) },
    legend: { orientation: "h", y: -0.18 }, shapes, barmode: "group",
    paper_bgcolor: "rgba(0,0,0,0)", plot_bgcolor: "#fff",
  };
  Plotly.react("chart", traces, layout, { responsive: true, displaylogo: false });
  linkDates();
  $("charthint").textContent = traces.length ? hintFor() : "No data for this choice (are any predictions and satellites selected?).";
}

function hintFor() {
  const parts = [];
  if (S.x !== "lead") parts.push(`Lead time ${$("leadout").textContent}.`);
  if (S.cond !== "all") parts.push(`Only ${S.cond} periods (${CONDHELP})`);
  if (S.man === "exclude") parts.push("Points after a manoeuvre are left out.");
  if (S.runs.includes("measured") && S.sats.some((s) => s !== "GRACEFO-1")) parts.push("Measured density exists for GRACE-FO only.");
  return parts.join(" ");
}

function stormShapes() {
  // shade days with Kp >= 6 at any time
  const sw = M.spaceweather, out = [];
  sw.days.forEach((d, n) => {
    const m = Math.max(...sw.kp[n]);
    if (m >= 6) out.push({ type: "rect", xref: "x", yref: "paper", x0: d, x1: new Date(Date.parse(d) + DAY * 1000).toISOString().slice(0, 10),
      y0: 0, y1: 1, fillcolor: m >= 8 ? "rgba(209,41,61,0.16)" : "rgba(242,165,107,0.18)", line: { width: 0 }, layer: "below" });
  });
  return out;
}

// Median (or other statistic) per 10° x 5° box, for one method and the
// current lead time: a 36 x 36 array (rows = latitude), null where empty.
function mapGrid(k0) {
  const grid = new Map();
  each((i, j, k, l, v, s) => {
    if (k !== k0) return;
    const t = trackAt(i, s); if (!t) return;
    const key = `${Math.floor(t[1] / 10)},${Math.floor(t[0] / 5)}`;
    if (!grid.has(key)) grid.set(key, []);
    grid.get(key).push(v);
  });
  const sc = S.rel || S.stat === "count" ? 1 : 1e-3;
  const z = [];
  for (let a = -18; a < 18; a++) {
    const row = [];
    for (let b = -18; b < 18; b++) {
      const v = grid.get(`${b},${a}`);
      row.push(v ? statistic(v) * sc : null);
    }
    z.push(row);
  }
  return z;
}

// The range over every lead time (in 12-hour steps) and every chosen
// method, so that maps can be compared when the lead or method changes.
const rangeCache = new Map();
function fixedRange(useLog) {
  const key = JSON.stringify([S.stat, S.comp, S.rel, S.sats, S.runs, S.cond, S.man, useLog]);
  if (rangeCache.has(key)) return rangeCache.get(key);
  const keep = S.lead;
  let lo = Infinity, hi = -Infinity;
  for (const id of S.runs) {
    const k = M.runs.findIndex((r) => r.id === id);
    for (let l = 0; l < NL; l += 36) {
      S.lead = l;
      for (const row of mapGrid(k)) for (const v of row) {
        if (v === null || !(useLog ? v > 0 : Number.isFinite(v))) continue;
        const w = useLog ? Math.log10(v) : v;
        lo = Math.min(lo, w); hi = Math.max(hi, w);
      }
    }
  }
  S.lead = keep;
  const r = Number.isFinite(lo) ? [useLog ? lo : Math.min(0, lo), hi] : null;
  rangeCache.set(key, r);
  return r;
}

function drawMap() {
  const k0 = M.runs.findIndex((r) => r.id === (S.runs.includes(S.maprun) ? S.maprun : S.runs[0]));
  if (k0 < 0) {
    Plotly.react("chart", [], { title: { text: "Choose a prediction method" } });
    return;
  }
  const useLog = S.scale === "log" && S.comp !== "alongs";
  const raw = mapGrid(k0);
  const z = raw.map((row) => row.map((v) => v === null ? null : useLog ? (v > 0 ? Math.log10(v) : null) : v));
  const xs = [], ys = [];
  for (let b = -18; b < 18; b++) xs.push(b * 10 + 5);
  for (let a = -18; a < 18; a++) ys.push(a * 5 + 2.5);
  const unit = S.rel ? "ratio" : S.stat === "count" ? "points" : "km";
  const fixed = S.mapfix === "fixed" ? fixedRange(useLog) : null;
  const colorbar = { title: { text: unit, side: "right" } };
  if (useLog) {
    // label a log colour scale in plain numbers
    const vals = z.flat().filter((v) => v !== null);
    const lo = Math.floor(fixed ? fixed[0] : Math.min(...vals)), hi = Math.ceil(fixed ? fixed[1] : Math.max(...vals));
    const tv = [], tt = [];
    for (let e = lo; e <= hi; e++) for (const m of [1, 2, 5]) {
      const t = e + Math.log10(m); tv.push(t); tt.push(String(+(m * 10 ** e).toPrecision(2)));
    }
    colorbar.tickvals = tv; colorbar.ticktext = tt;
  }
  Plotly.react("chart", [{ type: "heatmap", x: xs, y: ys, z, customdata: raw, opacity: 0.85,
    colorscale: "YlOrRd", reversescale: true, colorbar,
    ...(fixed ? { zmin: fixed[0], zmax: fixed[1], zauto: false } : { zauto: true }),
    hovertemplate: `lon %{x}°, lat %{y}°<br>%{customdata:.3~g} ${unit}<extra></extra>` }], {
    margin: { l: 50, r: 20, t: 30, b: 40 },
    title: { text: `${yTitle()} — ${M.runs[k0].label}`, font: { size: 13 } },
    xaxis: { range: [-180, 180], title: "longitude", dtick: 60 },
    yaxis: { range: [-90, 90], title: "latitude", dtick: 30, scaleanchor: "x" },
    images: [{ source: "earth.jpg", xref: "x", yref: "y", x: -180, y: 90, sizex: 360, sizey: 180, sizing: "stretch", layer: "below", opacity: 0.35 }],
    paper_bgcolor: "rgba(0,0,0,0)",
  }, { responsive: true, displaylogo: false });
  $("mapfixnote").textContent = fixed
    ? `Colours fixed to ${fmtRange(fixed, useLog)} ${unit}: compare maps as you move the lead time or switch the method shown.`
    : "Each map uses its own range, so colours are not comparable between maps.";
  $("charthint").textContent = `The map shows one method at a time (Map shows); all chosen methods count towards the fixed colour range. ${hintFor()}`;
}

function fmtRange(r, useLog) {
  const f = (v) => +(useLog ? 10 ** v : v).toPrecision(2);
  return `${f(r[0])} to ${f(r[1])}`;
}

// Dates: the chart above and the space-weather chart show the same days, at
// the same place across the page, and zooming one zooms the other.
let dateRange = null, linking = false, linked = false;
function fullDateRange() {
  const d = M.spaceweather.days, last = new Date(Date.parse(d[d.length - 1]) + DAY * 1000);
  return [d[0], last.toISOString().slice(0, 10)];
}
function onRelayout(from, to) {
  return (e) => {
    if (linking || !e) return;
    let r = null;
    if (e["xaxis.range[0]"] !== undefined) r = [e["xaxis.range[0]"], e["xaxis.range[1]"]];
    else if (Array.isArray(e["xaxis.range"])) r = e["xaxis.range"];
    else if (e["xaxis.autorange"]) r = fullDateRange();
    if (!r) return;
    dateRange = r.slice();
    if (to === "chart" && !["cutoff", "valid"].includes(S.x)) return;
    linking = true;
    Plotly.relayout(to, { "xaxis.range": r.slice(), "xaxis.autorange": false }).finally(() => { linking = false; });
  };
}
function linkDates() {
  if (linked || !$("chart").on || !$("sw").on) return;
  $("chart").on("plotly_relayout", (e) => { if (["cutoff", "valid"].includes(S.x)) onRelayout("chart", "sw")(e); });
  $("sw").on("plotly_relayout", onRelayout("sw", "chart"));
  linked = true;
}
function rangeText(f) {
  const v = f.type === "log" ? f.range.map((x) => 10 ** x) : f.range;
  return v.map((x) => Number(x.toPrecision(2))).join(" to ");
}
function freezeY(on) {
  const ax = $("chart")._fullLayout?.yaxis;
  S.yfix = on && ax ? { type: ax.type, range: ax.range.slice() } : null;
  changed(true);
}

function drawSpaceWeather() {
  if (!dateRange) dateRange = fullDateRange();
  const sw = M.spaceweather, xs = [], kp = [], col = [];
  sw.days.forEach((d, n) => sw.kp[n].forEach((v, h) => {
    xs.push(`${d} ${String(h * 3 + 1).padStart(2, "0")}:30`); kp.push(v);
    col.push(v >= 8 ? "#d1293d" : v >= 6 ? "#f2a56b" : v >= 4 ? "#e6cf6a" : "#9ab7e0");
  }));
  Plotly.react("sw", [
    { x: xs, y: kp, type: "bar", marker: { color: col }, name: "Kp", hovertemplate: "Kp %{y}<extra>%{x}</extra>" },
    { x: sw.days.map((d) => d + " 12:00"), y: sw.f107, yaxis: "y2", mode: "lines", name: "F10.7",
      line: { color: "#555", width: 1.5 }, hovertemplate: "F10.7 %{y}<extra>%{x}</extra>" },
  ], {
    margin: { l: 70, r: 50, t: 10, b: 30 }, bargap: 0, showlegend: false,
    xaxis: { type: "date", range: dateRange.slice() }, yaxis: { title: "Kp", range: [0, 9] },
    yaxis2: { title: "F10.7", overlaying: "y", side: "right", showgrid: false },
    paper_bgcolor: "rgba(0,0,0,0)", plot_bgcolor: "#fff",
  }, { responsive: true, displaylogo: false });
  $("sw").on("plotly_click", (e) => {
    const d = String(e.points[0].x).slice(0, 10);
    let j = M.cutoffs.findIndex((c) => c >= d);
    if (j < 0) j = NC - 1;
    showDetail(j);
  });
}

function showDetail(j, satId) {
  const c = M.cutoffs[j];
  const i = satId ? M.sats.findIndex((s) => s.id === satId) : M.sats.findIndex((s) => S.sats.includes(s.id));
  const box = $("detail");
  const f = M.forecasts[c];
  let html = `<h2>Predictions made ${c} 00:00 UTC for <select id="dsat">${M.sats.map((s) =>
    `<option value="${s.id}" ${s.id === M.sats[i].id ? "selected" : ""}>${s.label}</option>`).join("")}</select></h2>`;
  if (f) {
    const days = Object.keys(f.f107).sort();
    const act = (d) => { const n = M.spaceweather.days.indexOf(d); return n < 0 ? ["–", "–"] :
      [M.spaceweather.f107[n], Math.round(M.spaceweather.ap[n].reduce((a, b) => a + b, 0) / 8)]; };
    html += `<p class="hint">Forecast issued ${f.issued.replace("T", " ")} UTC, the last before the cut-off. After its three days, the last day's values were kept.</p>
      <table><tr><th>day</th><th>F10.7 forecast</th><th>F10.7 measured</th><th>Ap forecast</th><th>Ap measured</th></tr>
      ${days.map((d) => `<tr><td>${d}</td><td>${f.f107[d]}</td><td>${act(d)[0]}</td><td>${f.ap[d]}</td><td>${act(d)[1]}</td></tr>`).join("")}</table>`;
  }
  html += `<div id="dchart" class="chart"></div>
    <table><tr><th>method</th><th>fitted drag coefficient</th><th>fit residual (m)</th><th>error after 1 d (km)</th><th>after 3 d</th><th>after 7 d</th></tr>
    ${M.runs.map((r, k) => {
      const e = (l) => { const v = Math.hypot(...[0, 1, 2].map((q) => E[(((i * NC + j) * NR + k) * NL + l) * 3 + q])); return Number.isNaN(v) ? "–" : (v / 1000).toFixed(2); };
      const cd = M.cd[i][j][k], rms = M.fit_rms[i][j][k];
      return `<tr><td>${r.label}</td><td>${cd ?? "–"}</td><td>${rms ?? "–"}</td><td>${e(72)}</td><td>${e(216)}</td><td>${e(504)}</td></tr>`;
    }).join("")}</table>`;
  box.innerHTML = html;
  $("dsat").onchange = () => showDetail(j, $("dsat").value);
  const traces = M.runs.map((r, k) => {
    const y = [];
    for (let l = 0; l < NL; l++) {
      const p = (((i * NC + j) * NR + k) * NL + l) * 3;
      y.push(Number.isNaN(E[p]) ? null : Math.hypot(E[p], E[p + 1], E[p + 2]) / 1000);
    }
    return { x: M.leads.map((s) => s / 3600), y, name: r.label, mode: "lines",
      line: { color: RUN_COLOURS[r.id], dash: r.weather === "forecast" ? "dot" : "solid" } };
  }).filter((t) => t.y.some((v) => v !== null));
  const man = (M.manoeuvres[M.sats[i].id] || []).filter(([t]) => t >= cutoffSec[j] - DAY && t <= cutoffSec[j] + 7 * DAY)
    .map(([t]) => ({ type: "line", x0: (t - cutoffSec[j]) / 3600, x1: (t - cutoffSec[j]) / 3600, yref: "paper", y0: 0, y1: 1, line: { color: "#a03bb5", dash: "dash" } }));
  Plotly.react("dchart", traces, {
    margin: { l: 70, r: 20, t: 10, b: 50 },
    xaxis: { title: "hours after the cut-off", tickvals: [0, 24, 48, 72, 96, 120, 144, 168], ticktext: ["0", "1 d", "2 d", "3 d", "4 d", "5 d", "6 d", "7 d"] },
    yaxis: { title: "total error (km)", type: "log", exponentformat: "none" }, shapes: man,
    legend: { orientation: "h", y: -0.25 }, paper_bgcolor: "rgba(0,0,0,0)", plot_bgcolor: "#fff",
  }, { responsive: true, displaylogo: false });
  box.scrollIntoView({ behavior: "smooth", block: "start" });
}

load();
