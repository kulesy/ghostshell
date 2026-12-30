// Run with `npm test`. The routes behind the model menu, over HTTP against the real server and the fake CLI: the models it lists for a folder or a
// session, and fast mode, which is switched per session through the CLI and remembered in picks.json.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { as, cliCalls, listen, request, restart, signIn, start, swapFile, until } from './harness.mjs';

// The fake CLI's models as the page is given them: the ones it names by alias, then the rest in its order.
const LIST = [
  { id: 'claude-opus-5-5', label: 'Opus 5.5', fast: true, alias: 'opus' },
  { id: 'claude-fable-5-2', label: 'Fable 5.2', fast: false, alias: 'fable' },
  { id: 'claude-sonnet-5-5', label: 'Sonnet 5.5', fast: false, alias: 'sonnet' },
  { id: 'claude-haiku-5-5', label: 'Haiku 5.5', fast: false, alias: 'haiku' },
  { id: 'claude-haiku-4-5-20251001', label: 'Haiku 4.5', fast: false, alias: null },
  { id: 'claude-sonnet-5', label: 'Sonnet 5', fast: false, alias: null },
  { id: 'claude-opus-5', label: 'Opus 5', fast: true, alias: null },
  { id: 'claude-fable-5', label: 'Fable 5', fast: false, alias: null },
  { id: 'claude-opus-4-8', label: 'Opus 4.8', fast: true, alias: null },
];
const ask = (s, token, json, headers) => request(s, 'POST', '/api/models', { headers: { ...as(token), ...headers }, json });
const post = (s, token, url, json) => request(s, 'POST', url, { headers: as(token), json });
const starts = s => cliCalls(s).filter(c => c.started);
const picks = s => JSON.parse(fs.readFileSync(path.join(s.state, 'picks.json'), 'utf8'));
// For polling, which can read the file while the server is writing it, and finds nothing in it yet.
const picked = s => { try { return picks(s); } catch { return {}; } };
const flags = s => cliCalls(s).filter(c => c.settings).map(c => c.settings);
const calm = { id: 'calm', title: 'Calm one', ago: 5 };
// What a viewer has heard about fast mode, and the status that a page that opens the chat now is given.
const told = viewer => viewer.events.filter(e => e.type === 'fast').map(e => e.data);
const statusOf = async (s, token, id) => {
  const viewer = listen(s, token, id);
  await until(() => viewer.events.some(e => e.type === 'status'));
  viewer.close();
  return viewer.events.find(e => e.type === 'status').data;
};

test('a folder is answered with the CLI\'s models by full id from the one probe that also gave its commands, so the next ask for either starts no CLI', async () => {
  const s = await start({ claude: true });
  const { token } = await signIn(s);
  const res = await ask(s, token, { cwd: s.home });
  assert.equal(res.status, 200);
  assert.deepEqual(res.body(), { models: LIST });
  assert.equal(starts(s).length, 1);
  assert.equal((await request(s, 'POST', '/api/commands', { headers: as(token), json: { cwd: s.home } })).status, 200);
  assert.deepEqual((await ask(s, token, { cwd: s.home })).body(), { models: LIST });
  assert.equal(starts(s).length, 1);
});

test('a session with no process is answered from a CLI started in its folder, and one with a process from the list that process gave', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  assert.deepEqual((await ask(s, token, { id: 'calm' })).body(), { models: LIST });
  assert.equal(starts(s).length, 1);
  assert.equal(starts(s)[0].started.includes('--resume'), false);

  const viewer = listen(s, token, 'calm');
  await post(s, token, '/api/sessions/calm/send', { text: 'finish the turn' });
  await until(() => viewer.events.some(e => e.type === 'turn-end'));
  viewer.close();
  assert.equal(starts(s).length, 2);
  const res = await ask(s, token, { id: 'calm' });
  assert.equal(res.status, 200);
  assert.deepEqual(res.body(), { models: LIST });
  assert.equal(starts(s).length, 2, 'only the chat\'s own process was started');
});

