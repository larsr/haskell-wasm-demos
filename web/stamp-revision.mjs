// Adds the commit a program was built from to its .wasm file, as a custom
// section named "revision", so that the page can show which version of the
// program it is running (load.js reads it back). Used by the Dockerfile:
//   node stamp-revision.mjs FILE.wasm REVISION
import { readFileSync, writeFileSync } from "node:fs";

const [file, revision] = process.argv.slice(2);
const leb = (n) => { const out = []; do { let b = n & 0x7f; n >>>= 7; if (n) b |= 0x80; out.push(b); } while (n); return out; };
const name = Buffer.from("revision"), text = Buffer.from(revision);
const body = Buffer.concat([Buffer.from(leb(name.length)), name, text]);
const section = Buffer.concat([Buffer.from([0]), Buffer.from(leb(body.length)), body]);
writeFileSync(file, Buffer.concat([readFileSync(file), section]));
