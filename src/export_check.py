"""Export one Orekit prediction, and everything it was computed from, for an
independent check by the Haskell library in hs/.

    python src/export_check.py SAT YYYY-MM-DD RUN OUTDIR     (RUN: measured | nodrag)

Writes plain text files of numbers (one record per line) to OUTDIR:

  meta.txt      key value: constants, satellite, fitted state and Cd
  coef.txt      n m C S: the normalised gravity coefficients Orekit uses at
                the cut-off (to check the Haskell reading of the gravity file)
  frames.txt    t, the 3x3 matrix GCRF -> ITRF (row-major), Earth's angular
                velocity in GCRF, Sun and Moon positions in GCRF;
                every 60 s from 24 h before the cut-off to 7 days after
  density.txt   t rho: density measured on board (run 'measured' only)
  states.txt    t, position, velocity, then the acceleration of each force
                (central, harmonics, sun, moon, srp, drag), the lighting
                ratio and the density, at 57 states along the prediction
  orekit.txt    t, position, velocity of Orekit's prediction, every 60 s
  truth.txt     t, position, velocity of the precise orbit, every 60 s from
                24 h before the cut-off
  sgp4.txt      the two lines of the fitted SGP4 elements, then t and
                Orekit's SGP4 position and velocity in TEME (km, km/s), every 60 s

t is seconds since the cut-off (00:00 GPS time of the given day).
"""
import datetime as dt, json, os, sys
import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import oe
from oe import *  # noqa: F401,F403 - Orekit classes and constants
from org.orekit.forces.gravity import NewtonianAttraction
from org.orekit.time import TimeScalesFactory
from org.orekit.utils import Constants, PVCoordinates
from org.orekit.frames import FramesFactory
from org.orekit.propagation.analytical.tle import TLE, TLEPropagator

sat, day, run, outdir = sys.argv[1], dt.date.fromisoformat(sys.argv[2]), sys.argv[3], sys.argv[4]
os.makedirs(outdir, exist_ok=True)
day0 = day - dt.timedelta(days=1)
T0 = 86400.0
TT = TimeScalesFactory.getTT()
c = SATS[sat]

truth = load_truth(sat, day0, day + dt.timedelta(days=8))
atm = None
dens = None
if run == "measured":
    dens = load_density(day0, day + dt.timedelta(days=8))
    atm = MeasuredDensity(*dens)

state, cd, rms, n = fit(sat, atm, truth, day0, 0.0, T0, T0)
print(f"fit: cd {cd} rms {rms:.3f} m from {n} points")
epoch = state.getDate()
assert abs(epoch.durationFrom(date_of(day0, T0))) < 1e-6

# The prediction, exactly as predict() makes it, keeping the states.
tol = NumericalPropagator.tolerances(DP, state.getOrbit(), OrbitType.CARTESIAN)
prop = NumericalPropagator(DormandPrince853Integrator(0.001, MAXSTEP, tol[0], tol[1]))
prop.setOrbitType(OrbitType.CARTESIAN)
fs, drag = forces(sat, atm)
for f in fs:
    prop.addForceModel(f)
if drag is not None:
    for p in drag.getParametersDrivers():
        if p.getName() == "drag coefficient":
            p.setValue(cd)
prop.setInitialState(state)
central = NewtonianAttraction(MU)
names = ["harmonics", "sun", "moon", "srp", "drag"]
srp = fs[3]

secs = np.arange(0, HORIZON + 1, 60.0)
orekit_rows, state_rows = [], []
for k, s in enumerate(secs):
    st = prop.propagate(date_of(day0, T0 + s))
    pv = st.getPVCoordinates(GCRF)
    p, v = pv.getPosition(), pv.getVelocity()
    orekit_rows.append([s, p.getX(), p.getY(), p.getZ(), v.getX(), v.getY(), v.getZ()])
    if k % 180 == 0:  # every 3 hours
        accs = []
        for fm in [central] + fs + ([None] if drag is None else []):
            if fm is None:
                accs += [0.0, 0.0, 0.0]
                continue
            a = fm.acceleration(st, fm.getParameters(st.getDate()))
            accs += [a.getX(), a.getY(), a.getZ()]
        rho = 0.0 if atm is None else atm.getDensity(st.getDate(), p, GCRF)
        state_rows.append([s, p.getX(), p.getY(), p.getZ(), v.getX(), v.getY(), v.getZ()]
                          + accs + [srp.getLightingRatio(st), rho])
np.savetxt(f"{outdir}/orekit.txt", orekit_rows, "%.6f")
np.savetxt(f"{outdir}/states.txt", state_rows, "%.17g")

back = np.arange(-T0, HORIZON + 1, 60.0)
np.savetxt(f"{outdir}/truth.txt", np.column_stack([back, truth_at(truth, T0 + back)]), "%.7f")

