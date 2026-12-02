#!/usr/bin/env node
// Pairs each Mac or iPhone shot with the web page shot of the same screen and state, and writes a side-by-side image per pair and a list of what has no partner.
// Headless Chromium only. Set PLAYWRIGHT_CORE to the playwright-core folder of a checkout that has it.
//   node apple/scripts/parity.mjs --mac <folder of Mac shots> --page <folder holding page/> --out <folder>
//   node apple/scripts/parity.mjs --iphone <folder of iPhone shots> --page <folder holding page/> --out <folder>
// The Mac folder is the mac-screenshots artifact and the page folder is what page-shots.mjs wrote, at 960 and 640. parity-pairs.json says which shots go together.
// The iPhone folder holds the iphone-screenshots-* artifacts, each in a folder of its own or all together, and the page was shot at 375 and 402. parity-iphone-pairs.json says which go together.
// Each step of journeys.mjs is paired too, and when journeys-mac.json and journeys-web.json are there, pairs.md ends with a Journeys section that says how each side played them.
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { findChromium, notFound } from '../../test/browser.mjs';
import { journeyPairs, journeySteps } from './journeys.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const SCHEMES = ['light', 'dark'];

// What differs between the two runs: the sizes the web page is rendered at (the Mac window's default and minimum, or the phones' widths),
// how a shot file is named, and what the pairs file calls the shot. `matrix` runs report a shot that some size and scheme lacks, because the UI tests are flaky.
// See https://github.com/kulesy/ghostshell/issues/164.
const TARGETS = {
  mac: {
    key: 'mac', label: 'Mac', sizeHead: 'Size', pairsFile: 'parity-pairs.json',
    sizes: { default: { width: 960, height: 640 }, min: { width: 640, height: 420 } },
    names: (base, scheme, size) => [`${base}-${scheme}-${size}.png`, `${base}-${size}-${scheme}.png`, ...(size === 'default' ? [`${base}-${scheme}.png`] : [])],
    baseOf: file => /^(.+?)(?:-(?:default|min))?-(light|dark)(?:-(?:default|min))?\.png$/.exec(file)?.[1],
    outName: (base, scheme, size) => `${base}-${scheme}-${size}.png`,
  },
  iphone: {
    key: 'iphone', label: 'iPhone', sizeHead: 'Device', pairsFile: 'parity-iphone-pairs.json', matrix: true,
    sizes: { se: { width: 375, height: 667 }, '16pro': { width: 402, height: 874 } },
    names: (base, scheme, size) => [`${base}-${size}-${scheme}.png`],
    baseOf: file => /^(.+)-(?:se|16pro)-(?:light|dark)\.png$/.exec(file)?.[1],
    outName: (base, scheme, size) => `${base}-${size}-${scheme}.png`,
  },
};

// Given the file names in each folder and the pairs map, returns the pairs with both shots, the pairs with one, and the shots no pair names.
// macFiles are names such as `1-list-rows-light-default.png`; pageFiles are paths such as `960/light/list-rows.png`.
// With `target: 'iphone'` the shots come in as iphoneFiles (`02-sidebar-se-light.png`), the pairs name them `iphone`, and `lost` lists the shots
// that some device and appearance lacks.
export function pairUp({ target: name = 'mac', pageFiles, pairs, ...files }) {
  const target = TARGETS[name];
  const { key, sizes } = target;
  const shotFiles = files[`${key}Files`];
  const shots = new Set(shotFiles);
  const page = new Set(pageFiles);
  const both = [];
  const half = [];
  for (const { [key]: base, page: screen, note = '' } of pairs) {
    for (const scheme of SCHEMES) for (const size of Object.keys(sizes)) {
      const shotFile = target.names(base, scheme, size).find(f => shots.has(f)) ?? null;
      const pageFile = page.has(`${sizes[size].width}/${scheme}/${screen}.png`) ? `${sizes[size].width}/${scheme}/${screen}.png` : null;
      if (!shotFile && !pageFile) continue;
      const row = { [key]: base, page: screen, scheme, size, [`${key}File`]: shotFile, pageFile, note, name: target.outName(base, scheme, size) };
      (shotFile && pageFile ? both : half).push(row);
    }
  }
  const mapped = { shot: new Set(pairs.map(p => p[key])), page: new Set(pairs.map(p => p.page)) };
  const bases = [...new Set(shotFiles.map(target.baseOf).filter(Boolean))].sort();
  const widths = Object.values(sizes).map(s => s.width).join('|');
  const unpairedShots = bases.filter(b => !mapped.shot.has(b));
  const unpairedPage = [...new Set(pageFiles.map(f => new RegExp(`^(?:${widths})/(?:light|dark)/(.+)\\.png$`).exec(f)?.[1]).filter(Boolean))].filter(s => !mapped.page.has(s)).sort();
  const result = { pairs: both, half, [`unpaired${target.label}`]: unpairedShots, unpairedPage };
  if (target.matrix) {
    const combos = Object.keys(sizes).flatMap(size => SCHEMES.map(scheme => [size, scheme]));
    result.lost = bases.map(base => ({ base, missing: combos.filter(([size, scheme]) => !shots.has(target.outName(base, scheme, size))).map(c => c.join(' ')) }))
      .filter(l => l.missing.length > 0 && l.missing.length < combos.length);
  }
  return result;
}

