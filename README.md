# Haskell in the browser, compiled to WebAssembly

Two small programs written in Haskell, compiled with GHC's WebAssembly backend
and drawn on an HTML canvas:

- [`invaders/Main.hs`](invaders/Main.hs): **Lambda Invaders**, a fixed shooter
  in the style of the 1978 arcade games, with its own pixel art.
  Arrows or A/D move, Space fires, M mutes. On a touch screen the left, middle
  and right of the screen move left, fire and move right.
- [`square/Main.hs`](square/Main.hs): a rotating square.

Play them at <https://larsr.github.io/haskell-wasm-demos/> (the square is at
[`square/`](https://larsr.github.io/haskell-wasm-demos/square/)). The "source"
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

- `Dockerfile` installs GHC for WebAssembly, compiles both programs, and puts
  the site together. Its `site` stage holds only the finished files; the last
  stage serves them with nginx.
- `web/` holds the pages and `load.js`, which starts a compiled program.
- `.github/workflows/ci.yml` builds the image for every push and pull request.
  On `main` it pushes the image to the GitHub Container Registry and publishes
  the site to GitHub Pages.
