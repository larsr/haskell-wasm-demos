"""Orbit prediction experiment: fit to the past, predict, compare with truth.

For one satellite and one cut-off time t0:
  * fit the initial state (and a drag scale factor) to 24 h of precise
    orbit before t0,
  * predict 7 days ahead with several models and space-weather inputs,
  * measure each prediction against the precise orbit, in radial,
    along-track and cross-track components.
"""
import datetime as dt, glob, gzip, json, os, sys, time
import numpy as np
import orekit_jpype as orekit

orekit.initVM(vmargs="-Xmx2g")
from orekit_jpype.pyhelpers import setup_orekit_data
setup_orekit_data(filenames=os.environ["OREKIT_DATA"], from_pip_library=False)

import jpype
from java.io import File
from org.orekit.data import DataSource
from org.orekit.frames import FramesFactory
from org.orekit.time import AbsoluteDate, TimeScalesFactory
from org.orekit.utils import IERSConventions, Constants, PVCoordinates
from org.hipparchus.geometry.euclidean.threed import Vector3D
from org.orekit.orbits import CartesianOrbit, PositionAngleType, OrbitType
from org.orekit.propagation import SpacecraftState
from org.orekit.propagation.numerical import NumericalPropagator
from org.orekit.propagation.conversion import (NumericalPropagatorBuilder,
    DormandPrince853IntegratorBuilder, TLEPropagatorBuilder)
from org.orekit.propagation.analytical.tle import TLE, TLEPropagator
from org.orekit.propagation.analytical.tle.generation import FixedPointTleGenerationAlgorithm
from org.hipparchus.ode.nonstiff import DormandPrince853Integrator
from org.orekit.estimation.leastsquares import BatchLSEstimator
from org.orekit.estimation.measurements import PV, ObservableSatellite
from org.hipparchus.optim.nonlinear.vector.leastsquares import LevenbergMarquardtOptimizer
from org.orekit.forces.gravity import HolmesFeatherstoneAttractionModel, ThirdBodyAttraction
from org.orekit.forces.gravity.potential import GravityFieldFactory
from org.orekit.forces.drag import DragForce, IsotropicDrag
from org.orekit.forces.radiation import SolarRadiationPressure, IsotropicRadiationSingleCoefficient
from org.orekit.models.earth import ReferenceEllipsoid
from org.orekit.models.earth.atmosphere import NRLMSISE00, DTM2000, JB2008, Atmosphere
from org.orekit.models.earth.atmosphere.data import CssiSpaceWeatherData, JB2008SpaceEnvironmentData
from org.orekit.bodies import CelestialBodyFactory

sys.path.insert(0, os.path.dirname(__file__))
import spaceweather as swx, jb2008fc

GPS = TimeScalesFactory.getGPS()
UTC = TimeScalesFactory.getUTC()
GCRF = FramesFactory.getGCRF()
ITRF = FramesFactory.getITRF(IERSConventions.IERS_2010, True)
EARTH = ReferenceEllipsoid.getIers2010(ITRF)
SUN = CelestialBodyFactory.getSun()
MOON = CelestialBodyFactory.getMoon()
MU = Constants.EIGEN5C_EARTH_MU
MJD0 = AbsoluteDate(1858, 11, 17, 0, 0, 0.0, GPS)

DEGREE = int(os.environ.get("DEGREE", 60))
GRAVITY = GravityFieldFactory.getNormalizedProvider(DEGREE, DEGREE)
FIT_HOURS = 24
# Integration: with larger steps the error control fails to hold the error
# (hundreds of metres a day were seen with 300 s steps); 60 s keeps it
# below 0.2 m over 7 days.
DP = 1e-3
MAXSTEP = float(os.environ.get("MAXSTEP", 60))
HORIZON = 7 * 86400
STEP = 600

# Nominal area, mass and drag/radiation coefficients. The drag
# coefficient is fitted, so it absorbs errors in area and mass.
SATS = {
    "GRACEFO-1":   dict(mass=600.0, area=1.0, cd=2.3, cr=1.3, srp_area=3.0),
    "Swarm-1":     dict(mass=470.0, area=0.8, cd=2.3, cr=1.3, srp_area=3.0),
    "Swarm-2":     dict(mass=470.0, area=0.8, cd=2.3, cr=1.3, srp_area=3.0),
    "Sentinel-1A": dict(mass=2200.0, area=12.0, cd=2.3, cr=1.3, srp_area=15.0),
    # At 1336 km drag is tiny and one day of data cannot determine it: a
    # fitted Cd (or SGP4 B*) only absorbs other errors and extrapolates
    # badly (B* came out at -0.3). So it is kept at its nominal value.
    "Sentinel-6A": dict(mass=1190.0, area=5.0, cd=2.3, cr=1.3, srp_area=10.0, fit_drag=False),
}

DATA = os.environ.get("DATA", "/work/data")


# ---------------------------------------------------------------- truth

