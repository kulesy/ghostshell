// Run with `npm test`. The route a restart worker reads each chat's background jobs from, over HTTP against the real server with the fake CLI of test/harness.mjs,
// and the real bin/restart.mjs waiting on it. See docs/always-on.md "Restart the service".
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn, execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { TOKEN_FILE, TOKEN_HEADER } from '../lib/restart.mjs';
import { as, cliCalls, request, restart, signIn, start, until, ROOT } from './harness.mjs';

const SECRET = 'a-token-the-worker-wrote';
const SESSIONS = [{ id: 'live', title: 'Runs the deploy', source: 'cli', ago: 1 }];

async function open() {
  const s = await start({ claude: true, sessions: SESSIONS });
  const { token } = await signIn(s);
  const say = text => request(s, 'POST', '/api/sessions/live/send', { headers: { origin: s.origin, ...as(token) }, json: { text } });
  const ask = (header = SECRET, method = 'GET') => request(s, method, '/restart-wait', { headers: header === null ? {} : { [TOKEN_HEADER]: header } });
  const tokenFile = path.join(s.state, TOKEN_FILE);
  return { s, say, ask, tokenFile };
}

test('the route answers 403 JSON to every request that does not hold the token, and never HTML, though it sits before the sign-in', async () => {
  const { ask, tokenFile } = await open();
  const refused = async (res, why) => {
    assert.equal(res.status, 403, why);
    assert.match(res.headers['content-type'], /^application\/json/, why);
    assert.deepEqual(res.body(), { error: 'Not allowed.' }, why);
  };
  await refused(await ask(), 'no token file');
  fs.writeFileSync(tokenFile, SECRET);
  await refused(await ask(null), 'no header');
  await refused(await ask('wrong'), 'a wrong header');
  await refused(await ask(SECRET, 'POST'), 'a POST with the right header');
  fs.writeFileSync(tokenFile, '');
  await refused(await ask(''), 'an empty file and an empty header');
  await refused(await ask('x'), 'an empty file');
});

test('with the token the route lists each chat that has a process with its pid, job count and title, and a job that ends brings it back to 0', async () => {
  const { s, say, ask, tokenFile } = await open();
  fs.writeFileSync(tokenFile, SECRET);
  assert.deepEqual((await ask()).body(), { chats: [] }, 'no chat has a process yet');
  await say('start a job');
  await until(async () => (await ask()).body().chats[0]?.jobs === 1);
  await say('finish the turn');
  const [chat] = (await ask()).body().chats;
  assert.deepEqual([chat.jobs, chat.title], [1, 'Runs the deploy']);
  assert.match(execFileSync('ps', ['-p', String(chat.pid), '-o', 'command=']).toString(), /claude/, 'the pid is the CLI process');
  await say('end the job');
  await until(async () => (await ask()).body().chats[0]?.jobs === 0);
  assert.equal((await ask()).status, 200);
});

test('npm run restart ends a background job after a grace with no chat mid-turn, and holds a new message meanwhile', async () => {
  const { s, say, ask, tokenFile } = await open();
  await say('start a job');
  await until(() => fs.existsSync(path.join(s.home, 'claude.log')));
  await say('finish the turn');
  const transcript = path.join(s.home, '.claude', 'projects', '-test-folder', 'live.jsonl');
  fs.writeFileSync(transcript, `${JSON.stringify({ type: 'user', message: { role: 'user', content: 'go' } })}\n${JSON.stringify({ type: 'assistant', message: { role: 'assistant', stop_reason: 'end_turn', content: [{ type: 'text', text: 'Done.' }] } })}\n`);
  const launchctl = path.join(s.home, 'launchctl');
  fs.writeFileSync(launchctl, `#!${process.execPath}\nrequire('node:fs').appendFileSync(${JSON.stringify(path.join(s.home, 'launchctl.log'))}, process.argv.slice(2).join(' ') + '\\n');\n`, { mode: 0o755 });
  const env = { ...process.env, HOME: s.home, PORT: String(s.port), CAPCOM_STATE: s.state, CAPCOM_LAUNCHCTL: launchctl, CAPCOM_RESTART_MIN_UPTIME_MS: '0', CAPCOM_RESTART_POLL_MS: '100', CAPCOM_RESTART_GRACE_MS: '1500' };
  const worker = spawn(process.execPath, [path.join(ROOT, 'bin', 'restart.mjs'), '--foreground', '--label', 'com.example.capcom', '--wait', '1'], { env });
  let out = '';
  worker.stdout.on('data', d => { out += d; });
  worker.stderr.on('data', d => { out += d; });
  try {
    await until(() => /Restarting will end the background work in "Runs the deploy" \(1 background job\), once no chat has been mid-turn for 1\.5 seconds\./.test(out), 10_000);
    assert.ok(fs.existsSync(tokenFile), 'the worker left its token for the server to check');
    assert.ok(!fs.existsSync(path.join(s.home, 'launchctl.log')), 'nothing restarted before the grace');
    assert.equal((await say('after the restart')).body().queued, true);
    await until(() => fs.existsSync(path.join(s.home, 'launchctl.log')), 10_000);
    assert.match(fs.readFileSync(path.join(s.home, 'launchctl.log'), 'utf8'), /kickstart -k gui\/\d+\/com\.example\.capcom/);
    assert.equal((await ask(fs.readFileSync(tokenFile, 'utf8'))).body().chats[0].jobs, 1, 'the job was still running');
  } finally { worker.kill(); }
  await until(() => !fs.existsSync(tokenFile), 5000);
});

