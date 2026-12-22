#!/bin/sh
# Every 10th minute of the measured densities, one file per satellite:
# MJD (GPS time), longitude, latitude (deg), height (m), local time (h), kg/m3.
mkdir -p data/density
for sat in CHAMP GRACE-1 GRACEFO-1; do
  every=120; [ $sat = CHAMP ] && every=60
  ls data/tugraz/$sat/*_density_*.txt.gz | sort | xargs -P 3 -I{} sh -c '
    zcat {} | awk -v n='$every' "NR>6 && NR%n==0 && \$6+0>0 {print \$1+0, \$2+0, \$3+0, \$4+0, \$5+0, \$6+0}" CONVFMT=%.9g OFMT=%.9g > data/density/.$(basename {} .txt.gz)'
  cat data/density/.*_density_* | sort -n > data/density/$sat.txt; rm data/density/.*_density_*
done
wc -l data/density/*
