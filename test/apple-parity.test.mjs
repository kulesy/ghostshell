// Run with `npm test`. The pair run matches each Mac shot to the web page shot of the same screen, size and scheme.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pairUp, pngsUnder, journeySection } from '../apple/scripts/parity.mjs';
import { JOURNEYS, journeyPairs, journeySteps, shotName, verbOf } from '../apple/scripts/journeys.mjs';

const pairs = [{ mac: '1-list-rows', page: 'list-rows' }, { mac: '6-chat-rich-middle', page: '04-chat-scrolled', note: 'scroll positions differ' }];

test('a pair needs both shots, and a Mac shot with no size suffix is the default size', () => {
  const result = pairUp({
    macFiles: ['1-list-rows-light-default.png', '1-list-rows-light-min.png', '6-chat-rich-middle-dark.png'],
    pageFiles: ['960/light/list-rows.png', '640/light/list-rows.png', '960/dark/04-chat-scrolled.png'],
    pairs,
  });
  assert.deepEqual(result.pairs.map(p => p.name), ['1-list-rows-light-default.png', '1-list-rows-light-min.png', '6-chat-rich-middle-dark-default.png']);
  assert.equal(result.pairs[2].macFile, '6-chat-rich-middle-dark.png');
  assert.equal(result.pairs[2].note, 'scroll positions differ');
  assert.deepEqual(result.half, []);
});

test('a pair with one shot is half missing, and one with neither is left out', () => {
  const result = pairUp({ macFiles: ['1-list-rows-light-default.png'], pageFiles: ['640/dark/list-rows.png'], pairs });
  assert.deepEqual(result.pairs, []);
  assert.deepEqual(result.half.map(p => [p.scheme, p.size, p.macFile, p.pageFile]), [
    ['light', 'default', '1-list-rows-light-default.png', null],
    ['dark', 'min', null, '640/dark/list-rows.png'],
  ]);
});

test('shots no pair names are listed once each, and phone widths are ignored', () => {
  const result = pairUp({
    macFiles: ['1-list-rows-light-default.png', '3-extra-light-default.png', '3-extra-dark-min.png', '3-extra-dark.png', 'notes.txt'],
    pageFiles: ['960/light/list-rows.png', '960/light/extra.png', '640/dark/extra.png', '375/light/phone-only.png'],
    pairs,
  });
  assert.deepEqual(result.unpairedMac, ['3-extra']);
  assert.deepEqual(result.unpairedPage, ['extra']);
});

test('a Mac shot named size first, as in 6-chat-rich-middle-min-light, pairs and is not listed unpaired', () => {
  const result = pairUp({ macFiles: ['6-chat-rich-middle-min-light.png'], pageFiles: ['640/light/04-chat-scrolled.png'], pairs });
  assert.deepEqual(result.pairs.map(p => [p.size, p.macFile]), [['min', '6-chat-rich-middle-min-light.png']]);
  assert.deepEqual(result.unpairedMac, []);
});

for (const file of ['parity.md', 'parity-iphone.md']) {
  test(`the ledger header counts of docs/${file} match the statuses in its rows`, () => {
    const ledger = fs.readFileSync(new URL(`../docs/${file}`, import.meta.url), 'utf8');
    const counts = {};
    for (const [, status] of ledger.matchAll(/^\| P?\d+\.\d+ \| [^|]+ \| (\w+) \|/gm)) counts[status] = (counts[status] ?? 0) + 1;
    const total = Object.values(counts).reduce((a, b) => a + b, 0);
    const header = /^- \*\*Rows\.\*\* (\d+): (.+)\.$/m.exec(ledger);
    assert.ok(header, `docs/${file} needs its "- **Rows.** N: status count, ..." line`);
    assert.equal(Number(header[1]), total);
    assert.deepEqual(Object.fromEntries(header[2].split(', ').map(s => s.split(' ')).map(([k, v]) => [k, Number(v)])), counts);
  });
}

const iphonePairs = [{ iphone: '02-sidebar', page: '02-sidebar' }, { iphone: 'chip-out', page: 'chip-out', note: 'data differs' }];
const phones = ['se', '16pro'].flatMap(d => ['light', 'dark'].map(s => `${d}-${s}`));
const iphoneFiles = base => phones.map(c => `${base}-${c}.png`);
const pageAt = screen => ['375', '402'].flatMap(w => ['light', 'dark'].map(s => `${w}/${s}/${screen}.png`));

