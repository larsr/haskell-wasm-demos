# How well can we predict where a satellite will be?

A pilot experiment. For five satellites with precise orbits, every day (or
every second day) from April to June 2024, we:

1. fit an initial state and a drag coefficient to the 24 hours of precise
   orbit before midnight UTC (the *cut-off*),
2. predict 7 days ahead with several force models and space-weather inputs,
3. compare each prediction with where the satellite actually went.

The page in `web/` lets you ask questions of the results: error against lead
time, date, latitude, local time, Kp, F10.7, or on a map; grouped by method,
satellite, density model or kind of space-weather input.

## Truth

Reduced-dynamic precise orbits from the Institute of Geodesy, TU Graz
(GROOPS), 10 s sampling, accurate to a few centimetres; free, no
registration: <https://ftp.tugraz.at/pub/ITSG/satelliteOrbitProducts/operational/>.
GRACE-FO 1 also has thermosphere density derived from its accelerometer.

| satellite | height | notes |
|---|---|---|
| GRACE-FO 1 | ~490 km | measured density available |
| Swarm A (Swarm-1) | ~460 km | |
| Swarm B (Swarm-2) | ~510 km | |
| Sentinel-1A | ~693 km | frequent small manoeuvres (ground-track control) |
| Sentinel-6A | ~1336 km | drag negligible: Cd and B* are not fitted |

## The data, and where it comes from

Nothing here needs an account. The downloads (about 10 GB) are not in git:
they would be slow to clone and can be fetched again with the scripts. What
the web page shows is in `web/data/` (8 MB).

| what | contents | from |
|---|---|---|
| precise orbits | position and velocity every 10 s, from the satellites' GPS receivers; 2002 to now, a month or two behind | TU Graz |
| measured density | air density along the orbit (no wind) every 5-10 s, from accelerometers on CHAMP, GRACE and GRACE-FO; 2001 to now | TU Graz |
| side wind (not used yet) | speed and direction of the wind across the orbit of GRACE-FO, every 10 s, January 2023 to April 2026; also GOCE, CHAMP, GRACE | TU Delft, <http://thermosphere.tudelft.nl/data/version_02/> |
| `SW-All` | F10.7 (solar radio flux) per day, Kp/ap (magnetic disturbance) every 3 hours, since 1957 | CelesTrak, from Penticton and GFZ Potsdam |
| `SOLFSMY`, `DTCFILE` | four solar indices per day, and the warming by storms per hour, since 1997; made for JB2008 | Space Environment Technologies |
| RSGA | the forecast of F10.7 and Ap for the next three days, as issued every evening; by year to 2025 | USAF/NOAA |
| EIGEN-6S | the Earth's gravity field as coefficients | comes with the gravity file in `data/gravity` |

NRLMSISE-00, DTM2000 and JB2008 are not data. They are formulas that give the
density of the upper air from place, time and the indices above.

## Prediction methods

Except where the table says Haskell, predictions use Orekit 13.1: EIGEN-6S gravity to degree and
order 40, Sun and Moon, solar radiation pressure (fixed coefficient), drag
with a fitted drag coefficient, Dormand-Prince 8(5,3) with at most 60 s steps.

| id | density | space weather after the cut-off |
|---|---|---|
| `msis_fc` / `msis_act` | NRLMSISE-00 | forecast / measured |
| `dtm_fc` / `dtm_act` | DTM2000 | forecast / measured |
| `jb_fc` / `jb_act` | JB2008 | forecast / measured |
| `measured` | GRACE-FO accelerometer density (GRACE-FO only) | — |
| `msis3h_act` | NRLMSISE-00 with 3-hourly ap (Haskell) | — / measured |
| `simple_fc` / `simple_act` | our own, 16 coefficients (Haskell) | forecast / measured |
| `nodrag` | none | — |
| `sgp4` | SGP4, elements and B* fitted to the same 24 h | — |

*Forecast* means what was known at the cut-off: the joint USAF/NOAA Report
and Forecast of Solar and Geophysical Activity issued at 22:00 UTC the day
before (F10.7 and Ap for three days; after that the third day persists).
81-day mean fluxes that reach past the cut-off are recomputed with the
forecast. For JB2008, S10/M10/Y10 persist, and the storm temperature change
(dTc) comes from the forecast Ap through a table learned from 2015-2023.
*Measured* means CelesTrak's space-weather file (Kp/ap from GFZ, F10.7 from
Penticton) and Space Environment Technologies' JB2008 indices.

