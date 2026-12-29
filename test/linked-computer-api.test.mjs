// Run with `npm test`. A project linked to a computer, over HTTP against the real server and the fake CLI of test/harness.mjs, which draws the
// /remote-env menu and answers --cloud: what starts there, what is refused, and that no chat ever starts on this Mac for such a session.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { listGroupSessions, readGroupSession } from '../lib/groups.mjs';
import { snapshotOf, updateText } from '../lib/group-updates.mjs';
import { findSessions } from '../lib/layout-tools.mjs';
import { listSubSessions, readSubSession, sendSession } from '../lib/subs.mjs';
import { everyRow } from '../public/ui/tree.js';
import { as, cliCalls, forCards, request, setCloud, signIn, start, until, withSecondAccount } from './harness.mjs';

const LAPTOP = { id: 'env_01WorkLaptop0000', label: 'WORK-LAPTOP:app-folder:1a2b' };
const LINK = { id: LAPTOP.id, name: 'WORK-LAPTOP', folder: 'app-folder', account: 'main' };
const CHAT = '3b1f6c0e-8a2d-4f57-9c14-d27e50a6b8c1';
const PROJECTS = [{ id: 'p-linked', name: 'Linked', runsOn: LINK }, { id: 'p-here', name: 'Here' }];
const GROUPS = [{ id: 'cg-work', name: 'Work', project: 'p-linked', session: CHAT }, { id: 'cg-home', name: 'Home work', project: 'p-here' }];
const SESSIONS = [
  { id: 'boss', title: 'Boss', folder: 'work', group: 'cg-work', ago: 3 },
  { id: CHAT, title: 'Talk about the work', source: 'cli', group: 'cg-work', ago: 1 },
];
const CHIPS = [
  { toolUseId: 'toolu_boss', sessionId: 'boss', title: 'From a session', prompt: 'Tidy the readme', cwd: '/not/on/this/mac', at: Date.now() },
  { toolUseId: 'toolu_chat', sessionId: CHAT, title: 'From the group chat', prompt: 'Fix the build', at: Date.now() },
];
// With no folder of its own, a session's chip starts in its maker's.
const BARE = { toolUseId: 'toolu_bare', sessionId: 'boss', title: 'With no folder', prompt: 'begin a session', at: Date.now() };

async function open({ computers = [LAPTOP], env, chips = CHIPS, second = false } = {}) {
  const first = await start({ claude: true, sessions: SESSIONS, groups: GROUPS, layout: { projects: PROJECTS }, chips, env });
  setCloud(first, { computers });
  return second ? withSecondAccount(first) : { s: first, ...(await signIn(first)) };
}

const get = (c, url, headers) => request(c.s, 'GET', url, { headers: { connection: 'close', ...as(c.token), ...headers } });
const post = (c, url, json, headers = { origin: c.s.origin }) => request(c.s, 'POST', url, { headers: { connection: 'close', ...as(c.token), ...headers }, json });
const newIn = (c, more) => post(c, '/api/new', { cwd: '/not/on/this/mac', text: 'Add a health check', group: 'cg-work', ...more });
const startChip = (c, toolUseId, more) => post(c, '/api/chips/start', { sessionId: toolUseId === 'toolu_chat' ? CHAT : 'boss', toolUseId, ...more });
const index = async c => (await get(c, '/api/sessions')).body();
const rowOf = async (c, id) => everyRow(await index(c)).find(r => r.id === id);
const chipNow = async (c, id) => (await get(c, '/api/chips')).body().chips.find(x => x.toolUseId === id);
const started = c => cliCalls(c.s).filter(x => x.started && !forCards(x.started)).map(x => x.started);
const cloudStarts = c => started(c).filter(args => args.some(a => a.startsWith('--cloud=')));
const localStarts = c => started(c).filter(args => !args.includes('/remote-env') && !args.some(a => a.startsWith('--cloud=')));
const argOf = (args, name) => args[args.indexOf(name) + 1];
const startedIn = (c, dir) => cliCalls(c.s).filter(x => x.started && x.configDir === dir && !forCards(x.started)).length;
const pin = async (c, kind, id, account) => {
  const res = await post(c, '/api/layout/account', { kind, id, account });
  assert.equal(res.status, 200, res.text);
};
const gone = pid => { try { process.kill(pid, 0); return false; } catch { return true; } };

