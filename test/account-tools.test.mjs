// Run with `npm test`. What use_account and pin_account say, refuse and show on their cards, with fakes for the callbacks the server gives each chat.
// The writes themselves and the server's own refusals are under test in account-tools-api.test.mjs.
import test from 'node:test';
import assert from 'node:assert/strict';
import { accountNamed, accountSummary, pinAccount, useAccount } from '../lib/account-tools.mjs';
import { ACCOUNT_WRITE_NAMES, handleMcp } from '../lib/tools.mjs';

const ACCOUNTS = [{ id: 'main', name: 'Main' }, { id: 'acc-2', name: 'Work' }];
const GROUPS = [{ id: 'cg-a', name: 'Needs Review' }, { id: 'cg-b', name: 'Backlog' }, { id: 'cg-c', name: 'backlog' }];
const PROJECTS = [{ id: 'cp-w', name: 'Side' }];
const ROUTINES = [{ id: 'daily', name: 'Daily digest' }];
const ROWS = [{ id: 'top', title: 'Fix the menus' }];
const status = (code, message, extra) => Object.assign(new Error(message), { status: code, ...extra });
const refused = (run, expected) => assert.rejects(run, { refusal: true, message: expected });

function subsFor({ active = 'main', pins = { sessions: 2, groups: 1, projects: 0, routines: 1 }, fail } = {}) {
  const calls = [];
  return {
    calls,
    useAccount: async id => {
      if (fail) throw fail;
      calls.push(['use', id]);
      return id !== active;
    },
    pinAccount: async (kind, id, account) => {
      if (fail) throw fail;
      calls.push(['pin', kind, id, account]);
    },
    pinsOn: () => pins,
    movePins: async (from, to) => {
      if (fail) throw fail;
      calls.push(['move', from, to]);
      return pins;
    },
    lookup: () => ({ rows: ROWS }),
    projects: () => PROJECTS,
    routines: () => ROUTINES,
  };
}

test('an account is found by id or by name without regard to case, and a name two accounts share finds none', () => {
  assert.equal(accountNamed('acc-2', ACCOUNTS), ACCOUNTS[1]);
  assert.equal(accountNamed(' WORK ', ACCOUNTS), ACCOUNTS[1]);
  assert.equal(accountNamed('nobody', ACCOUNTS), null);
  assert.equal(accountNamed('', ACCOUNTS), null);
  assert.equal(accountNamed('work', [...ACCOUNTS, { id: 'acc-3', name: 'WORK' }]), null);
});

test('use_account switches by name or id, says when nothing moved, and refuses an unknown, an empty and an ambiguous name and a lone account', async () => {
  const subs = subsFor();
  assert.match(await useAccount({ account: 'work' }, subs, ACCOUNTS), /^Switched the active account to "Work"\./);
  assert.equal(await useAccount({ account: 'MAIN' }, subs, ACCOUNTS), '"Main" is already the active account. Nothing changed.');
  assert.deepEqual(subs.calls, [['use', 'acc-2'], ['use', 'main']]);
  await refused(() => useAccount({ account: 'nobody' }, subs, ACCOUNTS), 'There is no account called "nobody". The accounts are "Main", "Work".');
  await refused(() => useAccount({}, subs, ACCOUNTS), /^Give the account as account, by its name or id/);
  await refused(() => useAccount({ account: '  ' }, subs, ACCOUNTS), /^Give the account as account/);
  await refused(() => useAccount({ account: 'dup' }, subs, [...ACCOUNTS, { id: 'a', name: 'Dup' }, { id: 'b', name: 'dup' }]), /matches 2 accounts, so it is ambiguous\. Use the id of one of them instead: a, b\./);
  await refused(() => useAccount({ account: 'main' }, subs, [ACCOUNTS[0]]), 'There is only one account, so there is nothing to switch to or pin to.');
  assert.equal(subs.calls.length, 2, 'a refusal switched nothing');
});

test('a refusal from the server comes through as words for the model, and any other failure stays a failure', async () => {
  const signedOut = subsFor({ fail: status(409, 'Work is signed out. Sign it in first.') });
  await refused(() => useAccount({ account: 'work' }, signedOut, ACCOUNTS), 'Work is signed out. Sign it in first.');
  await refused(() => pinAccount({ group: 'cg-a', account: 'work' }, signedOut, GROUPS, ACCOUNTS), 'Work is signed out. Sign it in first.');
  await assert.rejects(() => useAccount({ account: 'work' }, subsFor({ fail: new Error('disk') }), ACCOUNTS), err => !err.refusal && err.message === 'disk');
});

