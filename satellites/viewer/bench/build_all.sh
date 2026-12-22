#!/bin/sh
# Builds every benchmark program from the current sources into _dev/bench/bin.
set -e
cd "$(dirname "$0")/../../.."
mkdir -p _dev/bench/bin
U="$(id -u):$(id -g)"
docker run --rm -e OWNER=$U -v "$PWD":/w -w /w haskell:9.12 sh -c '
  ghc --version
  ghc -O2 -v0 -isatellites/viewer -ilib/time/src -ilib/space/src -outputdir _dev/bench/o-hs satellites/viewer/bench/Bench.hs -o _dev/bench/bin/hs-native
  g++ -O2 -o _dev/bench/bin/cpp-native satellites/viewer/bench/bench.cpp _dev/ref/cpp/SGP4.cpp -I_dev/ref/cpp
  g++ --version | head -1
  chown -R $OWNER _dev/bench'
docker run --rm -e OWNER=$U -v "$PWD":/w -w /w demos-build sh -c '
  . /root/.ghc-wasm/env
  wasm32-wasi-ghc --version
  wasm32-wasi-ghc -O2 -v0 -isatellites/viewer -ilib/time/src -ilib/space/src -outputdir _dev/bench/o-wasm satellites/viewer/bench/Bench.hs -o _dev/bench/bin/hs.wasm
  /root/.ghc-wasm/wasi-sdk/bin/wasm32-wasi-clang++ -O2 -fno-exceptions -o _dev/bench/bin/cpp.wasm satellites/viewer/bench/bench.cpp _dev/ref/cpp/SGP4.cpp -I_dev/ref/cpp
  /root/.ghc-wasm/wasi-sdk/bin/wasm32-wasi-clang++ --version | head -1
  chown -R $OWNER _dev/bench'
docker run --rm -e OWNER=$U -v "$PWD":/w -w /w/satellites/viewer/bench/rust -e CARGO_TARGET_DIR=/w/_dev/rust-target -e CARGO_HOME=/w/_dev/cargo rust:1 sh -c '
  rustc --version
  rustup target add wasm32-wasip1 >/dev/null 2>&1
  cargo build -q --release && cargo build -q --release --target wasm32-wasip1
  cp /w/_dev/rust-target/release/sgp4-bench /w/_dev/bench/bin/rust-native
  cp /w/_dev/rust-target/wasm32-wasip1/release/sgp4-bench.wasm /w/_dev/bench/bin/rust.wasm
  chown -R $OWNER /w/_dev'
ls -la _dev/bench/bin