test('GET /api/computers lists the computers online now, not Anthropic\'s environments, and leaves no process behind', async () => {
  const c = await open({ computers: [LAPTOP, { id: 'env_01SpareDesktop00', label: 'SPARE-DESKTOP:other folder:9f0e' }, { id: 'env_01AnotherCloud00', label: 'Cloud 1' }] });
  const res = await get(c, '/api/computers', { 'sec-fetch-site': 'same-origin' });
  assert.equal(res.status, 200, res.text);
  assert.deepEqual(res.body(), { computers: [LINK, { id: 'env_01SpareDesktop00', name: 'SPARE-DESKTOP', folder: 'other folder', account: 'main' }], failed: [] });
  const [menu] = started(c);
  assert.equal(argOf(menu, '--setting-sources'), '');
  assert.ok(menu.includes('--strict-mcp-config'));
  await until(() => cliCalls(c.s).filter(x => x.pid).every(x => gone(x.pid)), 8000);
});

test('a page on another site cannot list the computers', async () => {
  const c = await open();
  assert.equal((await get(c, '/api/computers', { 'sec-fetch-site': 'cross-site' })).status, 403);
  assert.equal(started(c).length, 0);
});

test('a menu that never draws is reported for its account', async () => {
  const c = await open({ env: { CAPCOM_COMPUTER_LIST_MS: '2000' } });
  setCloud(c.s, { menu: 'trust' });
  const res = await get(c, '/api/computers');
  assert.deepEqual(res.body().computers, []);
  assert.match(res.body().failed[0].error, /trust/);
});

test('a project is linked to an online computer by id alone, shows it in the index and can be unlinked', async () => {
  const c = await open();
  const link = (body, headers) => post(c, '/api/layout/runs-on', body, headers);
  assert.equal((await link({ id: 'p-here', computer: LAPTOP.id }, {})).status, 403);
  assert.equal((await link({ id: 'p-here', computer: 'env_01NotOnline0000' })).status, 409);
  assert.equal((await link({ id: 'p-gone', computer: LAPTOP.id })).status, 404);
  const made = await link({ id: 'p-here', computer: LAPTOP.id, name: 'Made up', folder: '/made/up', account: 'other' });
  assert.deepEqual([made.status, made.body()], [200, { id: 'p-here', runsOn: LINK }]);
  assert.deepEqual((await index(c)).projects.find(p => p.id === 'p-here').runsOn, LINK);
  assert.deepEqual((await link({ id: 'p-here', computer: null })).body(), { id: 'p-here', runsOn: null });
  assert.equal((await index(c)).projects.find(p => p.id === 'p-here').runsOn, undefined);
});

test('a new session in a linked project\'s group opens on the computer and nothing starts on this Mac', async () => {
  const c = await open();
  const res = await newIn(c, { text: '-v is a prompt, not a flag\nwith a second line' });
  assert.equal(res.status, 200, res.text);
  const [args, ...more] = cloudStarts(c);
  assert.equal(more.length, 0);
  assert.equal(args[0].replace(/\n\n\[ghostshell [0-9a-f-]+ session_\w+\]$/, ''), '--cloud=-v is a prompt, not a flag\nwith a second line');
  assert.deepEqual(JSON.parse(argOf(args, '--settings')), { remote: { defaultEnvironmentId: LAPTOP.id } });
  assert.equal(argOf(args, '--permission-mode'), 'default');
  assert.ok(!fs.existsSync(path.dirname(argOf(args, '--debug-file'))), 'the debug log is removed');
  const row = await rowOf(c, res.body().id);
  assert.equal(row.group, 'cg-work');
  assert.equal(row.remote.computer, 'WORK-LAPTOP');
  assert.match(row.remote.url, /^https:\/\/claude\.ai\/code\/session_\w+$/);
  assert.equal(localStarts(c).length, 0, 'no chat started on this Mac');
});

test('a new session under a session of a linked project opens on the computer and nests under it', async () => {
  const c = await open();
  const res = await post(c, '/api/new', { text: 'Add a health check', parent: 'boss' });
  assert.equal(res.status, 200, res.text);
  assert.equal((await rowOf(c, res.body().id)).parent, 'boss');
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [1, 0]);
});