test('a request with no folder or session, a folder that is not a folder, an unsafe id, a body that is not JSON or a session that is not there is refused for models too, and starts no CLI', async () => {
  const s = await start({ claude: true });
  const { token } = await signIn(s);
  const cases = [
    ['nothing named', {}, 400, /Which session or folder\?/],
    ['a folder that is not there', { cwd: path.join(s.home, 'nowhere') }, 400, /That folder does not exist on this Mac\./],
    ['a folder that is not text', { cwd: 5 }, 400, /That folder does not exist on this Mac\./],
    ['an id that is not safe', { id: '../escape' }, 400, /Bad session id/],
    ['a session that is not there', { id: 'nobody' }, 404, /No session with that id on this Mac\./],
  ];
  for (const [label, json, status, error] of cases) {
    const res = await ask(s, token, json);
    assert.equal(res.status, status, label);
    assert.match(res.body().error, error, label);
  }
  const form = await request(s, 'POST', '/api/models', { headers: as(token), form: { cwd: s.home } });
  assert.equal(form.status, 400, 'a body that is not JSON');
  assert.match(form.body().error, /Send a JSON body\./);
  assert.deepEqual(cliCalls(s), []);
});

test('a GET to the models path, a POST from nobody signed in and a POST from another site are refused, and start no CLI', async () => {
  const s = await start({ claude: true });
  const { token } = await signIn(s);
  assert.equal((await request(s, 'GET', '/api/models', { headers: as(token) })).status, 404);
  assert.equal((await request(s, 'GET', `/api/models?cwd=${encodeURIComponent(s.home)}`, { headers: as(token) })).status, 404);
  assert.equal((await request(s, 'POST', '/api/models', { json: { cwd: s.home } })).status, 401);
  assert.equal((await ask(s, token, { cwd: s.home }, { origin: 'http://evil.example' })).status, 403);
  assert.deepEqual(cliCalls(s), []);
});

test('a CLI that cannot list its models answers 502 with the last line it wrote, and the next ask tries again', async () => {
  const s = await start({ claude: true });
  const { token } = await signIn(s);
  const cli = path.join(s.home, 'claude');
  const working = fs.readFileSync(cli);
  const mode = fs.statSync(cli).mode & 0o777;
  swapFile(cli, '#!/bin/sh\necho "Not signed in." >&2\nexit 1\n', mode);
  const down = await ask(s, token, { cwd: s.home });
  assert.equal(down.status, 502);
  assert.deepEqual(down.body(), { error: 'Not signed in.' });

  swapFile(cli, working, mode);
  assert.deepEqual((await ask(s, token, { cwd: s.home })).body(), { models: LIST });
});

test('fast mode is switched on a running chat through the CLI, told to the page and remembered for the session in picks.json', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  const viewer = listen(s, token, 'calm');
  await post(s, token, '/api/sessions/calm/send', { text: 'finish the turn' });
  await until(() => viewer.events.some(e => e.type === 'turn-end'));
  assert.deepEqual(flags(s), []);

  const on = await post(s, token, '/api/sessions/calm/fast', { fast: true });
  assert.equal(on.status, 200);
  assert.equal(on.body().fast, true);
  assert.deepEqual(flags(s), [{ fastMode: true }]);
  assert.deepEqual(picks(s), { calm: { fast: true } });
  await until(() => viewer.events.some(e => e.type === 'fast'));

  const off = await post(s, token, '/api/sessions/calm/fast', { fast: false });
  assert.equal(off.body().fast, false);
  assert.deepEqual(flags(s), [{ fastMode: true }, { fastMode: false }]);
  assert.deepEqual(picks(s), { calm: { fast: false } });
  await until(() => viewer.events.filter(e => e.type === 'fast').length === 2);
  assert.deepEqual(viewer.events.filter(e => e.type === 'fast').map(e => e.data), [{ fast: true }, { fast: false }]);
  viewer.close();
});

test('a change Claude refuses answers 400 with the chat\'s status, which still holds the model it was on, and is not remembered', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  const viewer = listen(s, token, 'calm');
  await post(s, token, '/api/sessions/calm/send', { text: 'finish the turn' });
  await until(() => viewer.events.some(e => e.type === 'turn-end'));
  viewer.close();
  assert.equal((await post(s, token, '/api/sessions/calm/model', { model: 'claude-haiku-5-5' })).status, 200);

  const refused = await post(s, token, '/api/sessions/calm/model', { model: 'refused-by-the-fake' });
  assert.equal(refused.status, 400);
  assert.equal(refused.body().error, 'The fake refused that model.');
  assert.equal(refused.body().status.model, 'claude-haiku-5-5');
  assert.deepEqual(picks(s), { calm: { model: 'claude-haiku-5-5' } });
});

