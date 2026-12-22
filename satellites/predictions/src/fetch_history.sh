#!/bin/sh
# Download older and newer data, so that models can be tuned on one period and
# tested on another. Free, no registration. One file at a time, with a pause.
# Safe to run again: files that are there are skipped.
#
#   1. densities measured by CHAMP, GRACE and GRACE-FO, 2001-2026 (7 GB)
#   2. precise orbits around a cut-off every 14 days, 2022-2026 (3 GB)
#   3. the space-weather forecasts as issued (RSGA), by year
B=https://ftp.tugraz.at/pub/ITSG/satelliteOrbitProducts/operational
D=${DATA:-data}
get() { # URL FILE
  [ -s "$2" ] && return
  mkdir -p "$(dirname "$2")"
  curl -sfL --max-time 600 -o "$2.part" "$1" && mv "$2.part" "$2" || { rm -f "$2.part"; echo "missing $1"; }
  sleep 0.4
}
for y in 2022 2023 2025 2026; do
  # (only over FTP: the warehouse has no HTTPS)
  get "ftp://ftp.swpc.noaa.gov/pub/warehouse/$y/${y}_RSGA.tar.gz" "$D/sw/${y}_RSGA.tar.gz"
  [ -s "$D/sw/${y}_RSGA.tar.gz" ] && mkdir -p "$D/sw/rsga" && tar xzf "$D/sw/${y}_RSGA.tar.gz" -C "$D/sw/rsga" --no-same-owner --no-same-permissions
done
for p in GRACEFO-1/neutralDensity GRACE-1/neutralDensity_2.0 CHAMP/neutralDensity_2.0; do
  sat=${p%%/*}
  # The names come from the server's listing: only names of the expected
  # form (letters and digits, _density_, a year and month) are taken, so
  # that a changed listing cannot choose where a file goes or what runs.
  for f in $(curl -sfL "$B/$p/" | grep -oE 'href="[a-z0-9]+_density_[0-9]{4}-[0-9]{2}\.txt\.gz"' | cut -d'"' -f2); do
    get "$B/$p/$f" "$D/tugraz/$sat/$f"
  done
done
c=2022-01-03
while [ "$(date -d $c +%s)" -lt "$(date -d 2026-07-20 +%s)" ]; do
  for sat in GRACEFO-1 Swarm-1 Swarm-2; do
    for k in -1 0 1 2 3 4 5 6 7 8; do
      d=$(date -I -d "$c $k day"); f=${sat}_reducedDynamicOrbit_$d.txt.gz
      get "$B/$sat/reducedDynamicOrbit/${d%%-*}/$f" "$D/tugraz/$sat/$f"
    done
  done
  c=$(date -I -d "$c 14 day")
done
echo done
