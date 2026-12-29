// Run with `npm test`. What wakes a session when the Swift batch labels its pull request: what is read from the labels and the batch's comment, and the
// wake on the comment watch's poll with GitHub's answers recorded, a clock the test moves and a throwaway state folder. No gh is run and no network is used.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { aheadOf, isClear, makeLabelWake, resultOf } from '../lib/batch-labels.mjs';
import { makeUpdateStore } from '../lib/group-updates.mjs';
import { makeCommentWatch } from '../lib/pr-comments.mjs';
import { makePulls, newsOf } from '../lib/pulls.mjs';

const MINUTE = 60_000;
const START = Date.parse('2026-11-05T10:00:00Z');
const REPO = 'https://github.com/example-org/example-repo';
const PR = `${REPO}/pull/12`;
const OTHER = `${REPO}/pull/13`;
const CONFLICT = '❌ This PR conflicts with main or with #7, #8, which went in the batch ahead of it, in lib/a.mjs. Rebase it on main, after those merge, then add swift-ready again.';
const ALONE = '❌ This PR conflicts with main, in lib/a.mjs. Rebase it on main, after those merge, then add swift-ready again.';
const BROKE = `❌ The Swift batch run failed with only this PR in it: ${REPO}/actions/runs/1. Fix it, then add swift-ready again.`;

// The pull request and the ones ahead of it as GitHub has them. `stamp` moves with every change to the watched one.
function github(clock) {
  // `current` is the pull request the session names now, and `polled` what the last tick asked about.
  const world = { stamp: 1, state: 'OPEN', labels: [], comments: [], bodies: {}, states: {}, asked: [], current: PR, polled: [] };
  world.label = (...labels) => {
    world.events.push(...labels.filter(name => !world.labels.includes(name)).map(name => ({ createdAt: new Date(clock.at).toISOString(), label: { name } })));
    world.labels = labels;
    world.stamp++;
  };
  // The batch comments first, then relabels.
  world.result = (label, body = '✅ passed', n = world.comments.length + 1, author = { login: 'github-actions', __typename: 'Bot' }) => {
    world.comments.push({ id: `IC_${n}`, url: `${PR}#issuecomment-${n}`, createdAt: new Date(clock.at).toISOString(), author });
    world.bodies[`IC_${n}`] = body;
    world.label(label);
  };
  world.ahead = (state, ...labels) => { for (const n of [7, 8]) world.states[`${REPO}/pull/${n}`] = { state, labels }; };
  // Every label the pull request was given, as GitHub dates them.
  world.events = [];
  world.listed = () => [{ url: PR, labels: { nodes: world.labels.map(name => ({ name })) }, timelineItems: { nodes: world.events } }];
  world.close = state => { world.state = state; world.stamp++; };
  world.activity = async urls => { world.polled = urls; return new Map(urls.map(url => [url, `stamp-${world.stamp}`])); };
  world.activityItems = async url => newsOf(url === PR
    ? { state: world.state, labels: { nodes: world.labels.map(name => ({ name })) }, comments: { nodes: world.comments } }
    : { state: 'OPEN' });
  world.pullStates = async urls => { world.asked.push(urls); return new Map(urls.filter(u => world.states[u]).map(u => [u, world.states[u]])); };
  // `unread` stands for a gh call that failed.
  world.unread = 0;
  world.batchComment = async (url, id) => (world.unread-- > 0 ? undefined : world.bodies[id] ?? null);
  return world;
}

const row = (id, over = {}) => ({ id, cwd: `/work/${id}`, title: `Session ${id}`, archived: false, routine: null, lastActivityAt: START - MINUTE, ...over });

function setup(options = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'capcom-batch-labels-'));
  const clock = { at: START };
  const world = github(clock);
  const sent = [];
  const told = [];
  const rows = options.rows ?? [row('a')];
  const deliver = async (r, text) => { sent.push({ id: r.id, text }); return options.deliver ? options.deliver(r, text) : 'idle'; };
  // The real lookup, over transcripts in the throwaway folder and GitHub's list of the labelled pull requests.
  const pulls = makePulls({
    transcriptFor: id => ({ id, file: path.join(dir, `${id}.jsonl`) }),
    run: async () => JSON.stringify({ data: { repository: { pullRequests: { nodes: world.listed() } } } }),
    log: m => told.push(m),
    now: () => clock.at,
  });
  const make = () => makeCommentWatch({
    now: () => clock.at,
    enabled: () => true,
    rows: () => rows,
    urlsFor: id => [options.urls?.[id] ?? world.current],
    viewer: async () => 'octocat',
    activity: world.activity,
    activityItems: world.activityItems,
    deliver,
    noteArchived: () => {},
    store: makeUpdateStore(dir, 'pr-comments.json'),
    labels: makeLabelWake({ store: makeUpdateStore(dir, 'pr-labels.json'), deliver, pullStates: world.pullStates, batchComment: world.batchComment, labelledPulls: pulls.labelledPulls, labelledBy: pulls.labelledBy, log: m => told.push(m) }),
    log: m => told.push(m),
  });
  const watch = make();
  const tick = async (by = watch) => { clock.at += 3 * MINUTE; await by.tick(); };
  return { dir, world, clock, sent, told, rows, pulls, make, watch, tick };
}