test('an iPhone shot pairs with the page shot at its width and appearance', () => {
  const result = pairUp({ target: 'iphone', iphoneFiles: iphoneFiles('02-sidebar'), pageFiles: pageAt('02-sidebar'), pairs: iphonePairs });
  assert.deepEqual(result.pairs.map(p => p.name), ['02-sidebar-se-light.png', '02-sidebar-16pro-light.png', '02-sidebar-se-dark.png', '02-sidebar-16pro-dark.png']);
  assert.deepEqual(result.pairs.map(p => p.pageFile), ['375/light/02-sidebar.png', '402/light/02-sidebar.png', '375/dark/02-sidebar.png', '402/dark/02-sidebar.png']);
  assert.deepEqual([result.half, result.lost], [[], []]);
});

test('iPhone shots and page shots with no partner are half pairs, and the Mac widths are not page shots of the iPhone', () => {
  const result = pairUp({ target: 'iphone', iphoneFiles: ['02-sidebar-se-light.png'], pageFiles: ['402/dark/02-sidebar.png', '960/light/02-sidebar.png'], pairs: iphonePairs });
  assert.deepEqual(result.pairs, []);
  assert.deepEqual(result.half.map(p => [p.size, p.scheme, p.iphoneFile, p.pageFile]), [['se', 'light', '02-sidebar-se-light.png', null], ['16pro', 'dark', null, '402/dark/02-sidebar.png']]);
  assert.deepEqual(result.unpairedPage, []);
});

test('iPhone shots and web screens no pair names are listed once each', () => {
  const result = pairUp({ target: 'iphone', iphoneFiles: [...iphoneFiles('03-extra'), 'notes.txt', 'x-se-sepia.png'], pageFiles: [...pageAt('extra'), '960/light/mac-only.png'], pairs: iphonePairs });
  assert.deepEqual(result.unpairediPhone, ['03-extra']);
  assert.deepEqual(result.unpairedPage, ['extra']);
});

test('an iPhone name that some device or appearance lacks is listed as lost, and one that all lack is not', () => {
  const result = pairUp({ target: 'iphone', iphoneFiles: ['02-sidebar-se-light.png', '02-sidebar-16pro-light.png', '02-sidebar-16pro-dark.png', ...iphoneFiles('chip-out')], pageFiles: [], pairs: iphonePairs });
  assert.deepEqual(result.lost, [{ base: '02-sidebar', missing: ['se dark'] }]);
  assert.equal(pairUp({ pageFiles: [], macFiles: [], pairs: [] }).lost, undefined);
});

test('shots are found in a folder of artifact folders as in a flat one', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-parity-'));
  fs.mkdirSync(path.join(root, 'iphone-screenshots-se-light'));
  fs.writeFileSync(path.join(root, 'iphone-screenshots-se-light', '02-sidebar-se-light.png'), '');
  fs.writeFileSync(path.join(root, '02-sidebar-16pro-dark.png'), '');
  fs.writeFileSync(path.join(root, 'notes.txt'), '');
  assert.deepEqual(pngsUnder(root).sort(), ['02-sidebar-16pro-dark.png', path.join('iphone-screenshots-se-light', '02-sidebar-se-light.png')]);
  fs.rmSync(root, { recursive: true });
});

const iphoneMap = JSON.parse(fs.readFileSync(new URL('../apple/scripts/parity-iphone-pairs.json', import.meta.url), 'utf8'));
const namesIn = (file, pattern) => new Set([...fs.readFileSync(new URL(file, import.meta.url), 'utf8').matchAll(pattern)].map(m => m[1]));

test('every page screen the iPhone pairs file names is a screen of page-shots.mjs', () => {
  const screens = namesIn('../apple/scripts/page-shots.mjs', /^\s+\['([^']+)',/gm);
  assert.deepEqual(iphoneMap.map(p => p.page).filter(n => !screens.has(n)), []);
});

test('every iPhone shot the pairs file names is a shot of the iPhone UI tests, and no shot is named twice', () => {
  const shots = namesIn('../apple/GhostShelliPhoneUITests/GhostShelliPhoneUITests.swift', /\bshot(?:\(|: )"([^"]+)"/g);
  assert.deepEqual(iphoneMap.map(p => p.iphone).filter(n => !shots.has(n)), []);
  assert.equal(new Set(iphoneMap.map(p => p.iphone)).size, iphoneMap.length);
});