def load_truth(sat, day0, day1):
    """Precise orbit (GCRF, GPS time) at 10 s from day0 to day1 inclusive.
    Returns seconds since day0 00:00 GPS, positions and velocities [m]."""
    ts, xs = [], []
    d = day0
    while d <= day1:
        p = f"{DATA}/tugraz/{sat}/{sat}_reducedDynamicOrbit_{d.isoformat()}.txt.gz"
        if os.path.exists(p):
            with gzip.open(p, "rt") as f:
                lines = f.read().splitlines()
            n = int(lines[5])
            a = np.loadtxt(lines[6:6 + n])
            ts.append(a[:, 0]); xs.append(a[:, 1:7])
        d += dt.timedelta(days=1)
    t = np.concatenate(ts)
    x = np.concatenate(xs)
    mjd0 = (day0 - dt.date(1858, 11, 17)).days
    sec = np.round((t - mjd0) * 86400.0, 3)
    sec, idx = np.unique(sec, return_index=True)
    return sec, x[idx]


def truth_at(truth, secs):
    """Truth at the given seconds (multiples of 10 s); NaN where missing."""
    sec, x = truth
    i = np.searchsorted(sec, secs)
    i = np.clip(i, 0, len(sec) - 1)
    ok = np.abs(sec[i] - secs) < 0.01
    out = np.full((len(secs), 6), np.nan)
    out[ok] = x[i[ok]]
    return out


def date_of(day0, s):
    return AbsoluteDate(AbsoluteDate(day0.year, day0.month, day0.day, 0, 0, 0.0, GPS), float(s))


# ---------------------------------------------------------- atmospheres

def cssi(path):
    return CssiSpaceWeatherData(DataSource(File(path)))


def jb_data(sol, dtc):
    return JB2008SpaceEnvironmentData(DataSource(File(sol)), DataSource(File(dtc)))


@jpype.JImplements(Atmosphere)
class MeasuredDensity:
    """Density measured on board (accelerometer), interpolated in time.
    Valid only along this satellite's own orbit."""

    def __init__(self, t_abs, rho):
        self.t = t_abs
        self.rho = rho
        self.rotating = NRLMSISE00(cssi(f"{DATA}/sw/SW-observed.txt"), SUN, EARTH)

    def _at(self, date):
        x = date.durationFrom(MJD0)
        return float(np.interp(x, self.t, self.rho))

    @jpype.JOverride
    def getFrame(self):
        return ITRF

    @jpype.JOverride
    def getDensity(self, date, position, frame):
        if isinstance(date, AbsoluteDate):
            return self._at(date)
        return date.getField().getZero().add(self._at(date.toAbsoluteDate()))

    @jpype.JOverride
    def getVelocity(self, date, position, frame):
        # the air turns with the Earth, as in Orekit's own models
        return self.rotating.getVelocity(date, position, frame)


def load_density(day0, day1):
    t, rho = [], []
    m = dt.date(day0.year, day0.month, 1)
    while m <= day1:
        p = f"{DATA}/tugraz/GRACEFO-1/gracefo1_density_{m:%Y-%m}.txt.gz"
        with gzip.open(p, "rt") as f:
            lines = f.read().splitlines()
        n = int(lines[5])
        a = np.loadtxt(lines[6:6 + n], usecols=(0, 5))
        t.append(a[:, 0] * 86400.0); rho.append(a[:, 1])
        m = (m + dt.timedelta(days=32)).replace(day=1)
    t = np.concatenate(t); rho = np.concatenate(rho)
    ok = np.isfinite(rho) & (rho > 0)
    return t[ok], rho[ok]


# ------------------------------------------------------------ dynamics

def forces(sat, atmosphere):
    c = SATS[sat]
    fs = [HolmesFeatherstoneAttractionModel(ITRF, GRAVITY),
          ThirdBodyAttraction(SUN), ThirdBodyAttraction(MOON),
          SolarRadiationPressure(SUN, EARTH,
              IsotropicRadiationSingleCoefficient(c["srp_area"], c["cr"]))]
    drag = None
    if atmosphere is not None:
        drag = DragForce(atmosphere, IsotropicDrag(c["area"], c["cd"]))
        fs.append(drag)
    return fs, drag


def select_cd(drag):
    for p in drag.getParametersDrivers():
        if p.getName() == "drag coefficient":
            p.setSelected(True)
            return p


