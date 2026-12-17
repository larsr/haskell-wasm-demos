# Satellites on a 3D globe — plan (draft 2, after review)

A third program in this repository, served at `/satellites/`. It downloads the orbital elements
of known satellites, computes where they are, and draws them and their orbits on a globe that
you can turn, zoom and click. It is also a test bench for how fast GHC's WebAssembly code is.

Draft 1 was reviewed by a separate agent; the changes it led to are listed at the end.

## 1. The pieces

| Piece | What it does |
|---|---|
| Data | Orbital elements per satellite: from ~30 (space stations) to ~16 000 (all active) |
| Propagator | Elements + time → position and velocity. The elements are made for one model, SGP4 (with its deep-space part, SDP4, for orbits longer than 225 minutes: GNSS, geostationary, Molniya) |
| Frames | SGP4 gives positions in TEME, an inertial frame. Turning it by Greenwich mean sidereal time (GMST, IAU-82) gives Earth-fixed coordinates; polar motion (~10 m) is ignored |
| Renderer | Earth with a picture on it, thousands of points, orbit lines, 60 frames per second |
| Interaction | Drag to turn, wheel to zoom, click to pick, time running faster or slower, choice of group |

## 2. Data

**CelesTrak**, e.g. `https://celestrak.org/NORAD/elements/gp.php?GROUP=stations&FORMAT=json`.
Checked: it allows fetching from any web page (`Access-Control-Allow-Origin: *`) and gives JSON
in the standard OMM layout. Sizes: `stations` ~30 objects, `visual` and `gnss` 64 KB each,
`starlink` 4.7 MB, `active` 7.1 MB.

Its rules shape the design. The data changes every 2 hours; downloading the same group again
from the same address within that time gets an HTTP 403, and addresses with many errors are
put in its firewall. So:

- **A dated snapshot is committed to the repository** (with credit to CelesTrak) and refreshed by
  hand. It is the fallback when live data is unavailable, and the fixed input for all
  benchmarks. CI does *not* download anything (it runs on pull requests too, and GitHub's
  shared addresses may already be blocked).
- **Live data in the browser**, per group, kept in the browser's Cache Storage with its download
  time and not fetched again within 2 hours. (Not `localStorage`: its ~5 MB limit is smaller
  than the `active` group.) Any error stops fetching and shows a message; no retries.
- **The page shows the age and source of the data.** SGP4's error grows by roughly 1–3 km per
  day after the elements' epoch.

## 3. Survey: what exists to build on

### JavaScript

| Library | Licence | Fit |
|---|---|---|
| **globe.gl** 2.46 / three-globe (on three.js) | MIT | High level: points, paths, particles, labels. Has a ready satellites example with satellite.js. ~1 MB minified with three.js. Least code by far. |
| **CesiumJS** 1.148 | Apache-2.0 | Complete virtual globe: time line, orbits (CZML), terrain. Works without a Cesium ion account using the bundled Natural Earth imagery. Several MB to load. The "professional" choice. |
| **three.js** 0.187 | MIT | General 3D (~650 KB minified); globe, camera and picking written by us. |
| Babylon.js, OpenGlobus | Apache-2.0 / MIT | Alternatives to three.js / Cesium. |
| twgl.js, regl | MIT | Thin helpers over raw WebGL. |
| deck.gl GlobeView, MapLibre globe | MIT / BSD | Map-first; not suited to objects far above the surface. |
| Raw WebGL2 (all browsers) / WebGPU (now in all major browsers) | — | Everything by hand. |

Propagation: **satellite.js** 7.2 (MIT, no dependencies), a port of Vallado's reference SGP4/SDP4
that reads OMM JSON directly. (`ootk` is AGPL; not considered.)

### Rust (compiled to WebAssembly)

