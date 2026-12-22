// Visits every page of the site, then every link on them that stays on the
// site, and checks the forwarding from old addresses. Exits with 1 on a
// broken link, an error in a page, or a page wider than a phone's screen.
import { chromium } from 'playwright';

const base = process.argv[2] || 'http://127.0.0.1:8099/';
const failures = [];
const check = (ok, what) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}`); if (!ok) failures.push(what); };
const browser = await chromium.launch({ args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
const page = await browser.newPage({ viewport: { width: 1200, height: 900 } });
const bad = [];
page.on('pageerror', e => bad.push(page.url() + ': ' + e.message));
page.on('response', r => { if (r.status() >= 400) bad.push(r.status() + ' ' + r.url()); });

const pages = ['', 'square/', 'satellites/', 'satellites/js/', 'satellites/predictions/', 'satellites/predictions/about.html'];
const links = new Set();
for (const u of pages) {
  const r = await page.goto(base + u); await page.waitForTimeout(2500);
  check(r && r.status() < 400, `page ${u || '/'}`);
  for (const h of await page.$$eval('a[href]', a => a.map(x => x.href.split('#')[0]))) if (h.startsWith(base)) links.add(h);
}
for (const h of links) { const r = await page.goto(h); await page.waitForTimeout(1000); if (!r || r.status() >= 400) bad.push('link ' + h); }
check(links.size > 5, `${links.size} links on the site followed`);

// The pages with a Haskell program show the commit the running program was
// built from (stamped into the .wasm file), the same as the page's own.
for (const u of ['', 'square/', 'satellites/']) {
  await page.goto(base + u); await page.waitForTimeout(4000);
  const link = await page.$eval('#source', a => ({ text: a.textContent, title: a.title, href: a.href }));
  check(/^source \S+$/.test(link.text) && link.title.startsWith('the program running is built from commit')
        && link.href.includes('/blob/' + link.title.split(' ').pop() + '/'),
    `${u || '/'}: the source link names the program's commit (${link.text}; ${link.title})`);
}

await page.goto(base + 'satellites/predictions/'); await page.waitForTimeout(3000);
const status = await page.textContent('#status');
const paths = await page.$$eval('#chart svg path', e => e.length);
check(paths > 0, `predictions page draws its chart (${status.trim()}, ${paths} paths)`);

for (const [old, now] of [['orbits/', 'satellites/predictions/'], ['orbits/about.html', 'satellites/predictions/about.html']]) {
  await page.goto(base + old); await page.waitForTimeout(1500);
  check(page.url().split('#')[0] === base + now, `${old} forwards to ${now}`);
}
for (const w of [390, 900]) {
  await page.setViewportSize({ width: w, height: 800 });
  for (const u of ['', 'satellites/predictions/about.html']) {
    await page.goto(base + u); await page.waitForTimeout(800);
    const over = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    check(over <= 0, `${u || '/'} fits a ${w} px wide screen (${over} px over)`);
  }
}
check(bad.length === 0, `no broken links or errors${bad.length ? ': ' + bad.join(' | ') : ''}`);
await browser.close();
console.log(failures.length ? `${failures.length} checks failed` : 'all checks passed');
process.exit(failures.length ? 1 : 0);
