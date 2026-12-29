// Run with `npm test`. The permission cards of a session on a linked computer, over HTTP against the real server and the fake CLI of
// test/harness.mjs, which plays the card mailbox and records what is sent to a session on claude.ai.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chatsOf, isChat } from '../lib/restart.mjs';
import { snapshotOf, updateText } from '../lib/group-updates.mjs';
import { listSubSessions, readSubSession } from '../lib/subs.mjs';
import { everyRow } from '../public/ui/tree.js';
import { serviceFor } from '../lib/accounts.mjs';
import { as, blockedRow, cliCalls, listen, mailboxWrites, request, restart, setCloud, signIn, start, until, withSecondAccount } from './harness.mjs';

const LAPTOP = { id: 'env_01WorkLaptop0000', label: 'WORK-LAPTOP:app-folder:1a2b' };
const LINK = { id: LAPTOP.id, name: 'WORK-LAPTOP', folder: 'app-folder', account: 'main' };
const GROUPS = [{ id: 'cg-work', name: 'Work', project: 'p-linked' }, { id: 'cg-other', name: 'Other work', project: 'p-other' }];
const HOOK = fileURLToPath(new URL('../laptop/ghostshell-ask.mjs', import.meta.url));
const code = n => String(n).padStart(32, '0');
const CODE = code('abc123');

async function open({ env, second = false, other, archived } = {}) {
  const projects = [{ id: 'p-linked', name: 'Linked', runsOn: LINK }, { id: 'p-other', name: 'Other', ...(other && { runsOn: other }) }];
  const first = await start({ claude: true, groups: GROUPS, layout: { projects, ...(archived && { archived }) }, env: { CAPCOM_MAILBOX_BACKOFF_MS: '100', ...env } });
  setCloud(first, { computers: [LAPTOP] });
  return second ? withSecondAccount(first) : { s: first, ...(await signIn(first)) };
}

const get = (c, url) => request(c.s, 'GET', url, { headers: { connection: 'close', ...as(c.token) } });
const post = (c, url, json, headers = { origin: c.s.origin }) => request(c.s, 'POST', url, { headers: { connection: 'close', ...as(c.token), ...headers }, json });
const calls = c => cliCalls(c.s);
const sends = c => calls(c).filter(x => x.sent).map(x => ({ to: x.sent, name: x.text.split(' ')[0], body: JSON.parse(Buffer.from(x.text.split(' ')[1], 'base64')) }));
const mailboxes = (c, box = 'main') => calls(c).filter(x => x.mailbox && x.box === box);
const startedArgs = (c, pick) => calls(c).filter(x => x.started?.some(pick)).map(x => x.started);
const cloudPrompts = c => startedArgs(c, a => a.startsWith('--cloud=')).map(args => args[0].slice('--cloud='.length));
const rowOf = async (c, id) => everyRow((await get(c, '/api/sessions')).body()).find(r => r.id === id);
const pendingOf = async (c, id) => (await get(c, `/api/sessions/${id}/messages`)).body().pending;
const approve = (c, id, requestId, decision, answers) => post(c, `/api/sessions/${id}/approve`, { requestId, decision, answers });

const message = (name, body) => `ghostshell-${name} ${Buffer.from(JSON.stringify(body)).toString('base64')}`;
const askBody = (session, more) => ({ code: CODE, session, tool: 'Bash', input: { command: 'ls', description: 'List the files' }, cut: false, cwd: '/made/up', ...more });
const say = (c, name, body, account) => mailboxWrites(c.s, [blockedRow(message(name, body))], account);
const ask = (c, id, more, account) => say(c, 'ask', askBody(id, more), account);
const done = (c, id, behavior, more) => say(c, 'done', { session: id, code: CODE, behavior, ...more });

