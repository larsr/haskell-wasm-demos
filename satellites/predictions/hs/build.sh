#!/bin/sh
# Build the libraries and the programs of the predictions with cabal and the
# GHC in the haskell:9.12 image (only GHC's own packages are needed), run the
# tests (the libraries', and the viewer's that need no browser), and copy the programs to hs/build/ under their names
# (evaluate, check-sgp4, ...). cabal keeps its files in _dev/cabal and
# dist-newstyle/ at the top of the repository.
cd "$(dirname "$0")/../../.." && mkdir -p satellites/predictions/hs/build &&
docker run --rm -u "$(id -u):$(id -g)" -e CABAL_DIR=/w/_dev/cabal -v "$PWD":/w -w /w haskell:9.12 sh -c '
  cabal build all --offline -v0 &&
  cabal test all --offline -v1 --test-show-details=direct &&
  for e in $(sed -n "s/^executable *//p" satellites/predictions/hs/predictions.cabal); do
    cp "$(cabal list-bin exe:$e --offline)" satellites/predictions/hs/build/$e || exit 1
  done'
