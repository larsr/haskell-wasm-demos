"""Space weather as it was known at a cut-off time, and as it turned out.

Actual: CelesTrak's SW-All.csv (Kp/ap from GFZ, F10.7 from Penticton).
Forecast: the joint USAF/NOAA Report and Forecast of Solar and
Geophysical Activity (RSGA), issued daily at 22:00 UTC, which predicts
F10.7 and Ap for the next three days. Beyond those three days the third
day's values persist.

A forecast file for cut-off day D is SW-All.csv with every row from D on
replaced by the forecast, and every 81-day mean that reaches day D or
later recomputed with forecast values for the unknown days. So the file
holds only what could be known at D 00:00 UTC.
"""
import csv, datetime as dt, glob, os, re

AP_FOR_KP = [0, 2, 3, 4, 5, 6, 7, 9, 12, 15, 18, 22, 27, 32, 39, 48, 56, 67,
             80, 94, 111, 132, 154, 179, 207, 236, 300, 400]  # Kp 0, 1/3, ..., 9


def kp_from_ap(ap):
    i = min(range(len(AP_FOR_KP)), key=lambda k: abs(AP_FOR_KP[k] - ap))
    return round(i * 10 / 3)  # CSSI stores Kp * 10


def read_actual(path):
    with open(path) as f:
        r = csv.reader(f)
        header = next(r)
        rows = [row for row in r if row]
    return header, rows


