// Checks the satellites viewer in a browser, against the site served at the
// address given (default http://127.0.0.1:8099/). Exits with 1 if a check
// fails, and prints every check.
//
// The panel shows how far the drawn dots are from where SGP4 puts them
// ("drawn positions off from SGP4 by ..."): the viewer computes each
// satellite only now and then and moves the dots on in between, so this is
// what goes wrong first when time runs fast or the catalogue is large.
import { chromium } from 'playwright';

const base = process.argv[2] || 'http://127.0.0.1:8099/';
const failures = [];
const check = (ok, what) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}`); if (!ok) failures.push(what); };

const browser = await chromium.launch({ args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
const page = await browser.newPage({ viewport: { width: 1200, height: 800 } });
const errors = [];
page.on('pageerror', e => errors.push(e.message));
page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });

// The panel's lines, as Main.hs wrote them (rows are "label<tab>value"; the
// tab is read as a space).
const panel = async () => ((await page.$eval('#info', (e) => e.dataset.text || '')).replace(/\t/g, ' ')).split('\n');
const line = async (start) => (await panel()).find(l => l.startsWith(start)) || '';
const wait = (ms) => page.waitForTimeout(ms);
const number = (s) => Number(s.replace(/,/g, ''));

// How far the dots are drawn from SGP4: middle and 99%, in km.
async function drawnError() {
  const l = await line('drawn vs SGP4');
  const m = /([\d.]+) km \(middle\), ([\d.]+) km \(99%\)/.exec(l);
  return m ? { middle: Number(m[1]), most: Number(m[2]), text: l } : { middle: Infinity, most: Infinity, text: l };
}

// Counts on the panel: objects, shown, cannot be computed.
async function counts() {
  const c = (await panel())[1];
  const m = /([\d,]+) objects · ([\d,]+) shown · ([\d,]+) cannot/.exec(c) || [];
  return { objects: number(m[1] || 'NaN'), shown: number(m[2] || 'NaN'), failed: number(m[3] || 'NaN'), text: c };
}

async function speed(s) {
  await page.click(`[data-speed="${s}"]`);
}

// Whole catalogue, globe
await page.goto(base + 'satellites/');
await page.waitForFunction(() => /objects/.test(document.querySelector('#info')?.textContent || ''), null, { timeout: 60000 });
await wait(8000);
let c = await counts();
check(c.objects > 30000, `whole catalogue loaded: ${c.text}`);
check(c.shown === c.objects, 'every object shown at first');
check(c.failed < c.objects / 20, 'fewer than 1 in 20 cannot be computed');

// How far off the dots are, at each speed and in both views. Between two
// computations of a satellite the viewer moves it on along its ellipse,
// which drifts from SGP4 by about 1 km in 5 minutes and 30 km in 30
// (satellites/viewer/test). How long that is depends on how fast the
// browser computes: at 600x, 30 to 100 minutes here, without a graphics
// card. Moving on along a straight line instead put 99% within thousands of
// km at 600x.
const limits = { 1: [1, 5], 60: [10, 100], 600: [25, 250] };
for (const view of ['globe', 'map']) {
  await page.click(`#${view}`);
  for (const s of [1, 60, 600]) {
    await speed(s); await wait(20000);
    const e = await drawnError();
    check(e.middle <= limits[s][0] && e.most <= limits[s][1],
      `${view}, ${s}x: middle under ${limits[s][0]} km, 99% under ${limits[s][1]} km: ${e.text}`);
  }
}

// Paused and back to now: the clock stops, then returns to the present.
await speed(0); await wait(1500);
const t1 = (await panel())[0]; await wait(2500);
const t2 = (await panel())[0];
check(t1 === t2, `paused: the time stands still (${t1})`);
await page.click('#now'); await speed(1); await wait(3000);
const shownTime = Date.parse((await panel())[0].replace(' UTC', 'Z').replace(' ', 'T'));
check(Math.abs(shownTime - Date.now()) < 10000, `"now" shows the present: ${(await panel())[0]}`);
const e0 = await drawnError();
check(e0.middle <= 1 && e0.most <= 5, `after pause and now: ${e0.text}`);

// Filters: hiding debris hides exactly the debris
await page.click('#globe');
await page.evaluate(() => { const d = document.querySelector('#keybox'); if (d) d.open = true; });
const debris = await page.$eval('input[data-bit="2"]', i => i.parentElement.textContent);
const debrisCount = number(/([\d,]+)\s*$/.exec(debris.trim())[1]);
await page.click('input[data-bit="2"]'); await wait(3000);
c = await counts();
check(c.shown === c.objects - debrisCount, `without debris: ${c.shown} shown = ${c.objects} - ${debrisCount}`);
const e1 = await drawnError();
check(e1.middle <= 1 && e1.most <= 5, `with a filter: ${e1.text}`);
await page.click('input[data-bit="2"]'); await wait(3000);
c = await counts();
check(c.shown === c.objects, 'debris shown again');

// Colour modes: every one has a key, and changing it changes nothing else
for (const v of ['1', '2', '0']) {
  await page.selectOption('#colour', v); await wait(2000);
  const key = await page.textContent('#key');
  check(key.length > 20, `colour mode ${v} has a key`);
}

// Picking: click until a satellite is chosen; its numbers must make sense
let picked = null;
for (const [x, y] of [[600, 400], [650, 420], [560, 380], [700, 460], [500, 300], [640, 330]]) {
  await page.mouse.click(x, y); await wait(1500);
  const p = await panel();
  if (p.some(l => /^height [\d,]+ km/.test(l))) { picked = p; break; }
}
check(picked !== null, 'a satellite can be picked');
if (picked) {
  const row = (label) => picked.find(l => l.startsWith(label + ' ')) || '';
  const height = number(row('height').split(' ')[1]), period = Number(row('period').split(' ')[1]);
  check(height > 100 && height < 400000, `picked: plausible height (${row('height')})`);
  check(period > 80 && period < 20000, `picked: plausible period (${row('period')})`);
  const lat = Number(row('latitude').split(' ')[1].replace('°', '')), lon = Number(row('longitude').split(' ')[1].replace('°', ''));
  check(Math.abs(lat) <= 90 && Math.abs(lon) <= 180, `picked: latitude and longitude in range (${row('latitude')}, ${row('longitude')})`);
}

// Another group, on the map
await page.goto(base + 'satellites/?group=stations&view=map');
await page.waitForFunction(() => /objects/.test(document.querySelector('#info')?.textContent || ''), null, { timeout: 60000 });
await wait(4000);
c = await counts();
check(c.objects > 3 && c.objects < 1000 && c.shown === c.objects, `stations group: ${c.text}`);
await speed(600); await wait(15000);
const e2 = await drawnError();
check(e2.middle <= 10 && e2.most <= 100, `stations, map, 600x: ${e2.text}`);

// The JavaScript version
await page.goto(base + 'satellites/js/?group=stations');
await page.waitForFunction(() => window.satellitesReady === true, null, { timeout: 60000 });
await wait(4000);
const js = await page.textContent('#info');
check(/\d+ objects/.test(js), `JavaScript version runs: ${js.split('\n')[1]}`);

check(errors.length === 0, `no errors in the pages${errors.length ? ': ' + errors.join(' | ') : ''}`);
await browser.close();
console.log(failures.length ? `${failures.length} checks failed` : 'all checks passed');
process.exit(failures.length ? 1 : 0);
