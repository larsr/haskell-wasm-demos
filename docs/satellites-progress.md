# Satellites: progress log

Newest first. Plan: [satellites-plan.md](satellites-plan.md).

## 17:20 UTC — Spike works; SGP4 and SDP4 in Haskell pass all of Vallado's test cases

**Milestone 0, spike: done.** Haskell allocates memory with `mallocBytes`, writes 16 000
positions into it every frame, and WebGL2 reads it directly
(`new Float32Array(__exports.memory.buffer, ptr, n)` inside a `foreign import javascript`).
All WebGL calls are Haskell FFI imports. In headless Chromium with software rendering:
computing 16 000 made-up circular orbits takes **1.7 ms per frame** in Haskell-wasm.

**SGP4 + SDP4 in Haskell: done and verified** (`satellites/Sgp4.hs`, ~800 lines, a port of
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
