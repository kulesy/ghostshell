// Run with `npm test`. Walking the sessions in the sidebar with the arrow keys in the real page: the plain up and down arrows open the session they
// land on and the prompt box takes the focus there, a held key opens two sessions and not every one between, Option or Alt with up or down walks
// from anywhere including the prompt box without losing a draft, and a selection, a narrow window, a dialog or a name box turn the opening off. It needs
// Playwright's Chromium headless shell, and every test skips with a reason that names where it looked when there is none.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { findChromium, launch, notFound } from './browser.mjs';
import { PASSWORD, start } from './harness.mjs';

const ALT = 1;
const CTRL = 2;
const SHIFT = 8;
const SESSIONS = [
  { id: 'pin', title: 'Pinned one', pinned: true, ago: 1 },
  { id: 'work', title: 'Work one', group: 'cg-work', ago: 2 },
  { id: 'boss', title: 'Boss', ago: 3 },
  { id: 'kid', title: 'Kid', parent: 'boss', ago: 4 },
  { id: 'kid2', title: 'Kid two', parent: 'boss', ago: 5 },
  { id: 'loose', title: 'Loose', ago: 6 },
  { id: 'inside', title: 'Inside the project', group: 'cg-p', ago: 7 },
];
const GROUPS = [{ id: 'cg-work', name: 'Work' }, { id: 'cg-p', name: 'Inside', project: 'cp-x' }];
const LAYOUT = { projects: [{ id: 'cp-x', name: 'Capcom' }] };

const chromium = findChromium();
const skip = chromium ? false : notFound();
const timeout = 30_000;
let app;
let browser;

before(async () => {
  if (skip) return;
  app = await start({ sessions: SESSIONS, groups: GROUPS, layout: LAYOUT, claude: true });
  browser = await launch(chromium);
});

after(async () => {
  await browser?.close();
});

const LOGIN = `!!document.querySelector('#password')`;
const LIST = `!document.querySelector('#boot') && !!document.querySelector('.list-foot')`;
const ROW = id => `a.row[data-id="${id}"]`;
const ROWS = `[...document.querySelectorAll('a.row[data-id]')].map(a => a.dataset.id)`;
const FOCUSED = `document.activeElement.dataset?.id ?? document.activeElement.id ?? document.activeElement.className`;
const OPEN = `location.hash.replace('#/s/', '')`;
const TIPS = `document.querySelectorAll('[data-slot="tooltip-content"]').length`;

async function appPage(t, hash = '', { phone = false, scope = null, width, server = app } = {}) {
  const setter = await browser.open(`${server.origin}/healthz`);
  await setter.evaluate(`['collapsed', 'folded', 'drafts', 'panels'].forEach(key => localStorage.removeItem('capcom.' + key)); localStorage.setItem('capcom.scope', ${JSON.stringify(JSON.stringify(scope))})`);
  await setter.close();
  const page = await browser.open(`${server.origin}/${hash}`, { phone });
  t.after(() => page.close());
  await page.until(`document.readyState === 'complete' && (${LOGIN} || ${LIST})`);
  if (await page.evaluate(LOGIN)) {
    await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
    await page.click('.gate-actions button[type=submit]');
    await page.until(LIST, 10_000);
    if (await page.until(`!!document.querySelector('.offer')`, 3000).then(() => true, () => false)) {
      await page.evaluate(`[...document.querySelectorAll('.offer .btn')].find(button => button.textContent === 'Not now').click()`);
      await page.until(`!document.querySelector('.offer')`);
    }
  }
  if (hash && (await page.evaluate('location.hash')) !== hash) await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
  await page.until(`document.querySelectorAll('a.row[data-id]').length >= ${scope ? 2 : 6}`);
  if (width) await page.resize(width, 860);
  return page;
}