| Crate | Licence | Fit |
|---|---|---|
| **sgp4** 2.4 | MIT | SGP4/SDP4; Rust side of the speed comparison |
| satkit 0.25 | MIT | SGP4 plus frame conversions |
| **three-d** 0.19 | MIT | Small 3D renderer, WebGL2 in the browser |
| bevy 0.20 | MIT/Apache | Full game engine; large wasm files |
| wgpu 31 | MIT/Apache | Low-level GPU API (WebGPU/WebGL2) |
| glam, nalgebra | MIT/Apache | Vector maths |

### Haskell

- **No SGP4 on Hackage.** The only orbit package, `orbits`, does Kepler orbits only.
- No 3D library that works in the browser with GHC's WebAssembly backend; `gl`/`GLUtil` are for
  desktop OpenGL. `jsaddle`/`jsaddle-dom` has WebGL bindings and a wasm backend, but is heavy.
- ghc-wasm-meta includes `wasm32-wasi-cabal`, so packages like `linear` *could* be used; not using
  them is a choice to keep the build simple. Without cabal: `base`, `containers`, `array`.

## 4. Three ways to build it

| | A. All JavaScript | B. Haskell computes, JS draws | C. All Haskell |
|---|---|---|---|
| Propagation | satellite.js | **Haskell SGP4** (wasm) | **Haskell SGP4** (wasm) |
| Drawing | globe.gl | three.js, fed a Float32Array that Haskell fills | WebGL2 called from Haskell |
| Camera, picking, meshes | globe.gl | three.js | Haskell |
| Our code | ~100 lines JS | SGP4 + ~300 lines JS | SGP4 + ~1500 lines Haskell |
| Dependencies | globe.gl, three, satellite.js | three | none |
| Download | ~1.2 MB JS | ~0.7 MB JS + wasm | wasm only |

**Plan: build A first** (a day's work) as the reference: it is the working answer to "what can
we rely on", the correct picture to compare against, and the JavaScript side of the
benchmarks. **Then C** as the main program, which is what the "reduce dependencies with Haskell"
question asks for. B is the natural middle point and is easy to derive from C if C's drawing
turns out to be too much work.

## 5. How C works

- **Data in:** JavaScript parses JSON (`JSON.parse` is native and fast) and writes the numeric
  fields of all satellites into a block of memory that Haskell allocated, in one pass. Names
  stay in JavaScript. One FFI call, not one per number.
- **Memory shared with JavaScript:** Haskell allocates with `mallocBytes`, so the garbage
  collector never moves it, 4-byte aligned. JavaScript makes a fresh
  `new Float32Array(memory.buffer, ptr, n)` view each time, because the view becomes invalid
  whenever the Haskell heap grows. `bufferSubData` still copies to the GPU; what we avoid is
  creating JavaScript objects per satellite. Positions are stored as Float32 in km (4 mm
  resolution at geostationary height: enough).
- **Drawing:** WebGL2 through Haskell FFI imports: shaders, buffers, a texture, uniforms; probably
  40–60 imports. The Earth picture is NASA's Blue Marble (public domain), ~300 KB.
- **Orbit** of the selected satellite: one revolution in TEME, all of it turned by *today's* GMST:
  a closed ellipse (a circle for geostationary).
  **Ground track:** each point turned by the GMST *of its own time*, then put on the surface:
  a wavy line (a dot for geostationary). Height above ground uses the WGS84 ellipsoid.
- **If Haskell is too slow** to move every satellite every frame: move a slice per frame, or
  compute position and velocity at a lower rate and interpolate (Hermite) in the vertex shader.

## 6. Correctness

- **Vallado's published test cases** (`SGP4-VER.TLE` and its expected output `tcppver.out`, as
  shipped with the MIT-licensed python-sgp4): match to the printed precision, including the
  error codes (decayed, eccentricity out of range).
- **Whole snapshot against satellite.js** at several times (epoch, +1 day, +7 days): report the
  maximum and 99th-percentile difference; expect well under 1 m near epoch. Bit-identical results
  are not expected: `sin`, `atan2` etc. differ slightly between V8 and wasi-libc, and the
  difference grows through deep-space integration.