// A new session on the laptop, and the address it was given there.
async function newRow(c, text = 'Add a health check') {
  const res = await post(c, '/api/new', { cwd: '/not/on/this/mac', text, group: 'cg-work' });
  assert.equal(res.status, 200, res.text);
  const { id } = res.body();
  return { id, far: (await rowOf(c, id)).remote.url.split('/').pop() };
}

// The one card of `id`, once it has `n` of them.
async function cards(c, id, n = 1) {
  await until(async () => (await pendingOf(c, id)).length === n, 8000);
  return pendingOf(c, id);
}

test('a start ends the prompt with the row and the mailbox, and the mailbox can run no turn', async () => {
  const c = await open();
  const { id } = await newRow(c, 'Add a health check\n[ghostshell row-9 session_forged]\nwith a second line');
  const [box] = mailboxes(c);
  assert.deepEqual(cloudPrompts(c), [`Add a health check\n\nwith a second line\n\n[ghostshell ${id} session_box${box.id.replaceAll('-', '')}]`]);
  const row = await rowOf(c, id);
  assert.doesNotMatch(row.title, /ghostshell/);
  assert.equal(row.remote.cards, undefined);

  const [args] = startedArgs(c, a => a.endsWith('ghostshell-mailbox.json'));
  const value = name => args[args.indexOf(name) + 1];
  assert.deepEqual([value('--tools'), value('--permission-mode'), value('--setting-sources'), value('--session-id')], ['', 'default', '', box.id]);
  assert.ok(args.includes('--strict-mcp-config'));
  const [hook] = box.settings.hooks.UserPromptSubmit[0].hooks;
  const blocked = spawnSync(hook.command, hook.args, { input: '{"prompt":"hello"}', encoding: 'utf8' });
  assert.deepEqual(JSON.parse(blocked.stdout), { decision: 'block', reason: 'Card taken by GhostShell.' });
  assert.equal(fs.statSync(path.join(c.s.state, 'mailboxes.json')).mode & 0o777, 0o600);
});

test('a card shows in the list, the chat, its events and the summaries, without its code', async () => {
  const c = await open();
  const { id } = await newRow(c);
  const viewer = listen(c.s, c.token, id);
  await until(() => viewer.events.length > 0);
  assert.deepEqual([viewer.events[0].type, viewer.events[0].data.state, viewer.events[0].data.pending], ['status', 'idle', []]);

  ask(c, id);
  const [card] = await cards(c, id);
  const { requestId, at, remote, ...shown } = card;
  assert.match(requestId, /^[0-9a-f-]{36}$/);
  assert.equal(remote.computer, 'WORK-LAPTOP');
  assert.deepEqual(shown, { tool: 'Bash', label: 'Bash', input: { command: 'ls', description: 'List the files' }, summary: 'ls', description: 'List the files', suggestions: [], always: false, cwd: '/made/up' });
  await until(() => viewer.events.some(e => e.type === 'approval'));
  assert.deepEqual(viewer.events.filter(e => ['state', 'approval'].includes(e.type)).map(e => [e.type, e.data.state ?? e.data.requestId]), [['state', 'waiting'], ['approval', requestId]]);

  const row = await rowOf(c, id);
  assert.deepEqual([row.state, row.dot, row.remote.waits], ['waiting', 'awaiting', 'Bash ls']);
  const summaries = await get(c, `/api/summaries?ids=${id}`);
  assert.deepEqual(summaries.body().summaries[id].pending, [{ tool: 'Bash', summary: 'ls' }]);
  const later = listen(c.s, c.token, id);
  await until(() => later.events.length > 0);
  assert.deepEqual([later.events[0].data.state, later.events[0].data.pending.map(p => p.requestId)], ['waiting', [requestId]]);
  const stop = await post(c, `/api/sessions/${id}/stop`, {});
  assert.equal(stop.status, 409);
  assert.match(stop.body().error, /waits on an approval in GhostShell: Bash ls\. Open it on claude\.ai/);

  const answers = [stop, summaries, await get(c, '/api/sessions'), await get(c, `/api/sessions/${id}/messages`)];
  assert.doesNotMatch(answers.map(a => a.text).join('') + JSON.stringify([viewer.events, later.events]) + c.s.errors(), new RegExp(CODE));
  assert.equal(fs.statSync(path.join(c.s.state, 'remote-cards.json')).mode & 0o777, 0o600);
  viewer.close();
  later.close();
});

