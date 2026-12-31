// Run with `npm test`. What Remote Control adds to the page: its rows in the model menu, and the cards for held messages in a real page,
// which needs Playwright's Chromium headless shell. The page test skips with a reason that names where it looked when there is none.
import test from 'node:test';
import assert from 'node:assert/strict';
import { CONNECTED, isRemote, remoteMenu } from '../public/ui/remote-rules.js';
import { findChromium, launch, notFound, serve } from './browser.mjs';

const chromium = findChromium();
const skip = chromium ? false : notFound();
const rowsFor = (remote, picked = []) => remoteMenu({ remote, pick: (...args) => picked.push(args) });

test('the model menu has a Remote Control switch, with a line under it only while it is on', () => {
  const picked = [];
  const [off, ...rest] = rowsFor({ on: false, state: 'off', error: '' }, picked);
  assert.deepEqual(rest, []);
  assert.equal(off.group, 'Remote Control');
  assert.deepEqual(off.items.map(i => [i.label, i.switch]), [['Remote Control', false]]);
  off.items[0].run();
  const notes = [['connecting', ''], ['connected', ''], ['failed', 'Not signed in.'], ['failed', '']].map(([state, error]) => rowsFor({ on: true, state, error }, picked)[1].note);
  assert.deepEqual(notes, ['Connecting', CONNECTED, 'Not signed in.', 'Could not connect.']);
  rowsFor({ on: true, state: 'connected', error: '' }, picked)[0].items[0].run();
  assert.deepEqual(picked, [['remote', true], ['remote', false]]);
  assert.deepEqual([isRemote({ state: 'connected' }), isRemote({ state: 'connecting' }), isRemote(undefined)], [true, false, false]);
});

const HOSTILE = '<img src=x onerror="window.ran = true">\n**not bold**';
const hold = (id, more = {}) => ({ id, from: `Worker ${id}`, cause: 'mode-mismatch', at: 1, holdId: `hold-${id}`, canDeliver: true, sessionClass: 'bypass', preview: { text: HOSTILE, partial: false }, ...more });

const PAGE = `<!doctype html>
<meta charset="utf-8">
<link rel="stylesheet" href="/app.css">
<script type="importmap">{ "imports": { "preact": "/vendor/preact.mjs", "preact/hooks": "/vendor/hooks.mjs", "htm": "/vendor/htm.mjs" } }</script>
<div id="root"></div>
<script type="module">
import { h, render } from 'preact';
import { Holds } from '/ui/holds.js';
import { createStore } from '/ui/store.js';

window.pressed = [];
window.store = createStore({ status: { mode: 'manual', holds: [] }, holdsEnded: [] });
const ctrl = { store: window.store, dismissHold() {}, decideHold: (...args) => new Promise(resolve => { window.pressed.push(args); window.answer = resolve; }) };
render(h(Holds, { ctrl }), document.getElementById('root'));
</script>`;

const show = (page, status) => page.evaluate(`window.store.set({ status: ${JSON.stringify(status)} })`);
const texts = (page, selector) => page.evaluate(`[...document.querySelectorAll(${JSON.stringify(selector)})].map(el => el.textContent)`);
const buttons = page => page.evaluate(`[...document.querySelectorAll('.approval-actions button')].map(el => [el.textContent, el.getAttribute('aria-label'), el.disabled])`);
const settle = () => new Promise(resolve => setTimeout(resolve, 600));
const faded = page => page.evaluate(`getComputedStyle(document.querySelector('.hold-preview')).maskImage !== 'none'`);

