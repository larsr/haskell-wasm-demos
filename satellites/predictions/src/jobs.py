"""Job list, most interesting first: the May 2024 storm daily, then every
second day from April to June."""
import datetime as dt
SATS = ["GRACEFO-1", "Swarm-1", "Swarm-2", "Sentinel-1A", "Sentinel-6A"]
d = lambda s: dt.date.fromisoformat(s)
first = [d("2024-05-01") + dt.timedelta(days=k) for k in range(20)]
rest = [d("2024-04-01") + dt.timedelta(days=2 * k) for k in range(46)]
rest = [x for x in rest if x not in first]
CUTOFFS = sorted(first + rest)
if __name__ == "__main__":
    for day in first + rest:
        for sat in SATS:
            print(sat, day.isoformat())
