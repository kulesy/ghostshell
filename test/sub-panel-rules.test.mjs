// Run with `npm test`. What the Sub sessions tab, the header button that opens it and a folded family's row decide with no page: when a chat has the tab,
// the lines and parts in it, the words on the button and for what a session waits on, and which sessions the page has to ask the server about.
import test from 'node:test';
import assert from 'node:assert/strict';
import { RECENT_MS } from '../public/ui/group-rules.js';
import {
  batchesOf, drawnRows, familyNote, KEPT, linesOf, MAX_IDS, nextStep, partOf, partsOf, pendingLine, pillOf, splitWaiting, staleIds, stampOf, subsButtonName, subsOffered, subsStatus,
  subStatusOn, summaryLine, trim, withPulls,
} from '../public/ui/sub-panel-rules.js';

const NOW = Date.parse('2026-10-23T06:00:00.000Z');
const MINUTE = 60_000;
const row = (id, parent, state, ago, extra) => ({ id, parent, state, dot: null, archived: false, lastActivityAt: NOW - ago, ...extra });
const ids = list => list.map(r => r.id);
const shape = nodes => nodes.map(n => (n.subs.length ? [n.row.id, shape(n.subs)] : n.row.id));
const WORK = 'chat-of-work';

// Under `top`: kid (waiting) with grand (working) below, and quiet (idle). `loner` has nothing below. Work is a group of two sessions, one with a child, and its chat.
const index = (features = { subStatus: true }) => ({
  features,
  pinned: [],
  groups: [{
    id: 'cg-work', name: 'Work', session: { id: WORK }, archived: 3,
    sessions: [
      row('w1', null, 'idle', 5 * MINUTE, { group: 'cg-work', children: [row('w1a', 'w1', 'waiting', MINUTE, { dot: 'awaiting' })] }),
      row('w2', null, 'working', 2 * MINUTE, { group: 'cg-work', dot: 'running' }),
    ],
  }],
  routines: [],
  started: [],
  ungrouped: [
    row('top', null, 'idle', 5 * MINUTE, {
      children: [
        row('kid', 'top', 'waiting', 4 * MINUTE, { dot: 'awaiting' }),
        row('grand', 'kid', 'working', MINUTE, { dot: 'running' }),
        row('quiet', 'top', 'idle', 3 * RECENT_MS),
      ],
    }),
    row('loner', null, 'idle', 9 * MINUTE),
  ],
  other: [],
});

test('only a server that says it can summarise sessions has the tab', () => {
  assert.equal(subStatusOn(index()), true);
  assert.equal(subStatusOn(index({ groupSessions: true })), false);
  assert.equal(subStatusOn(index({})), false);
  assert.equal(subStatusOn({ ...index(), features: undefined }), false);
  assert.equal(subStatusOn(null), false);
});

test('a chat has the tab when a session shows under it, a group\'s chat always has it, and an older server\'s chats never do', () => {
  assert.equal(subsOffered(index(), 'top'), true);
  assert.equal(subsOffered(index(), 'kid'), true, 'a session with one below it');
  assert.equal(subsOffered(index(), 'quiet'), false);
  assert.equal(subsOffered(index(), 'loner'), false);
  assert.equal(subsOffered(index(), WORK), true);
  assert.equal(subsOffered(index({ groupSessions: true }), 'top'), false);
  assert.equal(subsOffered(index({ groupSessions: true }), WORK), false);
  assert.equal(subsOffered(index(), null), false);
  assert.equal(subsOffered(index(), 'nobody'), false);
  assert.equal(subsOffered(null, 'top'), false);
  const archivedBelow = index();
  archivedBelow.ungrouped[1].children = [row('gone', 'loner', 'idle', MINUTE, { archived: true })];
  assert.equal(subsOffered(archivedBelow, 'loner'), true, 'an archived row the list still shows counts as one below');
});

test('an ordinary chat lists the sessions nested under it with the ones that wait on you first, and a group\'s chat lists its sessions with their families', () => {
  assert.deepEqual(shape(linesOf(index(), 'top', NOW)), [['kid', ['grand']], 'quiet']);
  assert.deepEqual(shape(linesOf(index(), 'kid', NOW)), ['grand']);
  assert.deepEqual(linesOf(index(), 'loner', NOW), []);
  assert.deepEqual(shape(linesOf(index(), WORK, NOW)), [['w1', ['w1a']], 'w2'], 'w1 has a session waiting under it, so it comes before the one that is working');
});

