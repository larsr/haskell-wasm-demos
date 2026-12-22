"""Runs every implementation several times on one data set; prints a table.
Usage: python3 run_all.py ELEMENTS.txt OMM.json JD0 STEPS STEP_MINUTES REPEATS"""
import re, statistics, subprocess, sys, os
txt, omm, jd0, steps, stepmin, reps = sys.argv[1:7]
reps = int(reps)
root = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
args = [jd0, steps, stepmin]
dock = lambda img, cmd: ['docker', 'run', '--rm', '-v', f'{root}:/w', '-w', '/w', img] + cmd
node = lambda wasm: dock('node:24', ['node', '--no-warnings', 'satellites/viewer/bench/wasi-run.mjs', f'/w/_dev/bench/bin/{wasm}', f'/w/{txt}'] + args)
runs = {
  'C++ (Vallado), native g++ -O2': [f'{root}/_dev/bench/bin/cpp-native', txt] + args,
  'Rust sgp4 2.4, native': [f'{root}/_dev/bench/bin/rust-native', txt] + args,
  'Haskell Sgp4.hs, native GHC 9.12 -O2': [f'{root}/_dev/bench/bin/hs-native', txt] + args,
  'C++ (Vallado), wasm clang -O2, Node 24': node('cpp.wasm'),
  'Rust sgp4 2.4, wasm, Node 24': node('rust.wasm'),
  'Haskell Sgp4.hs, wasm GHC 9.14 -O2, Node 24': node('hs.wasm'),
  'satellite.js 7.2 + Emscripten wasm, Node 24': 'JS',
}
def parse(out):
    res = []
    for block in re.split(r'^== ', out, flags=re.M):
        m = re.search(r'propagate .*\(([\d.]+) ns per call', block)
        i = re.search(r'init +([\d.]+) ms', block)
        c = re.search(r'checksum +(\S+) km, errors (\d+)', block)
        if m: res.append((block.split('\n')[0], float(m.group(1)), float(i.group(1)), c.group(1), c.group(2)))
    return res
results = {}
for name, cmd in runs.items():
    for r in range(reps):
        if cmd == 'JS':
            out = subprocess.run(dock('node:24', ['sh', '-c', f'cd _dev/bench && node bench-js.mjs /w/{omm} {" ".join(args)} 4']), capture_output=True, text=True).stdout
            for title, ns, init, cs, err in parse(out):
                results.setdefault(title, []).append((ns, init, cs, err))
        else:
            out = subprocess.run(cmd, capture_output=True, text=True).stdout
            for _, ns, init, cs, err in parse(out):
                results.setdefault(name, []).append((ns, init, cs, err))
print(f'| Implementation | ns per propagation (median of {reps}) | min–max | init ms | checksum | errors |')
print('|---|---:|---:|---:|---:|---:|')
for name, rs in results.items():
    ns = [r[0] for r in rs]; init = statistics.median(r[1] for r in rs)
    print(f'| {name} | {statistics.median(ns):.0f} | {min(ns):.0f}–{max(ns):.0f} | {init:.1f} | {rs[0][2]} | {rs[0][3]} |')
