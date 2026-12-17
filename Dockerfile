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

# The library that gives Haskell's runtime its system calls in the browser.
RUN . /root/.ghc-wasm/env \
 && npm install --prefix /wasi @bjorn3/browser_wasi_shim@0.4.2

WORKDIR /src
COPY square/Main.hs square/Main.hs
COPY invaders/Main.hs invaders/Main.hs

# For each program:
# 1. Compile to a library (no main of its own) that exports "main".
# 2. Collect the JavaScript pieces from Main.hs in NAME.js.
RUN . /root/.ghc-wasm/env \
 && mkdir -p /out \
 && for p in square invaders; do \
      wasm32-wasi-ghc -O2 -Wall -outputdir /tmp/$p $p/Main.hs -o /out/$p.wasm \
        -no-hs-main -optl-mexec-model=reactor -optl-Wl,--export=main \
      && "$(wasm32-wasi-ghc --print-libdir)/post-link.mjs" -i /out/$p.wasm -o /out/$p.js \
      || exit 1; \
    done

# The site: the game at the top, the square in square/.
COPY web /web
# Where the pages' "source" links point: the repository and the commit that
# was built. CI passes the commit; a local build links to the main branch.
ARG REPO_URL=https://github.com/larsr/haskell-wasm-demos
ARG REVISION=main
RUN mkdir -p /site/square \
 && cp -r /wasi/node_modules/@bjorn3/browser_wasi_shim/dist /site/wasi \
 && cp /web/load.js /site/ \
 && cp /out/invaders.wasm /out/invaders.js /site/ \
 && cp /out/square.wasm /out/square.js /site/square/ \
 && version=$(echo "$REVISION" | cut -c1-7) \
 && for page in invaders:index.html square:square/index.html; do \
      sed -e "s|@SOURCE@|$REPO_URL/blob/$REVISION|g" -e "s|@VERSION@|$version|g" \
        "/web/${page%%:*}.html" > "/site/${page#*:}" || exit 1; \
    done

# Stage 2: only the finished files. CI publishes these to GitHub Pages.
FROM scratch AS site
COPY --from=build /site /

# Stage 3 (the default): a small web server with the finished files.
FROM nginx:alpine
COPY --from=site / /usr/share/nginx/html
