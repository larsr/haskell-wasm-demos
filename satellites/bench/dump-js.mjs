// DUMP for satellite.js: node dump-js.mjs OMM.json JD
import { readFileSync } from 'node:fs';
import * as sat from 'satellite.js';
const [file, jds] = process.argv.slice(2);
for (const o of JSON.parse(readFileSync(file, 'utf8'))) {
  const r = sat.json2satrec(o); const p = sat.sgp4(r, (Number(jds) - r.jdsatepoch) * 1440.0);
  console.log(o.NORAD_CAT_ID, p && r.error === 0 ? `0 ${p.position.x} ${p.position.y} ${p.position.z}` : 'err');
}
