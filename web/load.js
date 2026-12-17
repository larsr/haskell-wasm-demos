// Loads one of the compiled Haskell programs and runs its main.
// The Dockerfile puts NAME.wasm and NAME.js next to the page that calls run,
// and wasi/ (a library that stands in for an operating system) next to this file.
import { WASI, File, OpenFile, ConsoleStdout } from "./wasi/index.js";

export async function run(name) {
  const here = (file) => new URL(file, document.baseURI);

  // Haskell's runtime expects stdin, stdout and stderr. Output goes to the console.
  const wasi = new WASI([], [], [
    new OpenFile(new File([])),
    ConsoleStdout.lineBuffered((line) => console.log(line)),
    ConsoleStdout.lineBuffered((line) => console.error(line)),
  ]);

  // NAME.js holds the JavaScript pieces of the Haskell program. They need the
  // program's exports, which exist only after loading, so they are given an
  // empty object that is filled in afterwards.
  const { default: haskellImports } = await import(here(`${name}.js`));
  const exports = {};
  const { instance } = await WebAssembly.instantiateStreaming(fetch(here(`${name}.wasm`)), {
    ghc_wasm_jsffi: haskellImports(exports),
    wasi_snapshot_preview1: wasi.wasiImport,
  });
  Object.assign(exports, instance.exports);

  wasi.initialize(instance); // starts Haskell's runtime
  await instance.exports.main(); // runs main in Main.hs
}
