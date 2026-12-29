// Run with `npm test`. The permission cards of a session on a linked computer, in the real page against the real server and the fake CLI of
// test/harness.mjs. It needs Playwright's Chromium headless shell, and every test skips with a reason that names where it looked when there
// is none.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { everyRow } from '../public/ui/tree.js';
import { findChromium, launch, notFound } from './browser.mjs';
import { as, blockedRow, cliCalls, mailboxWrites, PASSWORD, request, restart, setCloud, signIn, start, until } from './harness.mjs';

const chromium = findChromium();
const skip = chromium ? false : notFound();
const timeout = 90_000;
let browser;

before(async () => {
  if (!skip) browser = await launch(chromium);
});
after(async () => {
  await browser?.close();
});

const LAPTOP = { id: 'env_01WorkLaptop0000', label: 'WORK-LAPTOP:app-folder:1a2b' };
const LINK = { id: LAPTOP.id, name: 'WORK-LAPTOP', folder: 'app-folder', account: 'main' };
const CHAT = '3b1f6c0e-8a2d-4f57-9c14-d27e50a6b8c1';
const PROJECTS = [{ id: 'p-linked', name: 'Linked', runsOn: LINK }];
const GROUPS = [{ id: 'cg-work', name: 'Work', project: 'p-linked', session: CHAT }];
const SESSIONS = [{ id: CHAT, title: 'Talk about the work', source: 'cli', group: 'cg-work', ago: 1 }];
const code = n => String(n).padStart(32, '0');

const APPROVAL = '#approvals .approval';
const ALLOW = `${APPROVAL} [data-decision="allow"]`;
const DENY = `${APPROVAL} [data-decision="deny"]`;
const NOTE = `${APPROVAL} [role="status"]`;
const SENDING = 'Your answer is on its way to WORK-LAPTOP.';

async function open({ env, mute = false } = {}) {
  const s = await start({ claude: true, sessions: SESSIONS, groups: GROUPS, layout: { projects: PROJECTS }, env: { CAPCOM_MAILBOX_BACKOFF_MS: '100', ...env } });
  setCloud(s, { computers: [LAPTOP] });
  if (mute) fs.writeFileSync(path.join(s.home, 'mailbox-silent'), '');
  return { s, ...(await signIn(s)) };
}

const get = (c, url) => request(c.s, 'GET', url, { headers: { connection: 'close', ...as(c.token) } });
const sends = c => cliCalls(c.s).filter(x => x.sent).map(x => JSON.parse(Buffer.from(x.text.split(' ')[1], 'base64')));
const rowOf = async (c, id) => everyRow((await get(c, '/api/sessions')).body()).find(r => r.id === id);

const say = (c, name, body) => mailboxWrites(c.s, [blockedRow(`ghostshell-${name} ${Buffer.from(JSON.stringify(body)).toString('base64')}`)]);
const ask = (c, id, more) => say(c, 'ask', { code: code(1), session: id, tool: 'Bash', input: { command: 'ls', description: 'List the files' }, cut: false, cwd: '/made/up', ...more });
const done = (c, id, more) => say(c, 'done', { session: id, code: code(1), behavior: 'allow', ...more });

async function newRow(c, text = 'Add a health check') {
  const res = await request(c.s, 'POST', '/api/new', { headers: { connection: 'close', origin: c.s.origin, ...as(c.token) }, json: { cwd: '/not/on/this/mac', text, group: 'cg-work' } });
  assert.equal(res.status, 200, res.text);
  const { id } = res.body();
  return { id, url: (await rowOf(c, id)).remote.url };
}

// `ready` is the sign that the panel at `hash` is drawn, by default the one for a session on the laptop.
async function openPage(t, c, hash, ready = `document.querySelector('[data-slot="empty-title"]')?.textContent === 'This session runs on WORK-LAPTOP'`) {
  const page = await browser.open(`${c.s.origin}/`);
  t.after(() => page.close());
  await page.until(`document.readyState === 'complete' && !!document.querySelector('#password')`);
  await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
  await page.click('.gate-actions button[type=submit]');
  await page.until(`!document.querySelector('#boot') && !!document.querySelector('.list-foot')`, 10_000);
  if (await page.until(`!!document.querySelector('.offer')`, 1500).then(() => true, () => false)) {
    await page.evaluate(`[...document.querySelectorAll('.offer .btn')].find(b => b.textContent === 'Not now')?.click()`);
  }
  await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
  await page.until(ready, 10_000);
  return page;
}