const endedTurn = `${JSON.stringify({ type: 'user', message: { role: 'user', content: 'go' } })}\n${JSON.stringify({ type: 'assistant', message: { role: 'assistant', stop_reason: 'end_turn', content: [{ type: 'text', text: 'Done.' }] } })}\n`;

// A server with several sessions, and the real worker beside it with a launchctl that only logs.
async function withWorker(ids) {
  const s = await start({ claude: true, env: { CAPCOM_DRAIN_LEASE_MS: '2000' }, sessions: ids.map(id => ({ id, title: `Session ${id}`, source: 'cli', ago: 1 })) });
  const { token } = await signIn(s);
  const say = async (server, id, text) => {
    const res = await request(server, 'POST', `/api/sessions/${id}/send`, { headers: { origin: server.origin, ...as(token) }, json: { text } });
    assert.equal(res.status, 200, res.text);
    return res.body();
  };
  const said = () => cliCalls(s).filter(c => c.user !== undefined).map(c => (Array.isArray(c.user) ? c.user.map(b => b.text).join('\n') : c.user));
  const ended = id => fs.writeFileSync(path.join(s.home, '.claude', 'projects', '-test-folder', `${id}.jsonl`), endedTurn);
  const launchctl = path.join(s.home, 'launchctl');
  const log = path.join(s.home, 'launchctl.log');
  fs.writeFileSync(launchctl, `#!${process.execPath}\nrequire('node:fs').appendFileSync(${JSON.stringify(log)}, process.argv.slice(2).join(' ') + '\\n');\n`, { mode: 0o755 });
  const env = { ...process.env, HOME: s.home, PORT: String(s.port), CAPCOM_STATE: s.state, CAPCOM_LAUNCHCTL: launchctl, CAPCOM_RESTART_MIN_UPTIME_MS: '0', CAPCOM_RESTART_POLL_MS: '100' };
  const worker = (args, extra) => {
    const child = spawn(process.execPath, [path.join(ROOT, 'bin', 'restart.mjs'), '--foreground', '--label', 'com.example.capcom', ...args], { env: { ...env, ...extra } });
    let out = '';
    child.stdout.on('data', d => { out += d; });
    child.stderr.on('data', d => { out += d; });
    const done = new Promise(resolve => child.once('exit', resolve));
    return { child, out: () => out, done };
  };
  return { s, say, said, ended, worker, restarted: () => fs.existsSync(log) };
}