test('Start on a chip of a session, and of a group\'s chat, opens on the computer in the same place', async () => {
  const c = await open();
  // An open chip says where it starts, and asks for no account or folder of this Mac.
  const waiting = await chipNow(c, 'toolu_boss');
  assert.deepEqual([waiting.computer, waiting.accountCard], ['WORK-LAPTOP', undefined]);
  for (const [toolUseId, place] of [['toolu_boss', { parent: 'boss' }], ['toolu_chat', { group: 'cg-work' }]]) {
    const res = await startChip(c, toolUseId);
    assert.equal(res.status, 200, res.text);
    assert.equal(res.body().chip.status, 'started');
    const row = await rowOf(c, res.body().id);
    for (const [key, value] of Object.entries(place)) assert.equal(row[key], value, toolUseId);
    assert.equal(row.remote.computer, 'WORK-LAPTOP');
  }
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [2, 0]);
});

test('a session\'s cards are told which computer they would start on, and no account of this Mac', async () => {
  const c = await open();
  const cards = async () => (await get(c, `/api/sessions/${CHAT}/chips`)).body();
  const linked = await cards();
  assert.deepEqual([linked.computerDefault, linked.accountDefault], ['WORK-LAPTOP', undefined]);
  assert.equal((await post(c, '/api/layout/runs-on', { id: 'p-linked', computer: null })).status, 200);
  assert.equal((await cards()).computerDefault, undefined);
});

test('with the computer offline nothing starts, the chip stays open, and `here` starts it on this Mac', async () => {
  const c = await open({ computers: [] });
  const refused = await startChip(c, 'toolu_chat');
  const cannot = 'This chip names no folder, and a group\'s session has none of its own. Ask it to suggest the task again with a folder.';
  assert.deepEqual([refused.status, refused.body()], [409, { error: 'WORK-LAPTOP is offline.', offline: { computer: 'WORK-LAPTOP', cannot } }]);
  const fresh = await newIn(c);
  assert.deepEqual([fresh.status, fresh.body().offline], [409, { computer: 'WORK-LAPTOP', cannot: 'That folder does not exist on this Mac.' }]);
  assert.equal((await chipNow(c, 'toolu_chat')).status, 'open');
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);

  const here = await newIn(c, { cwd: c.s.home, text: 'begin a session', here: true });
  assert.equal(here.status, 200, here.text);
  await until(() => localStarts(c).length === 1, 20_000);
  assert.equal((await rowOf(c, here.body().id)).remote, undefined);
});

test('a started chip keeps the name of the computer it ran on, and an open one follows the project', async () => {
  const c = await open();
  const cards = async () => Object.fromEntries((await get(c, '/api/sessions/boss/chips')).body().chips.map(x => [x.toolUseId, x]));
  const res = await startChip(c, 'toolu_boss');
  assert.equal(res.body().chip.computer, 'WORK-LAPTOP', res.text);
  setCloud(c.s, { computers: [{ id: 'env_01SpareDesktop00', label: 'SPARE-DESKTOP:other-folder:9f0e' }] });
  assert.equal((await post(c, '/api/layout/runs-on', { id: 'p-linked', computer: 'env_01SpareDesktop00' })).status, 200);
  assert.equal((await cards()).toolu_boss.computer, 'WORK-LAPTOP');
  assert.equal((await chipNow(c, 'toolu_chat')).computer, 'SPARE-DESKTOP');
  assert.equal((await post(c, '/api/layout/runs-on', { id: 'p-linked', computer: null })).status, 200);
  assert.equal((await cards()).toolu_boss.computer, 'WORK-LAPTOP');
  assert.equal((await chipNow(c, 'toolu_chat')).computer, undefined);
});

test('the offline reply names the folder a start on this Mac would use, and that start runs nowhere else', async () => {
  const c = await open({ computers: [], chips: [...CHIPS, BARE] });
  const folder = (await rowOf(c, 'boss')).cwd;
  const offline = { computer: 'WORK-LAPTOP', folder };
  assert.deepEqual((await startChip(c, 'toolu_bare')).body().offline, offline);
  assert.equal((await startChip(c, 'toolu_boss')).body().offline.cannot, 'Its folder, /not/on/this/mac, is not on this Mac.');
  assert.deepEqual((await newIn(c, { cwd: c.s.home })).body().offline, { computer: 'WORK-LAPTOP', folder: c.s.home });

  for (const confirmCwd of [undefined, c.s.home]) {
    const moved = await startChip(c, 'toolu_bare', { here: true, confirmCwd });
    assert.deepEqual([moved.status, moved.body().offline], [400, offline], moved.text);
  }
  const elsewhere = await newIn(c, { cwd: folder, here: true, confirmCwd: c.s.home });
  assert.deepEqual([elsewhere.status, elsewhere.body().offline], [409, offline], elsewhere.text);
  assert.equal(localStarts(c).length, 0);

  const here = await startChip(c, 'toolu_bare', { here: true, confirmCwd: folder });
  assert.equal(here.status, 200, here.text);
  assert.equal(here.body().chip.computer, undefined);
  await until(() => localStarts(c).length === 1, 20_000);
});

