// Run with `npm test`. set_remote_control's card and replies, with stand-ins for the server's callbacks. See test/remote-tool-api.test.mjs for the real server.
import test from 'node:test';
import assert from 'node:assert/strict';
import { remoteSummary, setRemoteControl } from '../lib/remote-tool.mjs';
import { layoutWriteSummary } from '../lib/tools.mjs';

const ROWS = [{ id: 'me', title: 'Mine' }, { id: 'far', title: 'Fix "menus" [me]\nnow' }];
const WARNING = 'Anyone signed in to the Claude account it runs on can then read and message it at claude.ai/code.';
const ON_HERE = `switch on Remote Control for this chat\n${WARNING}`;
const subs = { lookup: () => ({ rows: ROWS }) };

const answering = done => {
  const asked = [];
  return { asked, subs: { ...subs, remote: async (...args) => { asked.push(args); return done; } } };
};
const call = (args, done) => setRemoteControl(args, { subs: answering(done).subs, sessionId: 'me' });
const was = (on, state) => ({ on, state });

test('the card says this chat for no id, null or the caller\'s own, and names another session, with the warning only when switching on', () => {
  for (const input of [{ on: true }, { on: true, session_id: null }, { on: true, session_id: ' me ' }]) assert.equal(remoteSummary(input, subs, 'me'), ON_HERE);
  assert.equal(remoteSummary({ on: true, session_id: 'far' }, subs, 'me'), `switch on Remote Control for "Fix menus me now" [far]\n${WARNING}`);
  assert.equal(remoteSummary({ on: false }, subs, 'me'), 'switch off Remote Control for this chat');
  assert.equal(remoteSummary({ on: false, session_id: 'far' }, subs, 'me'), 'switch off Remote Control for "Fix menus me now" [far]');
  assert.equal(layoutWriteSummary('mcp__capcom__set_remote_control', { on: true }, subs, [], undefined, 'me'), ON_HERE);
});

test('the card never throws and never drops the warning unless on is exactly false', () => {
  for (const input of [undefined, null, 'off', {}, { on: 'false' }, { on: 0 }]) assert.equal(remoteSummary(input, subs, 'me'), ON_HERE);
  assert.equal(remoteSummary({ on: false, session_id: 'no\n"body"' }, subs, 'me'), 'switch off Remote Control for an unknown session [no body]');
  for (const session_id of ['', 7, {}]) assert.equal(remoteSummary({ on: false, session_id }, subs, 'me'), 'switch off Remote Control for an unknown session');
  const broken = { lookup: () => { throw new Error('no index'); } };
  assert.equal(remoteSummary({ on: false, session_id: 'far' }, broken, 'me'), 'switch off Remote Control for an unknown session [far]');
});

test('an on that is not true or false and a blank session id are refused, and nothing is switched', async () => {
  const stand = answering();
  const ctx = { subs: stand.subs, sessionId: 'me' };
  for (const on of [undefined, null, 'true', 1]) await assert.rejects(setRemoteControl({ on }, ctx), { message: 'Give on as true or false.', refusal: true });
  for (const session_id of ['', '  ', 7]) await assert.rejects(setRemoteControl({ on: true, session_id }, ctx), { message: 'Give the id of the session as session_id.', refusal: true });
  assert.deepEqual(stand.asked, []);
});

test('the reply says how the switch went', async () => {
  const cases = [
    [true, was(false, 'off'), 'connected', 'Remote Control is on and connected for this chat.'],
    [true, was(true, 'failed'), 'connected', 'Remote Control is on and connected for this chat.'],
    [true, was(true, 'connected'), 'connected', 'Remote Control is already on and connected for this chat. Nothing changed.'],
    [true, was(false, 'off'), 'connecting', 'Remote Control is switched on for this chat but still connecting, so it is not known yet whether it will connect.'],
    [true, was(false, 'off'), 'failed', 'Remote Control could not connect for this chat: No plan.\nThe switch stays on. Call again to retry.'],
    [true, was(false, 'off'), 'off', 'Remote Control was switched off for this chat before it connected.'],
    [false, was(true, 'connected'), 'off', 'Switched Remote Control off for this chat.'],
    [false, was(false, 'off'), 'off', 'Remote Control is already off for this chat. Nothing changed.'],
  ];
  for (const [on, before, state, reply] of cases) assert.equal(await call({ on }, { was: before, state, error: state === 'failed' ? 'No plan.' : '' }), reply);
  assert.equal(await call({ on: false, session_id: 'far' }, { was: was(true, 'connected'), state: 'off', error: '' }), 'Switched Remote Control off for "Fix menus me now" [far].');
});

test('the caller\'s own id is used when none is given, and the server\'s refusals pass on', async () => {
  const stand = answering({ was: was(false, 'off'), state: 'connected', error: '' });
  await setRemoteControl({ on: true, session_id: null }, { subs: stand.subs, sessionId: 'me' });
  await setRemoteControl({ on: true, session_id: ' far ' }, { subs: stand.subs, sessionId: 'me' });
  assert.deepEqual(stand.asked, [['me', true], ['far', true]]);
  const refusing = { ...subs, remote: async () => { throw Object.assign(new Error('That session is archived.'), { status: 409 }); } };
  await assert.rejects(setRemoteControl({ on: true }, { subs: refusing, sessionId: 'me' }), { message: 'That session is archived.', refusal: true });
});
