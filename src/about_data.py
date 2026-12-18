"""Numbers for the figures on the explanation page that need Orekit:
density against height, and the models against GRACE-FO in the May storm.
Writes out/about/profile.txt and out/about/storm.txt."""
import os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
from oe import *  # noqa: F401,F403
from org.orekit.bodies import GeodeticPoint

sw = cssi(f"{DATA}/sw/SW-observed.txt")
jb = jb_data(f"{DATA}/sw/SOLFSMY.TXT", f"{DATA}/sw/DTCFILE.TXT")
msis = NRLMSISE00(sw, SUN, EARTH)
models = [msis, DTM2000(sw, SUN, EARTH), JB2008(jb, SUN, EARTH)]
os.makedirs("/work/out/about", exist_ok=True)

# Mean over 12 places around the world, at each height, at three times:
# solar minimum, near maximum on a quiet day, and in the May storm.
days = [(2019, 12, 1, 12), (2024, 4, 28, 12), (2024, 5, 11, 0)]
rows = []
for h in np.arange(150, 1001, 10.0):
    row = [h]
    for y, mo, d, hh in days:
        t = AbsoluteDate(y, mo, d, hh, 0, 0.0, UTC)
        row.append(np.mean([msis.getDensity(t, EARTH.transform(GeodeticPoint(la, lo, h * 1e3)), ITRF)
                            for la in (-0.8, 0.0, 0.8) for lo in (-3.0, -1.5, 0.0, 1.5)]))
    rows.append(row)
np.savetxt("/work/out/about/profile.txt", rows, "%.6e")

# Along GRACE-FO's path, 8-15 May, every minute: measured and modelled.
day0 = dt.date(2024, 5, 8)
t, rho = load_density(day0, dt.date(2024, 5, 16))
truth = load_truth("GRACEFO-1", day0, dt.date(2024, 5, 15))
s = np.arange(0, 8 * 86400, 60.0)
x = truth_at(truth, s)
base = (day0 - dt.date(1858, 11, 17)).days * 86400.0
rows = []
for k, sec in enumerate(s):
    if not np.isfinite(x[k, 0]):
        continue
    d = date_of(day0, sec)
    p = Vector3D(*x[k, :3])
    rows.append([sec / 86400, np.interp(base + sec, t, rho)] + [m.getDensity(d, p, GCRF) for m in models])
np.savetxt("/work/out/about/storm.txt", rows, "%.6e")
