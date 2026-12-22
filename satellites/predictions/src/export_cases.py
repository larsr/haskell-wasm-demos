"""Export everything the Haskell library needs to make and judge predictions.

    python src/export_cases.py SAT,SAT,... YYYY-MM-DD ...

Writes cases/DAY/: where the Earth, Sun and Moon are (frames.txt, every 10
minutes) and the space weather as forecast at the cut-off (weather.txt,
SOLFSMY.TXT, DTCFILE.TXT); and cases/DAY/SAT/: the satellite (meta.txt), its
precise orbit (truth.txt, every 5 minutes from 24 h before to 7 days after) and
for GRACE-FO the density measured on board. Days without a forecast in the
archive (2026) get no forecast files. Existing cases are skipped.
"""
import sys, os, datetime as dt
sys.path.insert(0, os.path.dirname(__file__))
from oe import *  # noqa: F401,F403
from org.orekit.utils import Constants

sats, days = sys.argv[1].split(","), [dt.date.fromisoformat(d) for d in sys.argv[2:]]
sw = f"{DATA}/sw"
header, rows = swx.read_actual(f"{sw}/SW-All.csv")
sol, dtc = (open(f"{sw}/{n}").readlines() for n in ("SOLFSMY.TXT", "DTCFILE.TXT"))
table = jb2008fc.ap_to_dtc_table(header, rows, dtc)
col = {h: i for i, h in enumerate(header)}
TT = TimeScalesFactory.getTT()
J2000 = AbsoluteDate(2000, 1, 1, 12, 0, 0.0, TT)
xyz = lambda p: [p.getX(), p.getY(), p.getZ()]
AXES = [Vector3D(*e) for e in ([1.0, 0, 0], [0, 1.0, 0], [0, 0, 1.0])]


def frames(day0):
    out = []
    for s in np.arange(-86400 - 1800, HORIZON + 1801, 600.0):
        d = date_of(day0, 86400 + s)
        t = GCRF.getTransformTo(ITRF, d)
        m = np.array([xyz(t.transformVector(e)) for e in AXES]).T
        back, w = ITRF.getTransformTo(GCRF, d), np.zeros(3)
        for e in AXES:
            pv = back.transformPVCoordinates(PVCoordinates(e, Vector3D.ZERO))
            w += np.cross(xyz(pv.getPosition()), xyz(pv.getVelocity())) / 2
        out.append([s] + list(m.ravel()) + list(w) + xyz(SUN.getPosition(d, GCRF)) + xyz(MOON.getPosition(d, GCRF)))
    return out



for day in days:
    here, day0 = f"/work/cases/{day}", day - dt.timedelta(days=1)
    os.makedirs(here, exist_ok=True)
    if not os.path.exists(f"{here}/frames.txt"):
        rsga = swx.rsga_for_cutoff(f"{sw}/rsga/{day0.year}_RSGA", day)
        if rsga and (day - rsga[0].date()).days <= 3:
            recent = [r for r in rows if r[0] >= (day - dt.timedelta(days=200)).isoformat()]
            last = float([r for r in recent if r[0] < day.isoformat()][-1][col["F10.7_OBS"]])
            swx.write_txt(f"{here}/weather.txt", header, swx.forecast_rows(header, recent, day, rsga), day)
            s2 = [l for l in jb2008fc.solfsmy_forecast(sol, day, rsga, last) if l.startswith("#") or int(l.split()[0]) >= day.year - 1]
            d2 = [l for l in jb2008fc.dtc_forecast(dtc, day, rsga, table) if int(l.split()[1]) >= day.year - 1]
            open(f"{here}/SOLFSMY.TXT", "w").writelines(s2)
            open(f"{here}/DTCFILE.TXT", "w").writelines(d2)
        else:
            print(day, "no forecast")
        np.savetxt(f"{here}/frames.tmp", frames(day0), "%.17g")
        os.rename(f"{here}/frames.tmp", f"{here}/frames.txt")
    for sat in sats:
        out = f"{here}/{sat}"
        if os.path.exists(f"{out}/meta.txt"):
            continue
        try:
            truth = load_truth(sat, day0, day + dt.timedelta(days=7))
            secs = np.arange(-86400, HORIZON + 1, 300.0)
            x = truth_at(truth, 86400 + secs)
            start = x[288]
            assert np.isfinite(start[0]), "no position at the cut-off"
            if not os.environ.get("GAPS"):  # GAPS=1 lets through what the first study did
                assert np.isfinite(x[:289, 0]).sum() > 260, "gaps in the day before"
                assert np.isfinite(x[289:, 0]).sum() > 1900, "gaps in the week after"
        except (AssertionError, ValueError) as e:
            print(day, sat, "skipped:", e)
            continue
        os.makedirs(out, exist_ok=True)
        if not os.path.exists(f"{out}/frames.txt"):
            os.symlink("../frames.txt", f"{out}/frames.txt")
        np.savetxt(f"{out}/truth.txt", np.column_stack([secs, x]), "%.6f")
        if sat == "GRACEFO-1":
            t, rho = load_density(day0, day + dt.timedelta(days=8))
            t0 = ((day - dt.date(1858, 11, 17)).days) * 86400.0
            k = (t > t0 - 90000) & (t < t0 + HORIZON + 3600)
            t, rho = t[k], rho[k]
            n = len(t) // 6 * 6  # means over 30 s
            if np.max(np.diff(t)) < 3600:
                np.savetxt(f"{out}/density.txt", np.column_stack([t[:n].reshape(-1, 6).mean(1) - t0, rho[:n].reshape(-1, 6).mean(1)]), "%.6g")
            else:
                print(day, "gap in the measured density")
        c = SATS[sat]
        meta = {"sat": sat, "cutoff": day.isoformat(), "run": "all",
                "epoch_tt_j2000": date_of(day0, 86400).durationFrom(J2000), "mu": MU, "degree": DEGREE,
                "gm_sun": SUN.getGM(), "gm_moon": MOON.getGM(), "sun_radius": Constants.SUN_RADIUS,
                "earth_a": EARTH.getEquatorialRadius(), "earth_f": EARTH.getFlattening(),
                "mass": c["mass"], "area": c["area"], "cd": c["cd"], "srp_area": c["srp_area"], "cr": c["cr"],
                "srp_p_ref": 4.56e-6, "srp_d_ref": 149597870000.0, "fit_rms": 0.0}
        meta.update(zip(("x", "y", "z", "vx", "vy", "vz"), map(float, start)))
        with open(f"{out}/meta.txt", "w") as f:
            f.writelines(f"{k} {v}\n" for k, v in meta.items())
    print(day, "ok", flush=True)