// What the one card on the panel says and offers.
const card = page => page.evaluate(`(el => ({
  note: el.querySelector('[role="status"]')?.textContent ?? null,
  link: [...el.querySelectorAll('a')].map(a => [a.textContent, a.href, a.target, a.rel]),
  buttons: [...el.querySelectorAll('.approval-actions button')].map(b => [b.textContent, b.disabled, b.getAttribute('aria-disabled') === 'true']),
}))(document.querySelector('${APPROVAL}'))`);
const noteIs = (page, text) => page.until(`document.querySelector('${NOTE}')?.textContent === ${JSON.stringify(text)}`, 10_000);
// A card that could not be confirmed takes its buttons back a frame after it says so.
const usable = page => page.until(`!document.querySelector('${APPROVAL} .approval-actions [aria-disabled]')`, 10_000);
const focused = page => page.evaluate(`document.activeElement?.dataset.decision ?? document.activeElement?.tagName`);
const gone = page => page.until(`!document.querySelector('.approval')`, 10_000);
const lamp = page => page.evaluate(`document.querySelector('#chatLamp').dataset.state`);

test('a card arrives on the open panel, is allowed, and stays until the computer says it acted', { skip, timeout }, async t => {
  const c = await open();
  const { id } = await newRow(c);
  const page = await openPage(t, c, `#/s/${id}`);
  assert.equal(await page.evaluate(`!!document.querySelector('.dock')`), false);
  ask(c, id);
  await page.until(`!!document.querySelector('${APPROVAL}')`, 10_000);
  assert.deepEqual(await card(page), { note: '', link: [], buttons: [['Allow', false, false], ['Deny', false, false]] });
  assert.equal(await lamp(page), 'waiting');
  assert.equal(await page.evaluate(`!!document.querySelector('#text')`), false);
  assert.equal(await page.evaluate(`document.querySelector('.chat-tools button').getAttribute('aria-label').startsWith('Archive')`), true);

  await page.click(ALLOW);
  await noteIs(page, SENDING);
  assert.deepEqual((await card(page)).buttons, [['Allow', false, true], ['Deny', false, true]]);
  assert.equal(await focused(page), 'allow');
  await page.click(DENY);
  await until(() => sends(c).length === 1, 10_000);
  assert.equal(sends(c)[0].behavior, 'allow');

  done(c, id);
  await gone(page);
  assert.equal(await lamp(page), 'idle');
  assert.equal(await page.evaluate(`!!document.querySelector('.dock')`), false);
  assert.equal(sends(c).length, 1);
  assert.equal(await page.evaluate(`document.querySelector('#notice')?.textContent ?? ''`), '');
  assert.deepEqual(page.problems, []);
});

test('an answer the computer never confirms gives the buttons back, and can be given again', { skip, timeout }, async t => {
  const c = await open({ env: { CAPCOM_CARD_DONE_MS: '1500' } });
  const { id, url } = await newRow(c);
  const page = await openPage(t, c, `#/s/${id}`);
  ask(c, id);
  await page.until(`!!document.querySelector('${APPROVAL}')`, 10_000);
  await page.click(ALLOW);
  await noteIs(page, SENDING);
  await noteIs(page, 'GhostShell could not reach the session on WORK-LAPTOP. Open on claude.ai');
  await usable(page);
  assert.deepEqual(await card(page), {
    note: 'GhostShell could not reach the session on WORK-LAPTOP. Open on claude.ai',
    link: [['Open on claude.ai', url, '_blank', 'noopener noreferrer']],
    buttons: [['Allow', false, false], ['Deny', false, false]],
  });
  assert.equal(await focused(page), 'allow');

  await page.click(DENY);
  await noteIs(page, SENDING);
  await until(() => sends(c).length === 2, 10_000);
  assert.equal(sends(c)[1].behavior, 'deny');
  await noteIs(page, 'GhostShell could not reach the session on WORK-LAPTOP. Open on claude.ai');
  await usable(page);
  assert.deepEqual((await card(page)).buttons, [['Allow', false, false], ['Deny', false, false]]);
});

