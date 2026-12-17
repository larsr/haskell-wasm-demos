// Speed of satellite.js on the same input and times as Bench.hs:
//  1. its JavaScript SGP4, one call per satellite and time;
//  2. its BulkPropagator: Vallado's C++ compiled to WebAssembly with
//     Emscripten, single-threaded and multi-threaded.
//
// Usage: node bench-js.mjs OMM.json JD0 STEPS STEP_MINUTES [threads]
import { readFileSync } from 'node:fs';
import * as sat from 'satellite.js';

const [file, jd0s, stepsS, stepMinS, threadsS] = process.argv.slice(2);
const jd0 = Number(jd0s), steps = Number(stepsS), stepDays = Number(stepMinS) / 1440;
const omm = JSON.parse(readFileSync(file, 'utf8'));
const report = (name, init, prop, calls, checksum, errors) => {
  console.log(`== ${name}`);
  console.log(`init        ${init.toFixed(3).padStart(10)} ms  (${(init * 1e3 / omm.length).toFixed(3)} us per satellite)`);
  console.log(`propagate   ${prop.toFixed(3).padStart(10)} ms  (${(prop * 1e6 / calls).toFixed(1)} ns per call, ${(calls / prop / 1e3).toFixed(2)} million calls/s)`);
  console.log(`checksum    ${checksum.toFixed(6)} km, errors ${errors}`);
};

// 1. JavaScript
let t0 = performance.now();
const satrecs = omm.map((o) => sat.json2satrec(o));
let t1 = performance.now();
let checksum = 0, errors = 0;
for (let s = 0; s < steps; s++) {
  const jd = jd0 + s * stepDays;
  for (const r of satrecs) {
    const p = sat.sgp4(r, (jd - r.jdsatepoch) * 1440.0);
    if (p && r.error === 0) checksum += p.position.x + p.position.y + p.position.z;
    else errors++;
  }
}
let t2 = performance.now();
report('satellite.js (JavaScript)', t1 - t0, t2 - t1, satrecs.length * steps, checksum, errors);

// 2. WebAssembly (Emscripten), through BulkPropagator
const dates = [];
for (let s = 0; s < steps; s++) dates.push(new Date(Math.round((jd0 + s * stepDays - 2440587.5) * 86400000)));
for (const [name, make] of [
  ['satellite.js BulkPropagator (C++ wasm, 1 thread)', () => sat.createSingleThreadRuntime()],
  [`satellite.js BulkPropagator (C++ wasm, ${threadsS || 4} threads)`, () => sat.createMultiThreadRuntime({ threads: Number(threadsS || 4) })],
]) {
  const runtime = await make();
  t0 = performance.now();
  const propagator = new sat.BulkPropagator({
    runtime, calculators: [new sat.EciBaseCalculator()], satRecsCount: satrecs.length, datesCount: steps,
  });
  propagator.setSatRecs(satrecs);
  propagator.setDates(dates);
  t1 = performance.now();
  await propagator.run();
  t2 = performance.now();
  const raw = propagator.getRawOutput().eci;
  const position = raw.position ?? raw[0] ?? raw;
  let sum = 0, bad = 0;
  for (let i = 0; i < satrecs.length * steps; i++) {
    const x = position[3 * i], y = position[3 * i + 1], z = position[3 * i + 2];
    if (Number.isFinite(x)) sum += x + y + z; else bad++;
  }
  report(name, t1 - t0, t2 - t1, satrecs.length * steps, sum, bad);
  propagator.dispose();
  runtime.dispose?.();
}