test('lines fall in the part of the tab that the most urgent session in them belongs to', () => {
  const lines = linesOf(index(), 'top', NOW);
  assert.deepEqual(lines.map(n => partOf(n, NOW)), ['needs', 'idle']);
  const parts = partsOf(lines, NOW);
  assert.deepEqual(Object.fromEntries(Object.entries(parts).map(([key, nodes]) => [key, ids(nodes.map(n => n.row))])), { needs: ['kid'], working: [], recent: [], idle: ['quiet'], elsewhere: [] });
  const group = partsOf(linesOf(index(), WORK, NOW), NOW);
  assert.deepEqual([group.needs, group.working].map(nodes => ids(nodes.map(n => n.row))), [['w1'], ['w2']], 'a family is judged by its most urgent session');
});

test('the button counts every session below the chat, or all of a group\'s, and says how many wait on you', () => {
  assert.deepEqual(subsStatus(index(), 'top', NOW), { total: 3, needs: 1 });
  assert.deepEqual(subsStatus(index(), 'kid', NOW), { total: 1, needs: 0 });
  assert.deepEqual(subsStatus(index(), WORK, NOW), { total: 3, needs: 1 });
  assert.deepEqual(subsStatus(index(), 'loner', NOW), { total: 0, needs: 0 });
  assert.deepEqual(subsStatus(null, 'top', NOW), { total: 0, needs: 0 });
  assert.equal(subsButtonName({ total: 3, needs: 1 }), 'Sub sessions: 3, 1 waiting on you');
  assert.equal(subsButtonName({ total: 1, needs: 0 }), 'Sub sessions: 1');
  assert.equal(subsButtonName({ total: 4, needs: 4 }), 'Sub sessions: 4, 4 waiting on you');
});

test('the line at the top of the tab is the roll-up, and a group\'s counts its live sessions at every depth as sessions', () => {
  assert.equal(summaryLine(index(), 'top', NOW), '3 sub sessions, 1 waiting on you, 1 working');
  assert.equal(summaryLine(index(), 'loner', NOW), '');
  assert.equal(summaryLine(index(), WORK, NOW), '3 sessions, 1 waiting on you, 1 working');
  const family = index();
  family.groups[0].sessions = [row('h', null, 'idle', MINUTE, {
    group: 'cg-work',
    children: [row('h1', 'h', 'waiting', MINUTE, { dot: 'awaiting' }), row('h2', 'h', 'working', MINUTE, { dot: 'running' }), row('h3', 'h2', 'idle', 3 * RECENT_MS), row('h4', 'h3', 'idle', 3 * RECENT_MS), row('gone', 'h', 'idle', MINUTE, { archived: true })],
  })];
  assert.equal(summaryLine(family, WORK, NOW), '5 sessions, 1 waiting on you, 1 working', 'one family, counted at every depth, the archived left out');
  assert.deepEqual(subsStatus(family, WORK, NOW), { total: 5, needs: 1 }, 'the button counts what the line does');
  family.groups[0].sessions = [row('only', null, 'idle', MINUTE, { group: 'cg-work' })];
  assert.equal(summaryLine(family, WORK, NOW), '1 session');
  family.groups[0].sessions = [];
  assert.equal(summaryLine(family, WORK, NOW), '', 'a group with nothing in it says nothing, and the tab says so itself');
});

