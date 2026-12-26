// Run with `npm test`. set_remote_control against the real server and the fake CLI of test/harness.mjs: the switch is the model menu's, every call is held to a card,
// and the link the CLI answers with reaches nobody.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { serviceFor } from '../lib/accounts.mjs';
import { as, cliCalls, listen, request, restart, signIn, start, until as waitFor } from './harness.mjs';

const SESSIONS = [
  { id: 'top', title: 'Top', ago: 5 },
  { id: 'other', title: 'Another', ago: 6 },
  { id: 'gone', title: 'Gone', archived: true, ago: 20 },
  { id: 'away', title: 'Away', ago: 0 },
];
const until = (check, ms = 20_000) => waitFor(check, ms);
const post = (s, token, route, json) => request(s, 'POST', route, { headers: { ...as(token), origin: s.origin }, json: json ?? {} });
const statusOf = async (s, token, id) => {
  const viewer = listen(s, token, id);
  await until(() => viewer.events.some(e => e.type === 'status'));
  viewer.close();
  return viewer.events.find(e => e.type === 'status').data;
};
const ready = async (mine = {}) => {
  const s = await start({ claude: true, sessions: SESSIONS, ...mine });
  return { s, ...(await signIn(s)) };
};
const sendTo = async (s, token, id, text) => assert.equal((await post(s, token, `/api/sessions/${id}/send`, { text })).status, 200);
const replies = s => cliCalls(s).filter(c => c.mcp).map(c => c.mcp);
async function callTool(s, token, id, args) {
  const before = replies(s).length;
  await sendTo(s, token, id, `call set_remote_control ${JSON.stringify(args)}`);
  await until(() => replies(s).length > before);
  const { content, isError = false } = replies(s)[before].result;
  return [content[0].text, isError];
}
const remoteAsks = s => cliCalls(s).filter(c => c.control === 'remote_control').map(c => c.enabled);
const picks = s => { try { return JSON.parse(fs.readFileSync(path.join(s.state, 'picks.json'), 'utf8')); } catch { return {}; } };

test('switching on connects this chat and saves it as the menu does, a second call changes nothing, off disconnects, and no reply has the link', async () => {
  const { s, token } = await ready();
  const viewer = listen(s, token, 'top');
  assert.deepEqual(await callTool(s, token, 'top', { on: true }), ['Remote Control is on and connected for this chat.', false]);
  assert.deepEqual(picks(s), { top: { remote: true } });
  assert.deepEqual((await statusOf(s, token, 'top')).remote, { on: true, state: 'connected', error: '' });
  assert.deepEqual(await callTool(s, token, 'top', { on: true }), ['Remote Control is already on and connected for this chat. Nothing changed.', false]);
  assert.deepEqual(remoteAsks(s), [true]);
  assert.deepEqual(await callTool(s, token, 'top', { on: false }), ['Switched Remote Control off for this chat.', false]);
  assert.deepEqual(picks(s), { top: { remote: false } });
  await until(() => remoteAsks(s).length === 2);
  assert.deepEqual(await callTool(s, token, 'top', { on: false }), ['Remote Control is already off for this chat. Nothing changed.', false]);
  assert.deepEqual(remoteAsks(s), [true, false]);
  assert.doesNotMatch(JSON.stringify([replies(s), viewer.events, picks(s)]), /link-from-the-fake/);
  viewer.close();
});

test('another session is switched by its id, and an archived one, an unknown one and one running elsewhere are refused with nothing switched', async () => {
  const { s, token } = await ready();
  assert.deepEqual(await callTool(s, token, 'top', { on: true, session_id: 'other' }), ['Remote Control is on and connected for "Another" [other].', false]);
  assert.deepEqual(picks(s), { other: { remote: true } });
  assert.deepEqual(await callTool(s, token, 'top', { on: true, session_id: 'gone' }), ['That session is archived.', true]);
  assert.deepEqual(await callTool(s, token, 'top', { on: true, session_id: 'nobody' }), ['No session with that id on this Mac.', true]);
  assert.deepEqual(await callTool(s, token, 'top', { on: true, session_id: 'away' }), ['That session is running in another app.', true]);
  assert.deepEqual(picks(s), { other: { remote: true } });
  assert.deepEqual(remoteAsks(s), [true]);
});