const focus = (page, id) => page.evaluate(`document.querySelector('${ROW(id)}').focus()`);
const pause = (page, ms = 300) => page.evaluate(`new Promise(done => setTimeout(done, ${ms}))`);
const keys = (page, key, times, init = '{}') => page.evaluate(`(() => { for (let i = 0; i < ${times}; i++) document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: ${JSON.stringify(key)}, bubbles: true, cancelable: true, ...${init} })); })()`);
// Opens a chat and waits for its box, which must be a new one: the old box is gone first.
async function openChat(page, id) {
  await page.evaluate(`document.querySelector('#text')?.setAttribute('data-old', '')`);
  await page.evaluate(`location.hash = '#/s/${id}'`);
  await page.until(`!!document.querySelector('#text:not([data-old])') && !!document.querySelector('.chat-head')`);
}

test('down and up in the list open the session they land on and the prompt box takes the focus, while a header only takes the focus', { skip, timeout }, async t => {
  const page = await appPage(t);
  await page.press('ArrowDown');
  await page.until(`document.activeElement.matches('.group-head')`);
  assert.equal(await page.evaluate('location.hash'), '');
  await page.press('ArrowDown');
  await page.until(`${OPEN} === 'pin'`);
  await pause(page);
  assert.equal(await page.evaluate(FOCUSED), 'text', 'the box takes the focus once the chat has drawn');
  assert.equal(await page.evaluate(`document.querySelector('${ROW('pin')}').getAttribute('aria-current')`), 'page');
  await page.press('ArrowDown');
  await page.until(`document.activeElement.matches('.group-head')`);
  assert.equal(await page.evaluate(OPEN), 'pin', 'Work\'s header opens nothing');
  await page.press('ArrowDown');
  await page.until(`${OPEN} === 'work'`);
  await pause(page);
  assert.equal(await page.evaluate(FOCUSED), 'text');
  await page.press('ArrowUp');
  await page.until(`document.activeElement.matches('.group-head')`);
  assert.equal(await page.evaluate(OPEN), 'work');
  assert.deepEqual(page.problems, []);
});

test('Home and End and Left and Right move the focus or fold and open nothing', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/loose');
  await focus(page, 'boss');
  await page.press('ArrowLeft');
  await page.until(`!document.querySelector('${ROW('kid')}')`);
  await page.press('ArrowRight');
  await page.until(`!!document.querySelector('${ROW('kid')}')`);
  await page.press('ArrowRight');
  await page.until(`${FOCUSED} === 'kid'`);
  await page.press('End');
  await page.press('Home');
  await pause(page);
  assert.equal(await page.evaluate(OPEN), 'loose');
  assert.deepEqual(page.problems, []);
});

test('a held key opens the first session at once and the last after the pause, and none between', { skip, timeout }, async t => {
  const page = await appPage(t);
  await focus(page, 'pin');
  await page.evaluate(`window.opened = []; addEventListener('hashchange', () => opened.push(location.hash))`);
  await keys(page, 'ArrowDown', 6);
  await pause(page, 600);
  const rows = await page.evaluate(`[...document.querySelectorAll('.group-head, a.row[data-id]')].map(a => a.dataset.id ?? 'head')`);
  const landed = rows[rows.indexOf('pin') + 6];
  const opened = await page.evaluate('opened');
  assert.equal(opened.length <= 2, true, `${opened}`);
  assert.equal(opened.at(-1), `#/s/${landed}`);
  assert.equal(await page.evaluate(FOCUSED), 'text');
  assert.deepEqual(page.problems, []);
});

// A key held on a real keyboard: one press, a pause longer than the settle, then repeats back to back, so a busy machine cannot stretch them
// past the settle. Resolves with the hashes the page opened.
async function hold(page, key, modifiers = 0, repeats = 3) {
  await page.evaluate(`window.opened = []; addEventListener('hashchange', () => opened.push(location.hash))`);
  await page.press(key, modifiers);
  await pause(page, 400);
  for (let i = 0; i < repeats; i++) await page.press(key, modifiers, { repeat: true });
  await pause(page, 600);
  return page.evaluate('opened');
}

