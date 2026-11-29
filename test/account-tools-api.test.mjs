// Run with `npm test`. use_account and pin_account against the real server, the stub keychain tool and the stub CLIs of test/harness.mjs: each write lands as the Use button and the
// pin routes write it, every call is held to a card in every permission mode, and a turn that is running keeps its account. See docs/adr/20261104-pin-work-to-an-account.md.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { serviceFor } from '../lib/accounts.mjs';
import { as, cliCalls, listen, request, restart, signIn, start, until as waitFor } from './harness.mjs';

const DAY = 86_400_000;
const GROUPS = [{ id: 'cg-a', name: 'Work', project: 'cp-a' }, { id: 'cg-b', name: 'Loose' }];
const SESSIONS = [
  { id: 'live', title: 'Runs', source: 'cli', ago: 1 },
  { id: 'other', title: 'Another', source: 'cli', ago: 2 },
  { id: 'busy', title: 'Busy', source: 'cli', ago: 3 },
  { id: 'idle', title: 'Idle', source: 'cli', ago: 4 },
];
const NEW_ROUTINE = { title: 'Morning check', cron: '30 7 * * 1-5', jitterSeconds: 0, prompt: 'Look at the board.', enabled: false };

// A server with a second account, "Second" (id `second`), signed in with a folder of its own. `accounts: false` leaves only the first.
async function open({ accounts = true, layout = {} } = {}) {
  const first = await start({ claude: true, sessions: SESSIONS, groups: GROUPS, layout: { projects: [{ id: 'cp-a', name: 'Proj' }], ...layout } });
  if (!accounts) return { s: first, ...(await signIn(first)) };
  const dir = path.join(first.state, 'accounts', 'second');
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(first.state, 'accounts.json'), JSON.stringify({ active: 'main', autoSwitch: false, accounts: [{ id: 'main', name: 'Main' }, { id: 'second', name: 'Second', dir }] }));
  signedIn(first, dir);
  const s = await restart(first);
  const { token } = await signIn(s);
  const c = { s, token, dir };
  await until(async () => (await accountsOf(c)).accounts.every(a => a.signedOut || a.email));
  return c;
}

function signedIn(s, dir, on = true) {
  fs.writeFileSync(path.join(dir, 'auth-state.json'), JSON.stringify(on ? { loggedIn: true, email: 'second@example.com', orgId: 'org-hidden-2', subscriptionType: 'pro' } : { loggedIn: false }));
  fs.writeFileSync(path.join(s.home, `keychain-expiry-${serviceFor(dir)}`), String(on ? Date.now() + 20 * DAY : Date.now() - DAY));
}

const get = (c, url) => request(c.s, 'GET', url, { headers: as(c.token) });
const post = (c, url, json = {}) => request(c.s, 'POST', url, { headers: { connection: 'close', ...as(c.token), origin: c.s.origin }, json });
const until = (check, ms = 20_000) => waitFor(check, ms);
const accountsOf = async c => (await get(c, '/api/accounts')).body();
const say = (c, id, text = 'finish the turn') => post(c, `/api/sessions/${id}/send`, { text });
const calls = c => cliCalls(c.s);
const closed = c => calls(c).filter(x => x.closed).length;
const layoutOf = c => JSON.parse(fs.readFileSync(c.s.layout, 'utf8'));
const routinesOf = async c => (await get(c, '/api/routines')).body().routines;
const pinTo = (c, kind, id, account, overflow) => post(c, '/api/layout/account', { kind, id, account, overflow });
const activeOf = async c => (await accountsOf(c)).accounts.find(a => a.active).id;
const tool = async (c, id, name, args = {}) => {
  const before = calls(c).filter(x => x.mcp).length;
  assert.equal((await say(c, id, `call ${name} ${JSON.stringify(args)}`)).status, 200);
  await until(() => calls(c).filter(x => x.mcp).length > before);
  return calls(c).filter(x => x.mcp)[before].mcp.result;
};
const textOf = result => result.content[0].text;

test('use_account switches the active account by name or id as the Use button does, and says when it is already the active one', async () => {
  const c = await open();
  assert.match(textOf(await tool(c, 'live', 'use_account', { account: ' SECOND ' })), /^Switched the active account to "Second"\./);
  assert.equal(await activeOf(c), 'second');
  assert.equal(textOf(await tool(c, 'live', 'use_account', { account: 'second' })), '"Second" is already the active account. Nothing changed.');
  assert.match(textOf(await tool(c, 'live', 'use_account', { account: 'main' })), /^Switched the active account to "Main"\./);
  assert.equal(await activeOf(c), 'main');
});

