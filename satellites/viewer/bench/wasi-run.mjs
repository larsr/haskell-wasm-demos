// Runs a WASI command program (the Haskell or C++ benchmark compiled to
// WebAssembly) in Node, i.e. on V8, the engine Chromium uses.
// Usage: node wasi-run.mjs program.wasm args...
import { readFile } from 'node:fs/promises';
import { WASI } from 'node:wasi';
import { argv } from 'node:process';

const wasi = new WASI({ version: 'preview1', args: argv.slice(2), env: process.env, preopens: { '/': '/' } });
const module = await WebAssembly.compile(await readFile(argv[2]));
const instance = await WebAssembly.instantiate(module, wasi.getImportObject());
wasi.start(instance);