test('the buttons are locked by the reply when the stream misses it, and come back after a drop that forgets the answer', { skip, timeout }, async t => {
  const c = await open();
  const { id } = await newRow(c);
  // Starts on the group's page, because a later redirect to it would undo the move to the new session.
  const page = await openPage(t, c, '#/g/cg-work', `!!document.querySelector('#subsButton')`);
  // Stands in for a stream that loses a card's event, from before the session's own stream is opened.
  await page.evaluate(`(add => { EventSource.prototype.addEventListener = function (type, fn) { add.call(this, type, e => { if (!(window.deaf && type === 'approval')) fn(e); }); }; })(EventSource.prototype.addEventListener)`);
  await page.evaluate(`location.hash = '#/s/${id}'`);
  ask(c, id);
  await page.until(`!!document.querySelector('${APPROVAL}')`, 10_000);
  await page.evaluate(`window.deaf = true`);
  await page.click(ALLOW);
  await noteIs(page, SENDING);
  assert.deepEqual((await card(page)).buttons, [['Allow', false, true], ['Deny', false, true]]);

  await page.evaluate(`window.deaf = false`);
  // A restart drops the stream, and the card it then sends has no answer on its way.
  c.s = await restart(c.s, { samePort: true });
  await noteIs(page, '');
  await usable(page);
  await page.click(DENY);
  await until(() => sends(c).length === 2, 10_000);
  assert.equal(sends(c)[1].behavior, 'deny');
});

test('a card out of reach stops counting as waiting, and its row still opens the panel that says why', { skip, timeout }, async t => {
  const c = await open({ env: { CAPCOM_CARD_STALE_MS: '1500' } });
  const { id } = await newRow(c);
  ask(c, id);
  await until(async () => (row => row.state === 'idle' && !!row.remote.waits)(await rowOf(c, id)), 10_000);
  const page = await openPage(t, c, `#/s/${CHAT}`, `!!document.querySelector('#subsButton')`);
  const href = sel => page.evaluate(`document.querySelector('${sel}')?.getAttribute('href')`);
  await page.until(`!!document.querySelector('a.row[data-id="${id}"]')`, 10_000);
  assert.equal(await href(`a.row[data-id="${id}"]`), `#/s/${id}`);
  if (!(await page.evaluate(`!!document.querySelector('.subs [data-sub-card]')`))) await page.click('#subsButton');
  const title = `.subs a.sub-title[data-sub-card="${id}"]`;
  await page.until(`!!document.querySelector('${title}')`, 10_000);
  assert.equal(await href(title), `#/s/${id}`);
  assert.deepEqual(await page.evaluate(`(el => [el.closest('.status-part').querySelector('h3').textContent, el.querySelector('.sub-pill').textContent])(document.querySelector('${title}').closest('li.sub'))`),
    ['On another computer (1)', 'Runs on WORK-LAPTOP']);
});

test('a card too long to show has no Allow, and Deny still answers it', { skip, timeout }, async t => {
  const c = await open();
  const { id, url } = await newRow(c);
  ask(c, id, { cut: true });
  const page = await openPage(t, c, `#/s/${id}`);
  await page.until(`!!document.querySelector('${APPROVAL}')`, 10_000);
  assert.deepEqual(await card(page), {
    note: 'This is too long to show in full. Open on claude.ai',
    link: [['Open on claude.ai', url, '_blank', 'noopener noreferrer']],
    buttons: [['Deny', false, false]],
  });
  await page.click(DENY);
  await noteIs(page, `This is too long to show in full. ${SENDING} Open on claude.ai`);
  await until(() => sends(c).length === 1, 10_000);
  assert.equal(sends(c)[0].behavior, 'deny');
});

test('a question is answered from the panel', { skip, timeout }, async t => {
  const c = await open();
  const { id } = await newRow(c);
  const page = await openPage(t, c, `#/s/${id}`);
  ask(c, id, { tool: 'AskUserQuestion', input: { questions: [{ question: 'Which colour?', header: 'Colour', options: [{ label: 'Blue' }, { label: 'Green' }] }] } });
  await page.until(`!!document.querySelector('${APPROVAL}.question')`, 10_000);
  const send = `${APPROVAL} [data-decision="answer"]`;
  assert.deepEqual((await card(page)).buttons.at(-2), ['Send answers', true, false]);
  await page.click(`${APPROVAL} .option`);
  await page.until(`!document.querySelector('${send}').disabled`);
  await page.click(send);
  await noteIs(page, SENDING);
  assert.deepEqual((await card(page)).buttons.slice(-2), [['Send answers', false, true], ['Skip', false, true]]);
  await until(() => sends(c).length === 1, 10_000);
  assert.deepEqual(sends(c)[0].answers, { 'Which colour?': 'Blue' });
  done(c, id);
  await gone(page);
});

