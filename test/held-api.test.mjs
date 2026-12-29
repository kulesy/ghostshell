// Run with `npm test`. Messages held while a restart waits, against the real server with the fake CLI of test/harness.mjs. The page test needs
// Playwright's Chromium headless shell and skips without it. The restart worker's own side is in test/restart-wait-api.test.mjs.
// See docs/always-on.md "Restart the service".
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { TOKEN_FILE, TOKEN_HEADER } from '../lib/restart.mjs';
import { findChromium, launch, notFound } from './browser.mjs';
import { as, cliCalls, listen, PASSWORD, request, restart, signIn, start, until } from './harness.mjs';

const SECRET = 'a-token-the-worker-wrote';
const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
const chromium = findChromium();

let browser;
before(async () => {
  if (chromium) browser = await launch(chromium);
});
after(async () => {
  await browser?.close();
});

async function open(ids, env) {
  const s = await start({ claude: true, env, sessions: ids.map(id => ({ id, title: `Session ${id}`, source: 'cli', ago: 1 })) });
  const { token } = await signIn(s);
  fs.writeFileSync(path.join(s.state, TOKEN_FILE), SECRET);
  // The server moves to another port on a restart, so each call takes the one it is for.
  const post = async (server, url, json) => {
    const res = await request(server, 'POST', url, { headers: { origin: server.origin, ...as(token) }, json });
    assert.equal(res.status, 200, res.text);
    return res.body();
  };
  const send = (server, id, json) => post(server, `/api/sessions/${id}/send`, typeof json === 'string' ? { text: json } : json);
  const drain = async server => {
    const res = await request(server, 'GET', '/restart-wait?drain=1', { headers: { [TOKEN_HEADER]: SECRET } });
    assert.equal(res.body().drains, true, res.text);
  };
  const statusOf = async (server, id) => {
    const stream = listen(server, token, id);
    try {
      await until(() => stream.events.some(e => e.type === 'status'));
      return stream.events.find(e => e.type === 'status').data;
    } finally { stream.close(); }
  };
  return { s, token, post, send, drain, statusOf };
}

const users = calls => calls.filter(c => c.user !== undefined).map(c => c.user);
const textOf = content => (Array.isArray(content) ? content.filter(b => b.type === 'text').map(b => b.text).join('\n') : content);
const modes = calls => calls.filter(c => c.started?.includes('--permission-mode')).map(c => c.started[c.started.indexOf('--permission-mode') + 1]);
const heldDir = s => path.join(s.state, 'held');
const heldFiles = s => (fs.existsSync(heldDir(s)) ? fs.readdirSync(heldDir(s)).sort() : []);
const times = (text, what) => text.split(what).length - 1;

test('held messages are kept privately, survive a restart, and go once, in order, with their picture and mode', async () => {
  const { s, send, drain, statusOf } = await open(['live']);
  await drain(s);
  const first = await send(s, 'live', { text: 'first', mode: 'plan', images: [{ mediaType: 'image/png', data: PNG }] });
  assert.equal(first.queued, true);
  assert.equal((await send(s, 'live', 'second')).queued, true);
  assert.deepEqual(users(cliCalls(s)), [], 'the CLI was sent neither');
  assert.equal(heldFiles(s).length, 2);
  assert.equal(fs.statSync(heldDir(s)).mode & 0o777, 0o700);
  for (const name of heldFiles(s)) assert.equal(fs.statSync(path.join(heldDir(s), name)).mode & 0o777, 0o600, name);
  const { held } = await statusOf(s, 'live');
  assert.deepEqual(held.map(m => [m.items[0].text, m.images, m.documents]), [['first', 1, 0], ['second', 0, 0]]);
  assert.ok(!JSON.stringify(held).includes(PNG), 'a page is never sent the picture');

  const s2 = await restart(s);
  await until(() => users(cliCalls(s)).length === 2);
  const [one, two] = users(cliCalls(s));
  assert.deepEqual(one.map(b => b.type), ['image', 'text']);
  assert.equal(one[0].source.data, PNG);
  assert.equal(one[1].text, 'first');
  assert.equal(two, 'second');
  assert.deepEqual(modes(cliCalls(s)), ['plan']);
  await until(() => heldFiles(s).length === 0);
  // Its turn is ended first, so the next server has no session to tell that it restarted.
  await send(s2, 'live', 'finish the turn');
  await until(async () => (await statusOf(s2, 'live')).state === 'idle');
  const s3 = await restart(s2);
  await send(s3, 'live', 'last');
  await until(() => users(cliCalls(s)).includes('last'));
  assert.deepEqual(users(cliCalls(s)).map(textOf), ['first', 'second', 'finish the turn', 'last']);
});

