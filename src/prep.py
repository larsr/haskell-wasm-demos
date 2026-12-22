"""Collect the job results into compact files for the web page.

web/data/meta.json   satellites, runs, cut-offs, lead times, space weather,
                     fitted drag coefficients, manoeuvres
web/data/errors.bin.gz  packed float16 [sat][cutoff][run][lead][radial, along, cross] (m)
web/data/track.bin   float32 [sat][time][lat, lon, alt km, local solar time h]
                     every 20 minutes from the first cut-off
"""
import datetime as dt, glob, gzip, json, os, sys
import numpy as np
from oe import *
import jobs as J
import manoeuvres as MAN

OUT = "/work/out"
WEB = "/work/web/data"
os.makedirs(WEB, exist_ok=True)

RUNS = [
    ("msis_fc", "NRLMSISE-00, forecast weather", "NRLMSISE-00", "forecast"),
    ("msis_act", "NRLMSISE-00, actual weather", "NRLMSISE-00", "actual"),
    ("dtm_fc", "DTM2000, forecast weather", "DTM2000", "forecast"),
    ("dtm_act", "DTM2000, actual weather", "DTM2000", "actual"),
    ("jb_fc", "JB2008, forecast weather", "JB2008", "forecast"),
    ("jb_act", "JB2008, actual weather", "JB2008", "actual"),
    ("measured", "Measured density (GRACE-FO only)", "measured", "measured"),
    ("msis3h_act", "NRLMSISE-00 with 3-hourly ap, actual weather", "NRLMSISE-00, 3-hourly ap", "actual"),
    ("simple_fc", "Our own model, forecast weather", "our own", "forecast"),
    ("simple_act", "Our own model, actual weather", "our own", "actual"),
    ("nodrag", "No drag at all", "none", "none"),
    ("sgp4", "SGP4 fitted to the same day", "SGP4", "none"),
    ("published", "Published orbit elements, with SGP4", "SGP4, published elements", "published"),
]
SAT_INFO = {
    "GRACEFO-1": "GRACE-FO 1, about 490 km, with accelerometer",
    "Swarm-1": "Swarm A, about 480 km",
    "Swarm-2": "Swarm B, about 515 km",
    "Sentinel-1A": "Sentinel-1A, about 700 km, keeps a strict ground track",
    "Sentinel-6A": "Sentinel-6A, about 1,350 km",
}
LEAD_STEP = 1200                      # 20 min
LEADS = np.arange(0, 7 * 86400 + 1, LEAD_STEP)
KEEP = (LEADS // 600).astype(int)     # index into the 10-min arrays

cutoffs = J.CUTOFFS
sats = J.SATS
first, last = cutoffs[0], cutoffs[-1] + dt.timedelta(days=7)

E = np.full((len(sats), len(cutoffs), len(RUNS), len(LEADS), 3), np.nan, np.float32)
cd = np.full((len(sats), len(cutoffs), len(RUNS)), np.nan)
rms = np.full((len(sats), len(cutoffs), len(RUNS)), np.nan)
forecasts = {}
done = 0
for i, sat in enumerate(sats):
    for j, day in enumerate(cutoffs):
        p = f"{OUT}/{sat}/{day.isoformat()}"
        if not os.path.exists(p + ".npz"):
            continue
        done += 1
        z = np.load(p + ".npz")
        m = json.load(open(p + ".json"))
        forecasts[day.isoformat()] = m["forecast"]
        for k, (r, *_) in enumerate(RUNS):
            if r in z.files:
                E[i, j, k] = z[r][KEEP]
            info = m["runs"].get(r, {})
            if info.get("cd") is not None:
                cd[i, j, k] = info["cd"]
            if info.get("fit_rms") is not None:
                rms[i, j, k] = info["fit_rms"]
        # the methods computed by the Haskell library (src/spring_models.sh)
        # and the public element sets from Space-Track (src/published.py)
        for p in (f"{OUT}/hs-spring/{day.isoformat()}-{sat}.txt", f"{OUT}/published/{day.isoformat()}-{sat}.txt"):
            if not os.path.exists(p):
                continue
            index = {r: k for k, (r, *_) in enumerate(RUNS)}
            for line in open(p):
                q = line.split()
                if q[0] == "age":
                    continue
                if q[0] == "fit":
                    cd[i, j, index[q[1]]], rms[i, j, index[q[1]]] = float(q[2]), float(q[3])
                else:
                    E[i, j, index[q[0]], round(float(q[1]) * 3600 / LEAD_STEP)] = [float(v) for v in q[2:]]
print("jobs done:", done, file=sys.stderr)
# As 16-bit floats (in units of 16 m; exact to 1 in 2000), first the low bytes
# and then the high ones, which compresses better. app.js undoes this.
half = np.frombuffer((E / 16).astype("<f2").tobytes(), np.uint8).reshape(-1, 2).T.tobytes()
with open(f"{WEB}/errors.bin.gz", "wb") as f:
    f.write(gzip.compress(half, 9, mtime=0))

# ---- ground track and manoeuvres from the precise orbits
_h, _rows = swx.read_actual(f"{DATA}/sw/SW-All.csv")
_c = {h: i for i, h in enumerate(_h)}
_kp = {}
for r in _rows:
    d = dt.date.fromisoformat(r[0])
    if first - dt.timedelta(days=3) <= d <= last + dt.timedelta(days=3):
        _kp[d] = max(int(r[_c[f"KP{i}"]]) for i in range(1, 9)) / 10


def stormy(s):
    """Kp of 6 or more within a day of s (seconds from the first cut-off)."""
    d = first + dt.timedelta(seconds=float(s))
    return any(_kp.get(d + dt.timedelta(days=k), 0) >= 6 for k in (-1, 0, 1))


track = np.full((len(sats), int((last - first).days * 86400 / LEAD_STEP) + 1, 4), np.nan, np.float32)
manoeuvres = {}
tsec = np.arange(track.shape[1]) * LEAD_STEP
for i, sat in enumerate(sats):
    truth = load_truth(sat, first, last)
    x = truth_at(truth, tsec)
    for n, s in enumerate(tsec):
        if not np.isfinite(x[n, 0]):
            continue
        d = date_of(first, s)
        pi = GCRF.getTransformTo(ITRF, d).transformPosition(Vector3D(*x[n, :3]))
        g = EARTH.transform(pi, ITRF, d)
        lat, lon = np.degrees(g.getLatitude()), np.degrees(g.getLongitude())
        lst = (s / 3600.0 + lon / 15.0) % 24.0
        track[i, n] = (lat, lon, g.getAltitude() / 1000.0, lst)
    # manoeuvres: steps in the revolution-mean semi-major axis
    flags, _ = MAN.find(*truth, MU, stormy=stormy)
    manoeuvres[sat] = [[t, round(d, 1)] for t, d in flags]
    print(sat, "manoeuvres:", len(flags), file=sys.stderr)
track.tofile(f"{WEB}/track.bin")

# ---- space weather, actual (3-hourly Kp/ap, daily F10.7)
header, rows = swx.read_actual(f"{DATA}/sw/SW-All.csv")
col = {h: i for i, h in enumerate(header)}
sw = {"days": [], "kp": [], "ap": [], "f107": []}
for r in rows:
    d = dt.date.fromisoformat(r[0])
    if first - dt.timedelta(days=1) <= d <= last:
        sw["days"].append(r[0])
        sw["kp"].append([int(r[col[f"KP{i}"]]) / 10 for i in range(1, 9)])
        sw["ap"].append([int(r[col[f"AP{i}"]]) for i in range(1, 9)])
        sw["f107"].append(float(r[col["F10.7_OBS"]]))

meta = {
    "sats": [{"id": s, "label": SAT_INFO[s]} for s in sats],
    "runs": [{"id": r, "label": l, "model": m, "weather": w} for r, l, m, w in RUNS],
    "cutoffs": [d.isoformat() for d in cutoffs],
    "leads": LEADS.tolist(),
    "track_start": first.isoformat(), "track_step": LEAD_STEP,
    "track_len": int(track.shape[1]),
    "cd": np.where(np.isnan(cd), None, np.round(cd, 4)).tolist(),
    "fit_rms": np.where(np.isnan(rms), None, np.round(rms, 2)).tolist(),
    "forecasts": forecasts,
    "spaceweather": sw,
    "manoeuvres": manoeuvres,
    "jobs_done": done,
    "generated": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d %H:%M UTC"),
}
json.dump(meta, open(f"{WEB}/meta.json", "w"), separators=(",", ":"))
print("wrote", WEB, file=sys.stderr)