test('a key held on a real keyboard opens two sessions with the plain arrows, the first and the last', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  await focus(page, 'boss');
  // Boss is followed by its two nested sessions and then Loose, so one press and two repeats reach Loose.
  assert.deepEqual(await hold(page, 'ArrowDown', 0, 2), ['#/s/kid', '#/s/loose']);
  assert.equal(await page.evaluate(FOCUSED), 'text', 'the box has the focus on the last session');
  assert.equal(await page.evaluate(`document.querySelector('${ROW('loose')}').getAttribute('aria-current')`), 'page');
  assert.deepEqual(page.problems, []);
});

test('a key held on a real keyboard opens two sessions with Alt and the arrows, the first and the last', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/pin');
  const order = await page.evaluate(ROWS);
  assert.deepEqual(await hold(page, 'ArrowDown', ALT), [`#/s/${order[1]}`, `#/s/${order[4]}`]);
  assert.deepEqual(page.problems, []);
});

test('a walk that opens a session leaves no tooltip over the chat, with plain arrows and with Alt, and a narrow window keeps the row\'s', { skip, timeout }, async t => {
  const page = await appPage(t);
  await page.press('ArrowDown');
  await page.press('ArrowDown');
  await page.until(`${OPEN} === 'pin'`);
  assert.equal(await page.evaluate(`!!document.querySelector('${ROW('pin')}').dataset.tip`), true, 'the row has words for a tooltip');
  assert.equal(await page.evaluate(TIPS), 0, 'none just after a plain Down');
  await pause(page, 400);
  assert.equal(await page.evaluate(TIPS), 0, 'none once it has settled');
  await page.press('ArrowDown', ALT);
  assert.equal(await page.evaluate(TIPS), 0, 'none just after Alt and Down');
  await pause(page, 400);
  assert.equal(await page.evaluate(TIPS), 0, 'none once that has settled');
  assert.equal(await page.evaluate(`document.activeElement.id`), 'text');

  const narrow = await appPage(t, '', { width: 800 });
  await narrow.press('ArrowDown');
  await narrow.press('ArrowDown');
  await narrow.until(`${TIPS} === 1`);
  assert.deepEqual(page.problems, []);
});

test('Alt with up to the first session scrolls the list to the top, so its section header shows', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/loose', { width: 1280 });
  await page.resize(1280, 240);
  const order = await page.evaluate(ROWS);
  await focus(page, 'loose');
  await page.evaluate(`document.querySelector('#sections').scrollTop = 1e6`);
  assert.equal(await page.evaluate(`document.querySelector('#sections').scrollTop > 0`), true, 'the list is scrolled down');
  for (let i = 0; i < order.length; i++) await page.press('ArrowUp', ALT);
  await page.until(`${OPEN} === '${order[0]}'`);
  await pause(page);
  assert.equal(await page.evaluate(`document.querySelector('#sections').scrollTop`), 0);
  assert.deepEqual(page.problems, []);
});

test('Alt with up to the first session keeps its row in view when the rows above it are taller than the list', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/work', { width: 1280 });
  await page.evaluate(`document.head.append(Object.assign(document.createElement('style'), { textContent: '#sections::before { content: ""; display: block; flex: none; height: 3000px }' }))`);
  await page.press('ArrowUp', ALT);
  await page.until(`${OPEN} === 'pin'`);
  assert.equal(await page.evaluate(`(() => {
    const row = document.querySelector('${ROW('pin')}').getBoundingClientRect(), box = document.querySelector('#sections').getBoundingClientRect();
    return row.top >= box.top && row.bottom <= box.bottom;
  })()`), true);
});