const list = dir => { try { return fs.readdirSync(dir); } catch { return []; } };

// Every .png under `dir`, as a path from it, so a folder of artifacts (one folder each) reads like a flat one. Names are unique, so the path is found from the name.
export function pngsUnder(dir) {
  return list(dir).flatMap(name => (fs.statSync(path.join(dir, name)).isDirectory() ? pngsUnder(path.join(dir, name)).map(f => path.join(name, f)) : name.endsWith('.png') ? [name] : []));
}

// The web page shots under <page>/page, as `<width>/<scheme>/<screen>.png`.
function pageFilesOf(root) {
  const found = [];
  for (const width of list(path.join(root, 'page'))) for (const scheme of list(path.join(root, 'page', width))) {
    for (const file of list(path.join(root, 'page', width, scheme))) if (file.endsWith('.png') && !file.endsWith('.FAILED.png')) found.push(`${width}/${scheme}/${file}`);
  }
  return found;
}

const escape = text => text.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);

// Both images at the screen's CSS size under a label each, on a neutral ground, so the two can be compared by eye.
function sideBySide({ width, height }, left, right) {
  const column = ({ label, file }) => `<figure><figcaption>${escape(label)}</figcaption><img width="${width}" height="${height}" src="data:image/png;base64,${fs.readFileSync(file).toString('base64')}"></figure>`;
  return `<!doctype html><meta charset="utf-8"><style>
html, body { margin: 0; background: #d8d8dc; }
body { display: flex; gap: 16px; padding: 16px; width: max-content; font: 13px/1.4 ui-monospace, Menlo, monospace; color: #222; }
figure { margin: 0; }
figcaption { height: 24px; white-space: pre; }
img { display: block; }
</style>${column(left)}${column(right)}`;
}

function table(rows, head) {
  const line = cells => `| ${cells.map(c => String(c ?? '').replace(/\|/g, '\\|')).join(' | ')} |`;
  return [line(head), line(head.map(() => '---')), ...rows.map(line)].join('\n');
}

// A step's status on one side, from that side's journeys json. `not run` is a step the json has no record of, such as a run that crashed first.
const statusOf = (records, journey, step) => records.find(r => r.journey === journey && r.step === step);

// The Journeys section: one row per step of journeys.mjs with each side's status and the side-by-side file, then the reason for each failure.
// `pairs` are the pairs made, so a step has a file only when both its shots exist.
export function journeySection({ macRecords = [], webRecords = [], pairs = [], journeys }) {
  const steps = journeySteps(journeys);
  const rows = steps.map(({ journey, step, n, name }) => {
    const mac = statusOf(macRecords, journey, step);
    const web = statusOf(webRecords, journey, step);
    const file = pairs.find(p => p.mac === name && p.scheme === 'light' && p.size === 'default')?.name ?? '';
    return { journey, step: `${n} ${step}`, mac, web, file };
  });
  const count = (records, status) => steps.filter(({ journey, step }) => (statusOf(records, journey, step)?.status ?? 'not run') === status).length;
  const totals = records => ['ok', 'failed', 'skipped', 'not run'].map(status => `${count(records, status)} ${status}`).join(', ');
  const failures = rows.flatMap(r => [['Mac', r.mac], ['Web', r.web]].filter(([, x]) => x?.status === 'failed').map(([side, x]) => `- ${side} ${r.journey}/${r.step.split(' ')[1]}: ${x.reason}`));
  return [
    '## Journeys',
    `${steps.length} steps. Mac: ${totals(macRecords)}. Web: ${totals(webRecords)}.`,
    table(rows.map(r => [r.journey, r.step, r.mac?.status ?? 'not run', r.web?.status ?? 'not run', r.file]), ['Journey', 'Step', 'Mac', 'Web', 'Side by side']),
    '### Journey failures',
    failures.length ? failures.join('\n') : 'None.',
  ].join('\n\n');
}