// A tick before the batch has said anything, then its result.
async function labelled(w, ...result) {
  w.world.label('swift-ready');
  await w.tick();
  w.clock.at += MINUTE;
  w.world.result(...result);
  await w.tick();
}

test('the result of a pull request is its result label with the newest comment from the batch', () => {
  const bot = n => ({ id: `IC_${n}`, kind: 'comment', login: 'github-actions', bot: true, url: 'u', createdAt: 'then' });
  const items = [bot(1), bot(2), { ...bot(3), bot: false }, { ...bot(4), login: 'dependabot' }];
  assert.equal(resultOf({ items, labels: ['swift-ready', 'bug'] }), null);
  assert.deepEqual(resultOf({ items, labels: ['swift-failed'] }), { label: 'swift-failed', comment: { id: 'IC_2', url: 'u', createdAt: 'then' } });
  assert.deepEqual(resultOf({ items: [], labels: ['swift-passed'] }), { label: 'swift-passed', comment: null });
});

test('the pull requests ahead are read only from the start of the batch\'s conflict comment', () => {
  assert.deepEqual(aheadOf(CONFLICT), ['7', '8']);
  assert.deepEqual(aheadOf(ALONE), []);
  assert.equal(aheadOf(BROKE), null);
  assert.equal(aheadOf(`> ${CONFLICT}`), null);
  assert.equal(aheadOf(null), null);
});

test('a pull request ahead is clear once it is not open or has left the batch, and an unread one is not', () => {
  assert.equal(isClear({ state: 'MERGED', labels: ['swift-passed'] }), true);
  assert.equal(isClear({ state: 'CLOSED', labels: ['swift-ready'] }), true);
  assert.equal(isClear({ state: 'OPEN', labels: ['swift-failed'] }), true);
  assert.equal(isClear({ state: 'OPEN', labels: [] }), true);
  assert.equal(isClear({ state: 'OPEN', labels: ['swift-ready'] }), false);
  assert.equal(isClear({ state: 'OPEN', labels: ['swift-passed'] }), false);
  assert.equal(isClear(undefined), false);
});