test('two cards keep their order when the first is answered', { skip, timeout }, async t => {
  const c = await open();
  const { id } = await newRow(c);
  const page = await openPage(t, c, `#/s/${id}`);
  const commands = () => page.evaluate(`[...document.querySelectorAll('${APPROVAL} dd pre')].map(el => el.textContent)`);
  ask(c, id, { input: { command: 'first' } });
  await page.until(`document.querySelectorAll('${APPROVAL}').length === 1`, 10_000);
  ask(c, id, { code: code(2), input: { command: 'second' } });
  await page.until(`document.querySelectorAll('${APPROVAL}').length === 2`, 10_000);
  await page.evaluate(`document.querySelector('${ALLOW}').click()`);
  await noteIs(page, SENDING);
  assert.deepEqual(await commands(), ['first', 'second']);
});

test('a waiting row opens the panel and counts as needing the owner, and a quiet one opens claude.ai', { skip, timeout }, async t => {
  const c = await open();
  const waiting = await newRow(c);
  const quiet = await newRow(c, 'Tidy the notes');
  // The list is asked for every 15 s, so the card is in before the page is.
  ask(c, waiting.id);
  await until(async () => (await rowOf(c, waiting.id)).state === 'waiting', 10_000);
  const page = await openPage(t, c, `#/s/${CHAT}`, `!!document.querySelector('#subsButton')`);
  const link = sel => page.evaluate(`(el => el && [el.getAttribute('href'), el.target, el.rel])(document.querySelector('${sel}'))`);
  const row = id => `a.row[data-id="${id}"]`;
  await page.until(`document.querySelector('${row(waiting.id)} .row-dot')?.dataset.dot === 'awaiting'`, 10_000);
  assert.deepEqual(await link(row(waiting.id)), [`#/s/${waiting.id}`, '', '']);
  assert.deepEqual(await link(row(quiet.id)), [quiet.url, '_blank', 'noopener noreferrer']);
  assert.match(await page.evaluate(`document.querySelector('${row(waiting.id)}').textContent`), /Runs on WORK-LAPTOP.*Needs input/);

  // The panel may already be open on the tab, where a press would shut it.
  if (!(await page.evaluate(`!!document.querySelector('.subs [data-sub-card]')`))) await page.click('#subsButton');
  const title = id => `.subs a.sub-title[data-sub-card="${id}"]`;
  await page.until(`!!document.querySelector('${title(waiting.id)}')`, 10_000);
  const line = id => `document.querySelector('${title(id)}').closest('li.sub')`;
  await page.until(`!!${line(waiting.id)}.querySelector('.sub-next')`, 10_000);
  const part = id => page.evaluate(`${line(id)}.closest('.status-part').querySelector('h3').textContent`);
  assert.equal(await part(waiting.id), 'Waiting on you (1)');
  assert.equal(await part(quiet.id), 'On another computer (1)');
  assert.deepEqual(await page.evaluate(`(el => [el.querySelector('.sub-pill').textContent, el.querySelector('.sub-next').textContent, el.querySelector('.sub-archive').getAttribute('aria-label').startsWith('Archive'), el.querySelector('.sub-answer').textContent])(${line(waiting.id)})`),
    ['Waiting on you · WORK-LAPTOP', 'Approve Bash: ls', true, 'Open on claude.ai']);
  assert.deepEqual(await link(title(waiting.id)), [`#/s/${waiting.id}`, '', '']);
  assert.deepEqual(await link(title(quiet.id)), [quiet.url, '_blank', 'noopener noreferrer']);

  await page.click(row(waiting.id));
  await page.until(`!!document.querySelector('${APPROVAL}')`, 10_000);
  assert.equal(await page.evaluate(`location.hash`), `#/s/${waiting.id}`);
  assert.deepEqual(page.problems, []);
});

test('with its cards on claude.ai the panel says to answer its prompts there', { skip, timeout }, async t => {
  const c = await open({ env: { CAPCOM_MAILBOX_WAIT_MS: '500' }, mute: true });
  const { id } = await newRow(c);
  const page = await openPage(t, c, `#/s/${id}`);
  assert.equal(await page.evaluate(`document.querySelector('[data-slot="empty-description"]').textContent`), 'Read it, reply to it and answer its prompts on claude.ai.');
});

test('an open panel says to answer prompts on claude.ai once the mailbox drops', { skip, timeout }, async t => {
  const c = await open();
  const { id } = await newRow(c);
  const page = await openPage(t, c, `#/s/${id}`);
  const says = text => `document.querySelector('[data-slot="empty-description"]').textContent === ${JSON.stringify(text)}`;
  await page.until(says('Read it and reply to it on claude.ai.'), 10_000);
  fs.writeFileSync(path.join(c.s.home, 'mailbox-silent'), '');
  process.kill(cliCalls(c.s).find(x => x.mailbox).mailbox);
  await page.until(says('Read it, reply to it and answer its prompts on claude.ai.'), 40_000);
});
