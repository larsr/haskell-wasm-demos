# Satellites: progress log

Newest first. Plan: [satellites-plan.md](satellites-plan.md).

## 17:55 UTC — Both versions run; first benchmarks (on test data)

**The Haskell version works** (`satellites/viewer/Main.hs` + `Sgp4.hs`, now `lib/space/src/Space/Sgp4.hs`; only `base`): textured Earth
with day and night from the Sun's position, all satellites coloured by kind of orbit, drag
to turn, wheel to zoom, click a satellite for its orbit (blue) and ground track (orange),
name, height, period, position; time at 1×, 60×, 600×; group menu; live data button.
Every satellite gets an exact SGP4 position in turn, as many as fit in 4 ms per frame; in
between the graphics card moves each one on along its velocity (a few frames at most).

**The JavaScript version works too** (globe.gl + satellite.js, `/satellites/js/`), and the
Dockerfile builds both. All of this is committed locally on a branch `satellites`; nothing
is pushed.

**Benchmark, propagation only**, all implementations on the same input (13 200 satellites
made from Vallado's test elements, which are heavy on deep-space orbits; the real catalogue
comes after 19:00), 100 time steps, median of 3 runs, AMD EPYC 9554:

| Implementation | ns per propagation |
|---|---:|
| Rust `sgp4` 2.4, native | 373 |
| C++ (Vallado's reference), native g++ -O2 | 404 |
| Rust `sgp4` 2.4 → wasm, Node 22 | 441 |
| C++ → wasm (clang, wasi-sdk), Node 22 | 452 |
| satellite.js's own C++ → wasm (Emscripten), 1 thread | 466 |
| **Haskell → native, GHC 9.12 -O2** | **777** |
| **Haskell → wasm, GHC 9.14 -O2, Node 22** | **796** |
| satellite.js, plain JavaScript | 932 |
| satellite.js's C++ → wasm, 4 threads | 227 |

So Haskell compiled to WebAssembly is about 1.8× slower than C++ or Rust compiled to
WebAssembly, and a bit faster than satellite.js's JavaScript. Remarkably, GHC's wasm code is
as fast as GHC's native x86 code; C and Rust lose ~10–20% going to wasm.
All implementations agree to well under a millimetre where they compute the same thing (Rust's
crate rejects fewer odd orbits, so its error count and checksum differ).

**Two things learned about GHC's WebAssembly output:**
- *Laziness costs much more in wasm.* The first, lazy, Sgp4.hs took 1 970 ns per call in
  wasm, 2.4× slower than native. `{-# LANGUAGE Strict #-}` on that one module brought wasm
  to 800 ns (native barely changed) with identical numbers.
- *Inlining can explode code size.* The first build of Main.hs was 5.9 MB of wasm; GHC
  inlined the per-frame function into main, which multiplied its code. One `NOINLINE` brought
  it to 2.8 MB (Lambda Invaders is 2.2 MB).

**Next:** at ~19:05 UTC fetch the real catalogue once (active, stations, visual, gnss), commit
it, rerun the benchmarks on it, check every satellite against satellite.js, and measure whole
frames in a browser.

## 17:20 UTC — Spike works; SGP4 and SDP4 in Haskell pass all of Vallado's test cases

**Milestone 0, spike: done.** Haskell allocates memory with `mallocBytes`, writes 16 000
positions into it every frame, and WebGL2 reads it directly
(`new Float32Array(__exports.memory.buffer, ptr, n)` inside a `foreign import javascript`).
All WebGL calls are Haskell FFI imports. In headless Chromium with software rendering:
computing 16 000 made-up circular orbits takes **1.7 ms per frame** in Haskell-wasm.

**SGP4 + SDP4 in Haskell: done and verified** (`satellites/viewer/Sgp4.hs`, now `lib/space/src/Space/Sgp4.hs`, ~800 lines, a port of
satellite.js 7.2, no packages beyond `base`).

- Vallado's 33 test satellites (near-Earth, deep space, resonant, Lyddane, decaying), 710
  positions: largest difference from the published values **0.12 mm**; all but one case
  within 0.008 mm, which is the precision the reference prints.
- The one error case (33334, perturbed eccentricity out of range) fails the same way as
  satellite.js.
- Deep space (SDP4) came first time, so it moved ahead of the benchmarks in the plan.

Details worth knowing:
- C's `fmod` and `atan2` are imported through the FFI. Haskell's own `mod'` and `atan2` round
  differently, and the goal is to match the reference bit for bit where possible.
- Unary minus and the order of additions were checked against the JavaScript, since
  `a + (b + c)` and `(a + b) + c` differ in floating point (`x += a + b` in JS adds
  the sum).
- The reference keeps the deep-space integrator's state between calls. The Haskell version
  is pure and always integrates from the epoch; this gives the same numbers, because the
  steps are always 720 minutes from the epoch. Cost: a few steps per day since the epoch.

**Waiting for:** CelesTrak only allows one download per group per 2 hours, and I used it
this afternoon while checking the API. The snapshot (`active`, ~16 000 objects) will be
fetched after the next update (~19:00 UTC). Until then the benchmarks run on test data.

**Found on the way:** satellite.js 7.2 now also ships Vallado's C++ compiled to WebAssembly
with Emscripten (single- and multi-threaded "BulkPropagator"). That gives a free
"C++ → wasm" contestant in the benchmark, next to plain satellite.js.