test('with two accounts the offline reply carries the account card, and a start here runs only on the account it showed', async () => {
  const c = await open({ computers: [], chips: [...CHIPS, BARE], second: true });
  await pin(c, 'group', 'cg-work', 'second');
  const folder = (await rowOf(c, 'boss')).cwd;
  const card = async res => (await res).body().offline.accountCard;
  const shown = await card(startChip(c, 'toolu_bare'));
  assert.deepEqual([shown.account, shown.from, shown.fromName], ['second', 'group', 'Work']);
  assert.equal((await card(newIn(c, { cwd: folder }))).account, 'second');

  await pin(c, 'group', 'cg-work', 'main');
  const was = { here: true, confirmCwd: folder, account: null, confirmAccount: 'second' };
  const moved = await startChip(c, 'toolu_bare', was);
  assert.deepEqual([moved.status, moved.body().offline.accountCard.account], [409, 'main'], moved.text);
  const fresh = await newIn(c, { cwd: folder, ...was });
  assert.deepEqual([fresh.status, fresh.body().offline.accountCard.account], [409, 'main'], fresh.text);
  assert.equal(localStarts(c).length, 0);

  await pin(c, 'group', 'cg-work', 'second');
  const here = await startChip(c, 'toolu_bare', was);
  assert.equal(here.status, 200, here.text);
  await until(() => startedIn(c, c.dir) === 1, 20_000);
});

for (const [kind, id] of [['group', 'cg-work'], ['project', 'p-linked']]) {
  test(`a session on this Mac under one on a computer keeps the ${kind}'s account pin`, async () => {
    const c = await open({ second: true });
    await pin(c, kind, id, 'second');
    const parent = (await newIn(c)).body().id;
    const res = await post(c, '/api/new', { cwd: c.s.home, text: 'begin a session', parent, here: true });
    assert.equal(res.status, 200, res.text);
    await until(() => localStarts(c).length === 1, 20_000);
    assert.equal(startedIn(c, c.dir), 1);
  });
}

test('a session that opens anywhere but the computer is an error with its link, keeps no row and leaves the chip open', async () => {
  const c = await open();
  for (const [how, error] of [['cloud', /did not open on WORK-LAPTOP.*https:\/\/claude\.ai\/code\/session_/], ['other', /did not open on WORK-LAPTOP/], ['nolog', /could not tell/], ['fail', /The fake refused/]]) {
    setCloud(c.s, { computers: [LAPTOP], start: how });
    const res = await startChip(c, 'toolu_boss');
    assert.equal(res.status, 502, res.text);
    assert.match(res.body().error, error, how);
    assert.equal(res.body().chip, undefined);
  }
  assert.equal((await chipNow(c, 'toolu_boss')).status, 'open');
  assert.equal(everyRow(await index(c)).filter(r => r.remote).length, 0);
  assert.equal(localStarts(c).length, 0);
});

test('a start that never answers says the session may have opened', async () => {
  const c = await open({ env: { CAPCOM_COMPUTER_START_MS: '4000' } });
  setCloud(c.s, { computers: [LAPTOP], start: 'hang' });
  const res = await newIn(c);
  assert.equal(res.status, 504, res.text);
  assert.match(res.body().error, /may have opened.*claude\.ai/);
  await until(() => cliCalls(c.s).filter(x => x.pid).every(x => gone(x.pid)), 8000);
});

test('a second press while a start is under way opens nothing', async () => {
  const c = await open();
  setCloud(c.s, { computers: [LAPTOP], wait: 1000 });
  for (const press of [() => newIn(c), () => startChip(c, 'toolu_boss')]) {
    const before = cloudStarts(c).length;
    const answers = await Promise.all([press(), press()]);
    assert.deepEqual(answers.map(a => a.status).sort(), [200, 409]);
    assert.equal(cloudStarts(c).length, before + 1);
  }
});

