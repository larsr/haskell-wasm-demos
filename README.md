# Haskell in the browser, compiled to WebAssembly

## Satellites

The main project: where are the satellites, and how well can we predict where
they will be?

- [`satellites/viewer/`](satellites/viewer/): **the satellites on a 3D globe**.
  Orbital elements from [CelesTrak](https://celestrak.org/), positions from
  SGP4 written in Haskell ([`Sgp4.hs`](satellites/viewer/Sgp4.hs), checked
  against Vallado's test cases), drawn with WebGL2 called from Haskell
  ([`Main.hs`](satellites/viewer/Main.hs)). Drag to turn, wheel to zoom, click
  a satellite for its orbit and ground track. A JavaScript version built on
  globe.gl and satellite.js is there for comparison, and
  [`bench/`](satellites/viewer/bench/) compares the speed of SGP4 in Haskell,
  C++, Rust and JavaScript, natively and as WebAssembly.
- [`satellites/predictions/`](satellites/predictions/): **how well can we
  predict where a satellite will be?** Predictions a week ahead, compared with
  where the satellites went, with interactive graphs and
  [an explanation from the beginning](https://larsr.github.io/haskell-wasm-demos/satellites/predictions/about.html).
  The physics is a Haskell library, [`hs/`](satellites/predictions/hs/),
  checked against Orekit. Its downloads and results (12 GB) are not in git;
  the scripts in [`src/`](satellites/predictions/src/) fetch and make them.

## Demos

Two small programs, made to get Haskell running in the browser:

- [`demos/invaders/`](demos/invaders/Main.hs): **Lambda Invaders**, a fixed shooter
  in the style of the 1978 arcade games, with its own pixel art.
  Arrows or A/D move, Space fires, M mutes. On a touch screen the left, middle
  and right of the screen move left, fire and move right.
- [`demos/square/`](demos/square/Main.hs): a rotating square.

Try them at <https://larsr.github.io/haskell-wasm-demos/>: the game is at the
top, the square at [`square/`](https://larsr.github.io/haskell-wasm-demos/square/),
the globe at [`satellites/`](https://larsr.github.io/haskell-wasm-demos/satellites/)
and the predictions at
[`satellites/predictions/`](https://larsr.github.io/haskell-wasm-demos/satellites/predictions/).
The "source" link in the corner of each page goes to the code of the commit it
was built from.

## Run it locally

With the image that CI builds from `main`:

    docker run --rm -p 127.0.0.1:8080:80 ghcr.io/larsr/haskell-wasm-demos

Each commit on `main` is also tagged `sha-<full commit id>`.

Or build it yourself (the first build installs GHC for WebAssembly and takes a
while):

    REVISION=$(git rev-parse HEAD) docker compose up --build

Then open <http://localhost:8080/>.

## How it fits together

- `Dockerfile` installs GHC for WebAssembly, compiles the programs, and puts
  the site together. Its `site` stage holds only the finished files; the last
  stage serves them with nginx.
- Each program's page sits beside its code; `web/load.js` starts a compiled
  program.
- `.github/workflows/ci.yml` builds the image for every push and pull request.
  On `main` it pushes the image to the GitHub Container Registry and publishes
  the site to GitHub Pages.