test('a session whose mark is awaiting needs you as one that waits does, in its line, its part, the roll-ups, the button and a folded family', () => {
  const asked = index();
  asked.ungrouped[0].children = [row('ask', 'top', 'idle', MINUTE, { dot: 'awaiting' }), row('calm', 'top', 'idle', 2 * MINUTE)];
  const lines = linesOf(asked, 'top', NOW);
  assert.deepEqual(lines.map(n => [n.row.id, partOf(n, NOW)]), [['ask', 'needs'], ['calm', 'recent']]);
  assert.deepEqual(Object.values(partsOf(lines, NOW)).map(nodes => ids(nodes.map(n => n.row))), [['ask'], [], ['calm'], [], []]);
  assert.equal(summaryLine(asked, 'top', NOW), '2 sub sessions, 1 waiting on you');
  assert.deepEqual(subsStatus(asked, 'top', NOW), { total: 2, needs: 1 });
  assert.equal(subsButtonName(subsStatus(asked, 'top', NOW)), 'Sub sessions: 2, 1 waiting on you');
  assert.deepEqual(familyNote(asked.ungrouped[0], NOW), { dot: 'awaiting', label: '2 nested sessions, 1 waiting on you' });
  const group = index();
  group.groups[0].sessions[1] = row('w2', null, 'idle', 2 * MINUTE, { group: 'cg-work', dot: 'awaiting' });
  assert.equal(summaryLine(group, WORK, NOW), '3 sessions, 2 waiting on you');
  assert.deepEqual(subsStatus(group, WORK, NOW), { total: 3, needs: 2 });
  assert.deepEqual(partsOf(linesOf(group, WORK, NOW), NOW).needs.map(n => n.row.id), ['w2', 'w1'], 'both lines are in Needs you, the newest first');
});

test('what a session waits on names the tool and what it would do, or says it is a question, and counts the rest', () => {
  assert.equal(pendingLine([{ tool: 'Bash', summary: 'npm test' }]), 'Waiting for you to approve Bash: npm test');
  assert.equal(pendingLine([{ tool: 'Bash', summary: 'npm test' }, { tool: 'Edit', summary: 'a.js' }]), 'Waiting for you to approve Bash: npm test (and 1 more)');
  assert.equal(pendingLine([{ tool: 'Bash', summary: '' }]), 'Waiting for you to approve Bash');
  assert.equal(pendingLine([{ tool: 'AskUserQuestion', summary: 'Which one?' }]), 'Waiting for your answer');
  assert.equal(pendingLine([{ tool: 'AskUserQuestion', summary: 'Which one?' }, { tool: 'Bash', summary: 'ls' }, { tool: 'Bash', summary: 'pwd' }]), 'Waiting for your answer (and 2 more)');
  assert.equal(pendingLine([{ tool: '', summary: '' }]), 'Waiting for you to approve a request');
  assert.equal(pendingLine([]), '');
  assert.equal(pendingLine(undefined), '');
  assert.equal(pendingLine('Bash'), '');
});

const open = { url: 'https://github.com/o/r/pull/1', state: 'open', mine: true, asked: false, requested: 0, review: 'none', checks: 'none', conflicts: false, clean: false, threads: 0 };
const heard = (extra = {}) => ({ line: 'It ran.', ask: '', at: NOW, pending: [], ...extra });
const step = (state, extra, summary, pull = null) => nextStep(row('s', null, state, MINUTE, extra), summary, pull);

test('a session that waits on an approval has the step of approving it, with the rest counted, and a question the step of answering it', () => {
  const bash = { tool: 'Bash', summary: 'npm test' };
  assert.deepEqual(step('waiting', {}, heard({ pending: [bash] })), { text: 'Approve Bash: npm test', tone: 'needs', from: 'pending' });
  assert.equal(step('waiting', {}, heard({ pending: [bash, { tool: 'Edit', summary: 'a.js' }, bash] })).text, 'Approve Bash: npm test (and 2 more)');
  assert.equal(step('waiting', {}, heard({ pending: [{ tool: 'Bash', summary: '' }] })).text, 'Approve Bash');
  assert.equal(step('waiting', {}, heard({ pending: [{ tool: '', summary: '' }] })).text, 'Approve a request');
  assert.equal(step('waiting', {}, heard({ pending: [{ tool: 'AskUserQuestion', summary: 'Which one?' }] })).text, 'Answer its question: Which one?');
  assert.equal(step('waiting', {}, heard({ pending: [{ tool: 'AskUserQuestion', summary: '' }, bash] })).text, 'Answer its question (and 1 more)');
  assert.equal(step('waiting', {}, heard({ pending: [{ tool: 'AskUserQuestion', summary: 'Which one?' }] })).from, 'pending');
});