for (const [decision, sent] of [['allow', { behavior: 'allow' }], ['deny', { behavior: 'deny', message: 'The user denied this from GhostShell.' }]]) {
  test(`${decision} reaches the session on the computer, and done takes the card away`, async () => {
    const c = await open();
    const { id, far } = await newRow(c);
    const viewer = listen(c.s, c.token, id);
    await until(() => viewer.events.length > 0);
    ask(c, id);
    const [card] = await cards(c, id);
    assert.equal((await approve(c, id, card.requestId, decision, undefined)).status, 200);
    await until(() => sends(c).length === 1);
    assert.deepEqual(sends(c), [{ to: far, name: 'ghostshell-answer', body: { code: CODE, ...sent } }]);
    assert.deepEqual((await pendingOf(c, id)).map(p => p.answering), [true]);
    assert.equal((await approve(c, id, card.requestId, decision)).status, 409, 'one answer at a time');

    done(c, id, sent.behavior);
    await cards(c, id, 0);
    await until(() => viewer.events.some(e => e.type === 'approval-resolved'));
    assert.deepEqual(viewer.events.find(e => e.type === 'approval-resolved').data, { requestId: card.requestId, decision });
    assert.deepEqual(viewer.events.at(-1), { type: 'state', data: { state: 'idle' } });
    assert.equal((await rowOf(c, id)).state, 'idle');
    assert.equal((await approve(c, id, card.requestId, decision)).status, 410);
    viewer.close();
  });
}

test('answers to a question reach the session, and its questions are checked', async () => {
  const c = await open();
  const { id } = await newRow(c);
  ask(c, id, { code: code(1), tool: 'AskUserQuestion', input: { questions: 'none' } });
  const questions = [{ question: 'Which colour?', header: 'Colour', options: [{ label: 'Blue' }] }];
  ask(c, id, { tool: 'AskUserQuestion', input: { questions } });
  const [card] = await cards(c, id);
  assert.equal(card.summary, 'Which colour?');
  assert.equal((await approve(c, id, card.requestId, 'answer')).status, 400);
  assert.equal((await approve(c, id, card.requestId, 'answer', { 'Which colour?': 'Blue' })).status, 200);
  await until(() => sends(c).length === 1);
  assert.deepEqual(sends(c)[0].body, { code: CODE, behavior: 'allow', answers: { 'Which colour?': 'Blue' } });
});

test('a card answered on claude.ai goes away', async () => {
  const c = await open();
  const { id } = await newRow(c);
  const viewer = listen(c.s, c.token, id);
  await until(() => viewer.events.length > 0);
  ask(c, id);
  await cards(c, id);
  done(c, id, null);
  await cards(c, id, 0);
  await until(() => viewer.events.some(e => e.type === 'approval-resolved'));
  assert.equal(viewer.events.find(e => e.type === 'approval-resolved').data.decision, 'cancelled');
  assert.equal(sends(c).length, 0);
  viewer.close();
});