test('pin_account pins a session, a group, a project and a routine, and clears a pin with null', async () => {
  const subs = subsFor();
  const pin = args => pinAccount(args, subs, GROUPS, ACCOUNTS);
  assert.match(await pin({ session_id: 'top', account: 'Work' }), /^Pinned the session "Fix the menus" \[top\] to "Work"\./);
  assert.match(await pin({ group: 'needs review', account: 'acc-2' }), /^Pinned the group "Needs Review" \[cg-a\] to "Work"\./);
  assert.match(await pin({ project: 'side', account: 'work' }), /^Pinned the project "Side" \[cp-w\] to "Work"\./);
  assert.match(await pin({ routine: 'Daily digest', account: 'work' }), /^Pinned the routine "Daily digest" \[daily\] to "Work"\./);
  assert.match(await pin({ group: 'cg-a', account: null }), /^Cleared the pin on the group "Needs Review" \[cg-a\], and its overflow account with it\./);
  assert.deepEqual(subs.calls, [['pin', 'session', 'top', 'acc-2'], ['pin', 'group', 'cg-a', 'acc-2'], ['pin', 'project', 'cp-w', 'acc-2'], ['pin', 'routine', 'daily', 'acc-2'], ['pin', 'group', 'cg-a', null]]);
});

test('pin_account refuses a lone account, no item, two items, a missing account, an unknown account, an unknown or ambiguous item, and a mix of one item and a bulk move', async () => {
  const subs = subsFor();
  const pin = args => pinAccount(args, subs, GROUPS, ACCOUNTS);
  await refused(() => pinAccount({ group: 'cg-a', account: 'work' }, subs, GROUPS, [ACCOUNTS[0]]), 'There is only one account, so there is nothing to switch to or pin to.');
  await refused(() => pin({ account: 'work' }), /^Give exactly one of session_id, group, project and routine, with account\./);
  await refused(() => pin({ group: 'cg-a', project: 'side', account: 'work' }), /^Give exactly one of /);
  await refused(() => pin({ group: 'cg-a' }), 'Give account, by its name or id, or null to clear the pin.');
  await refused(() => pin({ group: 'cg-a', account: 'nobody' }), /^There is no account called "nobody"\./);
  await refused(() => pin({ group: 'nowhere', account: 'work' }), /no group called/);
  await refused(() => pin({ group: 'backlog', account: 'work' }), /ambiguous|more than one|share/i);
  await refused(() => pin({ project: 'nowhere', account: 'work' }), /no project called/);
  await refused(() => pin({ routine: 'nowhere', account: 'work' }), /no routine called/);
  await refused(() => pin({ group: 5, account: 'work' }), /^Give the group as group, by its name or its id\./);
  await refused(() => pin({ group: 'cg-a', account: 'work', from: 'main', to: 'work' }), /^Give either from and to, or one item with account, not both\./);
  assert.deepEqual(subs.calls, [], 'nothing was written');
});

test('a bulk move reports the counts per kind and says an overflow on the new account is cleared, and a bulk clear says the overflow goes too', async () => {
  const subs = subsFor();
  const move = await pinAccount({ from: 'main', to: 'work' }, subs, GROUPS, ACCOUNTS);
  assert.equal(move, 'Moved every pin on "Main" to "Work": 2 sessions, 1 group, 0 projects and 1 routine. An overflow account of "Work" was cleared, since a pin cannot overflow onto itself. A turn that is running keeps its account.');
  const clear = await pinAccount({ from: 'acc-2', to: null }, subs, GROUPS, ACCOUNTS);
  assert.equal(clear, 'Cleared every pin on "Work": 2 sessions, 1 group, 0 projects and 1 routine. Their overflow accounts were cleared too. A turn that is running keeps its account.');
  assert.deepEqual(subs.calls, [['move', 'main', 'acc-2'], ['move', 'acc-2', null]]);
});

test('a bulk move refuses a missing from or to, the same account, an unknown account and an empty one, and says how far it got when a write fails part way', async () => {
  const subs = subsFor();
  const pin = args => pinAccount(args, subs, GROUPS, ACCOUNTS);
  await refused(() => pin({ from: 'main' }), 'Give from, and to as an account or null to clear every pin on from.');
  await refused(() => pin({ to: 'work' }), 'Give from, and to as an account or null to clear every pin on from.');
  await refused(() => pin({ from: 'main', to: 'MAIN' }), 'Pins on "Main" are already on "Main". Nothing changed.');
  await refused(() => pin({ from: 'nobody', to: 'work' }), /^There is no account called "nobody"\./);
  await refused(() => pin({ from: 'main', to: 'nobody' }), /^There is no account called "nobody"\./);
  assert.equal(await pinAccount({ from: 'main', to: 'work' }, subsFor({ pins: { sessions: 0, groups: 0, projects: 0, routines: 0 } }), GROUPS, ACCOUNTS), 'Nothing is pinned to "Main". Nothing changed.');
  await refused(() => pinAccount({ from: 'main', to: 'work' }, subsFor({ fail: status(409, 'Work is signed out. Sign it in first.') }), GROUPS, ACCOUNTS), 'Work is signed out. Sign it in first. Nothing changed.');
  const half = subsFor({ fail: status(400, 'That routine has no folder.', { moved: { sessions: 2, groups: 1, projects: 0, routines: 0 } }) });
  await refused(() => pinAccount({ from: 'main', to: 'work' }, half, GROUPS, ACCOUNTS), 'That routine has no folder. Stopped part way: 2 sessions, 1 group, 0 projects and 0 routines had already moved.');
  assert.deepEqual(subs.calls, []);
});