function report(result, target, journeys = '') {
  const { label, key, sizeHead } = target;
  const { pairs, half, unpairedPage, lost = [] } = result;
  const unpaired = result[`unpaired${label}`];
  const bullets = items => (items.length ? items.map(i => `- ${i}`).join('\n') : 'None.');
  return [
    '# Pair run',
    `${pairs.length} pairs made, ${half.length} with one side missing, ${unpaired.length} ${label} shots and ${unpairedPage.length} web shots with no pair.`,
    '## Pairs',
    table(pairs.map(p => [p[key], p.page, p.scheme, p.size, p.name, p.note]), [label, 'Web', 'Scheme', sizeHead, 'Side by side', 'Note']),
    '## Pairs with one side missing',
    half.length ? table(half.map(p => [p[key], p.page, p.scheme, p.size, p[`${key}File`] ? 'web' : label, p.note]), [label, 'Web', 'Scheme', sizeHead, 'Missing', 'Note']) : 'None.',
    `## ${label} shots with no pair`,
    bullets(unpaired),
    '## Web shots with no pair',
    bullets(unpairedPage),
    target.matrix && '## Shots lost from the device and appearance matrix',
    target.matrix && (lost.length ? `Each name below has a shot for some devices and appearances and none for the rest. The UI tests are flaky, see https://github.com/kulesy/ghostshell/issues/164.\n\n${bullets(lost.map(l => `${l.base}: no ${l.missing.join(', ')}`))}` : 'None.'),
    journeys,
  ].filter(Boolean).join('\n\n') + '\n';
}

async function main() {
  const argv = process.argv.slice(2);
  const option = name => (argv.includes(name) ? argv[argv.indexOf(name) + 1] : undefined);
  const name = option('--iphone') ? 'iphone' : 'mac';
  const target = TARGETS[name];
  const [shotDir, pageDir, outDir] = [`--${name}`, '--page', '--out'].map(flag => (option(flag) ? path.resolve(option(flag)) : null));
  if (!shotDir || !pageDir || !outDir || (option('--mac') && option('--iphone'))) {
    throw new Error('usage: node apple/scripts/parity.mjs --mac|--iphone <folder of shots> --page <folder holding page/> --out <folder>');
  }
  if (!fs.existsSync(path.join(pageDir, 'page'))) throw new Error(`no page/ folder in ${pageDir}`);
  const headless = findChromium();
  if (!headless) throw new Error(notFound());
  // NOTE: [21 Nov 2026] EK - playwright-core is not a dependency of this repo, so PLAYWRIGHT_CORE points at a checkout that has it.
  const { chromium } = createRequire(import.meta.url)(process.env.PLAYWRIGHT_CORE || 'playwright-core');

  const found = pngsUnder(shotDir);
  const where = new Map(found.map(f => [path.basename(f), f]));
  const result = pairUp({
    target: name,
    [`${name}Files`]: [...where.keys()],
    pageFiles: pageFilesOf(pageDir),
    pairs: [...JSON.parse(fs.readFileSync(path.join(HERE, target.pairsFile), 'utf8')), ...(name === 'mac' ? journeyPairs() : [])],
  });
  fs.mkdirSync(outDir, { recursive: true });

  const browser = await chromium.launch({ executablePath: headless });
  try {
    for (const size of Object.keys(target.sizes)) {
      const { width, height } = target.sizes[size];
      const page = await browser.newPage({ viewport: { width: width * 2 + 48, height: height + 24 + 32 }, deviceScaleFactor: 2 });
      for (const p of result.pairs.filter(r => r.size === size)) {
        await page.setContent(sideBySide(target.sizes[size],
          { label: `${target.label}  ${p[`${name}File`]}`, file: path.join(shotDir, where.get(p[`${name}File`])) },
          { label: `Web  ${p.pageFile}`, file: path.join(pageDir, 'page', p.pageFile) }));
        await page.evaluate(() => Promise.all([...document.images].map(i => i.decode())));
        await page.screenshot({ path: path.join(outDir, p.name) });
      }
      await page.close();
    }
  } finally {
    await browser.close();
  }
  const records = file => { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return []; } };
  const journeys = name === 'mac' ? journeySection({ macRecords: records(path.join(shotDir, 'journeys-mac.json')), webRecords: records(path.join(pageDir, 'journeys-web.json')), pairs: result.pairs }) : '';
  fs.writeFileSync(path.join(outDir, 'pairs.md'), report(result, target, journeys));
  const lost = result.lost ? `, ${result.lost.length} lost from the matrix` : '';
  console.log(`${result.pairs.length} pairs made, ${result.half.length} with one side missing, ${result[`unpaired${target.label}`].length} ${target.label} and ${result.unpairedPage.length} web shots with no pair${lost}. See ${path.join(outDir, 'pairs.md')}`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main().catch(error => { console.error(error.message); process.exit(1); });
}