test('swift-passed wakes the session once, linking the pull request and the batch comment, across ticks and a restart', async () => {
  const w = setup();
  await labelled(w, 'swift-passed');
  assert.equal(w.sent.length, 1);
  assert.equal(w.sent[0].id, 'a');
  assert.match(w.sent[0].text, /^<session-message from="ghostshell" from-name="GhostShell">\nThe Swift batch labelled https:\/\/github\.com\/example-org\/example-repo\/pull\/12 swift-passed: https:\/\/github\.com\/example-org\/example-repo\/pull\/12#issuecomment-1\nIf the pull request is yours, follow Shipping in CLAUDE\.md from swift-passed\./);
  await w.tick();
  w.world.stamp++;
  await w.tick();
  const restarted = w.make();
  w.world.stamp++;
  await w.tick(restarted);
  assert.equal(w.sent.length, 1);
  assert.deepEqual(w.told, []);
});

test('a pull request the batch merged says to carry on from Live, to a session that has since moved on, however late the label', async () => {
  let refuse = true;
  const w = setup({ deliver: () => (refuse ? 'elsewhere' : 'idle') });
  w.world.label('swift-ready');
  await w.tick();
  w.world.current = OTHER;
  // The batch has merged it and not yet labelled it.
  w.world.close('MERGED');
  await w.tick();
  w.world.result('swift-passed');
  await w.tick();
  refuse = false;
  await w.tick(w.make());
  await w.tick();
  assert.equal(w.sent.length, 2, 'refused once, then sent');
  assert.match(w.sent[1].text, /swift-passed: \S+#issuecomment-1\nIt has merged into main, [^]*carry on from Live in Shipping in CLAUDE\.md \(install, restart, Done comment\)\./);
  assert.doesNotMatch(w.sent[1].text, /from swift-passed/);
  assert.deepEqual(w.world.polled, [OTHER]);
});

test('a later batch comment with swift-failed wakes it again, with nothing about a conflict', async () => {
  const w = setup();
  await labelled(w, 'swift-passed');
  await labelled(w, 'swift-failed', BROKE);
  assert.equal(w.sent.length, 2);
  assert.match(w.sent[1].text, /swift-failed: \S+#issuecomment-2\nIf the pull request is yours, follow Shipping in CLAUDE\.md from swift-failed\./);
  assert.doesNotMatch(w.sent[1].text, /conflict|actions\/runs/);
});

test('a label that is not a batch result sends nothing', async () => {
  const w = setup();
  w.world.label('swift-ready', 'bug');
  await w.tick();
  assert.deepEqual(w.sent, []);
});

test('an archived session is sent nothing, and once unarchived it is sent the result once', async () => {
  const w = setup({ rows: [row('a', { archived: true })] });
  await labelled(w, 'swift-passed');
  assert.deepEqual(w.sent, []);
  w.rows[0] = row('a');
  await w.tick();
  await w.tick();
  assert.equal(w.sent.length, 1);
});

test('at first sight a result the session has been active since is recorded and not sent', async () => {
  const w = setup();
  w.world.result('swift-passed');
  w.rows[0] = row('a', { lastActivityAt: w.clock.at + MINUTE });
  await w.tick();
  w.world.stamp++;
  await w.tick();
  assert.deepEqual(w.sent, []);
});

test('a conflict behind pull requests still in the batch says to wait, then says once that they are clear', async () => {
  const w = setup();
  w.world.ahead('OPEN', 'swift-ready');
  await labelled(w, 'swift-failed', CONFLICT);
  assert.equal(w.sent.length, 1);
  assert.match(w.sent[0].text, /conflict with #7, #8, which went in the batch ahead of it\. GhostShell tells you once/);
  assert.equal(w.sent[0].text.includes('lib/a.mjs'), false);
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.deepEqual(w.world.asked.at(-1), [`${REPO}/pull/7`, `${REPO}/pull/8`]);
  w.world.ahead('MERGED');
  await w.tick(w.make());
  assert.equal(w.sent.length, 2);
  assert.match(w.sent[1].text, /ahead of \S+\/pull\/12 in the Swift batch \(#7, #8\) have all merged/);
  const calls = w.world.asked.length;
  await w.tick();
  await w.tick(w.make());
  assert.equal(w.sent.length, 2);
  assert.equal(w.world.asked.length, calls, 'nothing waits, so nothing is asked');
});

test('a conflict behind pull requests already clear says to rebase now, and nothing after', async () => {
  const w = setup();
  w.world.ahead('MERGED');
  await labelled(w, 'swift-failed', CONFLICT);
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.match(w.sent[0].text, /those have all merged, closed or left the batch, so you can rebase on main now\./);
});

test('a conflict with main alone names nothing to wait for', async () => {
  const w = setup();
  await labelled(w, 'swift-failed', ALONE);
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.doesNotMatch(w.sent[0].text, /conflict/);
  assert.deepEqual(w.world.asked, []);
});

test('a session active since a conflict at first sight is sent only the later clear message', async () => {
  const w = setup();
  w.world.ahead('OPEN', 'swift-ready');
  w.world.result('swift-failed', CONFLICT);
  w.rows[0] = row('a', { lastActivityAt: w.clock.at + MINUTE });
  await w.tick();
  assert.deepEqual(w.sent, []);
  w.world.ahead('CLOSED');
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.match(w.sent[0].text, /have all merged, closed or left the batch/);
});

test('the label coming off ends the wait for the pull requests ahead', async () => {
  const w = setup();
  w.world.ahead('OPEN', 'swift-ready');
  await labelled(w, 'swift-failed', CONFLICT);
  w.world.label('swift-ready');
  await w.tick();
  w.world.ahead('MERGED');
  await w.tick();
  assert.equal(w.sent.length, 1);
});

test('a comment that is not from GitHub Actions is not the batch\'s, so it is neither linked nor read', async () => {
  const w = setup();
  await labelled(w, 'swift-failed', CONFLICT, 1, { login: 'hubot', __typename: 'User' });
  const wake = w.sent.filter(s => s.text.includes('The Swift batch'));
  assert.equal(wake.length, 1);
  assert.match(wake[0].text, /swift-failed: \S+\/pull\/12\n/);
  assert.doesNotMatch(wake[0].text, /conflict/);
});

test('a message to a session another app runs, or one that throws, is tried again at the next tick and goes once, at either step', async () => {
  for (const answer of ['elsewhere', 'throw']) {
    let refuse = true;
    const w = setup({ deliver: () => { if (!refuse) return 'idle'; refuse = false; if (answer === 'throw') throw new Error('the account is signed out'); return 'elsewhere'; } });
    w.world.ahead('OPEN', 'swift-ready');
    await labelled(w, 'swift-failed', CONFLICT);
    // Active since the comment, as a session another app runs is: the retry is not a first sight.
    w.rows[0] = row('a', { lastActivityAt: w.clock.at + MINUTE });
    await w.tick();
    await w.tick();
    assert.equal(w.sent.length, 2, `${answer}: tried again once`);
    assert.equal(w.sent[1].text, w.sent[0].text);
    refuse = true;
    w.world.ahead('MERGED');
    await w.tick();
    await w.tick();
    await w.tick();
    assert.equal(w.sent.length, 4, `${answer}: the clear message too`);
    assert.equal(w.sent[3].text, w.sent[2].text);
    assert.equal(w.told.length, answer === 'throw' ? 1 : 0);
  }
});

test('a label store that cannot be read is told once and leaves the comments going', async () => {
  const w = setup();
  fs.writeFileSync(path.join(w.dir, 'pr-labels.json'), 'not json');
  await w.tick();
  w.world.comments.push({ id: 'IC_9', url: `${PR}#issuecomment-9`, author: { login: 'hubot', __typename: 'User' } });
  w.world.stamp++;
  await w.tick();
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.match(w.sent[0].text, /A comment from @hubot/);
  assert.equal(w.told.filter(m => m.startsWith('Swift batch labels for')).length, 3, 'once each for the stored ones, the session and the waiting ones');
});

test('a conflict comment that could not be read is read again at the next tick before the session is told', async () => {
  const w = setup();
  w.world.ahead('OPEN', 'swift-ready');
  w.world.unread = 1;
  await labelled(w, 'swift-failed', CONFLICT);
  assert.deepEqual(w.sent, []);
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.match(w.sent[0].text, /conflict with #7, #8, which went in the batch ahead of it/);
  w.world.ahead('MERGED');
  await w.tick();
  assert.equal(w.sent.length, 2);
});

test('a session that names another pull request is still told the result of the one it left in a batch, and then that one is dropped', async () => {
  let refuse = true;
  const w = setup({ deliver: () => (refuse ? 'elsewhere' : 'idle') });
  w.world.label('swift-ready');
  await w.tick();
  w.world.current = OTHER;
  w.world.stamp++;
  await w.tick();
  assert.deepEqual(w.world.polled, [OTHER, PR]);
  w.world.result('swift-passed');
  await w.tick();
  refuse = false;
  await w.tick(w.make());
  assert.equal(w.sent.length, 2, 'refused once, then sent');
  assert.match(w.sent[1].text, /labelled \S+\/pull\/12 swift-passed/);
  await w.tick();
  assert.deepEqual(w.world.polled, [OTHER]);
  assert.equal(w.sent.length, 2);
  const comments = JSON.parse(fs.readFileSync(path.join(w.dir, 'pr-comments.json'), 'utf8'));
  assert.equal(comments[`a ${PR}`].updatedAt, 'stamp-2', 'the comment watch left it when the session did');
});

test('a session that names another pull request is still told when the pull requests ahead of its own are clear', async () => {
  const w = setup();
  w.world.ahead('OPEN', 'swift-ready');
  await labelled(w, 'swift-failed', CONFLICT);
  w.world.current = OTHER;
  await w.tick();
  w.world.ahead('MERGED');
  await w.tick();
  await w.tick();
  assert.equal(w.sent.length, 2);
  assert.match(w.sent[1].text, /ahead of \S+\/pull\/12 in the Swift batch/);
  assert.deepEqual(w.world.polled, [OTHER]);
});

test('a pull request that is merged or closed is not polled once the session has left it, and waits for nothing', async () => {
  const ready = setup();
  ready.world.label('swift-ready');
  await ready.tick();
  ready.world.current = OTHER;
  ready.world.close('CLOSED');
  await ready.tick();
  await ready.tick();
  assert.deepEqual(ready.world.polled, [OTHER]);

  const behind = setup();
  behind.world.ahead('OPEN', 'swift-ready');
  await labelled(behind, 'swift-failed', CONFLICT);
  behind.world.current = OTHER;
  behind.world.close('CLOSED');
  await behind.tick();
  behind.world.ahead('MERGED');
  await behind.tick();
  assert.equal(behind.sent.length, 1);
  assert.deepEqual(behind.world.polled, [OTHER]);
});

test('a routine\'s session is sent the batch result and the clear message, and nothing about comments', async () => {
  const w = setup({ rows: [row('a', { routine: 'nightly' })] });
  w.world.ahead('OPEN', 'swift-ready');
  await labelled(w, 'swift-failed', CONFLICT);
  w.world.comments.push({ id: 'IC_9', url: `${PR}#issuecomment-9`, author: { login: 'hubot', __typename: 'User' } });
  w.world.stamp++;
  await w.tick();
  w.world.ahead('MERGED');
  await w.tick();
  assert.equal(w.sent.length, 2);
  assert.match(w.sent[0].text, /swift-failed/);
  assert.match(w.sent[1].text, /have all merged/);
  assert.equal(fs.existsSync(path.join(w.dir, 'pr-comments.json')), false);
});

test('an archived session is not polled for the pull request it left in a batch', async () => {
  const w = setup();
  w.world.label('swift-ready');
  await w.tick();
  w.rows[0] = row('a', { archived: true });
  w.world.current = OTHER;
  w.world.result('swift-passed');
  await w.tick();
  assert.deepEqual(w.world.polled, [OTHER]);
  assert.deepEqual(w.sent, []);
});

// ---- the session that added swift-ready ----------------------------------------------------------------------------------------------

const LOOP = 'for n in 12 13; do gh pr edit $n --add-label swift-ready --remove-label swift-passed,swift-failed; done';
const entry = (at, content, type = 'assistant') => `${JSON.stringify({ type, timestamp: new Date(at).toISOString(), message: { role: type, content } })}\n`;
const bash = (at, command) => entry(at, [{ type: 'tool_use', id: 't1', name: 'Bash', input: { command } }]);
const write = (w, name, ...lines) => {
  fs.mkdirSync(path.dirname(path.join(w.dir, name)), { recursive: true });
  fs.writeFileSync(path.join(w.dir, name), lines.join(''));
};
// Another pull request is watched for each session, and the label goes on a moment after `lines` are written.
async function added(w, lines) {
  w.world.current = OTHER;
  for (const [name, ...rest] of lines) write(w, name, ...rest);
  w.clock.at += 1000;
  w.world.label('swift-ready');
  await w.tick();
  w.clock.at += MINUTE;
  w.world.result('swift-passed');
  await w.tick();
  await w.tick();
  await w.tick(w.make());
}

test('the session that added swift-ready in a loop is told once, though it names another pull request last', async () => {
  const w = setup({ rows: [row('a'), row('b')] });
  await added(w, [
    ['a.jsonl', bash(START, LOOP), entry(START, `Now on ${OTHER}.`)],
    ['b.jsonl', entry(START, `I added swift-ready to ${PR} with --add-label.`)],
  ]);
  assert.equal(w.sent.length, 1);
  assert.equal(w.sent[0].id, 'a');
  assert.match(w.sent[0].text, /labelled \S+\/pull\/12 swift-passed: \S+\/pull\/12#issuecomment-1/);
  assert.deepEqual(w.told, []);
});

test('a session that only mentions the pull request is told nothing', async () => {
  const w = setup();
  await added(w, [['a.jsonl', entry(START, `Run gh pr edit 12 --add-label swift-ready on ${PR}.`), bash(START, `gh pr view ${PR}`)]]);
  assert.deepEqual(w.sent, []);
});

test('a subagent\'s label call wakes its parent', async () => {
  const w = setup();
  await added(w, [['a.jsonl', entry(START, 'Delegated.')], ['a/subagents/agent-1.jsonl', bash(START, LOOP)]]);
  assert.deepEqual(w.sent.map(s => s.id), ['a']);
});

test('a label call outside the window is ignored', async () => {
  const w = setup({ rows: [row('a'), row('b')] });
  await added(w, [['a.jsonl', bash(START - 11 * MINUTE, LOOP)], ['b.jsonl', bash(START + 6 * MINUTE, LOOP)]]);
  assert.deepEqual(w.sent, []);
});

test('of two sessions that added swift-ready in the window, the one that did so last before the label is told', async () => {
  const w = setup({ rows: [row('a'), row('b'), row('c')] });
  await added(w, [['a.jsonl', bash(START - 5 * MINUTE, LOOP)], ['b.jsonl', bash(START, LOOP)], ['c.jsonl', bash(START + MINUTE, LOOP)]]);
  assert.deepEqual(w.sent.map(s => s.id), ['b']);
});

test('the session that added swift-ready is told once, though another session names the pull request last', async () => {
  const w = setup({ rows: [row('a'), row('b')], urls: { a: OTHER } });
  write(w, 'a.jsonl', bash(START, LOOP));
  w.clock.at += 1000;
  w.world.label('swift-ready');
  await w.tick();
  w.clock.at += MINUTE;
  w.world.result('swift-passed');
  await w.tick();
  await w.tick();
  await w.tick(w.make());
  assert.deepEqual(w.sent.map(s => s.id).sort(), ['a', 'b'], 'the one that names it hears as before');
  assert.deepEqual(w.told, []);
});

test('a result already there when the session that added swift-ready is first found is sent once, though it has been active since', async () => {
  const w = setup({ urls: { a: OTHER } });
  write(w, 'a.jsonl', bash(START, LOOP));
  w.clock.at += 1000;
  w.world.label('swift-ready');
  w.clock.at += MINUTE;
  w.world.result('swift-failed', ALONE);
  w.rows[0] = row('a', { lastActivityAt: w.clock.at + MINUTE });
  await w.tick();
  await w.tick();
  w.world.stamp++;
  await w.tick(w.make());
  assert.equal(w.sent.length, 1);
  assert.match(w.sent[0].text, /labelled \S+\/pull\/12 swift-failed/);
});

test('a label call counts only as a gh edit that names the pull request', () => {
  const w = setup();
  const found = (command, n) => {
    write(w, 'a.jsonl', bash(START, command));
    w.clock.at += 1; // A new time for each, as what a file held is kept for each pull request and label time.
    return w.pulls.labelledBy(['a'], `${REPO}/pull/${n}`, w.clock.at);
  };
  assert.equal(found(LOOP, 12), 'a');
  assert.equal(found(LOOP, 13), 'a');
  assert.equal(found(`gh issue edit ${PR} --add-label swift-ready`, 12), 'a');
  assert.equal(found('gh pr edit 14 --add-label swift-ready', 12), null);
  assert.equal(found('gh pr edit 123 --add-label swift-ready', 12), null);
  assert.equal(found("grep -- '--add-label swift-ready' notes-12.md", 12), null);
  assert.equal(found('gh pr edit 12 --add-label=swift-passed,swift-ready', 12), 'a');
  assert.equal(found('gh pr edit 12 --add-label docs --remove-label swift-ready', 12), null);
});

test('a swift-ready more than a day old is not looked for', async () => {
  const w = setup({ urls: { a: OTHER } });
  write(w, 'a.jsonl', bash(START, LOOP));
  w.world.label('swift-ready');
  w.world.result('swift-passed');
  w.clock.at += 25 * 60 * MINUTE;
  w.rows[0] = row('a', { lastActivityAt: w.clock.at });
  await w.tick();
  assert.deepEqual(w.world.polled, [OTHER]);
  assert.deepEqual(w.sent, []);
});

test('a result already there when the session that added swift-ready and names the pull request is first polled is sent once', async () => {
  const w = setup();
  write(w, 'a.jsonl', bash(START, LOOP));
  w.clock.at += 1000;
  w.world.label('swift-ready');
  w.clock.at += MINUTE;
  w.world.result('swift-failed', ALONE);
  w.rows[0] = row('a', { lastActivityAt: w.clock.at + MINUTE });
  await w.tick();
  await w.tick();
  assert.equal(w.sent.length, 1);
  assert.match(w.sent[0].text, /labelled \S+\/pull\/12 swift-failed/);
});

test('a label call is not credited to the same number in a repository the session does not poll', async () => {
  const w = setup({ rows: [row('a'), row('b')], urls: { a: 'https://github.com/someone-else/elsewhere/pull/13' } });
  // b polls a pull request in the labelled one's repository, so that repository is looked at.
  await added(w, [['a.jsonl', bash(START, LOOP)], ['b.jsonl', entry(START, `Watching ${OTHER}.`)]]);
  assert.deepEqual(w.sent, []);
});