test('a held message that can be delivered shows its preview as text with Allow and Deny, and one that cannot keeps the plain card', { skip, timeout: 20_000 }, async t => {
  const site = await serve({ '/': PAGE });
  const browser = await launch(chromium);
  t.after(async () => { await browser.close(); await site.close(); });
  const page = await browser.open(`${site.origin}/`);
  await page.until(`!!window.store`);

  await show(page, { mode: 'manual', holds: [hold('a')] });
  await page.until(`!!document.querySelector('.hold-preview')`);
  assert.deepEqual(await texts(page, '.hold-preview'), [HOSTILE]);
  assert.equal(await page.evaluate(`document.querySelectorAll('.hold img').length + (window.ran ? 1 : 0)`), 0, 'nothing in the message became markup');
  assert.deepEqual(await buttons(page), [['Allow', 'Allow message from Worker a', false], ['Deny', 'Deny message from Worker a', false]]);
  assert.deepEqual(await texts(page, '.hold-risk, .hold-more'), []);

  await settle();
  await page.click('.approval-actions button');
  await page.until(`document.querySelector('.approval-actions button').disabled`);
  assert.deepEqual((await buttons(page)).map(b => b[2]), [true, true]);
  await page.evaluate(`window.answer('Claude refused that.')`);
  await page.until(`!!document.querySelector('.hold-error')`);
  assert.deepEqual(await texts(page, '.hold-error[role=alert]'), ['Claude refused that.']);
  await page.click('.approval-actions button[data-variant=outline]');
  assert.deepEqual(await page.evaluate('window.pressed'), [['a', 'deliver', 'hold-a'], ['a', 'drop', 'hold-a']]);

  await show(page, { mode: 'bypassPermissions', holds: [hold('b', { preview: { text: 'start', partial: true } })] });
  await page.until(`!!document.querySelector('.hold-risk')`);
  assert.match((await texts(page, '.hold'))[0], /Part of the message is not shown\./);

  await show(page, { mode: 'manual', holds: [hold('c', { holdId: undefined, preview: undefined }), hold('d', { canDeliver: false })] });
  await page.until(`document.querySelectorAll('.hold').length === 2`);
  assert.deepEqual(await buttons(page), []);
  assert.match((await texts(page, '.hold-more'))[0], /GhostShell cannot approve these/);
  assert.deepEqual(page.problems, []);
});

test('a preview fades at its foot while there is more below, and hidden characters are warned about', { skip, timeout: 20_000 }, async t => {
  const site = await serve({ '/': PAGE });
  const browser = await launch(chromium);
  t.after(async () => { await browser.close(); await site.close(); });
  const page = await browser.open(`${site.origin}/`);
  await page.until(`!!window.store`);

  await show(page, { mode: 'manual', holds: [hold('a', { preview: { text: 'short', partial: false } })] });
  await page.until(`!!document.querySelector('.hold-preview')`);
  assert.equal(await faded(page), false);
  assert.deepEqual(await texts(page, '.hold-risk'), []);

  const long = Array.from({ length: 40 }, (_, n) => `line ${n}`).join('\n');
  await show(page, { mode: 'manual', holds: [hold('a', { holdId: 'hold-a2', preview: { text: long, partial: false } })] });
  await page.until(`!!document.querySelector('.hold-preview[data-more]')`);
  assert.equal(await faded(page), true);
  await page.evaluate(`document.querySelector('.hold-preview').scrollTop = 10000`);
  await page.until(`!document.querySelector('.hold-preview[data-more]')`);
  assert.equal(await faded(page), false);

  await show(page, { mode: 'manual', holds: [hold('a', { holdId: 'hold-a3', preview: { text: 'merge\u200b it', partial: false } })] });
  await page.until(`!!document.querySelector('.hold-risk')`);
  assert.deepEqual(await texts(page, '.hold-risk'), ['This message has hidden characters, so it may say more than it shows.']);
});

test('a press just after the held cards change does nothing, and a replaced message has working buttons', { skip, timeout: 20_000 }, async t => {
  const site = await serve({ '/': PAGE });
  const browser = await launch(chromium);
  t.after(async () => { await browser.close(); await site.close(); });
  const page = await browser.open(`${site.origin}/`);
  await page.until(`!!window.store`);
  // Shows the cards and presses the first Allow in the same turn of the page, so no time passes between the two.
  const showAndPress = holds => page.evaluate(`(async () => {
    window.store.set({ status: { mode: 'manual', holds: ${JSON.stringify(holds)} } });
    await new Promise(done => setTimeout(done, 100));
    document.querySelector('.approval-actions button').click();
    return window.pressed;
  })()`);

  assert.deepEqual(await showAndPress([hold('a')]), []);
  await settle();
  assert.deepEqual(await showAndPress([hold('a'), hold('b')]), []);
  await settle();
  await page.click('.approval-actions button');
  await page.until(`document.querySelector('.approval-actions button').disabled`);
  assert.deepEqual(await showAndPress([hold('a', { holdId: 'hold-a2' }), hold('b')]), [['a', 'deliver', 'hold-a']]);
  assert.deepEqual((await buttons(page)).map(b => b[2]), [false, false, false, false]);
  await settle();
  await page.click('.approval-actions button');
  assert.deepEqual(await page.evaluate('window.pressed'), [['a', 'deliver', 'hold-a'], ['a', 'deliver', 'hold-a2']]);
});