test('Alt in the same tick as a hash change starts from the session the hash names, not the row still marked open', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/pin');
  const order = await page.evaluate(ROWS);
  await page.evaluate(`(() => { location.hash = '#/s/work'; document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', altKey: true, bubbles: true, cancelable: true })); })()`);
  await pause(page, 500);
  assert.equal(await page.evaluate(OPEN), order[order.indexOf('work') + 1]);
  assert.deepEqual(page.problems, []);
});

test('a selection or a narrow window turns the opening off and the arrows only move the focus', { skip, timeout }, async t => {
  const page = await appPage(t);
  await focus(page, 'pin');
  await page.press('ArrowDown', SHIFT);
  await page.until(`!!document.querySelector('.pick-count')`);
  await page.press('ArrowDown');
  await page.press('ArrowDown');
  await pause(page, 400);
  assert.equal(await page.evaluate('location.hash'), '', 'nothing opens while rows are picked');
  assert.equal(await page.evaluate(`document.querySelectorAll('a.row[data-picked]').length`), 2, 'and the picks stay');

  const narrow = await appPage(t, '', { width: 800 });
  await narrow.press('ArrowDown');
  await narrow.press('ArrowDown');
  await pause(narrow, 400);
  assert.equal(await narrow.evaluate(FOCUSED), 'pin');
  assert.equal(await narrow.evaluate('location.hash'), '', 'a list that an open chat would hide keeps the focus');
  assert.deepEqual(page.problems, []);
});

test('Alt with down and up walks the sessions from the prompt box, keeps the focus there and keeps each draft', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  await page.until(`!!document.querySelector('#text')`);
  await page.evaluate(`document.querySelector('#text').focus()`);
  await page.insert('draft for boss');
  const order = await page.evaluate(ROWS);
  const next = order[order.indexOf('boss') + 1];
  await page.press('ArrowUp');
  await page.press('ArrowDown');
  assert.equal(await page.evaluate(OPEN), 'boss', 'plain arrows in the box still belong to the box');
  await page.evaluate(`document.querySelector('#text').setAttribute('data-old', '')`);
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} === '${next}' && !!document.querySelector('#text:not([data-old])')`);
  assert.equal(await page.evaluate(`document.activeElement.id`), 'text');
  assert.equal(await page.evaluate(`document.querySelector('#text').value`), '');
  await page.insert('draft for next');
  await page.evaluate(`document.querySelector('#text').setAttribute('data-old', '')`);
  await page.press('ArrowUp', ALT);
  await page.until(`${OPEN} === 'boss' && !!document.querySelector('#text:not([data-old])')`);
  assert.equal(await page.evaluate(`document.activeElement.id`), 'text');
  assert.equal(await page.evaluate(`document.querySelector('#text').value`), 'draft for boss');
  assert.deepEqual(page.problems, []);
});

test('Alt with down opens the first session when none is open and stops at the ends with no wrap', { skip, timeout }, async t => {
  const page = await appPage(t);
  const order = await page.evaluate(ROWS);
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} === '${order[0]}'`);
  assert.equal(await page.evaluate(`document.activeElement === document.body || !document.activeElement.closest('#sections')`), true, 'the focus was not in the list, so it stays out');
  await page.press('ArrowUp', ALT);
  await pause(page);
  assert.equal(await page.evaluate(OPEN), order[0]);
  await page.evaluate(`location.hash = '#/s/${order.at(-1)}'`);
  await page.until(`document.querySelector('${ROW(order.at(-1))}')?.getAttribute('aria-current') === 'page'`);
  await page.press('ArrowDown', ALT);
  await pause(page);
  assert.equal(await page.evaluate(OPEN), order.at(-1));
  assert.deepEqual(page.problems, []);
});

