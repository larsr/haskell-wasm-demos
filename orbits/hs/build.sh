#!/bin/sh
# Build the programs in app/ into build/, with the GHC in the haskell:9.12
# image (only GHC's own packages are needed). Names, or all if none given.
cd "$(dirname "$0")" && mkdir -p build &&
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w haskell:9.12 sh -c '
  [ $# -gt 0 ] || set -- $(cd app && ls *.hs | sed "s/\.hs//")
  for name; do
    mkdir -p build/$name
    ghc -O2 -Wall -XGHC2021 -isrc app/$name.hs -outputdir build/$name -o build/$name.exe | grep -v "Compiling\|Linking\|^$"
  done; true' sh "$@"
