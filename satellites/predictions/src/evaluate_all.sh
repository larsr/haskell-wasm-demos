#!/bin/sh
# Predict from a cut-off every 14 days, 2022-2026, with the Haskell library:
# export each case from Orekit (frames, truth, forecast), then run hs/Evaluate.
# Waits for days still being downloaded by fetch_history.sh. Re-runnable.
cd "$(dirname "$0")/.." && mkdir -p cases out/hs
c=2022-01-03
while [ "$(date -d $c +%s)" -lt "$(date -d 2026-07-20 +%s)" ]; do
  next=$(date -I -d "$c 14 day")
  # the files of this cut-off are complete when those of the next have begun
  until ls data/tugraz/*/*_$(date -I -d "$next -1 day").txt.gz >/dev/null 2>&1 || grep -q ^done out/fetch_history.log; do sleep 20; done
  docker run --rm -u $(id -u):$(id -g) -e HOME=/tmp -e DEGREE=40 -v $PWD:/work satellites-orekit \
    python src/export_cases.py GRACEFO-1,Swarm-1,Swarm-2 $c 2>&1 | grep -v "^WARNING" >> out/export.log
  ls -d cases/$c/*/ | sed 's:/$::'
  c=$next
done | xargs -P ${JOBS:-3} -L 1 hs/build/Evaluate.exe data/sw data/gravity/eigen-6s.gfc out/hs >> out/evaluate.log 2>&1
