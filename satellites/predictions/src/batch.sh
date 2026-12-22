#!/bin/sh
# Run every job, four at a time, each in its own container. Re-runnable:
# finished jobs are skipped.
cd "$(dirname "$0")/.."
python3 src/jobs.py | xargs -P ${JOBS:-4} -L 1 sh -c \
  'docker run --rm -u $(id -u):$(id -g) -e HOME=/tmp -e DEGREE=40 -v $PWD:/work satellites-orekit python src/run_job.py $0 $1 2>&1 | grep -v "^WARNING" >> out/log.txt'