const VERBS = ['open', 'type', 'key', 'press', 'pick', 'link', 'search', 'choose', 'route', 'fill', 'menu', 'item'];
const STUBS = ['chat', 'archive', 'files', 'routines', 'chip'];

test('the journey list is well formed, with shots named from 1 and no name used twice', () => {
  assert.ok(JOURNEYS.length >= 6 && JOURNEYS.length <= 13);
  for (const { id, stub, steps } of JOURNEYS) {
    assert.ok(STUBS.includes(stub), `${id} names a stub`);
    assert.ok(steps.length > 0);
    for (const step of steps) {
      assert.ok(VERBS.includes(verbOf(step)), `${id}/${step.id} uses a known verb`);
      assert.ok(!step.expect || ['text', 'gone', 'results'].some(key => key in step.expect), `${id}/${step.id} expects something`);
    }
  }
  const names = journeySteps().map(s => s.name);
  assert.equal(new Set(names).size, names.length);
  assert.equal(shotName('chat', 1, 'open'), 'j-chat-1-open');
  assert.ok(names.includes('j-chat-3-send'));
});

test('each journey step pairs the Mac shot and the web shot of the same name, at the default size in light only', () => {
  const result = pairUp({
    macFiles: ['j-chat-1-open-light-default.png', 'j-chat-2-type-light-default.png'],
    pageFiles: ['960/light/j-chat-1-open.png', '960/light/j-chat-3-send.png'],
    pairs: journeyPairs(),
  });
  assert.deepEqual(result.pairs.map(p => p.name), ['j-chat-1-open-light-default.png']);
  assert.deepEqual(result.half.map(p => [p.mac, p.macFile ? 'mac' : 'web']), [['j-chat-2-type', 'mac'], ['j-chat-3-send', 'web']]);
});

