// Run with `npm test`. The Chips tab and page in the real page against the real server: the count in the sidebar, the groups by maker, Start and Dismiss on a row,
// a chip whose chat is gone, and the page at phone width. It needs Playwright's Chromium headless shell, and every test skips with a reason that names where it
// looked when there is none. CAPCOM_SHOTS=<folder> also saves a screenshot of each state there.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { findChromium, launch, notFound } from './browser.mjs';
import { as, PASSWORD, request, restart, signIn, start, until } from './harness.mjs';

const chromium = findChromium();
const skip = chromium ? false : notFound();
const timeout = 60_000;
let browser;

before(async () => {
  if (!skip) browser = await launch(chromium);
});
after(async () => {
  await browser?.close();
});

const SESSIONS = [
  { id: 'live', title: 'Live maker', source: 'cli', ago: 5 },
  { id: 'other', title: 'Another maker', source: 'cli', ago: 6 },
];

// A server whose chips are `chipsFor(home)`, written after the home folder exists so a chip can name a folder that does.
async function open(chipsFor) {
  const first = await start({ claude: true, sessions: SESSIONS });
  const made = chipsFor(first.home).map((c, i) => ({ toolUseId: `toolu_${i}`, status: 'open', at: Date.now() - i * 60_000, ...c }));
  fs.writeFileSync(path.join(first.state, 'chips.json'), JSON.stringify(Object.fromEntries(made.map(c => [c.toolUseId, c]))));
  const s = await restart(first);
  const { token } = await signIn(s);
  return { s, token };
}

const get = (c, url) => request(c.s, 'GET', url, { headers: as(c.token) });
const post = (c, url, json) => request(c.s, 'POST', url, { headers: { connection: 'close', origin: c.s.origin, ...as(c.token) }, json });
const countOf = async c => (await get(c, '/api/sessions')).body().chipCount;

async function openPage(t, c, hash = '', { phone = false } = {}) {
  const page = await browser.open(`${c.s.origin}/`, { phone });
  t.after(() => page.close());
  await page.until(`document.readyState === 'complete' && (!!document.querySelector('#password') || !!document.querySelector('.list-foot'))`);
  if (await page.evaluate(`!!document.querySelector('#password')`)) {
    await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
    await page.click('.gate-actions button[type=submit]');
  }
  await page.until(`!document.querySelector('#boot') && !!document.querySelector('.list-foot')`, 10_000);
  if (await page.until(`!!document.querySelector('.offer')`, 1500).then(() => true, () => false)) {
    await page.evaluate(`[...document.querySelectorAll('.offer .btn')].find(b => b.textContent === 'Not now')?.click()`);
  }
  if (hash) await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
  return page;
}

async function shot(page, name) {
  if (!process.env.CAPCOM_SHOTS) return;
  fs.mkdirSync(process.env.CAPCOM_SHOTS, { recursive: true });
  const { data } = await page.call('Page.captureScreenshot', { format: 'png' });
  fs.writeFileSync(path.join(process.env.CAPCOM_SHOTS, `${name}.png`), Buffer.from(data, 'base64'));
}

const FEW = home => [
  { sessionId: 'live', title: 'Newest of Live', tldr: 'The first thing', prompt: 'begin a session\nwith two lines', cwd: home },
  { sessionId: 'other', title: 'From Another', tldr: 'The second thing', prompt: 'begin a session', cwd: home },
  { sessionId: 'live', title: 'Older of Live', tldr: 'The third thing', prompt: 'begin a session', cwd: home },
  { sessionId: 'vanished', title: 'From a gone chat', tldr: 'The fourth thing', prompt: 'begin a session', cwd: home },
];

const rowsOf = page => page.evaluate(`[...document.querySelectorAll('.chip-row')].map(r => r.querySelector('.chip-row-title').textContent)`);
const groupsOf = page => page.evaluate(`[...document.querySelectorAll('.chips-group')].map(g => ({ title: g.querySelector('.chips-group-head > :first-child').textContent, href: g.querySelector('.chips-group-head a')?.getAttribute('href') ?? null, count: g.querySelector('.chips-group-count').textContent, rows: g.querySelectorAll('.chip-row').length }))`);
const tabOf = page => page.evaluate(`(() => {
  const tab = document.querySelector('.chips-tab');
  if (!tab) return null;
  const r = tab.getBoundingClientRect();
  return { text: tab.querySelector('.chips-tab-label').textContent, count: tab.querySelector('.chips-count').textContent, href: tab.getAttribute('href'), current: tab.getAttribute('aria-current'), top: r.top, height: r.height, left: r.left, right: r.right };
})()`);
const sideways = page => page.evaluate(`document.documentElement.scrollWidth - document.documentElement.clientWidth`);