test('a connection that fails is reported with the CLI\'s reason, and calling again tries again', async () => {
  const { s, token } = await ready();
  const failing = path.join(s.home, 'remote-control-fails');
  fs.writeFileSync(failing, 'Remote Control is not enabled for this account.');
  assert.deepEqual(await callTool(s, token, 'top', { on: true }), ['Remote Control could not connect for this chat: Remote Control is not enabled for this account.\nThe switch stays on. Call again to retry.', false]);
  assert.deepEqual(picks(s), { top: { remote: true } });
  fs.rmSync(failing);
  assert.deepEqual(await callTool(s, token, 'top', { on: true }), ['Remote Control is on and connected for this chat.', false]);
  assert.deepEqual(remoteAsks(s), [true, true]);
});

test('in bypassPermissions mode the call is still held to a card with no Always allow, a deny changes nothing, and an allow keeps no rule', async () => {
  const { s, token } = await ready();
  assert.equal((await post(s, token, '/api/sessions/top/mode', { mode: 'bypassPermissions' })).status, 200);
  const viewer = listen(s, token, 'top');
  try {
    await until(() => viewer.events.length);
    const cards = () => viewer.events.filter(e => e.type === 'approval').map(e => e.data);
    const answers = () => cliCalls(s).filter(c => c.requestId === 'perm-set_remote_control');
    const decide = async (input, decision) => {
      const [shown, had] = [cards().length, answers().length];
      await sendTo(s, token, 'top', `ask to use set_remote_control ${JSON.stringify(input)}`);
      await until(() => cards().length > shown);
      assert.equal(answers().length, had, 'the CLI is not answered until the owner decides');
      assert.equal((await post(s, token, '/api/sessions/top/approve', { requestId: 'perm-set_remote_control', decision })).status, 200);
      await until(() => answers().length > had);
      return [cards().at(-1).always, cards().at(-1).summary, answers().at(-1).response, answers().at(-1).rules];
    };
    const warning = 'Anyone signed in to the Claude account it runs on can then read and message it at claude.ai/code.';
    assert.deepEqual(await decide({ on: true }, 'deny'), [false, `switch on Remote Control for this chat\n${warning}`, 'deny', undefined]);
    assert.deepEqual(await decide({ on: true, session_id: 'other' }, 'always'), [false, `switch on Remote Control for "Another" [other]\n${warning}`, 'allow', undefined]);
    const settings = cliCalls(s).find(c => c.started).started;
    assert.ok(JSON.parse(settings[settings.indexOf('--settings') + 1]).permissions.ask.includes('mcp__capcom__set_remote_control'));
    assert.deepEqual(remoteAsks(s), []);
    assert.deepEqual(picks(s), {});
  } finally {
    viewer.close();
  }
});

test('a session pinned to a signed out account is refused in words that name no account, and the menu still answers with the status', async () => {
  const first = await start({ claude: true, sessions: SESSIONS, layout: { accounts: { other: 'second' } } });
  const dir = path.join(first.state, 'accounts', 'second');
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(first.state, 'accounts.json'), JSON.stringify({ active: 'main', autoSwitch: false, accounts: [{ id: 'main', name: 'Main' }, { id: 'second', name: 'Second', dir }] }));
  fs.writeFileSync(path.join(dir, 'auth-state.json'), JSON.stringify({ loggedIn: false }));
  fs.writeFileSync(path.join(first.home, `keychain-expiry-${serviceFor(dir)}`), String(Date.now() - 86_400_000));
  const s = await restart(first);
  const { token } = await signIn(s);
  await until(async () => (await request(s, 'GET', '/api/accounts', { headers: as(token) })).body().accounts.find(a => a.id === 'second').signedOut);
  // A pin to the account makes the server read its sign-in.
  assert.equal((await post(s, token, '/api/layout/account', { kind: 'session', id: 'top', account: 'second' })).status, 409);

  assert.deepEqual(await callTool(s, token, 'top', { on: true, session_id: 'other' }), ['Refused: that session\'s account is signed out or no longer listed. Ask the owner to sort it out on the Accounts page.', true]);
  const menu = await post(s, token, '/api/sessions/other/remote', { remote: true });
  assert.equal(menu.status, 400);
  assert.deepEqual(menu.body().status.remote, { on: false, state: 'off', error: '' });
  assert.deepEqual(picks(s), {});
});