## Manoeuvres

Found from the precise orbit as steps of more than 15 m in the
revolution-mean semi-major axis (a line, a change of slope, a curvature and
a step fitted to a day either side). A strong storm drops a low orbit by
100 m in half a day, which also looks like a step, so within a day of
Kp >= 6 a step must exceed 60 m. Only in-plane manoeuvres that change the
orbit's size are found. By default the
page leaves out every point after a manoeuvre that falls between the start
of the fit and the predicted time.

## Not yet included

- Other people's predictions: public SGP4 element sets (Space-Track
  `gp_history`, needs an account) and ILRS laser-ranging predictions (CPF,
  NASA Earthdata account).
- NOAA's 27-day and 45-day outlooks for days 4-7 (only the 3-day forecast
  is used, then persistence).
- Attitude-dependent drag and radiation areas, solid-Earth and ocean tides,
  higher gravity degree, Earth albedo.

## Running

    docker build -t satellites-orekit .
    src/fetch_orbits.sh                  # precise orbits and densities
    # space weather: see data/sw (CelesTrak SW-All.csv/.txt, SET SOLFSMY/DTCFILE,
    # SWPC warehouse 2024_RSGA.tar.gz unpacked in data/sw/rsga)
    src/batch.sh                         # all jobs, 4 at a time (~9 h)
    src/spring_models.sh                 # the methods in Haskell, to out/hs-spring
    docker run --rm -v $PWD:/work -w /work/src satellites-orekit python prep.py
    # then serve web/ with any static web server

## The Haskell library

`hs/` is a separate implementation of the same physics, using only packages
that come with GHC. A force is a function from the moment and the satellite's
state to an acceleration (`Predictions.Force`), so an improved model is another
function of the same type. `hs/build.sh` builds it, and:

- `CheckOrekit` compares every force, a 7-day prediction and the fit with Orekit;
- `CheckSgp4` compares SGP4;
- `Contributions` leaves out one force at a time.

They read a case written by `src/export_check.py`. Still taken from Orekit:
the Earth's orientation and the Sun's and Moon's positions.

The density models are in `hs/src/Orbit/Density/`: NRLMSISE-00, DTM2000 and
JB2008, ported from Orekit and equal to it to about 1e-13, and `Simple`, our
own with 16 coefficients. `Predictions.Atmosphere` puts them behind one type.

- `CheckMsis`, `CheckDtm`, `CheckJb2008` compare with `check/density/orekit.txt`
  (from `src/export_density.py`; UT1 - UTC for each line in `ut1.txt`);
- `FitDensity` fits our own model, `ScoreDensity` compares all with measured densities;
- `Evaluate` makes week-long predictions with every model and compares with the truth;
- `CompareGeometric` compares the forces in geometric algebra
  (`Predictions.Geometric`, `Predictions.GeometricForce`) with the vector version.

## Years, and which may be used for what

    src/fetch_history.sh      # densities 2001-2026, orbits every 14 days 2022-2026, forecasts
    src/thin_density.sh       # every 10th minute of the densities, to data/density
    src/evaluate_all.sh       # predictions from all those cut-offs, to out/hs
    docker run --rm -v $PWD:/work satellites-orekit python src/summary_history.py

| period | data | use |
|---|---|---|
| 2001-2017 | CHAMP, GRACE densities | training: coefficients are fitted to this only |
| 2018-2023 | GRACE-FO densities; orbits from 2022 | validation: choosing between variants |
| April-June 2024 | the first study | development: seen many times |
| 2025 to August 2026 | GRACE-FO densities, orbits | test: for the final score only |

Every look at the test years that leads to a change makes them less of a
test. Newer months, as they are published, are the remedy.

## The explanation page

`web/about.html` is typeset by `src/about_build.mjs` (node, KaTeX) from
`src/about_template.html`. Its figures come from `src/about_data.py` (in the
Orekit image) and `src/about_figures.py` (matplotlib).

Ideas for later experiments are in [IDEAS.md](IDEAS.md).