test('only a poll with drain=1 and the token holds new turns, and a running turn is still steered', async () => {
  const { s, send, drain } = await open(['a', 'b']);
  const poll = (query, token) => request(s, 'GET', `/restart-wait${query}`, { headers: { [TOKEN_HEADER]: token } });
  assert.equal((await poll('?drain=1', 'wrong')).status, 403);
  assert.equal((await poll('', SECRET)).body().drains, undefined, 'an older worker is answered as before');
  assert.equal((await send(s, 'a', 'hello')).queued, undefined, 'neither poll holds');
  await drain(s);
  assert.equal((await send(s, 'b', 'hello b')).queued, true);
  assert.equal((await send(s, 'a', 'and this')).queued, undefined);
  await until(() => users(cliCalls(s)).includes('and this'));
  assert.ok(!users(cliCalls(s)).includes('hello b'));
});

test('a lease that runs out delivers what was held, in the mode it was sent in when the chat has since been loosened', async () => {
  const { s, post, send, drain, statusOf } = await open(['live'], { CAPCOM_DRAIN_LEASE_MS: '3000' });
  await send(s, 'live', { text: 'finish the turn', mode: 'plan' });
  await until(async () => (await statusOf(s, 'live')).state === 'idle');
  await drain(s);
  assert.equal((await send(s, 'live', 'held')).queued, true);
  await post(s, '/api/sessions/live/mode', { mode: 'acceptEdits' });
  assert.ok(!users(cliCalls(s)).includes('held'));
  const before = cliCalls(s).length;
  await until(() => users(cliCalls(s)).includes('held'), 10_000);
  const since = cliCalls(s).slice(before);
  assert.deepEqual(since.filter(c => c.control === 'set_permission_mode' || c.user === 'held').map(c => c.control ?? c.user), ['set_permission_mode', 'held']);
  assert.equal((await statusOf(s, 'live')).mode, 'plan');
  assert.deepEqual(heldFiles(s), []);
  assert.equal((await send(s, 'live', 'after')).queued, undefined, 'new turns start again');
});

test('the note of a lost background job goes in front of the first held message, as one message', async () => {
  const { s, send, drain, statusOf } = await open(['live']);
  await send(s, 'live', 'start a job');
  await send(s, 'live', 'finish the turn');
  await until(async () => (await statusOf(s, 'live')).state === 'idle');
  await drain(s);
  await send(s, 'live', 'carry on');
  const before = cliCalls(s).length;
  await restart(s);
  await until(() => users(cliCalls(s).slice(before)).length === 1);
  const [content] = users(cliCalls(s).slice(before));
  assert.deepEqual(content.map(b => b.type), ['text', 'text']);
  assert.match(content[0].text, /^<session-message from="ghostshell"[\s\S]*GhostShell restarted[\s\S]*\nThe background job it lost was:\n- Watch the deploy\n<\/session-message>$/);
  assert.equal(content[1].text, 'carry on');
  await until(() => heldFiles(s).length === 0);
  assert.equal(users(cliCalls(s).slice(before)).length, 1, 'no note of its own');
});

test('a held message stays on disk while Claude Code is missing, stops as it starts or cannot resume the session, and goes once when it runs again', async () => {
  const { s, send, drain, statusOf } = await open(['live']);
  const cli = path.join(s.home, 'claude');
  // Longer than a pipe holds, so a process that exits without reading it breaks the write.
  const first = `first ${'x'.repeat(400_000)}`;
  await drain(s);
  await send(s, 'live', first);
  fs.renameSync(cli, `${cli}.away`);
  const s2 = await restart(s);
  const why = async () => (await statusOf(s2, 'live')).held.map(m => m.why);
  await until(async () => (await why())[0] === 'Claude Code did not start');
  assert.equal(heldFiles(s).length, 1);

  fs.writeFileSync(cli, '#!/bin/sh\necho x >> "$0.runs"\nexit 3\n', { mode: 0o755 });
  // A new message has the held ones tried again at once.
  assert.equal((await send(s2, 'live', 'second')).queued, true);
  await until(() => fs.existsSync(`${cli}.runs`));
  await until(async () => (await statusOf(s2, 'live')).state === 'idle');
  assert.deepEqual(await why(), ['Claude Code did not start', 'Claude Code did not start']);
  assert.equal(heldFiles(s).length, 2);

  // What the real CLI prints when it cannot resume.
  const failed = JSON.stringify({ type: 'result', subtype: 'error_during_execution', is_error: true, num_turns: 0, errors: ['No conversation found'] });
  fs.writeFileSync(cli, `#!/bin/sh\necho '${failed}'\necho x >> "$0.failed"\nexit 1\n`, { mode: 0o755 });
  assert.equal((await send(s2, 'live', 'third')).queued, true);
  await until(() => fs.existsSync(`${cli}.failed`));
  await until(async () => (await statusOf(s2, 'live')).state === 'idle');
  assert.equal(heldFiles(s).length, 3);

  fs.renameSync(`${cli}.away`, cli);
  assert.equal((await send(s2, 'live', 'fourth')).queued, true);
  await until(() => heldFiles(s).length === 0);
  await until(() => users(cliCalls(s)).length === 4);
  assert.deepEqual(users(cliCalls(s)).map(textOf), [first, 'second', 'third', 'fourth']);
  assert.equal(times(s2.errors(), 'is not delivered yet: Claude Code did not start.'), 1, 'logged once');
});

