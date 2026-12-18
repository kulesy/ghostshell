// Run with `npm test`. The Chips page's server half: every open chip of every session, newest first, the open count in the index, and Start and Dismiss for a
// chip whose maker has no history left on this Mac.
import test from 'node:test';
import assert from 'node:assert/strict';
import { as, request, signIn, start } from './harness.mjs';

const DAY = 24 * 60;
const SESSIONS = [
  { id: 'live', title: 'Live maker', source: 'cli', ago: 5 },
  { id: 'idle', title: 'Idle past the cutoff', source: 'cli', ago: 40 * DAY },
];
const now = Date.now();
const CHIPS = [
  { toolUseId: 'toolu_old', sessionId: 'live', title: 'Oldest', tldr: 'Do the old one', prompt: 'begin a session', at: now - 3000 },
  { toolUseId: 'toolu_new', sessionId: 'live', title: 'Newest', tldr: 'Do the new one', prompt: 'begin a session', at: now - 1000 },
  { toolUseId: 'toolu_idle', sessionId: 'idle', title: 'From an idle chat', prompt: 'begin a session', at: now - 2000 },
  { toolUseId: 'toolu_gone', sessionId: 'vanished', title: 'From a chat that is gone', prompt: 'begin a session', at: now - 4000 },
  { toolUseId: 'toolu_done', sessionId: 'live', title: 'Started already', status: 'started', startedId: 'x', at: now - 500 },
  { toolUseId: 'toolu_no', sessionId: 'live', title: 'Dismissed already', status: 'dismissed', at: now - 400 },
];

async function open(chips = CHIPS) {
  const s = await start({ claude: true, sessions: SESSIONS, chips });
  const { token } = await signIn(s);
  return { s, token };
}

const get = (c, url) => request(c.s, 'GET', url, { headers: as(c.token) });
const post = (c, url, json) => request(c.s, 'POST', url, { headers: { connection: 'close', ...as(c.token), origin: c.s.origin }, json });
const listed = async c => (await get(c, '/api/chips')).body().chips;

test('GET /api/chips lists the open chips of every session, newest first, with the session that made each', async () => {
  const c = await open();
  const res = await get(c, '/api/chips');
  assert.equal(res.status, 200);
  const chips = res.body().chips;
  assert.deepEqual(chips.map(x => x.toolUseId), ['toolu_new', 'toolu_idle', 'toolu_old', 'toolu_gone']);
  assert.deepEqual(chips.map(x => x.makerTitle ?? null), ['Live maker', 'Idle past the cutoff', 'Live maker', null]);
  assert.deepEqual(chips.map(x => !!x.makerGone), [false, false, false, true]);
  assert.equal(chips[0].prompt, 'begin a session');
  assert.equal(chips[0].tldr, 'Do the new one');
});

test('a chip with no folder of its own shows the folder of the session that made it, and a gone maker has none to show', async () => {
  const c = await open();
  const chips = await listed(c);
  assert.equal(chips.find(x => x.toolUseId === 'toolu_new').cwd, c.s.home);
  assert.equal(chips.find(x => x.toolUseId === 'toolu_idle').cwd, c.s.home, 'an idle maker keeps its folder in its transcript');
  assert.equal(chips.find(x => x.toolUseId === 'toolu_gone').cwd, undefined);
});

test('the index carries the open count and says the server has the chips page', async () => {
  const c = await open();
  const ix = (await get(c, '/api/sessions')).body();
  assert.equal(ix.chipCount, 4);
  assert.equal(ix.features.chips, true);
});

test('with no chips the list is empty and the count is zero', async () => {
  const c = await open([]);
  assert.deepEqual(await listed(c), []);
  assert.equal((await get(c, '/api/sessions')).body().chipCount, 0);
});

test('Dismiss works for a chip whose maker is gone, and the list and the count drop it', async () => {
  const c = await open();
  const res = await post(c, '/api/chips/dismiss', { sessionId: 'vanished', toolUseId: 'toolu_gone', title: 'From a chat that is gone' });
  assert.equal(res.status, 200);
  assert.equal(res.body().chip.status, 'dismissed');
  assert.deepEqual((await listed(c)).map(x => x.toolUseId), ['toolu_new', 'toolu_idle', 'toolu_old']);
  assert.equal((await get(c, '/api/sessions')).body().chipCount, 3);
});

test('Start works for a chip whose maker is gone, once the folder is confirmed, and the chip leaves the list', async () => {
  const c = await open();
  const body = { sessionId: 'vanished', toolUseId: 'toolu_gone', cwd: c.s.home };
  const unconfirmed = await post(c, '/api/chips/start', body);
  assert.equal(unconfirmed.status, 400, 'a folder nobody confirmed is refused');
  const res = await post(c, '/api/chips/start', { ...body, confirmCwd: c.s.home });
  assert.equal(res.status, 200, JSON.stringify(res.body()));
  const { id, chip } = res.body();
  assert.deepEqual([chip.status, chip.startedId], ['started', id]);
  assert.deepEqual((await listed(c)).map(x => x.toolUseId), ['toolu_new', 'toolu_idle', 'toolu_old']);
  const ix = (await get(c, '/api/sessions')).body();
  assert.equal(ix.chipCount, 3);
  const rows = [...ix.pinned, ...ix.groups.flatMap(g => g.sessions), ...ix.started, ...ix.ungrouped, ...ix.other].flatMap(r => [r, ...(r.children ?? [])]);
  const made = rows.find(r => r.id === id);
  assert.ok(made, 'the session it started is listed');
  assert.ok(ix.started.some(r => r.id === id), 'it stands in Started here, since the session it would nest under is gone');
});

test('Start works for a chip whose maker is only idle past the cutoff, in the folder the row shows', async () => {
  const c = await open();
  const shown = (await listed(c)).find(x => x.toolUseId === 'toolu_idle');
  const res = await post(c, '/api/chips/start', { sessionId: 'idle', toolUseId: 'toolu_idle', cwd: shown.cwd, confirmCwd: shown.cwd });
  assert.equal(res.status, 200, JSON.stringify(res.body()));
  assert.equal(res.body().chip.status, 'started');
});
