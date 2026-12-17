# Stage 1: install GHC for WebAssembly and compile Main.hs.
FROM ubuntu:26.04 AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential ca-certificates curl git jq unzip xz-utils zstd \
 && rm -rf /var/lib/apt/lists/*

# The official installer, from its GitHub mirror, fixed to one version so that
# the build gives the same result next time. Installs GHC 9.14 in /root/.ghc-wasm.
ARG INSTALLER=6e9d734da53488b229f9340ab90a96a26e2ea621
RUN git init -q /tmp/installer \
 && cd /tmp/installer \
 && git fetch --depth 1 https://github.com/haskell-wasm/ghc-wasm-meta "$INSTALLER" \
 && git checkout -q FETCH_HEAD \
 && FLAVOUR=9.14 ./setup.sh

# The library that gives Haskell's runtime its system calls in the browser.
RUN . /root/.ghc-wasm/env \
 && npm install --prefix /wasi @bjorn3/browser_wasi_shim@0.4.2

WORKDIR /src
COPY Main.hs .

# 1. Compile to a library (no main of its own) that exports "main".
# 2. Collect the JavaScript pieces from Main.hs in square.js.
RUN . /root/.ghc-wasm/env \
 && mkdir /site \
 && wasm32-wasi-ghc -O2 -Wall Main.hs -o /site/square.wasm \
      -no-hs-main -optl-mexec-model=reactor -optl-Wl,--export=main \
 && "$(wasm32-wasi-ghc --print-libdir)/post-link.mjs" \
      -i /site/square.wasm -o /site/square.js \
 && cp -r /wasi/node_modules/@bjorn3/browser_wasi_shim/dist /site/wasi

# Stage 2: a small web server with only the finished files.
FROM nginx:alpine
COPY --from=build /site /usr/share/nginx/html
COPY web/index.html /usr/share/nginx/html/index.html