def fit(sat, atmosphere, truth, day0, t_from, t_to, t_epoch, every=300, guess=None):
    """Least-squares fit of state and drag coefficient to the truth between
    t_from and t_to (seconds since day0). Returns (state at t_epoch, Cd, rms).
    guess: (state, Cd) from an earlier fit, to start closer."""
    c = SATS[sat]
    if guess is None:
        x0 = truth_at(truth, np.array([t_epoch]))[0]
        epoch = date_of(day0, t_epoch)
        orbit = CartesianOrbit(PVCoordinates(Vector3D(*x0[:3]), Vector3D(*x0[3:])), GCRF, epoch, MU)
    else:
        orbit = CartesianOrbit(guess[0].getOrbit())
    builder = NumericalPropagatorBuilder(orbit,
        DormandPrince853IntegratorBuilder(0.001, MAXSTEP, DP), PositionAngleType.MEAN, 1.0)
    builder.setMass(c["mass"])
    fs, drag = forces(sat, atmosphere)
    for f in fs:
        builder.addForceModel(f)
    if drag is not None and c.get("fit_drag", True):
        d = select_cd(drag)
        if guess is not None and guess[1] is not None:
            d.setValue(guess[1])
    est = BatchLSEstimator(LevenbergMarquardtOptimizer(), builder)
    est.setParametersConvergenceThreshold(1e-3)
    est.setMaxIterations(25)
    est.setMaxEvaluations(50)
    obs = ObservableSatellite(0)
    secs = np.arange(t_from, t_to + 1, every, dtype=float)
    xs = truth_at(truth, secs)
    n = 0
    for s, x in zip(secs, xs):
        if np.isfinite(x[0]):
            est.addMeasurement(PV(date_of(day0, s), Vector3D(*x[:3]), Vector3D(*x[3:]),
                                  0.05, 1e-4, 1.0, obs))
            n += 1
    prop = est.estimate()[0]
    state = prop.getInitialState()
    cd = None
    if drag is not None:
        for p in drag.getParametersDrivers():
            if p.getName() == "drag coefficient":
                cd = p.getValue()
    # position rms of the fit
    res = []
    for s, x in zip(secs[::2], xs[::2]):
        if np.isfinite(x[0]):
            p = prop.propagate(date_of(day0, s)).getPVCoordinates(GCRF).getPosition()
            res.append((p.getX() - x[0]) ** 2 + (p.getY() - x[1]) ** 2 + (p.getZ() - x[2]) ** 2)
    return state, cd, float(np.sqrt(np.mean(res))), n


def predict(sat, atmosphere, state, cd, day0, secs):
    c = SATS[sat]
    tol = NumericalPropagator.tolerances(DP, state.getOrbit(), OrbitType.CARTESIAN)
    integ = DormandPrince853Integrator(0.001, MAXSTEP, tol[0], tol[1])
    prop = NumericalPropagator(integ)
    prop.setOrbitType(OrbitType.CARTESIAN)
    fs, drag = forces(sat, atmosphere)
    for f in fs:
        prop.addForceModel(f)
    if drag is not None and cd is not None:
        for p in drag.getParametersDrivers():
            if p.getName() == "drag coefficient":
                p.setValue(cd)
    prop.setInitialState(state)
    out = np.empty((len(secs), 3))
    for k, s in enumerate(secs):
        p = prop.propagate(date_of(day0, s)).getPVCoordinates(GCRF).getPosition()
        out[k] = (p.getX(), p.getY(), p.getZ())
    return out


def sgp4_fit(truth, day0, t_from, t_to, t_epoch, every=120, fit_bstar=True):
    """SGP4 elements fitted to the same 24 h of truth, as the Space Force
    would fit them to radar, but with far better data."""
    x0 = truth_at(truth, np.array([t_epoch]))[0]
    epoch = date_of(day0, t_epoch)
    teme = FramesFactory.getTEME()
    pv = GCRF.getTransformTo(teme, epoch).transformPVCoordinates(
        PVCoordinates(Vector3D(*x0[:3]), Vector3D(*x0[3:])))
    orbit = CartesianOrbit(pv, teme, epoch, MU)
    tmpl = TLE(99999, 'U', 2024, 1, "A", 0, 999, epoch, 0.0, 0.0, 0.0, 0.0, 0.0,
               0.0, 0.0, 0.0, 0, 1e-4)
    algo = FixedPointTleGenerationAlgorithm()
    tle = TLE.stateToTLE(SpacecraftState(orbit), tmpl, algo)
    builder = TLEPropagatorBuilder(tle, PositionAngleType.MEAN, 1.0, algo)
    for p in builder.getPropagationParametersDrivers().getDrivers():
        if p.getName() == "BSTAR":
            p.setSelected(fit_bstar)
    est = BatchLSEstimator(LevenbergMarquardtOptimizer(), builder)
    est.setParametersConvergenceThreshold(1e-3)
    est.setMaxIterations(25)
    est.setMaxEvaluations(50)
    obs = ObservableSatellite(0)
    secs = np.arange(t_from, t_to + 1, every, dtype=float)
    for s, x in zip(secs, truth_at(truth, secs)):
        if np.isfinite(x[0]):
            # a PV measurement is compared in the propagator's frame: TEME
            d = date_of(day0, s)
            pv = GCRF.getTransformTo(teme, d).transformPVCoordinates(
                PVCoordinates(Vector3D(*x[:3]), Vector3D(*x[3:])))
            est.addMeasurement(PV(d, pv.getPosition(), pv.getVelocity(), 5.0, 5e-3, 1.0, obs))
    return est.estimate()[0]


def rtn_error(pred, ref):
    """Error of pred relative to ref (n x 6 truth), in the truth's
    radial / along-track / cross-track frame."""
    r = ref[:, :3]; v = ref[:, 3:]
    R = r / np.linalg.norm(r, axis=1)[:, None]
    C = np.cross(r, v); C /= np.linalg.norm(C, axis=1)[:, None]
    T = np.cross(C, R)
    d = pred - r
    return np.stack([np.sum(d * R, 1), np.sum(d * T, 1), np.sum(d * C, 1)], 1)
