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
# there to compare with: exactly the versions in web/packages/package-lock.json
# (checked against its checksums), and none of their install scripts run.
COPY web/packages/package.json web/packages/package-lock.json /deps/
RUN . /root/.ghc-wasm/env \
 && cd /deps && npm ci --ignore-scripts --no-audit --no-fund

WORKDIR /src
COPY demos/square/Main.hs square/Main.hs
COPY demos/invaders/Main.hs invaders/Main.hs
COPY satellites/viewer/*.hs satellites/
COPY lib lib

# For each program:
# 1. Compile to a library (no main of its own) that exports "main", with the
#    sources of the libraries in lib/ (cabal is not used here: they need only
#    base, which comes with the compiler).
# 2. Collect the JavaScript pieces from Main.hs in NAME.js.
RUN . /root/.ghc-wasm/env \
 && mkdir -p /out \
 && for p in square invaders satellites; do \
      wasm32-wasi-ghc -O2 -Wall -i$p $(for l in lib/*/src; do printf -- "-i%s " $l; done) -outputdir /tmp/$p $p/Main.hs -o /out/$p.wasm \
        -no-hs-main -optl-mexec-model=reactor -optl-Wl,--export=main \
      && "$(wasm32-wasi-ghc --print-libdir)/post-link.mjs" -i /out/$p.wasm -o /out/$p.js \
      || exit 1; \
    done

# The site: the game at the top, the square in square/, the satellite viewer
# in satellites/ with its JavaScript version in satellites/js/, and the study
# of satellite predictions (finished pages and data, nothing to compile) in
# satellites/predictions/. The old address orbits/ forwards there.
COPY web/load.js web/stamp-revision.mjs /web/
COPY demos/invaders/index.html /web/invaders.html
COPY demos/square/index.html /web/square.html
COPY satellites/viewer/web /web/satellites
COPY satellites/viewer/data /satellite-data
COPY satellites/predictions/web /predictions
COPY satellites/predictions/moved /moved
# Where the pages' "source" links point: the repository and the commit that
# was built. CI passes the commit; a local build links to the main branch.
ARG REPO_URL=https://github.com/larsr/haskell-wasm-demos
ARG REVISION=main
RUN mkdir -p /site/square /site/satellites/js/lib /site/orbits \
 && cp -r /deps/node_modules/@bjorn3/browser_wasi_shim/dist /site/wasi \
 && cp /web/load.js /site/ \
 && cp /out/invaders.wasm /out/invaders.js /site/ \
 && cp /out/square.wasm /out/square.js /site/square/ \
 && cp /out/satellites.wasm /out/satellites.js /web/satellites/satellites-data.js /site/satellites/ \
 && cp -r /satellite-data /site/satellites/data && rm /site/satellites/data/README.md /site/satellites/data/fetch.sh /site/satellites/data/fetch_catalogue.py \
 && cp /deps/node_modules/globe.gl/dist/globe.gl.min.js /site/satellites/js/lib/ \
 && cp -r /deps/node_modules/satellite.js/dist /site/satellites/js/lib/satellite.js \
 && find /site/satellites/js/lib -name '*.d.ts' -delete \
 && cp -r /predictions /site/satellites/predictions \
 && cp /moved/index.html /site/orbits/index.html && cp /moved/index.html /site/orbits/about.html \
 && . /root/.ghc-wasm/env \
 && for w in /site/invaders.wasm /site/square/square.wasm /site/satellites/satellites.wasm; do \
      node /web/stamp-revision.mjs "$w" "$REVISION" || exit 1; \
    done \
 && version=$(echo "$REVISION" | cut -c1-7) \
 && for page in invaders:index.html square:square/index.html \
                satellites/index:satellites/index.html satellites/js:satellites/js/index.html; do \
      sed -e "s|@SOURCE@|$REPO_URL/blob/$REVISION|g" -e "s|@VERSION@|$version|g" \
        "/web/${page%%:*}.html" > "/site/${page#*:}" || exit 1; \
    done \
 && sed -i -e "s|@SOURCE@|$REPO_URL/blob/$REVISION|g" -e "s|@VERSION@|$version|g" \
      /site/satellites/predictions/index.html /site/satellites/predictions/about.html

# Stage 2: only the finished files. CI publishes these to GitHub Pages.
FROM scratch AS site
COPY --from=build /site /

# Stage 3 (the default): a small web server with the finished files.
FROM nginx:alpine
COPY --from=site / /usr/share/nginx/html