test('use_account refuses an unknown account and a signed out one in the Use button\'s words, and the active account stays', async () => {
  const c = await open();
  const unknown = await tool(c, 'live', 'use_account', { account: 'nobody' });
  assert.deepEqual([unknown.isError, textOf(unknown)], [true, 'There is no account called "nobody". The accounts are "Main", "Second".']);
  signedIn(c.s, c.dir, false);
  const out = await tool(c, 'live', 'use_account', { account: 'second' });
  assert.deepEqual([out.isError, textOf(out)], [true, 'Second is signed out. Sign it in first.']);
  assert.equal(await activeOf(c), 'main');
  assert.doesNotMatch(JSON.stringify(calls(c).filter(x => x.mcp)), /example\.com|org-hidden/, 'no email or organisation reaches the model');
});

test('pin_account pins a session, a group, a project and a routine to an account, clears each, and the accounts list counts them', async () => {
  const c = await open();
  const added = await post(c, '/api/routines', { ...NEW_ROUTINE, cwd: c.s.home });
  const routine = added.body().routine.id;
  assert.match(textOf(await tool(c, 'live', 'pin_account', { session_id: 'other', account: 'second' })), /^Pinned the session "Another" \[other\] to "Second"\./);
  assert.match(textOf(await tool(c, 'live', 'pin_account', { group: 'loose', account: 'Second' })), /^Pinned the group "Loose" \[cg-b\] to "Second"\./);
  assert.match(textOf(await tool(c, 'live', 'pin_account', { project: 'proj', account: 'second' })), /^Pinned the project "Proj" \[cp-a\] to "Second"\./);
  assert.match(textOf(await tool(c, 'live', 'pin_account', { routine: 'Morning check', account: 'second' })), /^Pinned the routine "Morning check" /);
  const own = layoutOf(c);
  assert.equal(own.accounts.other, 'second');
  assert.equal(own.groups.find(g => g.id === 'cg-b').account, 'second');
  assert.equal(own.projects.find(p => p.id === 'cp-a').account, 'second');
  assert.equal((await routinesOf(c)).find(r => r.id === routine).account, 'second');
  assert.deepEqual((await accountsOf(c)).accounts.find(a => a.id === 'second').pinned, { sessions: 1, groups: 1, projects: 1, routines: 1 });

  for (const args of [{ session_id: 'other' }, { group: 'cg-b' }, { project: 'cp-a' }, { routine }]) {
    assert.match(textOf(await tool(c, 'live', 'pin_account', { ...args, account: null })), /^Cleared the pin on the /);
  }
  assert.deepEqual((await accountsOf(c)).accounts.find(a => a.id === 'second').pinned, { sessions: 0, groups: 0, projects: 0, routines: 0 });
});

test('pin_account clears the overflow with the pin, and refuses a signed out account, an unknown item and an unknown session, writing nothing', async () => {
  const c = await open();
  assert.equal((await pinTo(c, 'group', 'cg-b', 'main', 'second')).status, 200);
  assert.equal(layoutOf(c).groups.find(g => g.id === 'cg-b').overflow, 'second');
  await tool(c, 'live', 'pin_account', { group: 'cg-b', account: null });
  assert.deepEqual([layoutOf(c).groups.find(g => g.id === 'cg-b').account, layoutOf(c).groups.find(g => g.id === 'cg-b').overflow], [undefined, undefined]);

  const before = fs.readFileSync(c.s.layout, 'utf8');
  const missing = await tool(c, 'live', 'pin_account', { session_id: 'nowhere', account: 'second' });
  assert.deepEqual([missing.isError, textOf(missing)], [true, 'No session with that id on this Mac.']);
  assert.equal((await tool(c, 'live', 'pin_account', { group: 'nowhere', account: 'second' })).isError, true);
  signedIn(c.s, c.dir, false);
  const out = await tool(c, 'live', 'pin_account', { session_id: 'other', account: 'second' });
  assert.deepEqual([out.isError, textOf(out)], [true, 'Second is signed out. Sign it in first.']);
  assert.equal(fs.readFileSync(c.s.layout, 'utf8'), before, 'a refusal wrote nothing');
});