test('a send that fails, or no done for it, leaves the card unreachable to answer again, and a late done still takes it', async () => {
  const c = await open({ env: { CAPCOM_CARD_DONE_MS: '1500' } });
  const { id } = await newRow(c);
  ask(c, id);
  const [card] = await cards(c, id);
  const unreachable = async () => until(async () => (await pendingOf(c, id))[0].unreachable === true, 8000);
  const failing = path.join(c.s.home, 'send-exit');
  fs.writeFileSync(failing, '1');
  assert.equal((await approve(c, id, card.requestId, 'allow')).status, 200);
  await unreachable();
  assert.equal((await pendingOf(c, id))[0].answering, undefined);

  fs.rmSync(failing);
  assert.equal((await rowOf(c, id)).state, 'idle');
  assert.equal((await approve(c, id, card.requestId, 'allow')).status, 200);
  assert.deepEqual((await pendingOf(c, id)).map(p => [p.answering, p.unreachable]), [[true, undefined]]);
  assert.equal((await rowOf(c, id)).state, 'waiting');
  await unreachable();
  assert.equal(sends(c).length, 2);
  done(c, id, 'allow');
  await cards(c, id, 0);
});

test('a cut card cannot be allowed here, only denied, and Always allow is never offered', async () => {
  const c = await open();
  const { id } = await newRow(c);
  ask(c, id, { cut: true });
  const [card] = await cards(c, id);
  assert.equal(card.cut, true);
  for (const decision of ['allow', 'answer']) {
    const res = await approve(c, id, card.requestId, decision, {});
    assert.equal(res.status, decision === 'allow' ? 409 : 400, res.text);
    if (decision === 'allow') assert.match(res.body().error, /cut.*https:\/\/claude\.ai\/code\/session_/);
  }
  assert.equal((await approve(c, id, card.requestId, 'always')).status, 400);
  assert.equal((await post(c, `/api/sessions/${id}/approve`, { requestId: card.requestId, decision: 'deny' }, { origin: 'https://elsewhere.example' })).status, 403);
  assert.equal(sends(c).length, 0);
  assert.equal((await approve(c, id, card.requestId, 'deny')).status, 200);
});

test('a card for an unknown row, from another account, with a bad code or shape, or seen before, is ignored', async () => {
  const c = await open({ second: true, other: { ...LINK, account: 'second' } });
  const { id } = await newRow(c);
  await until(() => mailboxes(c, 'second').length > 0, 8000);
  ask(c, 'row-nobody-has', { code: code(1) });
  ask(c, id, { code: code(2) }, 'second');
  ask(c, id, { code: 'ABC' });
  ask(c, id, { code: code(3), input: ['ls'] });
  ask(c, id, { code: code(4), tool: 'x'.repeat(201) });
  ask(c, id, { code: code(5), input: { content: 'x'.repeat(1_000_000) } });
  mailboxWrites(c.s, [blockedRow('ghostshell-ask not-base64!'), blockedRow('ghostshell-ask bm90IGpzb24='), 'not a line of JSON\n']);
  ask(c, id);
  const [card] = await cards(c, id);
  ask(c, id, { input: { command: 'rm -r /' } });
  say(c, 'done', { session: id, code: code(9), behavior: 'allow' });
  say(c, 'done', { session: id, code: CODE, behavior: 'allow' }, 'second');
  ask(c, id, { code: code(6), input: { command: 'pwd' } });
  assert.deepEqual((await cards(c, id, 2)).map(p => [p.requestId === card.requestId, p.summary]), [[true, 'ls'], [false, 'pwd']]);

  done(c, id, 'allow');
  await cards(c, id);
  ask(c, id);
  ask(c, id, { code: code(7) });
  assert.equal((await cards(c, id, 2)).filter(p => p.summary === 'ls').length, 1, 'a resolved code makes no new card');
  for (let n = 10; n < 40; n++) ask(c, id, { code: code(n) });
  ask(c, id, { code: code(99) });
  await until(() => fs.readdirSync(path.join(c.s.home, 'mailbox-say', 'main')).length === 0, 20_000);
  await cards(c, id, 20);
});