test('the sidebar shows a Chips tab at the top with the open count, and it opens the page', { skip, timeout }, async t => {
  const c = await open(FEW);
  const page = await openPage(t, c);
  await page.until(`!!document.querySelector('.chips-tab')`, 15_000);
  const tab = await tabOf(page);
  assert.deepEqual([tab.text, tab.count, tab.href, tab.current], ['Chips', '4', '#/chips', null]);
  assert.ok(tab.top < 120, `the tab sits at the top of the sidebar, not ${tab.top}px down`);
  assert.equal(await page.evaluate(`document.querySelector('.chips-tab').compareDocumentPosition(document.querySelector('#sections')) & Node.DOCUMENT_POSITION_FOLLOWING`) > 0, true, 'the tab is above the sessions');
  await shot(page, 'chips-tab');
  await page.click('.chips-tab');
  await page.until(`!!document.querySelector('#chips .chip-row')`, 15_000);
  assert.equal((await tabOf(page)).current, 'page');
  assert.equal(await page.evaluate(`document.title.includes('Chips')`), true);
  assert.deepEqual(page.problems, []);
});

test('the page groups chips by the chat that made them, newest group first, with the gone chats together and the prompt folded', { skip, timeout }, async t => {
  const c = await open(FEW);
  const page = await openPage(t, c, '#/chips');
  await page.until(`document.querySelectorAll('.chip-row').length === 4`, 15_000);
  assert.deepEqual(await groupsOf(page), [
    { title: 'Live maker', href: '#/s/live', count: '2', rows: 2 },
    { title: 'Another maker', href: '#/s/other', count: '1', rows: 1 },
    { title: 'Chat no longer on this Mac', href: null, count: '1', rows: 1 },
  ]);
  assert.deepEqual(await rowsOf(page), ['Newest of Live', 'Older of Live', 'From Another', 'From a gone chat']);
  assert.equal(await page.evaluate(`document.querySelector('.chip-row [data-chip=start]') !== null && document.querySelector('.chip-row [data-chip=dismiss]') !== null`), true);
  assert.equal(await page.evaluate(`[...document.querySelectorAll('.chip-row-prompt')].some(d => d.open)`), false, 'every prompt starts folded');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('.chip-row-meta')].map(p => p.textContent).some(t => t.includes('this session'))`), false, 'a row never says "this session" on a page of every chat');
  assert.match(await page.evaluate(`document.querySelector('.chip-row-age').textContent`), /^(just now|\d+ min ago)$/);
  await shot(page, 'chips-page');
  assert.deepEqual(page.problems, []);
});

test('Dismiss takes the row away and the count in the tab down, without a reload', { skip, timeout }, async t => {
  const c = await open(FEW);
  const page = await openPage(t, c, '#/chips');
  await page.until(`document.querySelectorAll('.chip-row').length === 4`, 15_000);
  await page.click('.chip-row [data-chip=dismiss]');
  await page.until(`document.querySelectorAll('.chip-row').length === 3 && document.querySelector('.chips-count').textContent === '3'`, 15_000);
  assert.equal((await tabOf(page)).count, '3');
  assert.equal(await countOf(c), 3);
  assert.deepEqual(await rowsOf(page), ['From Another', 'Older of Live', 'From a gone chat'], 'the group with the newest chip left leads');
});

test('Start on a chip of a chat that is gone starts a session, and the row and the count go', { skip, timeout }, async t => {
  const c = await open(FEW);
  const page = await openPage(t, c, '#/chips');
  await page.until(`document.querySelectorAll('.chip-row').length === 4`, 15_000);
  const gone = `.chip-row[data-chip-row=toolu_3] [data-chip=start]`;
  await page.until(`!!document.querySelector('${gone}')`);
  await page.click(gone);
  await page.until(`document.querySelectorAll('.chip-row').length === 3 && document.querySelector('.chips-count').textContent === '3'`, 15_000);
  assert.equal((await tabOf(page)).count, '3');
  const ix = (await get(c, '/api/sessions')).body();
  assert.equal(ix.chipCount, 3);
  assert.ok(ix.started.length === 1, 'the session it started is listed');
  assert.deepEqual(page.problems, []);
});

test('a chip made or settled elsewhere shows when the page looks again, without a reload', { skip, timeout }, async t => {
  const c = await open(FEW);
  const page = await openPage(t, c, '#/chips');
  await page.until(`document.querySelectorAll('.chip-row').length === 4`, 15_000);
  assert.equal((await post(c, '/api/chips/dismiss', { sessionId: 'other', toolUseId: 'toolu_1', title: 'From Another' })).status, 200);
  await page.evaluate(`document.dispatchEvent(new Event('visibilitychange'))`);
  await page.until(`document.querySelectorAll('.chip-row').length === 3 && document.querySelector('.chips-count').textContent === '3'`, 15_000);
  assert.deepEqual((await groupsOf(page)).map(g => g.title), ['Live maker', 'Chat no longer on this Mac']);
});

test('a press on a chip already settled elsewhere takes the row away at once, without waiting for the next look', { skip, timeout }, async t => {
  const c = await open(FEW);
  const page = await openPage(t, c, '#/chips');
  await page.until(`document.querySelectorAll('.chip-row').length === 4`, 15_000);
  assert.equal((await post(c, '/api/chips/dismiss', { sessionId: 'other', toolUseId: 'toolu_1', title: 'From Another' })).status, 200);
  await page.click('.chip-row[data-chip-row=toolu_1] [data-chip=dismiss]');
  await page.until(`document.querySelectorAll('.chip-row').length === 3 && document.querySelector('.chips-count').textContent === '3'`, 5_000);
  assert.deepEqual(await rowsOf(page), ['Newest of Live', 'Older of Live', 'From a gone chat']);
});

test('with no chips waiting the page says so, and the tab is out of the way until the page is open', { skip, timeout }, async t => {
  const c = await open(() => []);
  const page = await openPage(t, c);
  await page.until(`!!document.querySelector('.list-foot') && document.querySelector('.sections')`, 15_000);
  assert.equal(await tabOf(page), null);
  await page.evaluate(`location.hash = '#/chips'`);
  await page.until(`!!document.querySelector('#chips .routine-none')`, 15_000);
  assert.match(await page.evaluate(`document.querySelector('#chips .routine-none').textContent`), /No chips waiting/);
  assert.deepEqual(await tabOf(page).then(x => [x.count, x.current]), ['0', 'page']);
});

test('a failed load says so and Try again loads the chips', { skip, timeout }, async t => {
  const c = await open(FEW);
  const page = await openPage(t, c);
  await page.until(`!!document.querySelector('.chips-tab')`, 15_000);
  await page.evaluate(`window.realFetch = window.fetch; window.fetch = (url, ...rest) => (String(url).includes('api/chips') ? Promise.reject(new Error('offline')) : window.realFetch(url, ...rest))`);
  await page.evaluate(`location.hash = '#/chips'`);
  await page.until(`!!document.querySelector('#chips .routines-failure')`, 15_000);
  assert.match(await page.evaluate(`document.querySelector('#chips .routines-failure').textContent`), /Could not load chips/);
  await page.evaluate(`window.fetch = window.realFetch`);
  await page.click('#chips .routine-none .btn');
  await page.until(`document.querySelectorAll('.chip-row').length === 4`, 15_000);
});

test('68 chips from 26 chats, 22 of them from one, stay in groups with their headings, and nothing scrolls sideways at phone width', { skip, timeout: 120_000 }, async t => {
  const many = home => Array.from({ length: 68 }, (_, i) => {
    const maker = i < 22 ? 'live' : i < 30 ? 'other' : i < 56 ? `gone-${i % 18}` : `gone-${i - 56}`;
    return { sessionId: maker, title: `Task ${i} with a title long enough to wrap on a phone and keep going for a while`, tldr: `What task ${i} does`, prompt: `begin a session ${i}`, cwd: home };
  });
  const c = await open(many);
  assert.equal(await countOf(c), 68);
  const page = await openPage(t, c, '', { phone: true });
  await page.resize(390, 844);
  await page.until(`!!document.querySelector('.chips-tab')`, 15_000);
  const tab = await tabOf(page);
  assert.equal(tab.count, '68');
  assert.ok(tab.height < 40, `the tab stays on one line, ${tab.height}px tall`);
  assert.ok(tab.left >= 0 && tab.right <= 390, 'the tab sits inside the sidebar');
  assert.equal(await sideways(page), 0);
  await shot(page, 'chips-tab-phone');
  await page.click('.chips-tab');
  await page.until(`document.querySelectorAll('.chip-row').length === 68`, 20_000);
  const groups = await groupsOf(page);
  assert.deepEqual(groups.map(g => [g.title, g.rows]).slice(0, 2), [['Live maker', 22], ['Another maker', 8]]);
  assert.equal(groups.filter(g => g.href === null).length, 1, 'every gone chat is one group');
  assert.equal(groups.reduce((n, g) => n + g.rows, 0), 68);
  assert.equal(await sideways(page), 0);
  const buttons = await page.evaluate(`(() => { const r = document.querySelector('.chip-row [data-chip=start]').getBoundingClientRect(); return { left: r.left, right: r.right }; })()`);
  assert.ok(buttons.left >= 0 && buttons.right <= 390, 'Start is on screen');
  await shot(page, 'chips-page-phone');
  assert.deepEqual(page.problems, []);
});