test('the Journeys section gives each step its status on both sides, its side-by-side file and each failure\'s reason', () => {
  const journeys = [{ id: 'chat', stub: 'chat', steps: [{ id: 'open', do: { open: 'x' } }, { id: 'send', do: { key: 'Enter' } }, { id: 'done', do: { key: 'Escape' } }] }];
  const made = pairUp({ macFiles: ['j-chat-1-open-light-default.png'], pageFiles: ['960/light/j-chat-1-open.png'], pairs: journeyPairs(journeys) }).pairs;
  const text = journeySection({
    journeys,
    pairs: made,
    macRecords: [{ journey: 'chat', step: 'open', status: 'ok' }, { journey: 'chat', step: 'send', status: 'failed', reason: 'no reply' }, { journey: 'chat', step: 'done', status: 'skipped', reason: 'after send' }],
    webRecords: [{ journey: 'chat', step: 'open', status: 'ok' }],
  });
  assert.match(text, /^## Journeys/);
  assert.match(text, /3 steps\. Mac: 1 ok, 1 failed, 1 skipped, 0 not run\. Web: 1 ok, 0 failed, 0 skipped, 2 not run\./);
  assert.match(text, /\| chat \| 1 open \| ok \| ok \| j-chat-1-open-light-default\.png \|/);
  assert.match(text, /\| chat \| 2 send \| failed \| not run \|  \|/);
  assert.match(text, /- Mac chat\/send: no reply/);
});

// The shot names the scripts declare, read from their text because both scripts start a run when imported.
const script = name => fs.readFileSync(new URL(`../apple/scripts/${name}`, import.meta.url), 'utf8');
const ledger = fs.readFileSync(new URL('../docs/parity.md', import.meta.url), 'utf8');
const declaredPairs = JSON.parse(script('parity-pairs.json'));

// Mac shot bases such as `6-chat-rich`: the tag of the app being driven, then the state `both()` or `settingsShot()` saves or the name `shot()` saves.
// NOTE: [1 Dec 2026] EK - chipsFlow passes `both` a variable, so its four ids are read from its list. A state named any other way at run time is not found here.
function macShotBases() {
  const bases = new Set();
  let tag = '';
  for (const line of script('shots.mjs').split('\n')) {
    tag = /tag: '([^']+)'|appOn\(stub, bundle, appearance, '([^']+)'\)/.exec(line)?.slice(1).find(Boolean) ?? tag;
    for (const [, both, settings] of line.matchAll(/\.(?:both|railShots|findShots)\('([^']+)'[,)]|settingsShot\(app, '([^']+)'\)/g)) bases.add(`${tag}-${both ?? settings}`);
    for (const [, literal, template] of line.matchAll(/\.shot\((?:'([^']+)'|`([^`]+)`)\)/g)) {
      const base = (literal ?? template).replace('${app.tag}', tag).split('-${')[0];
      if (!base.includes('${')) bases.add(base);
    }
    for (const [, id] of line.matchAll(/\['(chip-[\w-]+)',/g)) bases.add(`${tag}-${id}`);
  }
  for (const { name } of journeySteps()) bases.add(name);
  return bases;
}

// The web page screens by set, from the SCREENS table of page-shots.mjs.
function pageScreens() {
  const source = script('page-shots.mjs');
  const sets = {};
  let set;
  for (const line of source.slice(source.indexOf('const SCREENS = {'), source.indexOf('// MARK: Run')).split('\n')) {
    set = /^  (\w+): \[$/.exec(line)?.[1] ?? set;
    const screen = /^    \['([^']+)',/.exec(line)?.[1];
    if (screen) (sets[set] ??= []).push(screen);
  }
  return sets;
}

// The ledger's rows as { id, status, mac, page } from the Status, Mac shot and Page shot cells.
const ledgerRows = ledger.split('\n').flatMap(line => {
  const cells = line.split(/(?<!\\)\|/).slice(1, -1).map(cell => cell.trim());
  return /^\d+\.\d+$/.test(cells[0] ?? '') && cells.length >= 8 ? [{ id: cells[0], status: cells[2], mac: cells[5], page: cells[6] }] : [];
});

// A Mac cell may end in the size, as `1-session-chosen-min`.
const splitSize = mac => ({ base: mac.replace(/-(?:min|default)$/, ''), size: mac.endsWith('-min') ? 'min' : 'default' });

test('every shot the ledger names exists in its script', () => {
  const macBases = macShotBases();
  const screens = pageScreens();
  const missing = [];
  for (const { id, mac, page } of ledgerRows) {
    if (mac !== '-' && !macBases.has(mac) && !macBases.has(splitSize(mac).base)) missing.push(`${id}: Mac shot ${mac}`);
    if (page === '-') continue;
    const [set, screen] = page.includes('/') ? page.split('/') : [undefined, page];
    const found = set ? screens[set]?.includes(screen) : macBases.has(screen) && /^j-/.test(screen);
    if (!found) missing.push(`${id}: page shot ${page}`);
  }
  assert.deepEqual(missing, []);
});

test('every line of parity-pairs.json names a Mac shot and a page screen that exist, and no Mac shot is named twice', () => {
  const macBases = macShotBases();
  const screens = new Set(Object.values(pageScreens()).flat());
  assert.deepEqual(declaredPairs.filter(p => !macBases.has(p.mac) || !screens.has(p.page)).map(p => `${p.mac} / ${p.page}`), []);
  const macs = declaredPairs.map(p => p.mac);
  assert.deepEqual(macs.filter((m, i) => macs.indexOf(m) !== i), []);
  const pages = declaredPairs.map(p => p.page);
  assert.deepEqual(pages.filter((m, i) => pages.indexOf(m) !== i), []);
});

test('a ledger row that names a Mac shot and a page shot names two shots the pair run puts side by side', () => {
  const pairs = [...declaredPairs, ...journeyPairs()];
  const notPairs = ledgerRows.filter(({ mac, page }) => mac !== '-' && page !== '-').filter(({ mac, page }) => {
    const { base, size } = splitSize(mac);
    const width = size === 'min' ? 640 : 960;
    const { pairs: made } = pairUp({ macFiles: [`${base}-light-${size}.png`], pageFiles: [`${width}/light/${page.split('/').pop()}.png`], pairs });
    return made.length !== 1;
  });
  assert.deepEqual(notPairs.map(r => `${r.id}: ${r.mac} / ${r.page}`), []);
});

// Rows the page has no counterpart for (extra, unsupported) or the Mac has none for (missing) may leave the Page cell empty.
test('a ledger row whose Mac shot has a page partner in the pairs names that page shot', () => {
  const partnered = new Set([...declaredPairs, ...journeyPairs()].map(p => p.mac));
  const unnamed = ledgerRows.filter(({ status, mac, page }) => !['extra', 'unsupported', 'missing'].includes(status) && mac !== '-' && page === '-' && partnered.has(splitSize(mac).base));
  assert.deepEqual(unnamed.map(r => `${r.id}: ${r.mac}`), []);
});