test('a session that waits with nothing pending has the step of opening it, even when it has a question or an error to its name', () => {
  assert.deepEqual(step('waiting', {}, heard()), { text: "Open it, it's waiting on you", tone: 'needs', from: 'pending' });
  assert.equal(step('waiting', { dot: 'error' }, heard({ ask: 'Shall I?' })).from, 'pending');
  assert.equal(step('waiting', {}, heard({ pending: 'Bash' })).text, "Open it, it's waiting on you");
});

test('a session that stopped on an error has the step of looking at it, before a pull request or a question', () => {
  assert.deepEqual(step('idle', { dot: 'error' }, heard({ ask: 'Shall I?' }), { ...open, asked: true }), { text: 'Look at the error it stopped on', tone: 'error', from: 'error' });
});

test('a pull request that asks something of the owner is the step in its own words, and one that asks nothing is not', () => {
  assert.deepEqual(step('idle', {}, heard({ ask: 'Shall I?' }), { ...open, asked: true }), { text: 'Review the pull request', tone: 'needs', from: 'pull' });
  assert.equal(step('idle', {}, heard(), { ...open, review: 'approved', clean: true }).text, 'Merge the pull request');
  assert.equal(step('working', {}, heard(), { ...open, asked: true }).from, 'pull', 'a review asked of the owner is theirs even while the session works');
  assert.equal(step('idle', {}, heard(), { ...open, mine: false }).from, 'done');
  assert.equal(step('idle', {}, heard(), { ...open, state: 'merged' }).from, 'done');
});

test('a working or active session has the step of nothing yet, and the first sentence waits for an older server', () => {
  for (const state of ['working', 'active']) assert.deepEqual(step(state, {}, heard({ ask: 'Shall I?' })), { text: "Nothing yet, it's working", tone: 'working', from: 'working' }, state);
  assert.equal(step('working', {}, heard({ ask: undefined })).from, 'working');
});

test('a server that sends no ask gets the first sentence of the reply, with no tone, and nothing when there is none', () => {
  assert.deepEqual(step('idle', {}, { line: 'The tests pass.', at: NOW, pending: [] }), { text: 'The tests pass.', tone: null, from: 'said' });
  assert.equal(step('idle', {}, { line: '', at: null, pending: [] }), null);
  assert.equal(step('idle', {}, { line: 'x', ask: undefined, pending: [] }, { ...open, mine: false }).from, 'said');
});

test('an idle session whose reply ends on a question has the step of answering it, and on an offer the step of replying to it', () => {
  assert.deepEqual(step('idle', {}, heard({ ask: 'Which branch?' })), { text: 'Answer its question: Which branch?', tone: 'ready', from: 'ask' });
  assert.deepEqual(step('idle', {}, heard({ ask: 'Let me know if you want more.' })), { text: 'Reply to its offer: Let me know if you want more.', tone: 'ready', from: 'ask' });
  assert.equal(step('idle', { dot: 'awaiting' }, heard({ ask: 'Shall I go?' })).text, 'Answer its question: Shall I go?');
});

test('a session Desktop marks as awaiting takes the waiting tone, with its question when it asked one and the step of opening it when not', () => {
  assert.deepEqual(step('idle', { dot: 'awaiting' }, heard({ ask: 'Shall I go?' })), { text: 'Answer its question: Shall I go?', tone: 'needs', from: 'ask' });
  assert.deepEqual(step('idle', { dot: 'awaiting' }, heard()), { text: "Open it, it's waiting on you", tone: 'needs', from: 'pending' });
  assert.equal(step('idle', { dot: 'awaiting' }, heard(), { ...open, asked: true }).from, 'pull', 'a pull request that marks it awaiting says why');
});

test('an idle session with nothing asked has nothing for now with a pull request open and that it is done without one', () => {
  assert.deepEqual(step('idle', {}, heard(), { ...open, mine: false }), { text: 'Nothing for now', tone: 'quiet', from: 'done' });
  assert.equal(step('idle', {}, heard({ line: '' }), { ...open, state: 'draft', mine: false }).text, 'Nothing for now');
  assert.deepEqual(step('idle', {}, heard()), { text: "Nothing, it's done", tone: 'quiet', from: 'done' });
  assert.equal(step('idle', {}, heard(), { ...open, state: 'merged' }).text, "Nothing, it's done");
  assert.equal(step('idle', {}, heard(), { ...open, state: 'closed' }).text, "Nothing, it's done");
});