# Frames and ephemerides along the prediction.
rows = []
for s in np.arange(-T0 - 600, HORIZON + 601, 60.0):
    d = date_of(day0, T0 + s)
    t = GCRF.getTransformTo(ITRF, d)
    m = []
    for e in ([1.0, 0, 0], [0, 1.0, 0], [0, 0, 1.0]):
        u = t.transformVector(Vector3D(*e))
        m.append([u.getX(), u.getY(), u.getZ()])
    m = np.array(m).T  # columns are the images of the unit vectors
    # Earth's angular velocity in GCRF, from points at rest in ITRF:
    # for a rigid rotation v = w x p, and sum over an orthonormal set of
    # p x v = 2 w.
    back = ITRF.getTransformTo(GCRF, d)
    w = np.zeros(3)
    for e in ([1.0, 0, 0], [0, 1.0, 0], [0, 0, 1.0]):
        pv = back.transformPVCoordinates(PVCoordinates(Vector3D(*e), Vector3D.ZERO))
        p = np.array([pv.getPosition().getX(), pv.getPosition().getY(), pv.getPosition().getZ()])
        v = np.array([pv.getVelocity().getX(), pv.getVelocity().getY(), pv.getVelocity().getZ()])
        w += np.cross(p, v) / 2
    sun = SUN.getPosition(d, GCRF)
    moon = MOON.getPosition(d, GCRF)
    rows.append([s] + list(m.ravel()) + list(w)
                + [sun.getX(), sun.getY(), sun.getZ(), moon.getX(), moon.getY(), moon.getZ()])
np.savetxt(f"{outdir}/frames.txt", rows, "%.17g")

if dens is not None:
    t0abs = epoch.durationFrom(MJD0)
    tt, rho = dens
    keep = (tt > t0abs - 86400) & (tt < t0abs + HORIZON + 86400)
    np.savetxt(f"{outdir}/density.txt", np.column_stack([tt[keep] - t0abs, rho[keep]]), "%.10g")

with open(f"{outdir}/coef.txt", "w") as f:
    h = GRAVITY.onDate(epoch)
    for nn in range(DEGREE + 1):
        for mm in range(nn + 1):
            f.write(f"{nn} {mm} {h.getNormalizedCnm(nn, mm):.17g} {h.getNormalizedSnm(nn, mm):.17g}\n")

j2000 = AbsoluteDate(2000, 1, 1, 12, 0, 0.0, TT)
pv0 = state.getPVCoordinates(GCRF)
meta = {
    "sat": sat, "cutoff": day.isoformat(), "run": run,
    "epoch_tt_j2000": epoch.durationFrom(j2000),
    "mu": MU, "gravity_mu": GRAVITY.getMu(), "gravity_ae": GRAVITY.getAe(), "degree": DEGREE,
    "gm_sun": SUN.getGM(), "gm_moon": MOON.getGM(), "sun_radius": Constants.SUN_RADIUS,
    "earth_a": EARTH.getEquatorialRadius(), "earth_f": EARTH.getFlattening(),
    "mass": state.getMass(), "area": c["area"], "cd": cd if cd is not None else 0.0,
    "srp_area": c["srp_area"], "cr": c["cr"], "srp_p_ref": 4.56e-6, "srp_d_ref": 149597870000.0,
    "fit_rms": rms,
    "x": pv0.getPosition().getX(), "y": pv0.getPosition().getY(), "z": pv0.getPosition().getZ(),
    "vx": pv0.getVelocity().getX(), "vy": pv0.getVelocity().getY(), "vz": pv0.getVelocity().getZ(),
}
with open(f"{outdir}/meta.txt", "w") as f:
    for k, v in meta.items():
        f.write(f"{k} {v!r}\n" if isinstance(v, float) else f"{k} {v}\n")

# SGP4: the elements fitted in the run, as printed, propagated by Orekit.
OUT = os.environ.get("OUT", "/work/out")
js = json.load(open(f"{OUT}/{sat}/{day}.json"))
l1, l2 = js["runs"]["sgp4"]["tle"]
tle = TLE(l1, l2)
sp = TLEPropagator.selectExtrapolator(tle)
teme = FramesFactory.getTEME()
with open(f"{outdir}/sgp4.txt", "w") as f:
    f.write(l1 + "\n" + l2 + "\n")
    for s in secs:
        pv = sp.getPVCoordinates(date_of(day0, T0 + s), teme)
        p, v = pv.getPosition(), pv.getVelocity()
        f.write(f"{s} {p.getX()/1e3:.9f} {p.getY()/1e3:.9f} {p.getZ()/1e3:.9f} "
                f"{v.getX()/1e3:.12f} {v.getY()/1e3:.12f} {v.getZ()/1e3:.12f}\n")
    # the TLE epoch, in seconds since the cut-off, to align the Haskell run
    f.write(f"# tle_epoch_from_cutoff {tle.getDate().durationFrom(epoch)!r}\n")
print("wrote", outdir)