test('a bulk move sends every pin on one account to another across sessions, groups, projects and routines, and reports the counts', async () => {
  const c = await open();
  const routine = (await post(c, '/api/routines', { ...NEW_ROUTINE, cwd: c.s.home, account: 'main' })).body().routine.id;
  for (const [kind, id] of [['session', 'other'], ['session', 'idle'], ['group', 'cg-b'], ['project', 'cp-a']]) assert.equal((await pinTo(c, kind, id, 'main')).status, 200);
  assert.equal((await pinTo(c, 'session', 'busy', 'second')).status, 200);
  const result = textOf(await tool(c, 'live', 'pin_account', { from: 'Main', to: 'second' }));
  assert.match(result, /^Moved every pin on "Main" to "Second": 2 sessions, 1 group, 1 project and 1 routine\./);
  const own = layoutOf(c);
  assert.deepEqual([own.accounts.other, own.accounts.idle, own.accounts.busy], ['second', 'second', 'second']);
  assert.equal(own.groups.find(g => g.id === 'cg-b').account, 'second');
  assert.equal(own.projects.find(p => p.id === 'cp-a').account, 'second');
  assert.equal((await routinesOf(c)).find(r => r.id === routine).account, 'second');
  assert.deepEqual((await accountsOf(c)).accounts.find(a => a.id === 'main').pinned, { sessions: 0, groups: 0, projects: 0, routines: 0 });
  assert.equal(textOf(await tool(c, 'live', 'pin_account', { from: 'main', to: 'second' })), 'Nothing is pinned to "Main". Nothing changed.');
});

test('a bulk move clears an overflow that equals the new account, and leaves an overflow on another account alone', async () => {
  const c = await open({ layout: { projects: [{ id: 'cp-a', name: 'Proj' }] } });
  assert.equal((await pinTo(c, 'group', 'cg-b', 'main', 'second')).status, 200);
  assert.equal((await pinTo(c, 'group', 'cg-a', 'main')).status, 200);
  await tool(c, 'live', 'pin_account', { from: 'main', to: 'second' });
  const [loose, work] = ['cg-b', 'cg-a'].map(id => layoutOf(c).groups.find(g => g.id === id));
  assert.deepEqual([loose.account, loose.overflow], ['second', undefined], 'a pin cannot overflow onto itself');
  assert.deepEqual([work.account, work.overflow], ['second', undefined]);
});

test('a bulk clear removes every pin on an account, its overflows with them, and a bulk move to a signed out account changes nothing', async () => {
  const c = await open();
  const routine = (await post(c, '/api/routines', { ...NEW_ROUTINE, cwd: c.s.home, account: 'second' })).body().routine.id;
  assert.equal((await pinTo(c, 'session', 'other', 'second')).status, 200);
  assert.equal((await pinTo(c, 'group', 'cg-b', 'second', 'main')).status, 200);
  assert.equal((await pinTo(c, 'project', 'cp-a', 'main')).status, 200);

  const before = fs.readFileSync(c.s.layout, 'utf8');
  signedIn(c.s, c.dir, false);
  const out = await tool(c, 'live', 'pin_account', { from: 'main', to: 'second' });
  assert.deepEqual([out.isError, textOf(out)], [true, 'Second is signed out. Sign it in first. Nothing changed.']);
  assert.equal(fs.readFileSync(c.s.layout, 'utf8'), before, 'nothing moved');
  signedIn(c.s, c.dir, true);

  assert.match(textOf(await tool(c, 'live', 'pin_account', { from: 'second', to: null })), /^Cleared every pin on "Second": 1 session, 1 group, 0 projects and 1 routine\. Their overflow accounts were cleared too\./);
  const own = layoutOf(c);
  assert.equal(own.accounts.other, undefined);
  assert.deepEqual([own.groups.find(g => g.id === 'cg-b').account, own.groups.find(g => g.id === 'cg-b').overflow], [undefined, undefined]);
  assert.equal(own.projects.find(p => p.id === 'cp-a').account, 'main', 'a pin on another account stays');
  assert.equal((await routinesOf(c)).find(r => r.id === routine).account ?? null, null);
});