test('Alt walks the sessions in the sidebar\'s order, a folded family\'s nested ones skipped, and the place is kept after a parent opens', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  const order = await page.evaluate(ROWS);
  assert.deepEqual(order.slice(order.indexOf('boss'), order.indexOf('boss') + 3), ['boss', 'kid', 'kid2']);
  await focus(page, 'boss');
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} === 'kid'`);
  await pause(page);
  assert.equal(await page.evaluate(FOCUSED), 'text', 'the box takes the focus once the chat opens');
  await page.press('ArrowUp', ALT);
  await page.until(`${OPEN} === 'boss'`);
  await pause(page);
  assert.equal(await page.evaluate(FOCUSED), 'text');
  await page.press('ArrowLeft');
  await page.until(`!document.querySelector('${ROW('kid')}')`);
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} !== 'boss'`);
  assert.equal(await page.evaluate(OPEN), order[order.indexOf('kid2') + 1], 'the folded ones are skipped');
  assert.deepEqual(page.problems, []);
});

test('plain down onto a parent keeps the place among its nested rows', { skip, timeout }, async t => {
  const page = await appPage(t);
  await focus(page, 'work');
  await page.press('ArrowDown');
  await page.press('ArrowDown');
  const order = await page.evaluate(`[...document.querySelectorAll('.group-head, a.row[data-id]')].map(a => a.dataset.id ?? 'head')`);
  await page.until(`${OPEN} === 'boss'`);
  await pause(page);
  assert.equal(await page.evaluate(FOCUSED), 'text', JSON.stringify(order));
  await page.press('ArrowDown');
  await page.until(`${OPEN} === 'kid'`);
  await pause(page);
  assert.equal(await page.evaluate(FOCUSED), 'text');
  assert.deepEqual(page.problems, []);
});

test('Alt with the arrows does nothing while the search is open, which keeps them for its groups', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  await page.press('k', CTRL);
  await page.until(`!!document.querySelector('[cmdk-input]')`);
  await page.press('ArrowDown', ALT);
  await pause(page);
  assert.equal(await page.evaluate(OPEN), 'boss');
  await page.press('Escape');
  await page.until(`!document.querySelector('[cmdk-input]')`);
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} !== 'boss'`);
  assert.deepEqual(page.problems, []);
});

test('Alt with the arrows does nothing in a name box in the list', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  await page.evaluate(`document.querySelector('${ROW('loose')}').dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true }))`);
  await page.until(`!!document.querySelector('#sections input')`);
  assert.equal(await page.evaluate(`document.activeElement.matches('input')`), true);
  await page.press('ArrowDown', ALT);
  await pause(page);
  assert.equal(await page.evaluate(OPEN), 'boss');
  assert.deepEqual(page.problems, []);
});

test('Alt with the arrows does nothing in the New project box, which renders outside the list, and leaves its text and caret to the box', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  if (!(await page.evaluate(`!!document.querySelector('.new-project')`))) await page.press('b', CTRL);
  await page.until(`!!document.querySelector('.new-project')`);
  await page.click('.new-project');
  await page.until(`document.activeElement.matches('.name-form input')`);
  assert.equal(await page.evaluate(`!document.querySelector('#sections').contains(document.activeElement)`), true, 'the box is outside the list');
  await page.insert('Notes');
  // Whatever hears the key last says if it was claimed, because the box's own caret movement is the browser's default.
  await page.evaluate(`window.claimed = null; addEventListener('keydown', e => { claimed = e.defaultPrevented; })`);
  await page.press('ArrowDown', ALT);
  await pause(page);
  assert.equal(await page.evaluate('claimed'), false, 'the key is left to the box');
  assert.equal(await page.evaluate(OPEN), 'boss');
  assert.equal(await page.evaluate(`document.activeElement.value`), 'Notes');
  assert.deepEqual(page.problems, []);
});

test('Alt with the arrows walks from the terminal\'s input', { skip, timeout }, async t => {
  // Wide enough that the panel sits beside the chat, as a dialog over it would turn the walk off.
  const page = await appPage(t, '#/s/boss', { width: 1400 });
  await page.until(`!!document.querySelector('#terminalButton')`);
  await page.click('#terminalButton');
  await page.until(`document.activeElement?.id === 'term-input'`);
  await pause(page);
  const order = await page.evaluate(ROWS);
  const next = order[order.indexOf('boss') + 1];
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} === '${next}'`);
  await page.until(`document.activeElement.id === 'text'`);
  assert.deepEqual(page.problems, []);
});

