# Stage 1: install GHC for WebAssembly and compile the programs.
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

# The library that gives Haskell's runtime its system calls in the browser,
# and the libraries of the JavaScript version of the satellites, which is
# there to compare with.
RUN . /root/.ghc-wasm/env \
 && npm install --prefix /wasi @bjorn3/browser_wasi_shim@0.4.2 \
 && npm install --prefix /js globe.gl@2.46.2 satellite.js@7.2.0

WORKDIR /src
COPY square/Main.hs square/Main.hs
COPY invaders/Main.hs invaders/Main.hs
COPY satellites/Main.hs satellites/Sgp4.hs satellites/

# For each program:
# 1. Compile to a library (no main of its own) that exports "main".
# 2. Collect the JavaScript pieces from Main.hs in NAME.js.
RUN . /root/.ghc-wasm/env \
 && mkdir -p /out \
 && for p in square invaders satellites; do \
      wasm32-wasi-ghc -O2 -Wall -i$p -outputdir /tmp/$p $p/Main.hs -o /out/$p.wasm \
        -no-hs-main -optl-mexec-model=reactor -optl-Wl,--export=main \
      && "$(wasm32-wasi-ghc --print-libdir)/post-link.mjs" -i /out/$p.wasm -o /out/$p.js \
      || exit 1; \
    done

# The site: the game at the top, the square in square/, the satellites in
# satellites/ with their JavaScript version in satellites/js/, and the study
# of orbit predictions (finished pages and data, nothing to compile) in orbits/.
COPY web /web
COPY satellites/data /satellite-data
COPY orbits/web /orbits
# Where the pages' "source" links point: the repository and the commit that
# was built. CI passes the commit; a local build links to the main branch.
ARG REPO_URL=https://github.com/larsr/haskell-wasm-demos
ARG REVISION=main
RUN mkdir -p /site/square /site/satellites/js/lib \
 && cp -r /wasi/node_modules/@bjorn3/browser_wasi_shim/dist /site/wasi \
 && cp /web/load.js /site/ \
 && cp /out/invaders.wasm /out/invaders.js /site/ \
 && cp /out/square.wasm /out/square.js /site/square/ \
 && cp /out/satellites.wasm /out/satellites.js /web/satellites-data.js /site/satellites/ \
 && cp -r /satellite-data /site/satellites/data && rm /site/satellites/data/README.md /site/satellites/data/fetch.sh \
 && cp /js/node_modules/globe.gl/dist/globe.gl.min.js /site/satellites/js/lib/ \
 && cp -r /js/node_modules/satellite.js/dist /site/satellites/js/lib/satellite.js \
 && find /site/satellites/js/lib -name '*.d.ts' -delete \
 && version=$(echo "$REVISION" | cut -c1-7) \
 && for page in invaders:index.html square:square/index.html \
                satellites:satellites/index.html satellites-js:satellites/js/index.html; do \
      sed -e "s|@SOURCE@|$REPO_URL/blob/$REVISION|g" -e "s|@VERSION@|$version|g" \
        "/web/${page%%:*}.html" > "/site/${page#*:}" || exit 1; \
    done \
 && cp -r /orbits /site/orbits \
 && sed -i -e "s|@SOURCE@|$REPO_URL/blob/$REVISION|g" -e "s|@VERSION@|$version|g" \
      /site/orbits/index.html /site/orbits/about.html

# Stage 2: only the finished files. CI publishes these to GitHub Pages.
FROM scratch AS site
COPY --from=build /site /

# Stage 3 (the default): a small web server with the finished files.
FROM nginx:alpine
COPY --from=site / /usr/share/nginx/html