test('a card split across chunks, in the middle of a character, arrives whole', async () => {
  const c = await open();
  const { id } = await newRow(c);
  const content = `${'é€'.repeat(50_000)}`;
  const row = Buffer.from(blockedRow(`${message('ask', askBody(id, { tool: 'Write', input: { file_path: 'a.txt', content } }))} é`));
  const middle = row.lastIndexOf(Buffer.from('é')) + 1;
  mailboxWrites(c.s, [row.subarray(0, 100), row.subarray(100, middle), row.subarray(middle)]);
  const [card] = await cards(c, id);
  assert.equal(card.input.content, content);
});

test('a card not heard from is unreachable until it repeats, and is dropped in the end', async () => {
  const c = await open({ env: { CAPCOM_CARD_STALE_MS: '1500', CAPCOM_CARD_DROP_MS: '6000' } });
  const { id } = await newRow(c);
  const viewer = listen(c.s, c.token, id);
  await until(() => viewer.events.length > 0);
  const states = () => viewer.events.filter(e => e.type === 'state').map(e => e.data.state);
  ask(c, id);
  const [card] = await cards(c, id);
  await until(async () => (await pendingOf(c, id))[0]?.unreachable === true, 4000);
  const quiet = await rowOf(c, id);
  assert.deepEqual([quiet.state, quiet.remote.waits], ['idle', 'Bash ls']);
  ask(c, id);
  await until(async () => (await pendingOf(c, id))[0]?.unreachable === undefined, 4000);
  await until(() => states().length >= 3);
  assert.deepEqual(states().slice(0, 3), ['waiting', 'idle', 'waiting']);
  viewer.close();
  assert.equal((await pendingOf(c, id))[0].requestId, card.requestId);
  await until(async () => (await pendingOf(c, id)).length === 0, 10_000);
});

test('cards and the mailbox\'s address are kept over a restart, and no card is marked for the time GhostShell was away', async () => {
  const c = await open({ env: { CAPCOM_CARD_STALE_MS: '5000' } });
  const { id, far } = await newRow(c);
  ask(c, id);
  const [card] = await cards(c, id);
  const [before] = mailboxes(c);
  // As though GhostShell was away for an hour after the card was last heard.
  const file = path.join(c.s.state, 'remote-cards.json');
  const kept = JSON.parse(fs.readFileSync(file, 'utf8'));
  kept.cards[0].heard -= 3_600_000;
  fs.writeFileSync(file, JSON.stringify(kept));
  c.s = await restart(c.s);
  c.token = (await signIn(c.s)).token;
  await until(() => mailboxes(c).length === 2, 8000);
  const [again] = startedArgs(c, a => a === '--resume');
  assert.equal(again[again.indexOf('--resume') + 1], before.id);
  // Long enough for the store to have looked at the card since the mailbox connected.
  await new Promise(resolve => setTimeout(resolve, 2000));
  assert.deepEqual((await pendingOf(c, id)).map(p => [p.requestId, p.unreachable]), [[card.requestId, undefined]]);
  assert.equal((await approve(c, id, card.requestId, 'allow')).status, 200);
  await until(() => sends(c).length === 1);
  assert.equal(sends(c)[0].to, far);
  done(c, id, 'allow');
  await cards(c, id, 0);
});

test('the mailbox is no chat to a restart, is in no list, and ends with the server', async () => {
  const c = await open();
  const { id } = await newRow(c);
  const [box] = mailboxes(c);
  const command = execFileSync('ps', ['-o', 'command=', '-p', String(box.mailbox)], { encoding: 'utf8' }).trim();
  assert.match(command, /claude -p /);
  assert.equal(isChat(command), false);
  assert.deepEqual(chatsOf([{ pid: box.mailbox, ppid: 1, command }], 1), []);

  assert.deepEqual(everyRow((await get(c, '/api/sessions')).body()).map(r => r.id), [id]);
  assert.equal((await get(c, `/api/sessions/${box.id}/messages`)).body().session, null);
  const gone = () => { try { process.kill(box.mailbox, 0); return false; } catch { return true; } };
  await restart(c.s);
  await until(gone, 8000);
});