test('Alt walks onto a pinned row from another project\'s view without changing the view, and the box takes the focus', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/inside', { scope: 'cp-x' });
  assert.deepEqual(await page.evaluate(ROWS), ['pin', 'inside']);
  await focus(page, 'inside');
  await page.evaluate(`document.querySelector('#sections').scrollTop = 40`);
  await page.press('ArrowUp', ALT);
  await page.until(`${OPEN} === 'pin'`);
  await pause(page, 500);
  assert.equal(await page.evaluate(`localStorage.getItem('capcom.scope')`), '"cp-x"');
  assert.deepEqual(await page.evaluate(ROWS), ['pin', 'inside'], 'the view is still the project');
  assert.equal(await page.evaluate(FOCUSED), 'text');
  await page.press('ArrowDown');
  await page.press('ArrowDown');
  await page.until(`${OPEN} === 'inside'`);
  await pause(page);
  assert.equal(await page.evaluate(FOCUSED), 'text');
  assert.deepEqual(page.problems, []);
});

test('a click on a row focuses it with no ring and no tooltip, so the arrows work from it, and a Cmd-click still picks without opening', { skip, timeout }, async t => {
  const page = await appPage(t);
  await page.click(ROW('loose'));
  await page.until(`${OPEN} === 'loose'`);
  assert.equal(await page.evaluate(FOCUSED), 'loose');
  assert.equal(await page.evaluate(`document.activeElement.matches(':focus-visible')`), false);
  assert.equal(await page.evaluate(`document.querySelectorAll('[role=tooltip]').length`), 0);
  await page.press('ArrowUp');
  await page.until(`${OPEN} !== 'loose'`);
  const mac = await page.evaluate(`navigator.platform.startsWith('Mac')`);
  const was = await page.evaluate(OPEN);
  await page.evaluate(`document.querySelector('${ROW('pin')}').dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, metaKey: ${mac}, ctrlKey: ${!mac} }))`);
  await page.until(`!!document.querySelector('a.row[data-picked]')`);
  assert.equal(await page.evaluate(OPEN), was);
  assert.deepEqual(page.problems, []);
});

test('a tap on a phone opens the row as before, with no ring and no tooltip', { skip, timeout }, async t => {
  const page = await appPage(t, '', { phone: true });
  await page.tap(ROW('loose'));
  await page.until(`${OPEN} === 'loose'`);
  assert.equal(await page.evaluate(`document.activeElement?.matches?.(':focus-visible')`), false);
  assert.equal(await page.evaluate(`document.querySelectorAll('[role=tooltip]').length`), 0);
  assert.deepEqual(page.problems, []);
});

const BOX = `document.activeElement.id === 'text'`;
const MAC = `Object.defineProperty(navigator, 'platform', { get: () => 'MacIntel' })`;
// Plain Down from `from`, `downs` times, to the session `to`, which opens with the prompt box holding the focus for the walk.
async function walkTo(page, from, to, downs = 1) {
  await focus(page, from);
  for (let i = 0; i < downs; i++) await page.press('ArrowDown');
  await page.until(`${OPEN} === '${to}' && ${BOX}`);
  await pause(page);
}

test('a plain Down from the list ends with the cursor in the landed session\'s box, and what is typed lands in that session\'s draft', { skip, timeout }, async t => {
  const page = await appPage(t);
  await page.press('ArrowDown');
  await page.press('ArrowDown');
  await page.until(`${OPEN} === 'pin' && ${BOX}`);
  await page.insert('typed after the walk');
  assert.equal(await page.evaluate(`document.querySelector('#text').value`), 'typed after the walk');
  assert.equal(await page.evaluate(`JSON.parse(localStorage.getItem('capcom.drafts') || '{}').pin`), 'typed after the walk');
  assert.deepEqual(page.problems, []);
});