test('a session the page has heard nothing of has no step yet', () => {
  assert.equal(step('waiting', {}, undefined), null);
  assert.equal(step('idle', { dot: 'error' }, undefined, { ...open, asked: true }), null);
  assert.equal(step('working', {}, undefined), null);
});

test('a summary is read again for a session that has moved or changed state, and only for the sessions drawn', () => {
  const a = row('a', null, 'idle', MINUTE);
  const b = row('b', null, 'waiting', 2 * MINUTE);
  const kept = new Map([['a', { stamp: stampOf(a) }], ['b', { stamp: stampOf(b) }]]);
  assert.deepEqual(staleIds([a, b], kept), []);
  assert.deepEqual(staleIds([a, b], new Map()), ['a', 'b']);
  assert.deepEqual(staleIds([{ ...a, lastActivityAt: a.lastActivityAt + 1 }, b], kept), ['a'], 'it moved');
  assert.deepEqual(staleIds([a, { ...b, state: 'idle' }], kept), ['b'], 'it was answered, so it waits on nothing now');
  assert.deepEqual(staleIds([a, a, b], new Map([['b', { stamp: stampOf(b) }]])), ['a'], 'each once');
  assert.deepEqual(staleIds([], kept), []);
  assert.notEqual(stampOf(a), stampOf({ ...a, state: 'working' }));
});

test('the sessions drawn are the top lines and the lines inside each that is open, at every depth', () => {
  const lines = linesOf(index(), 'top', NOW);
  assert.deepEqual(ids(drawnRows(lines, {})), ['kid', 'quiet']);
  assert.deepEqual(ids(drawnRows(lines, { kid: true })), ['kid', 'grand', 'quiet']);
  assert.deepEqual(ids(drawnRows(lines, { grand: true })), ['kid', 'quiet'], 'a line inside one that is shut is not drawn');
  assert.deepEqual(ids(drawnRows(lines, { kid: true, grand: true, quiet: true })), ['kid', 'grand', 'quiet']);
});

test('ids go to the server in batches that it will answer', () => {
  const some = n => Array.from({ length: n }, (_, i) => `s${i}`);
  assert.equal(MAX_IDS, 60);
  assert.deepEqual(batchesOf([]), []);
  assert.deepEqual(batchesOf(some(60)).map(b => b.length), [60]);
  assert.deepEqual(batchesOf(some(61)).map(b => b.length), [60, 1]);
  assert.deepEqual(batchesOf(some(150)).map(b => b.length), [60, 60, 30]);
  assert.deepEqual(batchesOf(some(5), 2), [['s0', 's1'], ['s2', 's3'], ['s4']]);
});

test('the words waiting on you are cut out of a roll-up so the page can colour them', () => {
  assert.deepEqual(splitWaiting('3 sub sessions, 1 waiting on you, 2 working'), ['3 sub sessions, 1 ', 'waiting on you', ', 2 working']);
  assert.deepEqual(splitWaiting('2 sub sessions'), ['2 sub sessions', '', '']);
  assert.deepEqual(splitWaiting(''), ['', '', '']);
});

