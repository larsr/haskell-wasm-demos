// Orbital elements for the satellite pages, shared by the JavaScript
// version (globe.gl + satellite.js) and the Haskell version.
//
// Each group comes from the snapshot served next to the pages
// (data/GROUP.json, downloaded from CelesTrak on the date in data/info.json;
// the whole catalogue, data/catalogue.json, from Space-Track), or, when asked
// for, live from CelesTrak. CelesTrak updates its data every
// two hours and blocks addresses that download the same thing more often, or
// that cause many errors, so a live download is kept in the browser's Cache
// Storage and reused for two hours, and a failed download is not retried.

export const groups = {
  catalogue: 'Whole catalogue (Space-Track)',
  stations: 'Space stations',
  visual: 'Brightest',
  gnss: 'Navigation (GPS, Galileo, ...)',
  active: 'All active satellites',
};

const cacheName = 'celestrak-gp';
const maxAgeMs = 2 * 3600 * 1000;
const liveUrl = (group) => `https://celestrak.org/NORAD/elements/gp.php?GROUP=${group}&FORMAT=json`;

// The snapshot of a group: { records, source, time } where time is when it
// was downloaded.
export async function snapshot(dataUrl, group) {
  if (group === 'catalogue') return catalogue(dataUrl);
  const info = await (await fetch(new URL('info.json', dataUrl))).json();
  const response = await fetch(new URL(`${group}.json`, dataUrl));
  if (!response.ok) throw new Error(`snapshot ${group}: HTTP ${response.status}`);
  return { records: await response.json(), source: 'snapshot from CelesTrak', time: new Date(info.downloaded) };
}

// The whole catalogue from Space-Track: every object in orbit that has
// elements, however old. The file is a table ("fields" and "rows", see
// data/fetch_catalogue.py); each row becomes an OMM record again.
async function catalogue(dataUrl) {
  const response = await fetch(new URL('catalogue.json', dataUrl));
  if (!response.ok) throw new Error(`snapshot catalogue: HTTP ${response.status}`);
  const table = await response.json();
  const records = table.rows.map((row) => Object.fromEntries(table.fields.map((f, i) => [f, row[i]])));
  return { records, source: 'snapshot from Space-Track', time: new Date(table.downloaded) };
}

// What sort of object: 0 payload, 1 rocket body, 2 debris, 3 unknown (or
// not yet decided), 4 not given (CelesTrak's records do not say).
export function kindCode(o) {
  return { PAYLOAD: 0, 'ROCKET BODY': 1, DEBRIS: 2, UNKNOWN: 3, TBA: 3 }[o.OBJECT_TYPE] ?? 4;
}

// A live copy of a group: from the cache if it is less than two hours old,
// otherwise downloaded once from CelesTrak.
export async function live(group) {
  if (group === 'catalogue') throw new Error('no live data for the whole catalogue: Space-Track needs an account');
  const url = liveUrl(group);
  const cache = await caches.open(cacheName);
  const cached = await cache.match(url);
  if (cached) {
    const time = new Date(cached.headers.get('x-downloaded'));
    if (Date.now() - time < maxAgeMs) return { records: await cached.json(), source: 'CelesTrak (cached)', time };
  }
  const response = await fetch(url);
  if (!response.ok) throw new Error(`CelesTrak answered HTTP ${response.status}; not trying again`);
  const text = await response.text();
  const time = new Date();
  await cache.put(url, new Response(text, { headers: { 'content-type': 'application/json', 'x-downloaded': time.toISOString() } }));
  return { records: JSON.parse(text), source: 'CelesTrak', time };
}

// The numbers of one OMM record that SGP4 needs, in this order: year and
// fractional day of the year of the epoch (January 1st 00:00 is day 1.0),
// BSTAR, eccentricity, argument of perigee, inclination, mean anomaly
// (degrees), mean motion (revolutions per day), right ascension of the
// ascending node (degrees). The epoch is split exactly as satellite.js's
// json2satrec does, so that every implementation starts from the same numbers.
export const ommFields = 9;
export function ommNumbers(o) {
  const epochStr = o.EPOCH.endsWith('Z') ? o.EPOCH : `${o.EPOCH}Z`;
  const epoch = new Date(epochStr);
  const fractionDigits = /\.(\d+)Z$/.exec(epochStr)?.[1] ?? '';
  const beyondMs = fractionDigits.length > 3 ? Number(`0.${fractionDigits.slice(3)}`) / 1000 : 0;
  const year = epoch.getUTCFullYear();
  const days = (epoch.valueOf() - Date.UTC(year, 0, 1)) / 86400000 + beyondMs / 86400 + 1;
  return [year, days, Number(o.BSTAR), Number(o.ECCENTRICITY), Number(o.ARG_OF_PERICENTER),
    Number(o.INCLINATION), Number(o.MEAN_ANOMALY), Number(o.MEAN_MOTION), Number(o.RA_OF_ASC_NODE)];
}

// "3 h 20 min ago", for showing how old the data is.
export function age(time, now = new Date()) {
  const minutes = Math.max(0, Math.round((now - time) / 60000));
  if (minutes < 60) return `${minutes} min ago`;
  const hours = Math.floor(minutes / 60);
  if (hours < 48) return `${hours} h ${minutes % 60} min ago`;
  return `${Math.round(hours / 24)} days ago`;
}
