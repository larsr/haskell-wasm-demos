#!/bin/sh
# Predict the spring 2024 cases with the methods that Orekit does not have:
# our own density model, and NRLMSISE-00 with 3-hourly ap. To out/hs-spring.
cd "$(dirname "$0")/.." && mkdir -p out/hs-spring
export METHODS="simple_act simple_fc msis3h_act"
docker run --rm -u $(id -u):$(id -g) -e HOME=/tmp -e DEGREE=40 -e GAPS=1 -v $PWD:/work satellites-orekit \
  sh -c 'python src/export_cases.py GRACEFO-1,Swarm-1,Swarm-2,Sentinel-1A,Sentinel-6A $(cd src; python -c "import jobs; print(*jobs.CUTOFFS)")' 2>&1 | grep -v "^WARNING" > out/export-spring.log
python3 src/jobs.py | awk '{print "cases/" $2 "/" $1}' | while read d; do [ -d $d ] && echo $d; done |
  xargs -P ${JOBS:-4} -n 1 hs/build/Evaluate.exe data/sw data/gravity/eigen-6s.gfc out/hs-spring
