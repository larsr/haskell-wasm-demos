// Loads one of the compiled Haskell programs and runs its main.
// The Dockerfile puts NAME.wasm and NAME.js next to the page that calls run,
// and wasi/ (a library that stands in for an operating system) next to this file.
//
// version is the commit the page was built from: it is added to the
// addresses of the program's files, so that a browser cannot keep an older
// program from its cache for a newer page. The program carries its own commit
// (see stamp-revision.mjs); the page's "source" link (id="source") is set to
// it, so the link always names the program that runs, and says so if the
// page is of another version.
import { WASI, File, OpenFile, ConsoleStdout } from "./wasi/index.js";

export async function run(name, version = "") {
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
  const v = version ? `?v=${encodeURIComponent(version)}` : "";
  const { default: haskellImports } = await import(here(`${name}.js${v}`));
  const exports = {};
  const { module, instance } = await WebAssembly.instantiateStreaming(fetch(here(`${name}.wasm${v}`)), {
    ghc_wasm_jsffi: haskellImports(exports),
    wasi_snapshot_preview1: wasi.wasiImport,
  });
  Object.assign(exports, instance.exports);
  showRevision(module, version);

  wasi.initialize(instance); // starts Haskell's runtime
  await instance.exports.main(); // runs main in Main.hs
}

// The commit in the program's "revision" section, on the page's source link.
function showRevision(module, pageVersion) {
  const [section] = WebAssembly.Module.customSections(module, "revision");
  const link = document.getElementById("source");
  if (!section || !link) return;
  const revision = new TextDecoder().decode(section);
  const short = revision.slice(0, 7);
  link.href = link.href.replace(/\/blob\/[^/]+\//, `/blob/${revision}/`);
  link.textContent = `source ${short}`;
  link.title = `the program running is built from commit ${revision}`;
  if (pageVersion && short !== pageVersion.slice(0, 7)) {
    link.textContent += ` (page ${pageVersion.slice(0, 7)}: reload)`;
    link.title += `, but the page is from ${pageVersion}`;
  }
}