test('the card names the account and the item, never an email, and never throws on odd input', () => {
  const card = (tool, input) => accountSummary(tool, input, subsFor(), GROUPS, ACCOUNTS);
  assert.equal(card('use_account', { account: 'work' }), 'switch the active account to "Work"');
  assert.equal(card('use_account', { account: 'Nobody' }), 'switch the active account to "Nobody"');
  assert.equal(card('pin_account', { session_id: 'top', account: 'work' }), 'pin the session "Fix the menus" [top] to "Work"');
  assert.equal(card('pin_account', { group: 'needs review', account: 'acc-2' }), 'pin the group "Needs Review" [cg-a] to "Work"');
  assert.equal(card('pin_account', { project: 'side', account: null }), 'clear the pin on the project "Side" [cp-w]');
  assert.equal(card('pin_account', { routine: 'nowhere', account: 'work' }), 'pin the routine "nowhere" to "Work"');
  assert.equal(card('pin_account', { from: 'main', to: 'work' }), 'move every pin on "Main" to "Work" (2 sessions, 1 group, 0 projects and 1 routine)');
  assert.equal(card('pin_account', { from: 'main', to: null }), 'clear every pin on "Main" (2 sessions, 1 group, 0 projects and 1 routine)');
  assert.equal(card('pin_account', {}), 'change a pin');
  assert.equal(card('pin_account', undefined), 'change a pin');
  assert.equal(card('use_account', undefined), 'switch the active account to an account');
  assert.equal(accountSummary('pin_account', { from: 'main', to: 'work' }, { pinsOn() { throw new Error('boom'); } }, GROUPS, ACCOUNTS), 'change a pin');
});

test('the two tools are listed only to a chat with callbacks and more than one account, every description stays short and plain, and both ask every time', () => {
  const rpc = ctx => handleMcp({ jsonrpc: '2.0', id: 7, method: 'tools/list', params: {} }, ctx).result.tools;
  const subs = subsFor();
  const own = list => list.filter(t => ['use_account', 'pin_account'].includes(t.name));
  assert.deepEqual(own(rpc({ subs, accounts: () => ACCOUNTS })).map(t => t.name), ['use_account', 'pin_account']);
  assert.deepEqual(own(rpc({ subs, accounts: () => [ACCOUNTS[0]] })), [], 'one account, nothing to choose between');
  assert.deepEqual(own(rpc({ subs })), []);
  assert.deepEqual(own(rpc({ accounts: () => ACCOUNTS })), [], 'no callbacks, no tools');
  for (const tool of own(rpc({ subs, accounts: () => ACCOUNTS }))) {
    assert.ok(tool.description.length < 520, `${tool.name} is sent with every request, so its description stays short`);
    assert.doesNotMatch(tool.description, /[\u2013\u2014]|Capcom|@/);
    assert.match(tool.description, /owner approves every call/);
  }
  assert.deepEqual(ACCOUNT_WRITE_NAMES, ['mcp__capcom__use_account', 'mcp__capcom__pin_account']);
});

test('a tool call answers through the callbacks, and with one account listed it refuses in plain words', () => {
  const call = (name, args, accounts) => handleMcp({ jsonrpc: '2.0', id: 7, method: 'tools/call', params: { name, arguments: args } }, { subs: subsFor(), groups: () => GROUPS, accounts: () => accounts });
  return Promise.all([call('use_account', { account: 'work' }, ACCOUNTS), call('pin_account', { group: 'cg-a', account: 'work' }, ACCOUNTS), call('use_account', { account: 'main' }, [ACCOUNTS[0]])]).then(([use, pin, lone]) => {
    assert.match(use.result.content[0].text, /^Switched the active account to "Work"\./);
    assert.match(pin.result.content[0].text, /^Pinned the group /);
    assert.deepEqual([lone.result.isError, lone.result.content[0].text], [true, 'There is only one account, so there is nothing to switch to or pin to.']);
  });
});
