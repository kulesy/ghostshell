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
const STUBS = ['chat', 'files', 'routines', 'chip'];

test('the journey list is well formed, with shots named from 1 and no name used twice', () => {
  assert.ok(JOURNEYS.length >= 6 && JOURNEYS.length <= 8);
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