test('a folded family takes the mark of the most urgent session under it, with words for its arrow, only when that outranks its own', () => {
  const top = index().ungrouped[0];
  assert.deepEqual(familyNote(top, NOW), { dot: 'awaiting', label: '3 nested sessions, 1 waiting on you' });
  const running = { ...top, children: [row('busy', 'top', 'working', MINUTE, { dot: 'running' }), row('quiet', 'top', 'idle', 3 * RECENT_MS)] };
  assert.deepEqual(familyNote(running, NOW), { dot: 'running', label: '2 nested sessions, 1 working' });
  assert.equal(familyNote({ ...top, dot: 'awaiting' }, NOW), null, 'the head already shows the most urgent mark');
  assert.equal(familyNote({ ...top, dot: 'error', children: [row('x', 'top', 'working', MINUTE, { dot: 'running' })] }, NOW), null, 'a failure outranks a run');
  assert.equal(familyNote({ ...top, children: [row('x', 'top', 'idle', MINUTE)] }, NOW), null);
  assert.equal(familyNote(index().ungrouped[1], NOW), null, 'nothing nested');
  const unread = { ...top, children: [row('x', 'top', 'idle', MINUTE, { dot: 'ready' })] };
  assert.deepEqual(familyNote(unread, NOW), { dot: 'ready', label: '1 nested session, some unread' });
  const asks = { ...top, children: [row('x', 'top', 'idle', MINUTE, { dot: 'awaiting' })] };
  assert.deepEqual(familyNote(asks, NOW), { dot: 'awaiting', label: '1 nested session, 1 waiting on you' });
});

test('the summaries kept past the limit are the oldest not drawn, and a drawn one is never dropped', () => {
  const kept = new Map(['a', 'b', 'c', 'd', 'e'].map(id => [id, { stamp: id }]));
  trim(kept, new Set(['a', 'b']), 3);
  assert.deepEqual([...kept.keys()], ['a', 'b', 'e'], 'c and d were the oldest that were not drawn');
  trim(kept, new Set(['a', 'b', 'e']), 1);
  assert.deepEqual([...kept.keys()], ['a', 'b', 'e'], 'all drawn, so all kept past the limit');
  trim(kept, new Set(), 1);
  assert.deepEqual([...kept.keys()], ['e'], 'nothing drawn, so down to the limit');
  trim(kept, new Set(), 5);
  assert.equal(kept.size, 1);
  assert.equal(KEPT, 300);
});

// The loop the tab runs: ask for what is stale, keep the answers, and look again when a request answers.
function settle(rows, kept, batch = MAX_IDS) {
  const drawn = new Set(rows.map(r => r.id));
  let requests = 0;
  for (; requests < 50; requests++) {
    const ids = staleIds(rows, kept);
    if (!ids.length) return requests;
    for (const ask of batchesOf(ids, batch)) {
      for (const id of ask) {
        kept.delete(id);
        kept.set(id, { stamp: stampOf(rows.find(r => r.id === id)) });
        trim(kept, drawn);
      }
    }
  }
  return -1;
}

test('more than 300 lines drawn are all asked for once and the asking stops, where evicting a drawn one would never stop', () => {
  const rows = Array.from({ length: 320 }, (_, n) => row(`s${n}`, 'top', 'idle', n * MINUTE));
  const kept = new Map();
  assert.equal(settle(rows, kept), 1, 'one round of batches, and nothing stale after it');
  assert.equal(kept.size, 320, 'the lines on screen stay past the limit');
  assert.deepEqual(staleIds(rows, kept), []);
  const others = Array.from({ length: 40 }, (_, n) => row(`o${n}`, 'top', 'idle', n * MINUTE));
  for (const r of others) kept.set(r.id, { stamp: stampOf(r) });
  trim(kept, new Set(rows.map(r => r.id)));
  assert.equal(kept.size, 320, 'what is not on screen goes first');
  assert.deepEqual(staleIds(rows, kept), []);
  const wide = Array.from({ length: 700 }, (_, n) => row(`w${n}`, 'top', 'working', n * MINUTE));
  assert.equal(settle(wide, new Map()), 1);
});

test('a card\'s pill says waiting for a waiting or awaiting session, then failed, working, unread, and idle for the rest', () => {
  assert.deepEqual(pillOf({ state: 'waiting', dot: null }), { label: 'Waiting on you', tone: 'needs' });
  assert.deepEqual(pillOf({ state: 'idle', dot: 'awaiting' }), { label: 'Waiting on you', tone: 'needs' });
  assert.deepEqual(pillOf({ state: 'idle', dot: 'error' }), { label: 'Failed', tone: 'error' });
  assert.deepEqual(pillOf({ state: 'working', dot: 'running' }), { label: 'Working', tone: 'working' });
  assert.deepEqual(pillOf({ state: 'idle', dot: 'ready' }), { label: 'Unread', tone: 'ready' });
  assert.deepEqual(pillOf({ state: 'idle', dot: null }), { label: 'Idle', tone: 'idle' });
});