test('attachments and a message that is only a session id or claude.ai address are refused', async () => {
  const c = await open();
  const image = { mediaType: 'image/png', data: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==' };
  const attached = await newIn(c, { images: [image] });
  assert.equal(attached.status, 400, attached.text);
  assert.match(attached.body().error, /Attachments cannot be sent to WORK-LAPTOP/);
  for (const text of ['session_01abc', ' https://claude.ai/code/session_01abc ', CHAT]) {
    const res = await newIn(c, { text });
    assert.equal(res.status, 400, text);
  }
  assert.equal(cloudStarts(c).length, 0);
});

test('every way to talk to or set up a chat refuses a session on a computer, and the list still renames, moves and archives it', async () => {
  const c = await open();
  const { id } = (await newIn(c)).body();
  const where = /runs on WORK-LAPTOP, so its state is not known here\. Open it on claude\.ai: https:\/\/claude\.ai\/code\/session_/;
  for (const [url, body] of [['send', { text: 'hello' }], ['mode', { mode: 'plan' }], ['model', { model: 'opus' }], ['stop', {}], ['remote', { enabled: true }], ['terminal', {}]]) {
    const res = await post(c, `/api/sessions/${id}/${url}`, body);
    assert.equal(res.status, 409, `${url}: ${res.text}`);
    assert.match(res.body().error, where);
  }
  const pinned = await post(c, '/api/layout/account', { kind: 'session', id, account: null });
  assert.equal(pinned.status, 409, pinned.text);
  const commands = await post(c, '/api/commands', { id });
  assert.equal(commands.status, 409, commands.text);

  assert.equal((await post(c, '/api/layout/rename', { id, title: 'Renamed' })).status, 200);
  assert.equal((await rowOf(c, id)).title, 'Renamed');
  assert.equal((await post(c, '/api/layout/move', { id, group: 'cg-home' })).status, 200);
  assert.equal((await rowOf(c, id)).group, 'cg-home');
  assert.equal((await post(c, '/api/layout/archive', { id, archived: true })).status, 200);
  assert.equal((await index(c)).pinned.length, 0);
  assert.equal(localStarts(c).length, 0);
});

test('send_session refuses a session on a computer and says to use SendMessage', () => {
  const rows = [{ id: 'me' }, { id: 'far', remote: { url: 'https://claude.ai/code/session_1', computer: 'WORK-LAPTOP' } }];
  const subs = { lookup: () => ({ self: rows[0], rows }), send: () => assert.fail('it was sent') };
  assert.throws(() => sendSession({ session_id: 'far', message: 'Please rebase' }, subs), /runs on WORK-LAPTOP.*SendMessage/);
});

test('no tool or group update says a session on a computer is idle, done or finished, and each gives its computer and address', () => {
  const now = Date.parse('2026-12-25T06:00:00.000Z');
  const url = 'https://claude.ai/code/session_1';
  const me = { id: 'me', title: 'Boss', state: 'idle', dot: null, cwd: '/work', lastActivityAt: now - 60_000 };
  const far = { id: 'far', title: 'Add a health check', parent: 'me', state: 'idle', dot: null, cwd: '', remote: { computer: 'WORK-LAPTOP', url }, createdAt: now - 120_000, lastActivityAt: now - 120_000 };
  const subs = { lookup: () => ({ self: me, rows: [me, far] }), pending: () => [], summary: () => null };
  const group = { lookup: () => ({ name: 'Work', members: [far] }), pending: () => [] };
  const line = `- Add a health check [far] · runs on WORK-LAPTOP, state not known here · ${url} · started 2026-12-25T05:58:00.000Z (2 minutes ago)`;
  const honest = text => assert.doesNotMatch(text, /\b(idle|done|finished|active|no folder|working)\b/i, text);

  const under = listSubSessions({}, subs, now);
  assert.equal(under, `Session "Boss": 1 sub session (1 on another computer)\n\n${line}`);
  honest(under);
  const members = listGroupSessions({}, group, now);
  assert.equal(members, `Group "Work": 1 session\n\nOn another computer (1)\n${line}`);
  honest(members);
  const found = findSessions({ query: 'health' }, subs, [], now);
  assert.ok(found.endsWith(line), found);
  honest(found);
  for (const read of [() => readSubSession({ session_id: 'far' }, subs), () => readGroupSession({ session_id: 'far' }, group), () => sendSession({ session_id: 'far', message: 'Please rebase' }, subs)]) {
    assert.throws(read, e => e.message.includes(`runs on WORK-LAPTOP, so its state is not known here. Open it on claude.ai: ${url}`));
  }
  const update = updateText({ name: 'Work', now, changes: [], members: [snapshotOf(far, {}, now)] });
  assert.ok(update.includes(`- "Add a health check" [far]: runs on WORK-LAPTOP, state not known here, ${url}.\n`), update);
  honest(update.slice(0, update.indexOf('Rank these')));
});

test('a chip pressed on a card that showed another computer starts nothing and sends the chip back as it is now', async () => {
  const c = await open({ chips: [...CHIPS, BARE] });
  const cwd = (await rowOf(c, 'boss')).cwd;
  const shown = { cwd, confirmCwd: cwd };

  // The card showed this Mac, and the project is linked.
  const toLaptop = await startChip(c, 'toolu_chat', { ...shown, confirmComputer: null });
  assert.equal(toLaptop.status, 409, toLaptop.text);
  const { chip, ...said } = toLaptop.body();
  assert.deepEqual(said, { error: 'This now starts on WORK-LAPTOP, so nothing was started. Check the card, then press Start again.', moved: true });
  assert.deepEqual([chip.status, chip.computer, chip.opensIn, chip.accountCard], ['open', 'WORK-LAPTOP', 'Opens in Work', undefined]);

  // The card showed the computer, and the project is unlinked.
  assert.equal((await post(c, '/api/layout/runs-on', { id: 'p-linked', computer: null })).status, 200);
  const toMac = await startChip(c, 'toolu_chat', { ...shown, confirmComputer: 'WORK-LAPTOP' });
  assert.equal(toMac.status, 409, toMac.text);
  assert.equal(toMac.body().error, 'This now starts on this Mac, so nothing was started. Check the card, then press Start again.');
  assert.deepEqual([toMac.body().chip.status, toMac.body().chip.computer, toMac.body().chip.opensIn], ['open', undefined, 'Opens in Work']);

  // A card with no stored chip has none to send back.
  const unstored = await startChip(c, 'toolu_unstored', { ...shown, title: 'Unstored', prompt: 'begin a session', confirmComputer: 'WORK-LAPTOP' });
  assert.deepEqual([unstored.status, unstored.body().moved, unstored.body().chip], [409, true, undefined]);

  for (const confirmComputer of [5, {}, ['WORK-LAPTOP'], true]) assert.equal((await startChip(c, 'toolu_chat', { ...shown, confirmComputer })).status, 400, JSON.stringify(confirmComputer));
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);
  assert.equal((await chipNow(c, 'toolu_chat')).status, 'open');

  const matching = await startChip(c, 'toolu_bare', { ...shown, confirmComputer: null });
  assert.equal(matching.status, 200, matching.text);
  await until(() => localStarts(c).length === 1);
  assert.equal(cloudStarts(c).length, 0);
});