test('fast mode picked on a session with no process starts no CLI, shows in the status a page is given, and is asked for when the process starts, which shows it off to the page until Claude accepts it', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  const res = await post(s, token, '/api/sessions/calm/fast', { fast: true });
  assert.equal(res.status, 200);
  assert.equal(res.body().fast, true);
  assert.deepEqual(cliCalls(s), [], 'a setting started no CLI');
  assert.deepEqual(picks(s), { calm: { fast: true } });

  const viewer = listen(s, token, 'calm');
  await until(() => viewer.events.some(e => e.type === 'status'));
  assert.equal(viewer.events.find(e => e.type === 'status').data.fast, true);

  await post(s, token, '/api/sessions/calm/send', { text: 'finish the turn' });
  await until(() => viewer.events.some(e => e.type === 'turn-end'));
  await until(() => told(viewer).length === 2);
  assert.deepEqual(told(viewer), [{ fast: false }, { fast: true }]);
  assert.equal((await statusOf(s, token, 'calm')).fast, true);
  viewer.close();
  const calls = cliCalls(s);
  assert.deepEqual(flags(s), [{ fastMode: true }]);
  assert.ok(calls.findIndex(c => c.control === 'initialize') < calls.findIndex(c => c.settings), 'after initialize');
  assert.equal(JSON.stringify(starts(s)).includes('fastMode'), false, 'never in the CLI\'s arguments');
  assert.deepEqual(picks(s), { calm: { fast: true } });
});

test('fast mode picked for a model that Claude refuses it on is turned off when the process starts, for the page, the status and the pick, and the model stays picked', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  assert.equal((await post(s, token, '/api/sessions/calm/model', { model: 'no-fast-by-the-fake' })).status, 200);
  assert.equal((await post(s, token, '/api/sessions/calm/fast', { fast: true })).status, 200);
  assert.deepEqual(picks(s), { calm: { model: 'no-fast-by-the-fake', fast: true } });

  const viewer = listen(s, token, 'calm');
  await until(() => viewer.events.some(e => e.type === 'status'));
  await post(s, token, '/api/sessions/calm/send', { text: 'finish the turn' });
  await until(() => told(viewer).length === 2 && picked(s).calm?.fast === false);
  assert.deepEqual(told(viewer), [{ fast: false }, { fast: false }], 'off while it was asked, and off again once refused');
  assert.equal((await statusOf(s, token, 'calm')).fast, false);
  assert.deepEqual(picks(s), { calm: { model: 'no-fast-by-the-fake', fast: false } });
  assert.ok(starts(s)[0].started.includes('no-fast-by-the-fake'), 'the process was started on that model');
  assert.deepEqual(flags(s), [{ fastMode: true }]);
  await until(() => viewer.events.some(e => e.type === 'turn-end'));
  viewer.close();
});

test('a new session started in fast mode on a model that Claude refuses it on is remembered with its model and without fast mode, and its status says fast mode is off', async () => {
  const s = await start({ claude: true });
  const { token } = await signIn(s);
  const made = await post(s, token, '/api/new', { cwd: s.home, text: 'begin a session', model: 'no-fast-by-the-fake', fast: true });
  assert.equal(made.status, 200);
  const { id } = made.body();
  assert.deepEqual(flags(s), [{ fastMode: true }], 'it was asked');
  assert.deepEqual(picks(s), { [id]: { model: 'no-fast-by-the-fake' } });
  assert.equal((await statusOf(s, token, id)).fast, false);
});

test('a refusal that comes after a new session has been named still turns fast mode off in its pick', async () => {
  const s = await start({ claude: true });
  const { token } = await signIn(s);
  const made = await post(s, token, '/api/new', { cwd: s.home, text: 'begin a session', model: 'late-no-fast-by-the-fake', fast: true });
  assert.equal(made.status, 200);
  const { id } = made.body();
  assert.deepEqual(picks(s), { [id]: { model: 'late-no-fast-by-the-fake', fast: true } }, 'asked for and not refused yet');
  assert.equal((await statusOf(s, token, id)).fast, false, 'off until Claude has answered');

  // A change of effort reaches the chat without ensureChat, so the hook is the one that the new session was given.
  assert.equal((await post(s, token, `/api/sessions/${id}/effort`, { effort: 'low' })).status, 200);
  await until(() => picked(s)[id]?.fast === false);
  assert.deepEqual(picks(s), { [id]: { model: 'late-no-fast-by-the-fake', effort: 'low', fast: false } });
  assert.equal((await statusOf(s, token, id)).fast, false);
});