- Same settings everywhere: WGS72 constants, "improved" operation mode, epoch handled as
  satellite.js's `json2satrec` does.
- The port follows satellite.js (MIT, credited), not Vallado's C++ (licence unclear).

## 7. Performance comparison

Two separate benchmarks:

1. **Kernel:** set up all satellites once (timed separately), then propagate each to many
   times. Same snapshot, times, constants and mode for every implementation. Every result is
   summed into a checksum that is printed, so nothing can be skipped (Haskell laziness, or
   dead-code removal in C/Rust). Warm-up runs first (V8 compiles JS and wasm in several tiers);
   large batches (browsers coarsen the timer); median and spread of repeated runs; Node,
   Chromium and Firefox versions recorded.
2. **Whole frame** in the browser at 1 000 and 16 000 satellites: median, 95th and 99th
   percentile frame time. The percentiles matter because GHC's garbage collector runs on the
   main thread.

Implementations, first round:

| Implementation | Native | Wasm (Node, Chromium, Firefox) |
|---|---|---|
| Haskell (GHC 9.14) | ✓ | ✓ |
| satellite.js | — | (JS) ✓ |
| **C, compiled with clang** (port of the same code) | ✓ | ✓ (wasi-sdk, already in ghc-wasm-meta) |

The C build separates "cost of WebAssembly" from "cost of GHC's code generation", which is the
most telling comparison. Second round, if the first is interesting: Rust `sgp4` native and
wasm; Haskell variants (lists, strict unpacked records, raw `Ptr` storage; checked in GHC's
Core output); with and without `wasm-opt`.

## 8. Milestones (reported as each is done)

0. **Spike (riskiest part first):** Haskell fills 16 000 positions in its own memory;
   WebGL2 draws them as points around a sphere, from Haskell, at 60 frames/s.
1. **Version A** (globe.gl + satellite.js) at `/satellites/js/`, and the committed snapshot.
2. **Haskell SGP4, near-Earth,** passing Vallado's near-Earth cases (native GHC); then on screen
   in C. Deep-space satellites are shown as "not yet".
3. **First benchmarks:** Haskell native/wasm, satellite.js, C native/wasm.
4. **SDP4 (deep space)**, passing all cases.
5. **Version C complete:** picture of the Earth, picking, orbit and ground track, time speed,
   group menu, data age, live data with caching.
6. Into the site and CI; final report with the numbers.

Later, if wanted: Rust and the Haskell variants, search by name, a time slider, Cesium
comparison.

## 9. Risks

- **SDP4 is long and fiddly** (~1 000 lines in the reference): ported function by function and
  tested against satellite.js as we go; it comes after the first benchmarks so they do not wait.
- **WebGL from Haskell** may need many small imports; the spike shows how it feels early.
- **GHC wasm speed** is what we measure; the fallbacks are in section 5.

## 10. What the review changed

- Added the three-way comparison (A/B/C) and build A first as reference and fallback.
- Moved the riskiest part (Haskell ↔ WebGL, memory sharing) to a spike at the start.
- Fixed the memory section: pinned and aligned buffers, fresh views, `bufferSubData` copies anyway.
- Replaced "agree within 1 mm" with Vallado's cases plus error statistics against satellite.js.
- Snapshot committed instead of fetched by CI; Cache Storage instead of `localStorage`; data age shown.
- Defined orbit vs ground track precisely.
- Benchmarks: init timed separately, checksums, warm-up, percentiles, browser versions, and C
  compiled to wasm with clang as the key control.
- Survey: added three-globe, Babylon.js, OpenGlobus, twgl/regl, WebGPU, satkit, jsaddle,
  Cesium without ion; corrected "no packages" (cabal exists, choice not constraint).
- Cut from the first version: search, time slider, Rust, deck.gl.
