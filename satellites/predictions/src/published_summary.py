"""Median errors of the public orbits next to our own predictions, on the same
cases. Cases with a manoeuvre are left out (out/history_manoeuvres.json)."""
import glob, json, os, statistics as st
man = json.load(open("out/history_manoeuvres.json"))
def read(p):
    out = {}
    for l in open(p):
        q = l.split()
        if q[0] not in ("fit", "age"):
            out.setdefault(q[0], {})[round(float(q[1]), 2)] = sum(float(v) ** 2 for v in q[2:]) ** .5 / 1000
    return out
ages = []
for name, a, b, where in (("2022-2023", "2022", "2024", "hs"), ("2024", "2024", "2025", "hs"), ("2025 (with forecasts)", "2025", "2026", "hs"), ("spring 2024, the graphs", "2024-04", "2024-07", "hs-spring")):
    rows = []
    for p in glob.glob(f"out/{where}/*.txt"):
        k = os.path.basename(p)[:-4]
        if not (a <= k[:10] < b) or man.get(k) or k[11:] not in ("GRACEFO-1", "Swarm-1", "Swarm-2") or not os.path.exists(f"out/published/{k}.txt"):
            continue
        if where == "hs" and k[:10] == "2024-05-10":
            continue
        e = read(p); e.update(read(f"out/published/{k}.txt"))
        ages.append(float(open(f"out/published/{k}.txt").readline().split()[2]))
        if "simple_fc" in e: rows.append(e)
    print(f"\n{name}: {len(rows)} cases; median total error (km) at 0, 1, 3, 7 days")
    for m in ("published", "msis_fc", "jb_fc", "simple_fc", "nodrag"):
        v = [[e[m].get(h) for h in (0., 24., 72., 168.)] for e in rows if m in e]
        if v:
            wins = sum(e["published"][72.] < e[m][72.] for e in rows if m in e and 72. in e["published"] and 72. in e[m])
            print(f"  {m:10s}", *(f"{st.median([x[i] for x in v if x[i] is not None]):8.2f}" for i in range(4)), f"   published better after 3 d: {wins} of {len(v)}")
print("\nage of the element set at the cut-off (h): median %.1f, largest %.1f" % (st.median(ages), max(ages)))