test('a turn that ends reporting fast mode off turns the status off and tells the page, and leaves the pick as it was', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  await post(s, token, '/api/sessions/calm/fast', { fast: true });
  const viewer = listen(s, token, 'calm');
  await until(() => viewer.events.some(e => e.type === 'status'));
  await post(s, token, '/api/sessions/calm/send', { text: 'finish the turn' });
  await until(() => told(viewer).length === 2);
  assert.equal((await statusOf(s, token, 'calm')).fast, true, 'accepted');

  await post(s, token, '/api/sessions/calm/send', { text: 'finish the turn with fast mode off' });
  await until(() => told(viewer).length === 3);
  assert.deepEqual(told(viewer), [{ fast: false }, { fast: true }, { fast: false }]);
  assert.equal((await statusOf(s, token, 'calm')).fast, false);
  assert.deepEqual(picks(s), { calm: { fast: true } });
  viewer.close();
});

test('the model, effort and fast mode picked on a chat survive a server restart, so its status shows them and the CLI started for it is given all three', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  const viewer = listen(s, token, 'calm');
  await post(s, token, '/api/sessions/calm/send', { text: 'finish the turn' });
  await until(() => viewer.events.some(e => e.type === 'turn-end'));
  viewer.close();
  for (const [action, value] of [['model', 'claude-opus-5-5'], ['effort', 'low'], ['fast', true]]) {
    assert.equal((await post(s, token, `/api/sessions/calm/${action}`, { [action]: value })).status, 200, action);
  }
  assert.deepEqual(picks(s), { calm: { model: 'claude-opus-5-5', effort: 'low', fast: true } });
  const logged = cliCalls(s).length;

  const restarted = await restart(s);
  const { token: again } = await signIn(restarted);
  const reconnected = listen(restarted, again, 'calm');
  await until(() => reconnected.events.some(e => e.type === 'status'));
  const { model, shownModel, effort, fast, running } = reconnected.events.find(e => e.type === 'status').data;
  assert.deepEqual({ model, shownModel, effort, fast, running }, { model: 'claude-opus-5-5', shownModel: 'claude-opus-5-5', effort: 'low', fast: true, running: false });

  await post(restarted, again, '/api/sessions/calm/send', { text: 'finish the turn' });
  await until(() => reconnected.events.some(e => e.type === 'turn-end'));
  reconnected.close();
  // The log is the first CLI's too, which can add its close after the restart, so the new CLI's entries are picked out by kind.
  const calls = cliCalls(restarted).slice(logged);
  const spawns = calls.filter(c => c.started);
  assert.equal(spawns.length, 1, 'one CLI was started after the restart');
  const args = spawns[0].started;
  for (const [flag, value] of [['--resume', 'calm'], ['--model', 'claude-opus-5-5'], ['--effort', 'low']]) {
    assert.ok(args.some((arg, i) => arg === flag && args[i + 1] === value), `${flag} ${value}`);
  }
  assert.equal(JSON.stringify(args).includes('fastMode'), false, 'never in the CLI\'s arguments');
  assert.deepEqual(calls.filter(c => c.settings).map(c => c.settings), [{ fastMode: true }]);
  const initialized = calls.findIndex(c => c.control === 'initialize');
  assert.ok(initialized >= 0 && initialized < calls.findIndex(c => c.settings), 'after initialize');
});

test('a fast mode that is not true or false, and a session that is not there, are refused and ask nothing of Claude', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  for (const body of [{}, { fast: 'true' }, { fast: 1 }, { fast: null }, { fast: [true] }]) {
    const res = await post(s, token, '/api/sessions/calm/fast', body);
    assert.equal(res.status, 400, JSON.stringify(body));
    assert.deepEqual(res.body(), { error: 'Unknown fast.' });
  }
  assert.equal((await post(s, token, '/api/sessions/nobody/fast', { fast: true })).status, 404);
  assert.deepEqual(cliCalls(s), []);
  assert.equal(fs.existsSync(path.join(s.state, 'picks.json')), false, 'nothing was remembered');
});