// A section's chat rolls up the sessions the sidebar lists in it as a group's rolls up its own, so the same sessions give the same line, button and lines.
test('the Sub sessions tab of a built-in section says what a group\'s says for the same sessions, in the line, the button and the lines', () => {
  const sessions = [
    row('h', null, 'idle', MINUTE, { children: [row('h1', 'h', 'waiting', MINUTE, { dot: 'awaiting' }), row('h2', 'h', 'working', MINUTE, { dot: 'running' }), row('h3', 'h2', 'idle', 3 * RECENT_MS), row('gone', 'h', 'idle', MINUTE, { archived: true })] }),
    row('z', null, 'working', 2 * MINUTE, { dot: 'running' }),
  ];
  const shaped = (id, chat, extra) => ({ ...index(), groups: [{ id: 'cg-work', name: 'Work', session: { id: WORK }, archived: 0, sessions: id === 'cg-work' ? sessions : [] }], ungrouped: [], pinned: [], ...extra, sections: undefined, ...(id !== 'cg-work' && { sections: [{ id, session: { id: chat }, archived: 0 }] }) });
  const group = shaped('cg-work', WORK);
  const section = { ...shaped('pinned', 'chat-pinned'), pinned: sessions, features: { subStatus: true, sectionSessions: true } };
  assert.equal(summaryLine(section, 'chat-pinned', NOW), summaryLine(group, WORK, NOW));
  assert.equal(summaryLine(section, 'chat-pinned', NOW), '5 sessions, 1 waiting on you, 2 working');
  assert.deepEqual(subsStatus(section, 'chat-pinned', NOW), subsStatus(group, WORK, NOW));
  assert.deepEqual(subsStatus(section, 'chat-pinned', NOW), { total: 5, needs: 1 });
  assert.deepEqual(shape(linesOf(section, 'chat-pinned', NOW)), shape(linesOf(group, WORK, NOW)));
  assert.equal(subsOffered(section, 'chat-pinned'), subsOffered(group, WORK), 'a section\'s chat has the tab as a group\'s does');
  const empty = { ...section, pinned: [] };
  assert.equal(summaryLine(empty, 'chat-pinned', NOW), '', 'a section with nothing in it says nothing, and the tab says so itself');
  assert.equal(subsOffered(empty, 'chat-pinned'), true);
});


test('a session whose pull request waits on the owner has its mark set to awaiting, unless it is archived, and any other row comes back as it was', () => {
  const idle = row('a', null, 'idle', MINUTE);
  assert.deepEqual(withPulls(idle, new Set(['a'])), { ...idle, dot: 'awaiting' });
  assert.equal(idle.dot, null, 'the row given is not changed');
  assert.equal(withPulls(idle, new Set(['b'])), idle);
  assert.equal(withPulls(idle, new Set()), idle);
  assert.equal(withPulls(idle, undefined), idle);
  const stowed = row('a', null, 'idle', MINUTE, { archived: true });
  assert.equal(withPulls(stowed, new Set(['a'])), stowed);
  const running = row('a', null, 'working', MINUTE, { dot: 'running' });
  assert.equal(withPulls(running, new Set(['a'])).dot, 'awaiting');
});

test('sessions whose pull requests wait on the owner are lines, parts, counts and a pill that say they wait on the owner, in an ordinary chat', () => {
  const needs = new Set(['quiet']);
  const lines = linesOf(index(), 'top', NOW, needs);
  assert.deepEqual(lines.map(n => [n.row.id, n.row.dot, partOf(n, NOW)]), [['kid', 'awaiting', 'needs'], ['quiet', 'awaiting', 'needs']]);
  assert.equal(pillOf(lines[1].row).label, 'Waiting on you');
  assert.deepEqual(subsStatus(index(), 'top', NOW, needs), { total: 3, needs: 2 });
  assert.equal(subsButtonName(subsStatus(index(), 'top', NOW, needs)), 'Sub sessions: 3, 2 waiting on you');
  assert.equal(summaryLine(index(), 'top', NOW, needs), '3 sub sessions, 2 waiting on you, 1 working');
  const deep = new Set(['grand']);
  assert.deepEqual(subsStatus(index(), 'top', NOW, deep), { total: 3, needs: 2 }, 'a session at any depth counts');
  assert.deepEqual(partsOf(linesOf(index(), 'top', NOW, deep), NOW).needs.map(n => n.row.id), ['kid']);
  assert.deepEqual(linesOf(index(), 'top', NOW, deep)[0].subs.map(n => n.row.dot), ['awaiting'], 'the row under a line is overlaid too');
  assert.deepEqual(subsStatus(index(), 'kid', NOW, new Set(['top'])), { total: 1, needs: 0 }, 'a session above the chat is not counted');
});

