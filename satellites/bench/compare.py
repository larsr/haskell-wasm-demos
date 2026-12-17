"""Compares two DUMP outputs: python3 compare.py A.txt B.txt -> stats on position differences."""
import sys
def load(f):
    d = {}
    for l in open(f):
        p = l.split()
        if not p: continue
        key = str(int(float(p[0])))
        d.setdefault(key, []).append(None if p[1] == 'err' else [float(x) for x in p[2:5]])
    return d
a, b = load(sys.argv[1]), load(sys.argv[2])
diffs, errmis, both_err = [], [], 0
for k, la in a.items():
    for u, v in zip(la, b.get(k, [])):
        if u is None and v is None: both_err += 1
        elif (u is None) != (v is None): errmis.append(k)
        else: diffs.append((max(abs(x - y) for x, y in zip(u, v)), k))
diffs.sort()
n = len(diffs)
q = lambda f: diffs[min(n - 1, int(f * n))][0] * 1e6  # mm
print(f'{n} compared, {both_err} fail in both, {len(errmis)} fail in only one {errmis[:5]}')
print(f'difference in mm: median {q(.5):.3g}, 99% {q(.99):.3g}, max {diffs[-1][0]*1e6:.3g} (#{diffs[-1][1]}), identical {sum(1 for d,_ in diffs if d==0)}')
