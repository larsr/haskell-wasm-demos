"""JB2008 inputs as known at a cut-off day.

SOLFSMY.TXT (F10, S10, M10, Y10 and their 81-day means): rows from the
cut-off on get the RSGA F10.7 forecast (scaled to the last known F10) and
the last known S10, M10, Y10. JB2008 lags these by 1-5 days, so the first
days still use measured values.

DTCFILE.TXT (hourly exospheric temperature change from storms): rows from
the cut-off on are derived from the forecast Ap with a table of the median
dTc for each ap, learned from 2015-2023 only (before the test period).
"""
import bisect, collections, datetime as dt, statistics


def doy(d):
    return d.timetuple().tm_yday


def ap_to_dtc_table(sw_header, sw_rows, dtc_lines):
    col = {h: i for i, h in enumerate(sw_header)}
    ap3 = {}
    for r in sw_rows:
        d = dt.date.fromisoformat(r[0])
        if 2015 <= d.year <= 2023:
            for i in range(8):
                ap3[(d, i)] = int(r[col[f"AP{i+1}"]])
    by_ap = collections.defaultdict(list)
    for line in dtc_lines:
        p = line.split()
        y, n = int(p[1]), int(p[2])
        if not 2015 <= y <= 2023:
            continue
        d = dt.date(y, 1, 1) + dt.timedelta(days=n - 1)
        for h in range(24):
            a = ap3.get((d, h // 3))
            if a is not None:
                by_ap[a].append(int(p[3 + h]))
    keys = sorted(by_ap)
    return keys, [statistics.median(by_ap[k]) for k in keys]


def dtc_for_ap(table, ap):
    keys, vals = table
    i = min(bisect.bisect_left(keys, ap), len(keys) - 1)
    return vals[i]


def solfsmy_forecast(lines, day, rsga, last_obs_f107, horizon_days=10):
    """lines: SOLFSMY.TXT lines. Returns new lines through day+horizon."""
    issue, flux, ap = rsga
    out, last = [], None
    for line in lines:
        if line.startswith("#"):
            out.append(line)
            continue
        p = line.split()
        d = dt.date(int(p[0]), 1, 1) + dt.timedelta(days=int(p[1]) - 1)
        if d < day:
            out.append(line)
            last = p
    scale = float(last[3]) / last_obs_f107
    fdays = sorted(flux)
    for k in range(horizon_days + 1):
        d = day + dt.timedelta(days=k)
        f = flux[d if d in flux else fdays[-1]] * scale
        jd = 2451544.5 + (d - dt.date(2000, 1, 1)).days + 0.5
        vals = [f"{f:.1f}"] + last[4:11]
        out.append(f"  {d.year} {doy(d):3d}   {jd:.1f} " + " ".join(
            f"{float(v):5.1f}" for v in vals) + f"  {last[11]}\n")
    return out


def dtc_forecast(lines, day, rsga, table, horizon_days=10):
    issue, flux, ap = rsga
    out = []
    for line in lines:
        p = line.split()
        d = dt.date(int(p[1]), 1, 1) + dt.timedelta(days=int(p[2]) - 1)
        if d < day:
            out.append(line)
    adays = sorted(ap)
    for k in range(horizon_days + 1):
        d = day + dt.timedelta(days=k)
        v = int(round(dtc_for_ap(table, ap[d if d in ap else adays[-1]])))
        out.append(f"DTC {d.year} {doy(d):3d}" + "".join(f"{v:5d}" for _ in range(24)) + "\n")
    return out
