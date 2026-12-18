"""Median errors of the Haskell predictions (out/hs), by period and method.

    python src/summary_history.py

Cases with a manoeuvre in the eight days are left out. Writes
out/history.json, and prints tables. Periods: 2022-2023 for choosing between
models (validation), 2025-2026 for the final judgement (test).
"""
import sys, os, datetime as dt, glob, json, collections, warnings
sys.path.insert(0, os.path.dirname(__file__))
from oe import *  # noqa: F401,F403
import manoeuvres as MAN

warnings.filterwarnings("ignore")
header, rows = swx.read_actual(f"{DATA}/sw/SW-All.csv")
col = {h: i for i, h in enumerate(header)}
kpmax = {r[0]: max(float(r[col[f"KP{i}"]] or 0) for i in range(1, 9)) / 10 for r in rows if r[col["KP1"]]}
cache = "/work/out/history_manoeuvres.json"
man = json.load(open(cache)) if os.path.exists(cache) else {}
errors = collections.defaultdict(dict)  # (day, sat) -> method -> {hours: km}
fits = {}
for p in sorted(glob.glob("/work/out/hs/*.txt")):
    name = os.path.basename(p)[:-4]
    day, sat = name[:10], name[11:]
    if dt.date.fromisoformat(day) == dt.date(2024, 5, 10):
        continue  # the trial case
    if name not in man:
        d = dt.date.fromisoformat(day)
        d0 = d - dt.timedelta(days=1)
        sec, x = load_truth(sat, d0, d + dt.timedelta(days=8))
        def stormy(t):
            return any(kpmax.get((dt.datetime.combine(d0, dt.time()) + dt.timedelta(seconds=t + k)).date().isoformat(), 0) >= 6
                       for k in (-86400, 0, 86400))
        found, _ = MAN.find(sec, x, MU, stormy=stormy)
        man[name] = [[round(t / 3600, 1), round(s)] for t, s in found if t < 8 * 86400]
        json.dump(man, open(cache, "w"))
    for l in open(p):
        q = l.split()
        if q[0] == "fit":
            fits[name, q[1]] = (float(q[2]), float(q[3]))
        elif float(q[1]) % 4 == 0:
            errors[day, sat].setdefault(q[0], {})[float(q[1])] = sum(float(v) ** 2 for v in q[2:]) ** 0.5 / 1000

moved = [n for n, m in man.items() if m and n[:10] + " " + n[11:] in {f"{d} {s}" for d, s in errors}]
print(len(errors), "cases;", len(moved), "left out for manoeuvres:", *moved)
METHODS = ["msis_act", "msis3h_act", "dtm_act", "jb_act", "simple_act", "msis_fc", "dtm_fc", "jb_fc", "simple_fc", "measured", "nodrag"]
out = {}
for period, a, b in (("validation 2022-2023", "2022", "2024"), ("2024", "2024", "2025"), ("test 2025 - July 2026", "2025", "2027")):
    for which, sats in (("all three satellites", None), ("GRACE-FO", "GRACEFO-1")):
        use = [(k, e) for k, e in errors.items() if a <= k[0] < b and f"{k[0]}-{k[1]}" not in moved and (sats is None or k[1] == sats)]
        if not use:
            continue
        print(f"\n{period}, {which}: median total error (km) after 1, 3 and 7 days, and number of predictions")
        for m in METHODS:
            if m == "measured" and sats is None:
                continue
            # only cases where all methods of the same kind exist
            res = [[e[m].get(float(h), np.nan) for h in (24, 72, 168)] for _, e in use if m in e]
            if not res:
                continue
            med = np.nanmedian(np.array(res), 0)
            # share of cases where it beats Orekit's default, NRLMSISE-00, after 3 days
            ref = "msis_fc" if m.endswith("_fc") else "msis_act"
            wins = [e[m].get(72.0, np.nan) < e[ref].get(72.0, np.nan) for _, e in use if m in e and ref in e]
            out[f"{period}|{which}|{m}"] = [round(float(v), 3) for v in med] + [len(res)]
            print(f"  {m:11s} {med[0]:7.2f} {med[1]:7.2f} {med[2]:7.2f}  n={len(res):3d}  better than NRLMSISE-00 in {100*np.mean(wins):3.0f} %")
json.dump(out, open("/work/out/history.json", "w"), indent=1)