test('a new session started in fast mode asks Claude for it after initialize and remembers it, and a fast mode that is not true or false is refused before any CLI starts', async () => {
  const s = await start({ claude: true });
  const { token } = await signIn(s);
  const bad = await post(s, token, '/api/new', { cwd: s.home, text: 'begin a session', fast: 'yes' });
  assert.equal(bad.status, 400);
  assert.deepEqual(bad.body(), { error: 'Unknown fast mode.' });
  assert.deepEqual(cliCalls(s), []);

  const made = await post(s, token, '/api/new', { cwd: s.home, text: 'begin a session', model: 'claude-opus-5-5', effort: 'high', fast: true });
  assert.equal(made.status, 200);
  const { id } = made.body();
  assert.deepEqual(picks(s), { [id]: { model: 'claude-opus-5-5', effort: 'high', fast: true } });
  const calls = cliCalls(s);
  assert.deepEqual(flags(s), [{ fastMode: true }]);
  assert.ok(calls.findIndex(c => c.control === 'initialize') < calls.findIndex(c => c.settings), 'after initialize');
  assert.equal(JSON.stringify(starts(s)).includes('fastMode'), false, 'never in the CLI\'s arguments');
});

test('a new session started with fast mode off asks for nothing about it and remembers nothing', async () => {
  const s = await start({ claude: true });
  const { token } = await signIn(s);
  const made = await post(s, token, '/api/new', { cwd: s.home, text: 'begin a session', model: 'claude-sonnet-5-5', fast: false });
  assert.equal(made.status, 200);
  assert.deepEqual(picks(s), { [made.body().id]: { model: 'claude-sonnet-5-5' } });
  assert.deepEqual(flags(s), []);
});

test('a chip that carries an effort level starts its session at that level and saves it as the pick, one the server never stored takes the posted level, and an unknown level is refused before any CLI starts', async () => {
  const s = await start({ claude: true, sessions: [{ id: 'maker', title: 'Maker', ago: 5 }], chips: [{ sessionId: 'maker', toolUseId: 'toolu_stored', prompt: 'begin a session', effort: 'xhigh' }] });
  const { token } = await signIn(s);
  const chip = json => post(s, token, '/api/chips/start', { sessionId: 'maker', title: 'Follow up', prompt: 'begin a session', cwd: s.home, ...json });
  const bad = await chip({ toolUseId: 'toolu_bad', effort: 'extreme' });
  assert.deepEqual([bad.status, bad.body()], [400, { error: 'Unknown effort level.' }]);
  assert.deepEqual(cliCalls(s), []);

  const stored = await chip({ toolUseId: 'toolu_stored' });
  assert.equal(stored.status, 200, stored.text);
  const posted = await chip({ toolUseId: 'toolu_posted', effort: 'low' });
  assert.equal(posted.status, 200, posted.text);
  assert.equal(posted.body().chip.effort, 'low');
  assert.deepEqual(picks(s), { [stored.body().id]: { effort: 'xhigh' }, [posted.body().id]: { effort: 'low' } });
  const [first, second] = starts(s).map(c => c.started);
  for (const [args, level] of [[first, 'xhigh'], [second, 'low']]) assert.ok(args.some((arg, i) => arg === '--effort' && args[i + 1] === level), level);
});

test('a chip that carries an effort level keeps it when the posted body names another', async () => {
  const s = await start({ claude: true, sessions: [{ id: 'maker', title: 'Maker', ago: 5 }], chips: [{ sessionId: 'maker', toolUseId: 'toolu_stored', prompt: 'begin a session', effort: 'high' }] });
  const { token } = await signIn(s);
  const res = await post(s, token, '/api/chips/start', { sessionId: 'maker', toolUseId: 'toolu_stored', title: 'Follow up', prompt: 'begin a session', cwd: s.home, effort: 'low' });
  assert.equal(res.status, 200, res.text);
  assert.equal(res.body().chip.effort, 'high');
  assert.deepEqual(picks(s), { [res.body().id]: { effort: 'high' } });
  const args = starts(s)[0].started;
  assert.ok(args.some((arg, i) => arg === '--effort' && args[i + 1] === 'high'));
});

