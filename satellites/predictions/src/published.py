"""How good are the public orbits? Takes, for every case in cases/, the newest
element set that Space-Track had published before the cut-off, predicts with
SGP4 as its users do, and compares with the precise orbit.

    python src/published.py

Writes out/published/DAY-SAT.txt in the format of hs/app/Evaluate.hs, with the
method "published" and a first line: age METHOD hours-since-epoch.
"""
import sys, os, glob, json
sys.path.insert(0, os.path.dirname(__file__))
from oe import *  # noqa: F401,F403

os.makedirs("/work/out/published", exist_ok=True)
teme = FramesFactory.getTEME()
sets = {}
for f in glob.glob(f"{DATA}/spacetrack/*.json"):
    r = json.load(open(f))
    sets[os.path.basename(f)[:-5]] = sorted(r, key=lambda x: x["EPOCH"])
n = 0
for p in sorted(glob.glob("/work/cases/*/*/truth.txt")):
    day, sat = p.split("/")[-3:-1]
    cut = dt.datetime.fromisoformat(day)
    known = [r for r in sets[sat] if dt.datetime.fromisoformat(r["CREATION_DATE"]) <= cut and dt.datetime.fromisoformat(r["EPOCH"]) <= cut]
    if not known:
        print(day, sat, "no element set"); continue
    e = known[-1]
    age = (cut - dt.datetime.fromisoformat(e["EPOCH"])).total_seconds() / 3600
    prop = TLEPropagator.selectExtrapolator(TLE(e["TLE_LINE1"], e["TLE_LINE2"]))
    x = np.loadtxt(p)
    x = x[(x[:, 0] >= 0) & (np.round(x[:, 0]) % 1200 == 0)]
    x = x[np.isfinite(x[:, 1])]
    day0 = dt.date.fromisoformat(day)
    pred = []
    for s in x[:, 0]:
        q = prop.getPVCoordinates(date_of(day0, s), GCRF).getPosition()
        pred.append([q.getX(), q.getY(), q.getZ()])
    err = rtn_error(np.array(pred), x[:, 1:7])
    with open(f"/work/out/published/{day}-{sat}.txt", "w") as f:
        f.write(f"age published {age:.2f}\n")
        f.writelines(f"published {s/3600:.3f} {a:.1f} {b:.1f} {c:.1f}\n" for s, (a, b, c) in zip(x[:, 0], err))
    n += 1
print(n, "cases")