test('a session working on a pull request that waits on the owner still counts as waiting on the owner, and an archived one is not counted at all', () => {
  const ix = index();
  assert.deepEqual(subsStatus(ix, 'top', NOW, new Set(['grand'])), { total: 3, needs: 2 });
  ix.ungrouped[0].children.push(row('old', 'top', 'idle', MINUTE, { archived: true }));
  assert.deepEqual(subsStatus(ix, 'top', NOW, new Set(['old'])), { total: 3, needs: 1 });
  assert.equal(summaryLine(ix, 'top', NOW, new Set(['old'])), '3 sub sessions, 1 waiting on you, 1 working');
});

test('in a group\'s chat the sessions, their families and the roll-ups take the same overlay', () => {
  const needs = new Set(['w1', 'w1a']);
  const lines = linesOf(index(), WORK, NOW, needs);
  assert.deepEqual(lines.map(n => [n.row.id, n.row.dot, n.subs.map(sub => sub.row.dot)]), [['w1', 'awaiting', ['awaiting']], ['w2', 'running', []]]);
  assert.deepEqual(subsStatus(index(), WORK, NOW, needs), { total: 3, needs: 2 });
  assert.equal(summaryLine(index(), WORK, NOW, needs), '3 sessions, 2 waiting on you, 1 working');
  assert.deepEqual(subsStatus(index(), WORK, NOW, new Set(['w2'])), { total: 3, needs: 2 }, 'a working session of the group');
  assert.deepEqual(partsOf(linesOf(index(), WORK, NOW, new Set(['w2'])), NOW).needs.map(n => n.row.id), ['w2', 'w1']);
});

test('leaving out the set, or giving an empty one, changes nothing', () => {
  for (const id of ['top', 'kid', 'loner', WORK]) {
    for (const none of [undefined, new Set()]) {
      assert.deepEqual(subsStatus(index(), id, NOW, none), subsStatus(index(), id, NOW), id);
      assert.equal(summaryLine(index(), id, NOW, none), summaryLine(index(), id, NOW), id);
      assert.deepEqual(shape(linesOf(index(), id, NOW, none)), shape(linesOf(index(), id, NOW)), id);
    }
  }
  const ix = index();
  assert.equal(linesOf(ix, 'top', NOW, new Set())[0].row, ix.ungrouped[0].children[0], 'the rows are the index\'s own');
});

test('a session on another computer has a part of its own that names the computer, with no state and nothing to do next', () => {
  const far = row('far', 'top', 'idle', MINUTE, { remote: { computer: 'WORK-LAPTOP', url: 'https://claude.ai/code/session_1' } });
  assert.equal(partOf({ row: far, subs: [] }, NOW), 'elsewhere');
  assert.deepEqual(ids(partsOf([{ row: far, subs: [] }], NOW).elsewhere.map(n => n.row)), ['far']);
  assert.deepEqual(pillOf(far), { label: 'Runs on WORK-LAPTOP', tone: 'idle' });
  assert.equal(nextStep(far, { line: '', pending: [], ask: '' }, null), null);
  const ix = { ...index(), groups: [], ungrouped: [row('top', null, 'idle', MINUTE, { children: [far] })] };
  assert.equal(summaryLine(ix, 'top', NOW), '1 sub session, 1 on another computer');
  // A session here keeps its own part when the one under it is on a computer.
  assert.equal(partOf({ row: row('top', null, 'idle', MINUTE), subs: [{ row: far, subs: [] }] }, NOW), 'recent');
});
