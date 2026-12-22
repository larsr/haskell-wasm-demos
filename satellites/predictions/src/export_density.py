"""Orekit's air density from NRLMSISE-00, DTM2000 and JB2008 at many moments
and places, to check the Haskell versions.

    python src/export_density.py OUTFILE

One line per point:
  mjd second (UTC)   x y z (Earth-fixed ITRF, m)   sun x y z (ITRF, m)
  lat lon (rad) height (m)   rho_msis rho_dtm rho_jb (kg/m3)
  then what Orekit took from the space-weather file for that moment:
  msis: daily F10.7, average F10.7, the 7 ap values
  dtm: instant flux, mean flux, 3-hour Kp, 24-hour Kp
  jb: F10 F10B S10 S10B XM10 XM10B Y10 Y10B dstdtc (with their lags)
"""
import os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
from oe import *  # noqa: F401,F403

sw = cssi(f"{DATA}/sw/SW-observed.txt")
jb = jb_data(f"{DATA}/sw/SOLFSMY.TXT", f"{DATA}/sw/DTCFILE.TXT")
msis, dtm, jbm = NRLMSISE00(sw, SUN, EARTH), DTM2000(sw, SUN, EARTH), JB2008(jb, SUN, EARTH)

rng = np.random.default_rng(1)
pts = []
for _ in range(1200):  # anywhere, 200-1400 km, any time 2015-2024
    pts.append((dt.datetime(2015, 1, 1) + dt.timedelta(seconds=float(rng.uniform(0, 9.4 * 365.25 * 86400))),
                np.arcsin(rng.uniform(-1, 1)), rng.uniform(-np.pi, np.pi), 200e3 + 1200e3 * rng.uniform() ** 1.5))
for _ in range(1200):  # low orbits in April-June 2024, with the May storm
    pts.append((dt.datetime(2024, 4, 1) + dt.timedelta(seconds=float(rng.uniform(0, 90 * 86400))),
                np.arcsin(rng.uniform(-1, 1)), rng.uniform(-np.pi, np.pi), rng.uniform(400e3, 750e3)))
for k in range(600):  # every 6 minutes through the storm
    pts.append((dt.datetime(2024, 5, 10) + dt.timedelta(minutes=6 * k), 0.9 * np.sin(k * 0.4), (k * 0.33) % 6.28 - 3.14, 480e3))

from org.orekit.bodies import GeodeticPoint
v = lambda p: [p.getX(), p.getY(), p.getZ()]
with open(sys.argv[1], "w") as f:
    for t, lat, lon, h in pts:
        d = AbsoluteDate(t.year, t.month, t.day, t.hour, t.minute, t.second + t.microsecond / 1e6, UTC)
        p = EARTH.transform(GeodeticPoint(float(lat), float(lon), float(h)))
        day = dt.datetime(t.year, t.month, t.day)
        row = [(day - dt.datetime(1858, 11, 17)).days, (t - day).total_seconds()] + v(p) + v(SUN.getPosition(d, ITRF)) + [lat, lon, h]
        row += [m.getDensity(d, p, ITRF) for m in (msis, dtm, jbm)]
        row += [sw.getDailyFlux(d), sw.getAverageFlux(d)] + list(sw.getAp(d))
        row += [sw.getInstantFlux(d), sw.getMeanFlux(d), sw.getThreeHourlyKP(d), sw.get24HoursKp(d)]
        row += [jb.getF10(d), jb.getF10B(d), jb.getS10(d), jb.getS10B(d), jb.getXM10(d), jb.getXM10B(d),
                jb.getY10(d), jb.getY10B(d), jb.getDSTDTC(d)]
        f.write(" ".join(repr(float(x)) for x in row) + "\n")