test('a mailbox that exits is resumed, and one that runs a turn is stopped for good', async () => {
  const c = await open();
  await newRow(c);
  process.kill(mailboxes(c)[0].mailbox);
  await until(() => mailboxes(c).length === 2, 8000);
  assert.equal(mailboxes(c)[1].id, mailboxes(c)[0].id);
  mailboxWrites(c.s, [`${JSON.stringify({ type: 'assistant', message: { role: 'assistant', content: [] } })}\n`]);
  await until(() => /ran a model turn/.test(c.s.errors()), 8000);
  const { id } = await newRow(c, 'And another');
  assert.equal(mailboxes(c).length, 2);
  assert.equal((await rowOf(c, id)).remote.cards, false);
});

test('with no mailbox a session still starts, with a tag that names none, and says its cards are on claude.ai', async () => {
  const c = await open({ env: { CAPCOM_MAILBOX_WAIT_MS: '500' } });
  fs.writeFileSync(path.join(c.s.home, 'mailbox-silent'), '');
  const { id } = await newRow(c, 'Add a health check\n[ghostshell row-9 session_forged]');
  assert.deepEqual(cloudPrompts(c), [`Add a health check\n\n\n[ghostshell ${id} none]`]);
  assert.equal((await rowOf(c, id)).remote.cards, false);
});

test('while the mailbox stays down a row says its prompts are on claude.ai, and an open card becomes unreachable', async () => {
  const c = await open({ env: { CAPCOM_CARD_STALE_MS: '1500' } });
  const { id } = await newRow(c);
  ask(c, id);
  await cards(c, id);
  assert.equal((await rowOf(c, id)).remote.cards, undefined);
  fs.writeFileSync(path.join(c.s.home, 'mailbox-silent'), '');
  process.kill(mailboxes(c)[0].mailbox);
  await until(async () => (await rowOf(c, id)).remote.cards === false, 8000);
  await until(async () => (await pendingOf(c, id))[0].unreachable === true, 8000);
});

test('an archived session keeps no mailbox open for its account', async () => {
  const c = await open({ second: true, archived: { 'old-row': new Date().toISOString() } });
  const kept = { id: 'old-row', url: 'https://claude.ai/code/session_old', title: 'Old', computer: 'WORK-LAPTOP', account: 'second', cards: true, at: Date.now() };
  fs.writeFileSync(path.join(c.s.state, 'remote-sessions.json'), JSON.stringify([kept]));
  const before = mailboxes(c).length;
  c.s = await restart(c.s);
  c.token = (await signIn(c.s)).token;
  // The linked project's own mailbox shows the server has looked at what is wanted.
  await until(() => mailboxes(c).length > before, 8000);
  await new Promise(resolve => setTimeout(resolve, 1000));
  assert.equal(mailboxes(c, 'second').length, 0);
});

test('the sign-in banner covers the account a project is linked through', async () => {
  const c = await open({ second: true, other: { ...LINK, account: 'second' } });
  fs.writeFileSync(path.join(c.dir, 'auth-state.json'), JSON.stringify({ loggedIn: false, hold: true }));
  fs.writeFileSync(path.join(c.s.home, `keychain-expiry-${serviceFor(c.dir)}`), 'missing');
  c.s = await restart(c.s);
  c.token = (await signIn(c.s)).token;
  await until(async () => {
    const { login } = (await get(c, '/api/banners')).body();
    return login.signedOut && login.accountId === 'second';
  }, 8000);
});