test('a chip that carries a model starts its session on it and saves it as the pick, one the server never stored takes the posted model, the stored one wins, and a bad model is refused before any CLI starts', async () => {
  const s = await start({ claude: true, sessions: [{ id: 'maker', title: 'Maker', ago: 5 }], chips: [{ sessionId: 'maker', toolUseId: 'toolu_stored', prompt: 'begin a session', model: 'claude-sonnet-5-5' }, { sessionId: 'maker', toolUseId: 'toolu_both', prompt: 'begin a session', model: 'claude-haiku-5-5' }] });
  const { token } = await signIn(s);
  const chip = json => post(s, token, '/api/chips/start', { sessionId: 'maker', title: 'Follow up', prompt: 'begin a session', cwd: s.home, ...json });
  for (const [n, model] of ['bad model!', ['claude-sonnet-5-5'], 5].entries()) {
    const bad = await chip({ toolUseId: `toolu_bad${n}`, model });
    assert.deepEqual([bad.status, bad.body()], [400, { error: 'Unknown model.' }], JSON.stringify(model));
  }
  assert.deepEqual(cliCalls(s), []);

  const stored = await chip({ toolUseId: 'toolu_stored' });
  assert.equal(stored.status, 200, stored.text);
  const posted = await chip({ toolUseId: 'toolu_posted', model: 'claude-opus-5-5' });
  assert.equal(posted.status, 200, posted.text);
  assert.equal(posted.body().chip.model, 'claude-opus-5-5');
  const both = await chip({ toolUseId: 'toolu_both', model: 'claude-sonnet-5-5' });
  assert.equal(both.status, 200, both.text);
  assert.equal(both.body().chip.model, 'claude-haiku-5-5');
  assert.deepEqual(picks(s), { [stored.body().id]: { model: 'claude-sonnet-5-5' }, [posted.body().id]: { model: 'claude-opus-5-5' }, [both.body().id]: { model: 'claude-haiku-5-5' } });
  const [first, second, third] = starts(s).map(c => c.started);
  for (const [args, model] of [[first, 'claude-sonnet-5-5'], [second, 'claude-opus-5-5'], [third, 'claude-haiku-5-5']]) assert.ok(args.some((arg, i) => arg === '--model' && args[i + 1] === model), model);
});

const remoteAsks = s => cliCalls(s).filter(c => c.control === 'remote_control').map(({ enabled, name }) => (enabled ? { enabled, name } : { enabled }));
const remoteOf = async (s, token, id) => (await statusOf(s, token, id)).remote;
const connected = { on: true, state: 'connected', error: '' };
const switchedOff = { on: false, state: 'off', error: '' };

test('Remote Control is switched on through the CLI under the session\'s title, told to the page and saved, and off disconnects it and saves that', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  assert.deepEqual(await remoteOf(s, token, 'calm'), switchedOff);
  assert.deepEqual(cliCalls(s), []);
  const viewer = listen(s, token, 'calm');

  const on = await post(s, token, '/api/sessions/calm/remote', { remote: true });
  assert.equal(on.status, 200);
  assert.equal(on.body().remote.on, true);
  assert.deepEqual(picks(s), { calm: { remote: true } });
  await until(() => viewer.events.some(e => e.type === 'remote' && e.data.state === 'connected'));
  assert.deepEqual(remoteAsks(s), [{ enabled: true, name: 'Calm one' }]);
  assert.deepEqual(await remoteOf(s, token, 'calm'), connected);
  assert.equal(JSON.stringify([on.body(), viewer.events, picks(s)]).includes('link-from-the-fake'), false, 'the link to the chat is passed to nobody');

  const off = await post(s, token, '/api/sessions/calm/remote', { remote: false });
  assert.equal(off.status, 200);
  assert.deepEqual(off.body().remote, switchedOff);
  assert.deepEqual(picks(s), { calm: { remote: false } });
  await until(() => remoteAsks(s).length === 2);
  assert.deepEqual(remoteAsks(s)[1], { enabled: false });
  viewer.close();
});

test('a saved Remote Control switch is connected again when the service starts, and one that is off starts no CLI', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  await post(s, token, '/api/sessions/calm/remote', { remote: true });
  await until(() => remoteAsks(s).length === 1);

  const again = await restart(s);
  await until(() => remoteAsks(again).length === 2);
  assert.deepEqual(remoteAsks(again)[1], { enabled: true, name: 'Calm one' });
  await until(async () => (await remoteOf(again, token, 'calm')).state === 'connected');

  await post(again, token, '/api/sessions/calm/remote', { remote: false });
  const started = starts(again).length;
  const last = await restart(again);
  assert.deepEqual(await remoteOf(last, token, 'calm'), switchedOff);
  assert.equal(starts(last).length, started);
});