test('Down in the box right after a walk walks on, and once something is typed Up and Down belong to the box again', { skip, timeout }, async t => {
  const page = await appPage(t);
  await walkTo(page, 'boss', 'kid');
  await page.press('ArrowDown');
  await page.until(`${OPEN} === 'kid2'`);
  await pause(page);
  const second = 'kid2';
  assert.equal(await page.evaluate(BOX), true, 'the box takes the focus back once the walk settles');
  await page.insert('x');
  await page.press('ArrowUp');
  await page.press('ArrowDown');
  await pause(page);
  assert.equal(await page.evaluate(OPEN), second, 'the arrows moved the caret, not the list');
  assert.equal(await page.evaluate(BOX), true);
  assert.deepEqual(page.problems, []);
});

test('Down on the last session stays in the box and the walk goes on with Up', { skip, timeout }, async t => {
  const page = await appPage(t);
  const order = await page.evaluate(ROWS);
  await walkTo(page, order.at(-2), order.at(-1));
  await page.press('ArrowDown');
  assert.equal(await page.evaluate(BOX), true);
  await page.press('ArrowUp');
  await page.until(`${OPEN} === '${order.at(-2)}' && ${BOX}`);
  assert.deepEqual(page.problems, []);
});

test('Left, Right, Shift with Down, Home and End right after a walk act on the list', { skip, timeout }, async t => {
  const right = await appPage(t);
  await walkTo(right, 'work', 'boss', 2);
  await right.press('ArrowRight');
  await right.until(`(${FOCUSED}) === 'kid'`);
  assert.equal(await right.evaluate(OPEN), 'boss', 'Right moves to the first nested session and opens nothing');

  const left = await appPage(t);
  await walkTo(left, 'work', 'boss', 2);
  await left.press('ArrowLeft');
  await left.until(`!document.querySelector('${ROW('kid')}')`);
  assert.equal(await left.evaluate(OPEN), 'boss', 'Left folds the family');
  assert.equal(await left.evaluate(BOX), true, 'a fold moves nowhere, so the box keeps the focus');

  const pick = await appPage(t);
  await walkTo(pick, 'boss', 'kid');
  await pick.press('ArrowDown', SHIFT);
  await pick.until(`!!document.querySelector('.pick-count')`);
  assert.equal(await pick.evaluate(`document.activeElement.matches('a.row')`), true);

  const ends = await appPage(t);
  await walkTo(ends, 'boss', 'kid');
  await ends.press('End');
  await ends.until(`(${FOCUSED}) === '${(await ends.evaluate(ROWS)).at(-1)}'`);
  await walkTo(ends, 'boss', 'kid');
  await ends.press('Home');
  await ends.until(`document.activeElement.matches('.group-head')`);
  for (const page of [right, left, pick, ends]) assert.deepEqual(page.problems, []);
});

test('Cmd+A right after a walk archives the open session, and after typing it is left to the box', { skip, timeout }, async t => {
  const page = await appPage(t, '', { server: await start({ sessions: SESSIONS, groups: GROUPS, layout: LAYOUT, claude: true }) });
  await page.evaluate(MAC);
  const cmdA = () => page.evaluate(`document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: 'a', code: 'KeyA', metaKey: true, bubbles: true, cancelable: true }))`);
  await walkTo(page, 'boss', 'kid');
  await cmdA();
  await page.until(`!document.querySelector('${ROW('kid')}') && ${OPEN} !== 'kid'`);

  await walkTo(page, 'boss', 'kid2');
  const typed = 'kid2';
  await page.insert('x');
  await cmdA();
  await pause(page);
  assert.equal(await page.evaluate(`!!document.querySelector('${ROW(typed)}')`), true, 'nothing is archived once the owner has typed');
  assert.deepEqual(page.problems, []);
});