test('a held file that cannot be read, and a message whose session is archived, stay on disk, are logged once and stop no other', async () => {
  const { s, send, drain, statusOf } = await open(['live', 'gone']);
  await drain(s);
  await send(s, 'gone', 'for the archived one');
  await send(s, 'live', 'for the live one');
  const bad = { '0000000000000001.json': 'nope', '0000000000000002.json': JSON.stringify({ id: '../up', text: 'x', at: 1, mode: 'plan', images: [], documents: [] }) };
  for (const [name, text] of Object.entries(bad)) fs.writeFileSync(path.join(heldDir(s), name), text);
  const layout = fs.existsSync(s.layout) ? JSON.parse(fs.readFileSync(s.layout, 'utf8')) : {};
  fs.writeFileSync(s.layout, JSON.stringify({ ...layout, archived: { gone: new Date().toISOString() } }));
  const s2 = await restart(s);
  await until(() => users(cliCalls(s)).includes('for the live one'));
  await until(() => times(s2.errors(), 'is not delivered yet: its session is archived.') === 1);
  assert.equal((await statusOf(s2, 'gone')).held[0].why, 'its session is archived', 'the page can say why');
  for (const name of Object.keys(bad)) assert.equal(times(s2.errors(), `${name} in place`), 1, s2.errors());
  assert.deepEqual(users(cliCalls(s)), ['for the live one']);
  await until(() => heldFiles(s).length === 3);
});

test('a ! command held for the restart is drawn once, across a reload', { skip: chromium ? false : notFound(), timeout: 60_000 }, async t => {
  const { s, drain } = await open(['bang']);
  const page = await browser.open(s.origin);
  t.after(() => page.close());
  await page.until(`document.readyState === 'complete' && !!document.querySelector('#password')`);
  await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
  await page.click('.gate-actions button[type=submit]');
  await page.until(`!document.querySelector('#boot') && !!document.querySelector('.list-foot')`, 10_000);
  await page.evaluate(`location.hash = '#/s/bang'`);
  await page.until(`!!document.querySelector('#text')`);
  await drain(s);
  await page.evaluate(`(el => { el.value = '!echo build passed'; el.dispatchEvent(new Event('input', { bubbles: true })); })(document.querySelector('#text'))`);
  await page.until(`!document.querySelector('#send').disabled`);
  await page.click('#send');
  const held = `!!document.querySelector('#items')?.innerText.includes('Sends once GhostShell has restarted.')`;
  const blocks = `document.querySelectorAll('#items li.bash').length`;
  await page.until(held, 15_000);
  assert.equal(await page.evaluate(blocks), 1);
  await page.reload();
  await page.until(`${held} && document.querySelector('.bash-foot')?.textContent.includes('Exit 0')`, 15_000);
  assert.equal(await page.evaluate(blocks), 1);
});

test('a chat shows a held message as sending once, across a reload, until it is delivered', { skip: chromium ? false : notFound(), timeout: 60_000 }, async t => {
  const { s, drain } = await open(['live']);
  const page = await browser.open(s.origin);
  t.after(() => page.close());
  await page.until(`document.readyState === 'complete' && !!document.querySelector('#password')`);
  await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
  await page.click('.gate-actions button[type=submit]');
  await page.until(`!document.querySelector('#boot') && !!document.querySelector('.list-foot')`, 10_000);
  await page.evaluate(`location.hash = '#/s/live'`);
  await page.until(`!!document.querySelector('#text')`);
  await drain(s);
  await page.evaluate(`(el => { el.value = 'wait for me'; el.dispatchEvent(new Event('input', { bubbles: true })); })(document.querySelector('#text'))`);
  await page.until(`!document.querySelector('#send').disabled`);
  await page.click('#send');
  const note = `[...document.querySelectorAll('.held-note')].map(n => n.textContent.trim())`;
  const shown = `document.querySelector('#transcript').innerText.split('wait for me').length - 1`;
  await page.until(`${note}.length === 1`);
  assert.deepEqual(await page.evaluate(note), ['Sends once GhostShell has restarted.']);
  await page.until(`${shown} === 1`);
  await page.reload();
  await page.until(`${note}.length === 1`, 15_000);
  assert.equal(await page.evaluate(shown), 1);
  await restart(s, { samePort: true });
  await until(() => users(cliCalls(s)).includes('wait for me'));
  await page.until(`${note}.length === 0`, 20_000);
  // The fake CLI writes no transcript, so the delivered message's own copy does not come back.
  assert.ok(await page.evaluate(shown) <= 1);
});