test('a restart goes through while idle chats keep being sent to, cuts no turn, and every message then goes once and in order', async () => {
  const { s, say, said, ended, worker, restarted } = await withWorker(['job', 'busy', 'a', 'b']);
  await say(s, 'job', 'start a job');
  await say(s, 'job', 'finish the turn');
  ended('job');
  await say(s, 'busy', 'hello');
  await until(() => said().length === 3);
  const w = worker(['--wait', '1'], { CAPCOM_RESTART_GRACE_MS: '1500' });
  const sent = [];
  const keep = async n => {
    for (const id of ['a', 'b', 'job']) {
      assert.equal((await say(s, id, `${id} ${n}`)).queued, true, `${id} ${n}`);
      sent.push(`${id} ${n}`);
    }
  };
  try {
    await until(() => /Waiting for "Session busy" \(mid-turn\)\./.test(w.out()), 10_000);
    await keep(1);
    assert.equal((await say(s, 'busy', 'steer it')).queued, undefined, 'a running turn is still steered');
    await new Promise(resolve => setTimeout(resolve, 2000));
    await keep(2);
    assert.ok(!restarted(), 'no restart while a turn runs');
    await say(s, 'busy', 'finish the turn');
    ended('busy');
    await keep(3);
    await until(restarted, 10_000);
    assert.match(w.out(), /Restarting will end the background work in "Session job" \(1 background job\)/);
    assert.deepEqual(said().filter(t => sent.includes(t)), [], 'none went before the restart');
  } finally { w.child.kill(); }
  await w.done;
  await restart(s);
  await until(() => sent.every(t => said().some(u => u.split('\n').includes(t))), 10_000);
  const got = said().flatMap(t => t.split('\n')).filter(t => sent.includes(t));
  assert.equal(got.length, sent.length, 'each once');
  for (const id of ['a', 'b', 'job']) assert.deepEqual(got.filter(t => t.startsWith(`${id} `)), [`${id} 1`, `${id} 2`, `${id} 3`]);
  assert.equal(said().filter(t => t.includes('- Watch the deploy') && t.endsWith('\njob 1')).length, 1, 'the lost job goes with the first held message');
});

test('a message sent just before the restart holds it while Claude Code is still starting', async () => {
  const { s, say, said, ended, worker, restarted } = await withWorker(['a']);
  const cli = path.join(s.home, 'claude');
  // Still named claude once it runs, because the worker finds a chat by that name.
  fs.mkdirSync(path.join(s.home, 'real'));
  fs.renameSync(cli, path.join(s.home, 'real', 'claude'));
  fs.writeFileSync(cli, '#!/bin/sh\nsleep 2\nexec "$(dirname "$0")/real/claude" "$@"\n', { mode: 0o755 });
  ended('a');
  await say(s, 'a', 'just sent');
  const w = worker(['--wait', '1']);
  try {
    await until(() => /Waiting for ".+" \(mid-turn\)\./.test(w.out()), 10_000);
    await until(() => said().includes('just sent'), 10_000);
    assert.ok(!restarted());
    await say(s, 'a', 'finish the turn');
    await until(restarted, 10_000);
  } finally { w.child.kill(); }
  await w.done;
});

test('a worker that gives up leaves the service running, and what was held goes once its lease runs out', async () => {
  const { s, say, said, worker, restarted } = await withWorker(['busy', 'a']);
  await say(s, 'busy', 'hello');
  const w = worker(['--wait', '0.05']);
  await until(() => /Waiting for "Session busy" \(mid-turn\)\./.test(w.out()), 10_000);
  assert.equal((await say(s, 'a', 'later')).queued, true);
  assert.equal(await w.done, 1, w.out());
  assert.match(w.out(), /Gave up after 0\.05 minutes without restarting\./);
  await until(() => said().includes('later'), 10_000);
  assert.ok(!restarted());
});

test('Force restart during a drain goes at once, and what was held goes once GhostShell is back', async () => {
  const { s, say, said, ended, worker, restarted } = await withWorker(['job', 'a']);
  await say(s, 'job', 'start a job');
  await say(s, 'job', 'finish the turn');
  ended('job');
  const w = worker(['--wait', '1'], { CAPCOM_RESTART_GRACE_MS: '60000' });
  try {
    await until(() => /Restarting will end the background work/.test(w.out()), 10_000);
    assert.equal((await say(s, 'a', 'later')).queued, true);
    const force = worker(['--now', '--take-over']);
    assert.equal(await force.done, 0, force.out());
    await until(restarted, 10_000);
    assert.match(w.out(), /Told to stop waiting, so restarting now\./);
  } finally { w.child.kill(); }
  await w.done;
  await restart(s);
  await until(() => said().includes('later'), 10_000);
  assert.equal(said().filter(t => t === 'later').length, 1);
});