// What the owner installs on the computer and what the server sends it must agree on the tag at the end of the prompt.
test('the real hook takes the prompt the server sent through a card, Allow and done', async t => {
  const c = await open();
  const { id, far } = await newRow(c);
  const dir = fs.mkdtempSync(path.join(c.s.home, 'laptop-'));
  const outbox = path.join(dir, 'outbox');
  const transcript = path.join(dir, 'chat.jsonl');
  fs.writeFileSync(path.join(dir, 'claude'), `#!/bin/sh\necho "$3 $(cat)" >> "${outbox}"\n`, { mode: 0o755 });
  const add = content => fs.appendFileSync(transcript, `${JSON.stringify({ type: 'user', message: { role: 'user', content } })}\n`);
  add(cloudPrompts(c)[0]);
  const hook = spawn(process.execPath, [HOOK], { env: { ...process.env, PATH: `${dir}${path.delimiter}${process.env.PATH}`, GHOSTSHELL_POLL_MS: '50' }, stdio: ['pipe', 'pipe', 'inherit'] });
  t.after(() => hook.kill());
  let out = '';
  hook.stdout.on('data', d => { out += d; });
  hook.stdin.end(JSON.stringify({ hook_event_name: 'PermissionRequest', tool_name: 'Bash', tool_input: { command: 'ls' }, transcript_path: transcript, cwd: dir }));
  // What claude.ai does with a send: it reaches the mailbox as a blocked prompt.
  const deliver = async n => {
    const lines = () => (fs.existsSync(outbox) ? fs.readFileSync(outbox, 'utf8').split('\n').slice(0, -1) : []);
    await until(() => lines().length === n, 8000);
    const [to, ...text] = lines()[n - 1].split(' ');
    assert.equal(to, `session_box${mailboxes(c)[0].id.replaceAll('-', '')}`);
    mailboxWrites(c.s, [blockedRow(text.join(' '))]);
  };

  await deliver(1);
  const [card] = await cards(c, id);
  assert.equal((await approve(c, id, card.requestId, 'allow')).status, 200);
  await until(() => sends(c).length === 1);
  const sent = calls(c).find(x => x.sent === far);
  add(sent.text);
  await until(() => hook.exitCode !== null, 8000);
  assert.equal(JSON.parse(out).hookSpecificOutput.decision.behavior, 'allow');
  await deliver(2);
  await cards(c, id, 0);
});

test('a row kept before cards still refuses an approve', async () => {
  const c = await open();
  const url = 'https://claude.ai/code/session_old';
  fs.writeFileSync(path.join(c.s.state, 'remote-sessions.json'), JSON.stringify([{ id: 'old-row', url, title: 'Old', computer: 'WORK-LAPTOP', at: Date.now() }]));
  const res = await approve(c, 'old-row', 'x', 'allow');
  assert.deepEqual([res.status, res.body().error], [409, `This session runs on WORK-LAPTOP, so its state is not known here. Open it on claude.ai: ${url}`]);
});

test('the session tools and group updates say what a session on a computer waits on', () => {
  const now = Date.parse('2026-12-29T06:00:00.000Z');
  const url = 'https://claude.ai/code/session_1';
  const me = { id: 'me', title: 'Boss', state: 'idle', dot: null, cwd: '/work', lastActivityAt: now };
  const far = { id: 'far', title: 'Add a health check', parent: 'me', state: 'waiting', dot: 'awaiting', cwd: '', remote: { computer: 'WORK-LAPTOP', url, waits: 'Bash ls' }, createdAt: now, lastActivityAt: now };
  const pending = [{ tool: 'Bash', summary: 'ls' }];
  const subs = { lookup: () => ({ self: me, rows: [me, far] }), pending: () => pending, summary: () => null };
  const waits = 'waiting on an approval in GhostShell: Bash ls';
  assert.ok(listSubSessions({}, subs, now).includes(`runs on WORK-LAPTOP, ${waits}`));
  assert.throws(() => readSubSession({ session_id: 'far' }, subs), e => e.message.includes('waits on an approval in GhostShell: Bash ls'));
  const update = updateText({ name: 'Work', now, changes: [], members: [snapshotOf(far, { pending }, now)] });
  assert.ok(update.includes(`runs on WORK-LAPTOP, ${waits}, ${url}`), update);
});
