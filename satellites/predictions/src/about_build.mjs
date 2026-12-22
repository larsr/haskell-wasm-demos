// Writes web/about.html from src/about_template.html: typesets $...$ and
// $$...$$ with KaTeX, so that the page needs no script, and fills in the
// links to the example graphs (web/img/links.json).
//   node src/about_build.mjs          (run from the project's directory)
import fs from 'fs';
import { createRequire } from 'module';
const katex = createRequire(import.meta.url)('../web/lib/katex/katex.min.js');
const links = JSON.parse(fs.readFileSync('web/img/links.json', 'utf8'));
const plain = (s) => s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');
const tex = (displayMode) => (_, t) => katex.renderToString(plain(t.trim()), { displayMode, throwOnError: true });
const page = fs.readFileSync('src/about_template.html', 'utf8')
  .replace(/\$\$([\s\S]+?)\$\$/g, tex(true))
  .replace(/\$([^$\n]+?)\$/g, tex(false))
  .replace(/index\.html@([\w-]+)@/g, (_, k) => {
    if (!links[k]) throw new Error('no link ' + k);
    return 'index.html' + links[k];
  });
fs.writeFileSync('web/about.html', page);