test('with one account the tools are not listed and a call refuses in plain words, changing nothing', async () => {
  const c = await open({ accounts: false });
  assert.equal((await say(c, 'live', 'list the tools')).status, 200);
  await until(() => calls(c).some(x => x.mcp?.result?.tools));
  const listed = calls(c).find(x => x.mcp?.result?.tools).mcp.result.tools.map(t => t.name);
  assert.deepEqual(listed.filter(n => n.endsWith('_account')), []);
  const before = fs.readFileSync(c.s.layout, 'utf8');
  for (const [name, args] of [['use_account', { account: 'main' }], ['pin_account', { session_id: 'other', account: 'main' }], ['pin_account', { from: 'main', to: null }]]) {
    const refused = await tool(c, 'live', name, args);
    assert.deepEqual([refused.isError, textOf(refused)], [true, 'There is only one account, so there is nothing to switch to or pin to.']);
  }
  assert.equal(fs.readFileSync(c.s.layout, 'utf8'), before);
});

for (const mode of ['manual', 'bypassPermissions', 'auto']) {
  const ASKS = [
    ['use_account', { account: 'second' }, 'switch the active account to "Second"'],
    ['pin_account', { session_id: 'other', account: 'second' }, 'pin the session "Another" [other] to "Second"'],
    ['pin_account', { group: 'loose', account: null }, 'clear the pin on the group "Loose" [cg-b]'],
    ['pin_account', { project: 'proj', account: 'main' }, 'pin the project "Proj" [cp-a] to "Main"'],
    ['pin_account', { from: 'main', to: 'second' }, 'move every pin on "Main" to "Second" (0 sessions, 0 groups, 0 projects and 0 routines)'],
  ];
  // The fake CLI raises the request in every mode, so this shows Capcom never auto-allows these. That the real CLI asks in Bypass and Auto rests on the ask rules.
  test(`when the CLI asks in ${mode} mode, each account tool is held to a card that names the account and the item, offers no Always allow, and changes nothing until it is answered`, async () => {
    const c = await open();
    const before = [fs.readFileSync(c.s.layout, 'utf8'), await activeOf(c)];
    assert.equal((await post(c, '/api/sessions/live/mode', { mode })).status, 200);
    const viewer = listen(c.s, c.token, 'live');
    try {
      await until(() => viewer.events.length);
      for (const [name, input, summary] of ASKS) {
        const had = viewer.events.filter(e => e.type === 'approval').length;
        assert.equal((await say(c, 'live', `ask to use ${name} ${JSON.stringify(input)}`)).status, 200);
        await until(() => viewer.events.filter(e => e.type === 'approval').length > had);
        const card = viewer.events.filter(e => e.type === 'approval').at(-1).data;
        assert.deepEqual([card.tool, card.always, card.summary], [`mcp__capcom__${name}`, false, summary], name);
        assert.doesNotMatch(JSON.stringify(card), /example\.com|org-hidden/);
        assert.equal((await post(c, '/api/sessions/live/approve', { requestId: `perm-${name}`, decision: 'deny' })).status, 200);
        await until(() => calls(c).findLast(x => x.requestId === `perm-${name}`)?.response === 'deny');
      }
    } finally {
      viewer.close();
    }
    assert.deepEqual([fs.readFileSync(c.s.layout, 'utf8'), await activeOf(c)], before, 'asking changed nothing');
  });
}

const rowOf = async (c, id) => {
  const ix = (await get(c, '/api/sessions')).body();
  const all = [...ix.pinned, ...ix.groups.flatMap(g => g.sessions), ...ix.started, ...ix.ungrouped, ...ix.other];
  return all.flatMap(r => [r, ...(r.children ?? [])]).find(r => r.id === id);
};

test('a pin or a switch made by a tool leaves a chat that is waiting on an approval running, and stops an idle chat that is now on another account', async () => {
  const c = await open();
  assert.equal((await say(c, 'busy', 'ask for approval')).status, 200);
  await until(async () => (await rowOf(c, 'busy'))?.state === 'waiting');
  assert.equal((await say(c, 'idle')).status, 200);
  await until(() => calls(c).filter(x => x.started).length === 2);
  assert.match(textOf(await tool(c, 'live', 'pin_account', { session_id: 'idle', account: 'main' })), /^Pinned /);

  await tool(c, 'live', 'use_account', { account: 'second' });
  await tool(c, 'live', 'pin_account', { session_id: 'busy', account: 'second' });
  await new Promise(done => setTimeout(done, 700));
  assert.equal(closed(c), 0, 'the chat waiting on an approval and the idle chat pinned to its own account both ran on');
  assert.equal((await rowOf(c, 'busy')).state, 'waiting');

  await tool(c, 'live', 'pin_account', { session_id: 'idle', account: 'second' });
  await until(() => closed(c) === 1);
  assert.equal((await rowOf(c, 'busy')).state, 'waiting', 'only the idle chat stopped');
});