test('Enter right after a walk never sends the draft', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  await page.until(`!!document.querySelector('#text')`);
  await page.evaluate(`document.querySelector('#text').focus()`);
  await page.insert('a draft to keep');
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} !== 'boss' && ${BOX}`);
  await pause(page);
  await page.press('ArrowUp', ALT);
  await page.until(`${OPEN} === 'boss' && !!document.querySelector('#text:not([data-old])') && ${BOX}`);
  await pause(page);
  assert.equal(await page.evaluate(`document.querySelector('#text').value`), 'a draft to keep');
  await page.press('Enter');
  await pause(page);
  assert.equal(await page.evaluate(`document.querySelector('#text').value`), 'a draft to keep', 'the draft is still there, so nothing was sent');
  assert.equal(await page.evaluate(`document.querySelector('#text').value.includes('\\n')`), false, 'and Enter made no new line');
  assert.deepEqual(page.problems, []);
});

test('each session\'s box keeps its own caret across a walk away and back', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  await page.until(`!!document.querySelector('#text')`);
  await page.evaluate(`document.querySelector('#text').focus()`);
  await page.insert('abcdef');
  await page.press('ArrowLeft');
  await page.press('ArrowLeft');
  assert.equal(await page.evaluate(`document.querySelector('#text').selectionStart`), 4);
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} !== 'boss' && ${BOX}`);
  await pause(page);
  await page.insert('xyz');
  await page.press('ArrowUp', ALT);
  await page.until(`${OPEN} === 'boss' && ${BOX}`);
  await pause(page);
  assert.equal(await page.evaluate(`document.querySelector('#text').selectionStart`), 4, 'boss has its caret back');
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} !== 'boss' && ${BOX}`);
  await pause(page);
  assert.equal(await page.evaluate(`document.querySelector('#text').selectionStart`), 3, 'the other session has its own');
  assert.deepEqual(page.problems, []);
});

test('a draft that opens the / menu keeps the arrows for the menu after a walk', { skip, timeout }, async t => {
  const page = await appPage(t, '#/s/boss');
  await page.until(`!!document.querySelector('#text')`);
  await page.evaluate(`document.querySelector('#text').focus()`);
  await page.insert('/');
  await page.press('ArrowDown', ALT);
  await page.until(`${OPEN} !== 'boss' && ${BOX}`);
  await page.press('ArrowUp', ALT);
  await page.until(`${OPEN} === 'boss' && ${BOX}`);
  await pause(page);
  assert.equal(await page.evaluate(`document.querySelector('#text').getAttribute('aria-expanded')`), 'true', 'the menu is open');
  await page.press('ArrowDown');
  await pause(page);
  assert.equal(await page.evaluate(OPEN), 'boss', 'down went to the menu and the walk did not move');
  assert.deepEqual(page.problems, []);
});

test('a phone never gets the box focused by a walk, and a narrow window\'s plain arrows stay with the box', { skip, timeout }, async t => {
  const phone = await appPage(t, '', { phone: true });
  await phone.evaluate(`document.querySelector('${ROW('pin')}').focus()`);
  await phone.press('ArrowDown', ALT);
  await phone.until(`!!${OPEN}`);
  await pause(phone);
  assert.equal(await phone.evaluate(`document.activeElement.id === 'text'`), false);

  const narrow = await appPage(t, '', { width: 800 });
  await narrow.press('ArrowDown', ALT);
  await narrow.until(`${OPEN} !== '' && ${BOX}`);
  await pause(narrow);
  const was = await narrow.evaluate(OPEN);
  await narrow.press('ArrowUp');
  await pause(narrow);
  assert.equal(await narrow.evaluate(OPEN), was, 'up stayed with the box and opened nothing');
  assert.equal(await narrow.evaluate(BOX), true);
  assert.deepEqual(phone.problems, []);
  assert.deepEqual(narrow.problems, []);
});
