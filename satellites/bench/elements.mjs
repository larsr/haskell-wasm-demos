// Turns CelesTrak OMM JSON into plain text that the Haskell and C++
// benchmarks can read: one satellite per line,
//   norad year epochdays bstar eccentricity argp incl meananomaly meanmotion node
// (see ommNumbers in web/satellites-data.js, which the pages use too).
//
// Usage: node elements.mjs active.json > active.txt
import { readFileSync } from 'node:fs';
import { ommNumbers } from '../../web/satellites-data.js';

const omm = JSON.parse(readFileSync(process.argv[2], 'utf8'));
console.log(omm.map((o) => [o.NORAD_CAT_ID, ...ommNumbers(o)].map(String).join(' ')).join('\n'));
