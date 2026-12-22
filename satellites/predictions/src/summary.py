"""Print summary tables from web/data."""
import json, numpy as np
m = json.load(open('/work/web/data/meta.json'))
E = np.fromfile('/work/web/data/errors.bin', np.float32).reshape(len(m['sats']), len(m['cutoffs']), len(m['runs']), len(m['leads']), 3)
runs = [r['id'] for r in m['runs']]; sats = [s['id'] for s in m['sats']]
tot = np.linalg.norm(E, axis=-1); al = E[..., 1]
# conditions per cutoff: max Kp over first 3 days
sw = m['spaceweather']; days = sw['days']
def cond(c):
    i = days.index(c); k = max(max(x) for x in sw['kp'][i:i+3])
    return 'storm' if k >= 6 else 'active' if k >= 4 else 'quiet'
cc = np.array([cond(c) for c in m['cutoffs']])
L = {'1d': 72, '3d': 216, '7d': 504}
def med(a): return np.nanmedian(a) / 1000
print("== median total error (km), all satellites")
for k, r in enumerate(runs):
    print(f"{r:9s}", " ".join(f"{med(tot[:, :, k, l]):7.2f}" for l in L.values()),
          " | 3d quiet/active/storm:", " ".join(f"{med(tot[:, cc == c, k, 216]):6.2f}" for c in ('quiet', 'active', 'storm')))
print("counts quiet/active/storm cutoffs:", [(c, int((cc == c).sum())) for c in ('quiet', 'active', 'storm')])
print("== median total error at 3 d per satellite (km)")
print(" " * 12 + " ".join(f"{r:>8s}" for r in runs))
for i, s in enumerate(sats):
    print(f"{s:12s}" + " ".join(f"{med(tot[i, :, k, 216]):8.2f}" for k in range(len(runs))))
print("== fraction of predictions where forecast weather beat actual weather (3 d, total)")
for a, b in (('msis_fc', 'msis_act'), ('dtm_fc', 'dtm_act'), ('jb_fc', 'jb_act')):
    x, y = tot[:, :, runs.index(a), 216], tot[:, :, runs.index(b), 216]
    ok = np.isfinite(x) & np.isfinite(y)
    print(a, b, round(float((x[ok] < y[ok]).mean()), 2), "storm:", round(float((x[:, cc == 'storm'][ok[:, cc == 'storm']] < y[:, cc == 'storm'][ok[:, cc == 'storm']]).mean()), 2))
print("== GRACE-FO 3 d median along-track by condition")
g = sats.index('GRACEFO-1')
for k, r in enumerate(runs):
    print(f"{r:9s}", " ".join(f"{np.nanmedian(np.abs(al[g, cc == c, k, 216]))/1000:7.2f}" for c in ('quiet', 'active', 'storm')))
print("== signed along-track median at 3 d (km), storm cut-offs, low satellites")
low = [sats.index(s) for s in ('GRACEFO-1', 'Swarm-1', 'Swarm-2')]
for k, r in enumerate(runs):
    print(f"{r:9s} storm {np.nanmedian(al[low][:, cc == 'storm', k, 216])/1000:7.2f}  quiet {np.nanmedian(al[low][:, cc == 'quiet', k, 216])/1000:7.2f}")
print("fitted Cd spread (msis_act) per sat:", {s: (round(float(np.nanmedian([c[runs.index('msis_act')] for c in m['cd'][i] if c[runs.index('msis_act')] is not None])), 2)) for i, s in enumerate(sats)})
print("manoeuvres:", {s: len(v) for s, v in m['manoeuvres'].items()})