MONTHS = {m: i + 1 for i, m in enumerate(
    "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split())}


def read_rsga(path):
    """Return (issue date, {date: F10.7}, {date: Ap}) from one RSGA file."""
    s = open(path).read()
    issued = re.search(r":Issued: (\d{4}) (\w{3}) (\d+) (\d{4}) UTC", s)
    year = int(issued.group(1))
    issue = dt.datetime(year, MONTHS[issued.group(2)], int(issued.group(3)),
                        int(issued.group(4)[:2]), int(issued.group(4)[2:]))
    def days(d1, m1):
        start = dt.date(year, MONTHS[m1], int(d1))
        if start < issue.date() - dt.timedelta(days=200):  # year wrap
            start = start.replace(year=year + 1)
        return [start + dt.timedelta(days=k) for k in range(3)]
    f = re.search(r"Predicted\s+(\d+) (\w{3})-\d+ \w{3}\s+(\d+)/(\d+)/(\d+)", s)
    a = re.search(r"Predicted Afr/Ap\s+(\d+) (\w{3})-\d+ \w{3}\s+"
                  r"\d+/(\d+)-\d+/(\d+)-\d+/(\d+)", s)
    flux = dict(zip(days(f.group(1), f.group(2)), map(float, f.groups()[2:])))
    ap = dict(zip(days(a.group(1), a.group(2)), map(float, a.groups()[2:])))
    return issue, flux, ap


def rsga_for_cutoff(rsga_dir, day):
    """The last RSGA issued before day 00:00 UTC."""
    best = None
    for p in glob.glob(os.path.join(rsga_dir, "*RSGA.txt")):
        try:
            issue, flux, ap = read_rsga(p)
        except AttributeError:  # a few reports lack a forecast line
            continue
        if issue < dt.datetime.combine(day, dt.time()) and (best is None or issue > best[0]):
            best = (issue, flux, ap)
    return best


def forecast_rows(header, rows, day, rsga, horizon_days=10):
    """Rows as known at day 00:00 UTC, through day + horizon_days."""
    col = {h: i for i, h in enumerate(header)}
    date = lambda row: dt.date.fromisoformat(row[0])
    known = [r[:] for r in rows if date(r) < day]
    last = known[-1]
    issue, flux, ap = rsga
    ratio = float(last[col["F10.7_ADJ"]]) / float(last[col["F10.7_OBS"]])
    fdays = sorted(flux)
    future = []
    for k in range(horizon_days + 41):
        d = day + dt.timedelta(days=k)
        fd = d if d in flux else fdays[-1]       # persistence after day 3
        f107 = flux[fd]
        a = ap[fd if fd in ap else sorted(ap)[-1]]
        r = last[:]
        r[col["DATE"]] = d.isoformat()
        kp = kp_from_ap(a)
        for i in range(1, 9):
            r[col[f"KP{i}"]] = str(kp)
            r[col[f"AP{i}"]] = str(int(round(a)))
        r[col["KP_SUM"]] = str(8 * kp)
        r[col["AP_AVG"]] = str(int(round(a)))
        r[col["F10.7_OBS"]] = f"{f107:.1f}"
        r[col["F10.7_ADJ"]] = f"{f107 * ratio:.1f}"
        r[col["F10.7_DATA_TYPE"]] = "PRD"
        future.append(r)
    allrows = known + future
    # 81-day means that need days on or after the cut-off: recompute them
    obs = [float(r[col["F10.7_OBS"]]) for r in allrows]
    adj = [float(r[col["F10.7_ADJ"]]) for r in allrows]
    first_unknown = len(known)
    for i, r in enumerate(allrows):
        if i + 40 >= first_unknown and i + 40 < len(allrows):
            r[col["F10.7_OBS_CENTER81"]] = f"{sum(obs[i-40:i+41]) / 81:.1f}"
            r[col["F10.7_ADJ_CENTER81"]] = f"{sum(adj[i-40:i+41]) / 81:.1f}"
        if i >= first_unknown:
            r[col["F10.7_OBS_LAST81"]] = f"{sum(obs[i-80:i+1]) / 81:.1f}"
            r[col["F10.7_ADJ_LAST81"]] = f"{sum(adj[i-80:i+1]) / 81:.1f}"
    end = day + dt.timedelta(days=horizon_days)
    return [r for r in allrows if date(r) <= end]


def write_csv(path, header, rows):
    with open(path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(header)
        w.writerows(rows)


def write_txt(path, header, rows, day):
    """Write rows in CelesTrak's fixed-width SW-All.txt format (CSSI 1.2),
    which Orekit reads. Rows before day are OBSERVED, the rest PREDICTED."""
    col = {h: i for i, h in enumerate(header)}
    g = lambda r, k: r[col[k]]
    def fmt(r):
        d = dt.date.fromisoformat(r[0])
        s = f"{d.year:4d} {d.month:02d} {d.day:02d}{int(g(r,'BSRN')):5d}{int(g(r,'ND')):3d}"
        s += "".join(f"{int(g(r,f'KP{i}')):3d}" for i in range(1, 9))
        s += f"{int(g(r,'KP_SUM')):4d}"
        s += "".join(f"{int(g(r,f'AP{i}')):4d}" for i in range(1, 9))
        s += f"{int(g(r,'AP_AVG')):4d}{float(g(r,'CP') or 0):4.1f}{int(g(r,'C9') or 0):2d}{int(g(r,'ISN') or 0):4d}"
        s += f"{float(g(r,'F10.7_ADJ')):6.1f}{0:2d}"
        s += "".join(f"{float(g(r,k)):6.1f}" for k in
                     ("F10.7_ADJ_CENTER81", "F10.7_ADJ_LAST81", "F10.7_OBS",
                      "F10.7_OBS_CENTER81", "F10.7_OBS_LAST81"))
        return s
    obs = [r for r in rows if dt.date.fromisoformat(r[0]) < day]
    prd = [r for r in rows if dt.date.fromisoformat(r[0]) >= day]
    with open(path, "w") as f:
        f.write("DATATYPE CssiSpaceWeather\nVERSION 1.2\n")
        f.write(f"NUM_OBSERVED_POINTS {len(obs)}\nBEGIN OBSERVED\n")
        f.writelines(fmt(r) + "\n" for r in obs)
        f.write(f"END OBSERVED\n\nNUM_DAILY_PREDICTED_POINTS {len(prd)}\nBEGIN DAILY_PREDICTED\n")
        f.writelines(fmt(r) + "\n" for r in prd)
        f.write("END DAILY_PREDICTED\n\n")
        # Orekit needs a monthly section too: two months of the last values
        last = prd[-1] if prd else obs[-1]
        d = dt.date.fromisoformat(last[0])
        f.write("NUM_MONTHLY_FIT_POINTS 2\nBEGIN MONTHLY_FIT\n")
        for k in (1, 2):
            m = dt.date(d.year + (d.month - 1 + k) // 12, (d.month - 1 + k) % 12 + 1, 1)
            r = last[:]
            r[0] = m.isoformat()
            f.write(fmt(r) + "\n")
        f.write("END MONTHLY_FIT\n")
