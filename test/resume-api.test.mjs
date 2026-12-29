// Run with `npm test`. Which sessions a new server tells to carry on, against the real server with the fake CLI of test/harness.mjs.
// See docs/always-on.md "Restart the service".
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { as, cliCalls, crash, request, restart, signIn, start, until } from './harness.mjs';

const listed = s => {
  try { return JSON.parse(fs.readFileSync(path.join(s.state, 'resume.json'), 'utf8')); } catch { return null; }
};
const ids = s => listed(s)?.map(e => e.id).join();
// An entry as a CLI saves it while its turn is open. `by` is the app that ran it: sdk-cli for GhostShell's own, cli for a terminal.
const openTurn = (s, id, by) => fs.appendFileSync(path.join(s.home, '.claude', 'projects', '-test-folder', `${id}.jsonl`),
  `${JSON.stringify({ type: 'user', entrypoint: by, timestamp: new Date().toISOString(), message: { role: 'user', content: 'go' } })}\n`);
const notes = calls => calls.filter(c => typeof c.user === 'string' && c.user.includes('GhostShell restarted'));
const resumed = calls => calls.filter(c => c.started?.includes('--resume')).map(c => c.started[c.started.indexOf('--resume') + 1]).sort();

async function sessions(...ids) {
  const s = await start({ claude: true, sessions: ids.map(id => ({ id, title: `Session ${id}`, source: 'cli', ago: 1 })) });
  const { token } = await signIn(s);
  // The server moves to another port on a restart, so each call takes the one it is for.
  const say = async (server, id, text) => {
    const before = cliCalls(s).filter(c => c.user === text).length;
    const res = await request(server, 'POST', `/api/sessions/${id}/send`, { headers: { origin: server.origin, ...as(token) }, json: { text } });
    assert.equal(res.status, 200, res.text);
    await until(() => cliCalls(s).filter(c => c.user === text).length > before);
  };
  return { s, say };
}

test('after a crash a session with a background job is told to carry on, and only the once', async () => {
  const { s, say } = await sessions('live');
  await say(s, 'live', 'start a job');
  await say(s, 'live', 'finish the turn');
  await until(() => ids(s) === 'live');
  await crash(s);
  let before = cliCalls(s).length;
  const s2 = await restart(s);
  await until(() => notes(cliCalls(s).slice(before)).length === 1);
  assert.match(notes(cliCalls(s))[0].user, /^<session-message from="ghostshell" from-name="GhostShell">\n/);
  assert.match(notes(cliCalls(s))[0].user, /\nThe background job it lost was:\n- Watch the deploy\n<\/session-message>$/);
  // Its turn over, the new process holds no job, so the list empties.
  await until(() => listed(s)?.length === 0);
  before = cliCalls(s).length;
  const s3 = await restart(s2);
  // A note would have gone ahead of this on the same process.
  await say(s3, 'live', 'finish the turn');
  assert.deepEqual(notes(cliCalls(s).slice(before)), []);
});

test('after a restart the sessions mid-turn or waiting on a wakeup are told, and an idle one is not', async () => {
  const { s, say } = await sessions('mid', 'wake', 'idle');
  await say(s, 'mid', 'hello');
  // As the real CLI leaves it, written moments ago, which must not read as another app's.
  openTurn(s, 'mid', 'sdk-cli');
  await say(s, 'wake', 'schedule a wakeup');
  await say(s, 'idle', 'finish the turn');
  await until(() => ids(s) === 'mid,wake');
  const before = cliCalls(s).length;
  const s2 = await restart(s);
  const since = () => cliCalls(s).slice(before);
  await until(() => notes(since()).length === 2);
  await say(s2, 'idle', 'finish the turn');
  assert.equal(notes(since()).length, 2);
  assert.deepEqual(resumed(since()), ['idle', 'mid', 'wake'], 'idle started for the last message alone');
});

test('a listed session that is archived, unknown or has a turn open in another app is left alone', async () => {
  const { s, say } = await sessions('other', 'gone', 'live');
  fs.writeFileSync(path.join(s.state, 'layout.json'), JSON.stringify({ ...JSON.parse(fs.readFileSync(s.layout, 'utf8')), archived: { gone: new Date().toISOString() } }));
  await crash(s);
  openTurn(s, 'other', 'cli');
  fs.writeFileSync(path.join(s.state, 'resume.json'), JSON.stringify(['other', 'gone', 'nobody', 'live']));
  const before = cliCalls(s).length;
  const s2 = await restart(s);
  const since = () => cliCalls(s).slice(before);
  await until(() => notes(since()).length === 1);
  await say(s2, 'live', 'finish the turn');
  assert.equal(notes(since()).length, 1);
  assert.deepEqual(resumed(since()), ['live']);
});
