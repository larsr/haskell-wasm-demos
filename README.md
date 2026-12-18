# Haskell in the browser, compiled to WebAssembly

Three programs written in Haskell, compiled with GHC's WebAssembly backend
and drawn on an HTML canvas:

- [`invaders/Main.hs`](invaders/Main.hs): **Lambda Invaders**, a fixed shooter
  in the style of the 1978 arcade games, with its own pixel art.
  Arrows or A/D move, Space fires, M mutes. On a touch screen the left, middle
  and right of the screen move left, fire and move right.
- [`satellites/`](satellites/): **satellites** on a 3D globe. Orbital elements
  from [CelesTrak](https://celestrak.org/), positions from SGP4 written in Haskell
  ([`Sgp4.hs`](satellites/Sgp4.hs), checked against Vallado's test cases), drawn
  with WebGL2 called from Haskell ([`Main.hs`](satellites/Main.hs)). Drag to turn,
  wheel to zoom, click a satellite for its orbit and ground track. A JavaScript
  version built on globe.gl and satellite.js is at `satellites/js/` for comparison,
  and [`satellites/bench/`](satellites/bench/) compares the speed of SGP4 in Haskell,
  C++, Rust and JavaScript, natively and as WebAssembly.
- [`square/Main.hs`](square/Main.hs): a rotating square.

And a study with interactive graphs:

- [`orbits/`](orbits/): **how well can we predict where a satellite will be?**
  Predictions a week ahead, compared with where the satellites went, and
  [an explanation from the beginning](https://larsr.github.io/haskell-wasm-demos/orbits/about.html).
  The physics is also a Haskell library, [`orbits/hs/`](orbits/hs/), checked against Orekit.

Play them at <https://larsr.github.io/haskell-wasm-demos/> (the square is at
[`square/`](https://larsr.github.io/haskell-wasm-demos/square/), the satellites at
[`satellites/`](https://larsr.github.io/haskell-wasm-demos/satellites/), the study at
[`orbits/`](https://larsr.github.io/haskell-wasm-demos/orbits/)). The "source"
link in the corner of each page goes to the code of the commit it was built from.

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
- `web/` holds the pages and `load.js`, which starts a compiled program.
- `.github/workflows/ci.yml` builds the image for every push and pull request.
  On `main` it pushes the image to the GitHub Container Registry and publishes
  the site to GitHub Pages.
