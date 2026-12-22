#!/bin/sh
# Serves the site's image and checks it in a browser (Chromium, with WebGL
# drawn in software). Needs Docker. Exits with 1 if a check fails.
#
# Usage: tests/browser/run.sh [IMAGE]     (default: the image built by
#        docker build -t haskell-wasm-demos .)
set -e
image=${1:-haskell-wasm-demos}
here=$(cd "$(dirname "$0")" && pwd)
name=site-under-test-$$
port=8099
docker run -d --rm --name $name -p 127.0.0.1:$port:80 "$image" > /dev/null
trap 'docker stop $name > /dev/null' EXIT
sleep 1
docker run --rm --network host -u "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$here:/tests" -w /tests mcr.microsoft.com/playwright:v1.66.1-noble \
  sh -c "npm ci --silent --no-audit --no-fund && node site.mjs http://127.0.0.1:$port/ && node viewer.mjs http://127.0.0.1:$port/"
