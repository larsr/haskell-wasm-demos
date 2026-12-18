"""One job: one satellite, one cut-off day. Usage: run_job.py SAT YYYY-MM-DD [runs]"""
import datetime as dt, json, os, sys, time, traceback
import numpy as np
from oe import *

sat, day = sys.argv[1], dt.date.fromisoformat(sys.argv[2])
only = sys.argv[3].split(",") if len(sys.argv) > 3 else None
out_dir = os.environ.get("OUT", "/work/out")
os.makedirs(f"{out_dir}/{sat}", exist_ok=True)
out = f"{out_dir}/{sat}/{day.isoformat()}"
if os.path.exists(out + ".npz") and only is None:
    sys.exit(0)

day0 = day - dt.timedelta(days=1)
T0 = 86400.0
truth = load_truth(sat, day0, day + dt.timedelta(days=7))
secs = T0 + np.arange(0, HORIZON + 1, STEP, dtype=float)
ref = truth_at(truth, secs)

# --- space weather: actual and as known at the cut-off
sw = f"{DATA}/sw"
tmp = f"/tmp/sw-{sat}-{day.isoformat()}"
os.makedirs(tmp, exist_ok=True)
header, rows = swx.read_actual(f"{sw}/SW-All.csv")
rsga = swx.rsga_for_cutoff(f"{sw}/rsga/2024_RSGA", day)
swx.write_txt(f"{tmp}/SW-fc.txt", header, swx.forecast_rows(header, rows, day, rsga), day)
col = {h: i for i, h in enumerate(header)}
last_obs = float([r for r in rows if r[0] < day.isoformat()][-1][col["F10.7_OBS"]])
sol = open(f"{sw}/SOLFSMY.TXT").readlines()
dtc = open(f"{sw}/DTCFILE.TXT").readlines()
table = jb2008fc.ap_to_dtc_table(header, rows, dtc)
open(f"{tmp}/SOLFSMY.TXT", "w").writelines(jb2008fc.solfsmy_forecast(sol, day, rsga, last_obs))
open(f"{tmp}/DTCFILE.TXT", "w").writelines(jb2008fc.dtc_forecast(dtc, day, rsga, table))

if not os.path.exists(f"{sw}/SW-observed.txt"):
    swx.write_txt(f"{sw}/SW-observed.txt", header,
                  [r for r in rows if r[0] < "2026-12-01"], dt.date(2026, 11, 1))
act_cssi = cssi(f"{sw}/SW-observed.txt")
fc_cssi = cssi(f"{tmp}/SW-fc.txt")
act_jb = jb_data(f"{sw}/SOLFSMY.TXT", f"{sw}/DTCFILE.TXT")
fc_jb = jb_data(f"{tmp}/SOLFSMY.TXT", f"{tmp}/DTCFILE.TXT")

atmos = {
    "msis_fc": lambda: NRLMSISE00(fc_cssi, SUN, EARTH),
    "msis_act": lambda: NRLMSISE00(act_cssi, SUN, EARTH),
    "dtm_fc": lambda: DTM2000(fc_cssi, SUN, EARTH),
    "dtm_act": lambda: DTM2000(act_cssi, SUN, EARTH),
    "jb_fc": lambda: JB2008(fc_jb, SUN, EARTH),
    "jb_act": lambda: JB2008(act_jb, SUN, EARTH),
    "nodrag": lambda: None,
}
if sat == "GRACEFO-1":
    atmos["measured"] = lambda: MeasuredDensity(*load_density(day0, day + dt.timedelta(days=8)))

# the fit with actual weather first; the other fits start from its result
runs = ["msis_act"] + [r for r in atmos if r != "msis_act"] + ["sgp4"]
if only:
    runs = [r for r in runs if r in only]

errors, meta = {}, {"sat": sat, "cutoff": day.isoformat(), "runs": {},
                    "forecast": {"issued": rsga[0].isoformat(),
                                 "f107": {d.isoformat(): v for d, v in rsga[1].items()},
                                 "ap": {d.isoformat(): v for d, v in rsga[2].items()}}}
guess = None
for run in runs:
    t = time.time()
    try:
        if run == "sgp4":
            prop = sgp4_fit(truth, day0, 0.0, T0, T0, fit_bstar=SATS[sat].get("fit_drag", True))
            pred = np.array([[p.getX(), p.getY(), p.getZ()] for p in
                (prop.propagate(date_of(day0, s)).getPVCoordinates(GCRF).getPosition() for s in secs)])
            info = {"tle": [str(prop.getTLE().getLine1()), str(prop.getTLE().getLine2())]}
        else:
            a = atmos[run]()
            state, cd, rms, n = fit(sat, a, truth, day0, 0.0, T0, T0,
                                    guess=None if guess is None else (guess[0], guess[1] if a is not None else None))
            if run == "msis_act":
                guess = (state, cd)
            pred = predict(sat, a, state, cd, day0, secs)
            info = {"cd": cd, "fit_rms": rms, "n": n}
        errors[run] = rtn_error(pred, ref).astype(np.float32)
        info["seconds"] = round(time.time() - t, 1)
        meta["runs"][run] = info
        print(sat, day, run, info.get("cd"), info.get("fit_rms"), info["seconds"], "s; error at 1/3/7 d:",
              [round(float(np.linalg.norm(errors[run][k])), 1) for k in (144, 432, 1008)], flush=True)
    except Exception as e:
        meta["runs"][run] = {"error": str(e)[:300]}
        print(sat, day, run, "FAILED", e, flush=True)
        traceback.print_exc()

np.savez_compressed(out + ".npz", **errors)
json.dump(meta, open(out + ".json", "w"), indent=1)