test('a chip starts on the computer its card showed, and a card that says nothing is not checked', async () => {
  const c = await open({ chips: [...CHIPS, BARE] });
  const matching = await startChip(c, 'toolu_chat', { confirmComputer: 'WORK-LAPTOP' });
  assert.equal(matching.status, 200, matching.text);
  assert.equal(cloudStarts(c).length, 1);

  assert.equal((await post(c, '/api/layout/runs-on', { id: 'p-linked', computer: null })).status, 200);
  const cwd = (await rowOf(c, 'boss')).cwd;
  const unsaid = await startChip(c, 'toolu_bare', { confirmCwd: cwd });
  assert.equal(unsaid.status, 200, unsaid.text);
  await until(() => localStarts(c).length === 1);
});

test('a new session from a draft that showed another computer starts nothing', async () => {
  const c = await open();
  const cwd = (await rowOf(c, 'boss')).cwd;
  const toLaptop = await newIn(c, { cwd, confirmComputer: null });
  assert.deepEqual([toLaptop.status, toLaptop.body()], [409, { error: 'This now starts on WORK-LAPTOP, so nothing was started. Check where it starts, then send it again.', moved: true }]);

  assert.equal((await post(c, '/api/layout/runs-on', { id: 'p-linked', computer: null })).status, 200);
  const toMac = await newIn(c, { cwd, confirmComputer: 'WORK-LAPTOP' });
  assert.deepEqual([toMac.status, toMac.body().error], [409, 'This now starts on this Mac, so nothing was started. Check where it starts, then send it again.']);
  for (const confirmComputer of [5, {}, ['WORK-LAPTOP']]) assert.equal((await newIn(c, { cwd, confirmComputer })).status, 400, JSON.stringify(confirmComputer));
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);

  const matching = await newIn(c, { cwd, text: 'begin a session', confirmComputer: null });
  assert.equal(matching.status, 200, matching.text);
  await until(() => localStarts(c).length === 1);
  assert.equal(cloudStarts(c).length, 0);
});