test('archiving a session switches its Remote Control off, disconnects it and saves that, and an archived one cannot be switched on', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  await post(s, token, '/api/sessions/calm/remote', { remote: true });
  await until(() => remoteAsks(s).length === 1);

  assert.equal((await post(s, token, '/api/layout/archive', { id: 'calm', archived: true })).status, 200);
  assert.deepEqual(picks(s), { calm: { remote: false } });
  await until(() => remoteAsks(s).some(a => !a.enabled));
  const refused = await post(s, token, '/api/sessions/calm/remote', { remote: true });
  assert.equal(refused.status, 409);
  assert.deepEqual(refused.body(), { error: 'That session is archived.' });
  assert.deepEqual(picks(s), { calm: { remote: false } });
});

test('Remote Control is refused for a value that is not true or false, a session that is not there or is running elsewhere, and a request from nobody signed in or another site, and starts no CLI', async () => {
  const s = await start({ claude: true, sessions: [calm, { id: 'away', title: 'Away', ago: 0 }] });
  const { token } = await signIn(s);
  const cases = [
    ['calm', { remote: 'true' }, 400, 'Unknown remote.'],
    ['calm', {}, 400, 'Unknown remote.'],
    ['nobody', { remote: true }, 404, 'No session with that id on this Mac.'],
    ['away', { remote: true }, 409, 'That session is running in another app.'],
  ];
  for (const [id, json, status, error] of cases) {
    const res = await post(s, token, `/api/sessions/${id}/remote`, json);
    assert.deepEqual([res.status, res.body()], [status, { error }], `${id} ${JSON.stringify(json)}`);
  }
  assert.equal((await request(s, 'POST', '/api/sessions/calm/remote', { json: { remote: true } })).status, 401);
  assert.equal((await request(s, 'POST', '/api/sessions/calm/remote', { headers: { ...as(token), origin: 'http://evil.example' }, json: { remote: true } })).status, 403);
  assert.deepEqual(cliCalls(s), []);
  assert.equal(fs.existsSync(path.join(s.state, 'picks.json')), false);
});

test('a held message is delivered or dropped only by a signed in press, with the class it was shown under, and a bad or stale press is refused', async () => {
  const s = await start({ claude: true, sessions: [calm] });
  const { token } = await signIn(s);
  const decisions = () => cliCalls(s).filter(c => c.control === 'decide_held_peer_message').map(({ hold, decision, sessionClass }) => ({ hold, decision, sessionClass }));
  const press = (json, headers = as(token)) => request(s, 'POST', '/api/sessions/calm/hold', { headers, json });
  const allow = { hold: 'held-1', holdId: 'hold-1', decision: 'deliver' };
  assert.equal((await press(allow)).status, 409, 'no chat is running');

  const viewer = listen(s, token, 'calm');
  await post(s, token, '/api/sessions/calm/send', { text: 'hold a message' });
  await until(() => viewer.events.some(e => e.type === 'hold'));
  const shown = viewer.events.find(e => e.type === 'hold').data.holdId;
  const stale = { ...allow };
  allow.holdId = shown;
  const bad = [{ ...allow, decision: undefined }, { ...allow, decision: 'always' }, { ...allow, hold: 5 }, { ...allow, hold: undefined }, { ...allow, holdId: undefined }, { ...allow, holdId: '' }, { ...allow, holdId: 5 }];
  for (const json of bad) {
    const res = await press(json);
    const error = typeof json.hold === 'string' && ['deliver', 'drop'].includes(json.decision) ? 'Update GhostShell to allow or deny this message.' : 'Send the hold and deliver or drop.';
    assert.deepEqual([res.status, res.body()], [400, { error }], JSON.stringify(json));
  }
  assert.equal((await press(allow, {})).status, 401);
  assert.equal((await press(allow, { ...as(token), origin: 'http://evil.example' })).status, 403);
  assert.equal((await press({ ...allow, hold: 'nothing' })).status, 410);
  const changed = await press(stale);
  assert.deepEqual([changed.status, changed.body().error, changed.body().changed, changed.body().holds.map(h => h.holdId)], [410, 'That message changed. Read it again before you allow it.', true, [shown]], 'the CLI\'s own hold id is not enough');
  assert.deepEqual(decisions(), []);

  assert.equal((await press(allow)).status, 200);
  assert.equal((await press({ ...allow, decision: 'drop' })).status, 200);
  assert.deepEqual(decisions(), [{ hold: 'hold-1', decision: 'deliver', sessionClass: 'bypass' }, { hold: 'hold-1', decision: 'drop', sessionClass: 'bypass' }]);
  viewer.close();
});
