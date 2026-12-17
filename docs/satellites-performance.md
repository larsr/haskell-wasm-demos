# Satellites: how fast is SGP4 in Haskell, and why

Measured 17 December 2026 on an AMD EPYC 9554 (4 cores of a virtual machine), on CelesTrak's
`active` group downloaded that day: 16 963 objects, 16 178 of them in low orbit. Each run
propagates every satellite to 100 times, one minute apart; the table gives the median of 5 runs.
Scripts: [`satellites/bench/`](../satellites/bench/) (`build_all.sh`, `run_all.py`).

## Results

| Implementation | ns per propagation |
|---|---:|
| Rust `sgp4` 2.4, native | 294 |
| C++ (Vallado's reference), native, g++ 12 -O2 | 326 |
| *Haskell, native, GHC 9.12 -O2 -fllvm (LLVM 15)* | *314* |
| **Haskell, native, GHC 9.12 -O2** | **405** |
| Rust `sgp4` 2.4 → wasm, Node 24 | 324 |
| C++ → wasm (clang 21, wasi-sdk), Node 24 | 364 |
| satellite.js's C++ → wasm (Emscripten), 1 thread | 360 |
| **Haskell → wasm, GHC 9.14 -O2, Node 24** | **377** |
| satellite.js 7.2, plain JavaScript, Node 24 | 587 |
| satellite.js's C++ → wasm, 4 threads | 176 |

**Haskell compiled to WebAssembly is within 4% of C++ compiled to WebAssembly, 16% behind
Rust, and 1.6× faster than satellite.js's JavaScript.** Natively, GHC's own code generator is
1.24× slower than g++; with GHC's LLVM backend it is a little faster than g++.

In Chromium, the Haskell page computes all 16 963 satellites in 11.6 ms per frame
(`?budget=all`, headless with software rendering), against about 21 ms for satellite.js in the
JavaScript page (which also converts each position to latitude and longitude for globe.gl). By default it computes as many as fit in 4 ms and lets the graphics card
move the rest along their velocity.

**Correctness.** Every satellite, at the download time, one day and seven days later, compared
with satellite.js: all implementations agree within 0.005 mm. The Haskell wasm build gives
bit-identical positions for 91% of the satellites and differs by at most 0.002 mm. The Haskell
code also matches all of Vallado's published test cases (33 satellites, 710 positions) within
0.12 mm. The Rust crate flags 5 fewer decayed satellites at +7 days.

## Why Haskell was 2× slower, and what fixed it

| Step | wasm | native |
|---|---:|---:|
| First version, lazy | 1 970 | ~850 |
| `{-# LANGUAGE Strict #-}` in `Sgp4.hs` | 557 | 475 |
| `{-# INLINE sgp4 #-}` | 377 | 405 |
| also: sin and cos as one `sincos` call (experiment, not kept) | 477 | 385 |
| also: `-fllvm` (native only) | — | 314 |

(The first two rows are on different data from the rest: test data, and the real catalogue
with Node 22. The step from each row to the next was measured on the same data.)

**1. Laziness, about 2.4× in wasm.** The `where` clauses of `sgp4` bind dozens of
intermediate values and tuples. Lazily, each becomes a thunk: allocated, later entered,
updated, and collected. In WebAssembly this is much dearer than natively (see 4). The
`Strict` extension on this one module removed it without changing a single result.

**2. Continuations called as unknown functions, about 1.4× in wasm and 1.2× natively.**
`sgp4` returns its result through a continuation, `success x y z vx vy vz`, so that nothing
needs to be allocated. That only works when GHC can see the continuation. `sgp4` was too big
to be inlined, so every caller passed a closure. The Cmm (GHC's low-level code) of the
non-inlined `$wsgp4` shows what it costs per call:
- it copies all 35 fields of the `Satrec` record (280 bytes) from the heap onto the Haskell
  stack before it starts;
- it evaluates the continuations' closures (the `Strict` extension makes even function
  arguments strict);
- it calls `success` through `stg_ap_pppppp_fast`, the runtime's generic "apply to six
  pointers" path, with each Double boxed in a newly allocated `D#`; those boxes are then
  garbage collected.

Callgrind counts natively, per propagation: 3 521 instructions for Haskell against 2 537 for
C++, of which about 460 were in runtime routines (`stg_ap_*`, thunk update frames, black
holes, the garbage collector) and another 776 were allocating `D#` boxes and the code next to
them. `INLINE sgp4` lets GHC see the continuation at each call site. It then passes the six
Doubles in registers and allocates nothing. The program didn't get bigger, because it
calls `sgp4` in only three places.

**3. C fuses sin and cos; Haskell can't (about 5% natively, nothing in wasm).** g++ turns
each `sin(x)`, `cos(x)` pair into one `sincos` call (7 in `sgp4`). In Callgrind the C++ spends
about 1 200 instructions per propagation in sine and cosine; Haskell spent 1 550. GHC has no
`sincos` primitive. Calling C's `sincos` through the FFI with a buffer gained 5% natively
but lost 27% in wasm, where the FFI and buffer traffic cost more than it saves. clang
doesn't fuse them for wasm either (the profile of the C++ wasm shows separate `sin` and
`cos`). That is one reason Haskell and C++ are so close in wasm. Not kept.

**4. What is left, seen in the WebAssembly.** Disassembled with `wasm-tools print`, GHC's
output has three traits that clang's doesn't:
- *GHC's virtual registers are wasm globals*, not locals: `$__Sp`, `$__Hp`, `$__R1`,
  `$__D1`… In the old `sgp4` entry, 92 of 269 instructions were `global.get` or `global.set`.
  clang's `sgp4` uses 504 `local.get`/`local.set` and 3 global accesses. The engine can keep
  locals in machine registers; globals live in memory.
- *Every Cmm jump goes through a trampoline.* GHC's wasm code doesn't use wasm tail calls
  (no `return_call` in the module). Each function returns the next one to run to a loop in
  the runtime, `StgRun`, which calls it with `call_indirect`. Each continuation, return and
  unknown call costs a round trip through it. Before the fixes, `StgRun` alone took 15% of
  the time; after them, 6%.
- *Live values are kept on the Haskell stack in memory* when code is split into pieces: the
  non-inlined version had 1 593 stores to `Sp` in `Sgp4`'s Cmm.

V8's sampling profiler (`node --cpu-prof`) shows where the time now goes in Haskell wasm:
about 53% in the C maths library (sin, cos, atan2, pow, fmod: wasi-libc, the same as the C++
build), about 23% in `sgp4`'s own code, 6% in the `StgRun` trampoline, and about 4% in what
remains of laziness and garbage collection. For the C++ wasm build the split is 53% maths
library and 34% `sgp4`.

**Native.** GHC's native code generator is the main remaining cost natively. The same code
through LLVM (`-fllvm`) takes 314 ns, against 405 ns, and beats g++ -O2. GHC's WebAssembly
backend has no LLVM option: it is its own code generator, which is why its output looks the
way 4 describes.

## What this means for writing fast Haskell for WebAssembly

- Make numeric code strict (`Strict` or bang patterns). Laziness costs twice as much in wasm.
- Use continuation-passing style only where GHC can inline the function. Otherwise every
  call allocates a box for each result.
- Check sizes too: inlining a large frame function into `main` made the program 7.4 MB
  instead of 2.8 MB. One `NOINLINE` fixed that.
- After those changes, the maths library takes half the time, and Haskell runs as fast as
  C++ in WebAssembly.
