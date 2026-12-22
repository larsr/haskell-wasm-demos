#!/bin/sh
# Rebuild the page data every 20 minutes while the batch runs, and once at the end.
cd "$(dirname "$0")/.."
while pgrep -f "src/batch.sh" >/dev/null; do
  docker run --rm -u $(id -u):$(id -g) -e HOME=/tmp -v $PWD:/work -w /work/src satellites-orekit python prep.py 2>&1 | grep -v "^WARNING" | tail -1
  sleep 1200
done
docker run --rm -u $(id -u):$(id -g) -e HOME=/tmp -v $PWD:/work -w /work/src satellites-orekit python prep.py 2>&1 | grep -v "^WARNING" | tail -1
