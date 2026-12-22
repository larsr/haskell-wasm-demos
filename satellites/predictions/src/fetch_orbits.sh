#!/bin/sh
# Download TU Graz (IfG, GROOPS) reduced-dynamic orbits and GRACE-FO densities.
# Free, no registration. Sequential with a pause, to be polite.
set -e
B=https://ftp.tugraz.at/pub/ITSG/satelliteOrbitProducts/operational
D=${DATA:-data}/tugraz
mkdir -p $D
start=${START:-2024-03-30}; end=${END:-2024-07-08}
for sat in GRACEFO-1 Swarm-1 Swarm-2 Sentinel-1A Sentinel-6A; do
  mkdir -p $D/$sat
  d=$start
  while [ "$d" != "$(date -I -d "$end + 1 day")" ]; do
    f=${sat}_reducedDynamicOrbit_$d.txt.gz
    [ -s $D/$sat/$f ] || { curl -sfL -o $D/$sat/$f $B/$sat/reducedDynamicOrbit/${d%%-*}/$f || echo "missing $f"; sleep 0.5; }
    d=$(date -I -d "$d + 1 day")
  done
done
for m in 2024-03 2024-04 2024-05 2024-06 2024-07; do
  f=gracefo1_density_$m.txt.gz
  [ -s $D/GRACEFO-1/$f ] || curl -sfL -o $D/GRACEFO-1/$f $B/GRACEFO-1/neutralDensity/$f
done
echo done
