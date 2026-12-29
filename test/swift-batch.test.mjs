// Run with `npm test`. The Swift batch, the nightly run's failures and which passed runs still count after a rebase.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { NEEDS, NEXT_STEP_JOB, NIGHTLY_TITLE, changedSinceRun, isNightly, isSwift, issueForRun, nightlyIssue, nightlyVerdict, onlyDropped,
  onlyKnownFailures, parseBatch, rerunsFailed, swiftPaths } from '../bin/swift-batch.mjs';

const workflow = fs.readFileSync(new URL('../.github/workflows/swift.yml', import.meta.url), 'utf8');
const paths = swiftPaths(workflow);
const read = file => fs.readFileSync(new URL(`../${file}`, import.meta.url), 'utf8');

test('the Swift files are the Swift workflow push paths', () => {
  assert.ok(paths.includes('apple/**') && paths.includes('package.json'));
  assert.ok(isSwift('apple/GhostShellKit/A.swift', paths));
  assert.ok(!isSwift('applesauce/A.swift', paths));
  assert.ok(!isSwift('ui/app.js', paths));
  assert.throws(() => swiftPaths("on:\n  push:\n    paths:\n      - '**/*.swift'\n"), /only understands/);
});

test("the Swift run's last job waits for every other job before it starts the next batch step", () => {
  const jobs = [...workflow.slice(workflow.indexOf('\njobs:\n')).matchAll(/^ {2}([\w-]+):$/gm)].map(m => m[1]);
  assert.equal(jobs.at(-1), NEXT_STEP_JOB);
  const needs = workflow.match(new RegExp(`^ {2}${NEXT_STEP_JOB}:\\n {4}needs: \\[(.*)\\]$`, 'm'));
  assert.deepEqual(needs[1].split(', ').sort(), jobs.slice(0, -1).sort());
  // GitHub shows a job's name in place of its id, so a name would hide it from the step that waits for it.
  const block = workflow.slice(workflow.indexOf(`\n  ${NEXT_STEP_JOB}:\n`));
  assert.doesNotMatch(block, /^ {4}name:/m);
});

test("every Mac job takes the runner job's pick on its first attempt, and GitHub's Macs on a rerun", () => {
  const blocks = workflow.slice(workflow.indexOf('\njobs:\n')).split(/^ {2}(?=[\w-]+:$)/m).slice(1);
  const jobs = Object.fromEntries(blocks.map(block => [block.slice(0, block.indexOf(':')), block]));
  const mac = Object.keys(jobs).filter(id => !/^ {4}runs-on: ubuntu-latest$/m.test(jobs[id]));
  assert.ok(mac.includes('build-and-test') && !mac.includes('runner') && !mac.includes('mac-watch'));
  for (const id of mac) {
    assert.match(jobs[id], /^ {4}runs-on: \$\{\{ github\.run_attempt == '1' && needs\.runner\.outputs\.label \|\| 'xcode-27' \}\}$/m, id);
    assert.match(jobs[id], /^ {4}needs: (runner|\[runner, [\w-]+\])$/m, id);
  }
  // The repo is public and forks run this.
  assert.doesNotMatch(workflow, /secrets\./);
});

test('the smoke sets name flows and iPhone tests that exist', () => {
  // xcodebuild runs nothing and passes when -only-testing names no test, so a rename has to show up here.
  const flows = workflow.match(/^ {6}- if: inputs\.smoke\n.*\n.* --flow ([\w,-]+) /m)[1].split(',');
  const known = read('apple/scripts/shots.mjs').match(/const FLOWS = \[([^\]]*)\]/)[1];
  for (const flow of flows) assert.ok(known.includes(`'${flow}'`), flow);
  const tests = workflow.match(/TESTS: \$\{\{ inputs\.smoke && '([\w,]+)'/)[1].split(',');
  const swift = read('apple/GhostShelliPhoneUITests/GhostShelliPhoneUITests.swift');
  assert.ok(tests.length >= 3 && tests.length <= 5);
  for (const name of tests) assert.match(swift, new RegExp(`func ${name}\\(`));
});

test('the nightly asks swift.yml for inputs it has, and its runs are found by their title', () => {
  const asked = [...read('.github/workflows/swift-nightly.yml').matchAll(/ -f (\w+)=true/g)].map(m => m[1]);
  assert.deepEqual(asked, ['mac', 'iphone', 'nightly']);
  for (const input of [...asked, 'smoke']) assert.match(workflow, new RegExp(`^ {6}${input}:$`, 'm'));
  assert.ok(workflow.includes(`run-name: \${{ inputs.nightly && '${NIGHTLY_TITLE}' || '' }}`));
  assert.ok(isNightly({ displayTitle: NIGHTLY_TITLE }));
  assert.ok(!isNightly({ displayTitle: 'Swift app' }));
});

test('a batch branch name holds its phase and PRs', () => {
  for (const phase of ['smoke', 'mac', 'iphone']) {
    const branch = `swift-batch/${phase}-344-351`;
    assert.deepEqual(parseBatch(branch), { branch, phase, prs: ['344', '351'] });
  }
  assert.equal(parseBatch('swift-batch/smoke-'), null);
  assert.equal(parseBatch('swift-passed/344-351'), null);
});

test('a failed nightly reruns once, then gets an issue unless only the known page shots failed', () => {
  const job = (name, conclusion = 'failure') => ({ name, conclusion, steps: conclusion === 'cancelled' ? [] : [{ conclusion }] });
  const mac = [job('build-and-test', 'success'), job('mac-shots')];
  assert.equal(nightlyVerdict([mac], ''), 'rerun');
  assert.equal(nightlyVerdict([mac, mac], ''), 'failed');
  const shot = 'iphone-parity\tUNKNOWN STEP\t2026-12-24T10:39:18.4786140Z composer/4-composer-error: Timeout';
  assert.equal(nightlyVerdict([[job('iphone-parity')]], shot), 'passed');
  const gone = [job('mac-shots', 'cancelled')];
  assert.equal(nightlyVerdict([gone], ''), 'rerun');
  assert.equal(nightlyVerdict([gone, gone, gone, gone, gone], ''), 'dropped');
});

test("a run's issue is found by its run link, and names the failed jobs and the commits to look through", () => {
  const run = { url: 'https://github.com/o/r/actions/runs/12', headSha: 'bbb', createdAt: '2026-12-28T12:30:00Z' };
  const jobs = [{ name: 'mac-shots', conclusion: 'failure' }, { name: 'build-and-test', conclusion: 'success' }];
  const { title, body } = nightlyIssue(run, jobs, { headSha: 'aaa' });
  assert.equal(title, '🌙 Nightly | Swift run failed on 28 Dec 2026');
  assert.match(body, /- mac-shots/);
  assert.doesNotMatch(body, /- build-and-test/);
  assert.match(body, /compare\/aaa\.\.\.bbb/);
  assert.match(body, /git log aaa\.\.bbb/);
  assert.match(nightlyIssue(run, jobs, undefined).body, /no commit range/);

  assert.ok(issueForRun([{ body }], 12));
  assert.equal(issueForRun([{ body }], 1), undefined);
  assert.equal(issueForRun([{ body, pull_request: {} }, { body: null }], 12), undefined);
});

// The real script in a clone, with a bare repo for GitHub's git side and a fake gh that reads and writes one JSON file.
const FAKE_GH = `#!${process.execPath}
const fs = require('node:fs');
const args = process.argv.slice(2), line = args.join(' ');
const state = JSON.parse(fs.readFileSync(process.env.FAKE_GH, 'utf8'));
const out = value => console.log(JSON.stringify(value));
const label = line.match(/issues[/](\\d+)[/]labels(?:[/](.*)| -f labels..=(.*))$/);
if (line.startsWith('pr list')) out(Object.keys(state.labels).filter(n => state.labels[n].includes('swift-ready')).map(n => ({ number: Number(n), isCrossRepository: false })));
else if (line.startsWith('pr view') && line.includes('state')) console.log('OPEN');
else if (line.startsWith('pr view')) out({ labels: state.labels[args[2]].map(name => ({ name })) });
else if (line.startsWith('pr comment')) state.comments[args[2]] = args[4];
else if (line.startsWith('workflow run')) state.dispatched.push(args[4] + ' ' + args[6]);
else if (line.startsWith('run list') && line.includes(' -b main ')) out(state.nightlies || []);
else if (line.startsWith('run list')) out(state.lost ? [] : [{ databaseId: 1, status: state.status || 'completed', conclusion: state.conclusion, attempt: 2, url: 'https://run.invalid/1', createdAt: state.createdAt }]);
else if (line.startsWith('run view') && line.endsWith('--json jobs')) out({ jobs: [{ name: 'mac-shots', status: state.status === 'queued' ? 'queued' : 'in_progress' }] });
else if (line.startsWith('run rerun')) state.reruns = [...(state.reruns || []), args[2]];
else if (line.includes('--log-failed')) console.log(state.log || '');
else if (line.includes('/attempts/')) out({ jobs: state.jobs || [{ name: 'shots', conclusion: 'failure', steps: [{ conclusion: 'failure' }] }] });
else if (line.startsWith('api --paginate --slurp repos/{owner}/{repo}/issues/comments?')) out([state.issueComments || []]);
else if (line.startsWith('api -X POST repos/{owner}/{repo}/issues/') && args[3].endsWith('/comments')) {
  state.issueComments = [...(state.issueComments || []), { issue_url: 'https://api.invalid/' + args[3].replace('/comments', ''), body: args[5].slice('body='.length) }];
}
else if (line.startsWith('api repos/{owner}/{repo}/issues?labels=')) out(state.issues || []);
else if (line.startsWith('api -X POST repos/{owner}/{repo}/labels')) process.exit(1); // the label is already there
else if (args[3] === 'repos/{owner}/{repo}/issues') {
  const field = name => args.find(a => a.startsWith(name + '=')).slice(name.length + 1);
  state.issues = [...(state.issues || []), { number: 9, state: 'open', title: field('title'), body: field('body'), label: field('labels[]'), html_url: 'https://issue.invalid/9' }];
}
else if (label && label[3]) state.labels[label[1]].push(label[3]);
else if (label) state.labels[label[1]] = state.labels[label[1]].filter(l => l !== label[2]);
fs.writeFileSync(process.env.FAKE_GH, JSON.stringify(state));
`;

function fakeRepo(t, prs) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'swift-batch-test-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const clone = path.join(dir, 'clone'), stateFile = path.join(dir, 'gh.json');
  fs.mkdirSync(path.join(dir, 'path'));
  fs.writeFileSync(path.join(dir, 'path/gh'), FAKE_GH, { mode: 0o755 });
  fs.writeFileSync(stateFile, JSON.stringify({ labels: Object.fromEntries(Object.keys(prs).map(n => [n, ['swift-ready']])), comments: {}, dispatched: [] }));
  const env = { ...process.env, PATH: `${path.join(dir, 'path')}${path.delimiter}${process.env.PATH}`, FAKE_GH: stateFile,
    GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@example.invalid', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@example.invalid' };
  const git = (...args) => execFileSync('git', args, { cwd: clone, env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
  const commit = files => {
    for (const [file, text] of Object.entries(files)) {
      fs.mkdirSync(path.dirname(path.join(clone, file)), { recursive: true });
      fs.writeFileSync(path.join(clone, file), text);
    }
    git('add', '.');
    git('commit', '-qm', 'change');
  };
  execFileSync('git', ['init', '-q', '--bare', path.join(dir, 'origin')]);
  execFileSync('git', ['init', '-qb', 'main', clone]);
  git('remote', 'add', 'origin', path.join(dir, 'origin'));
  commit({ 'bin/swift-batch.mjs': fs.readFileSync(new URL('../bin/swift-batch.mjs', import.meta.url), 'utf8'), '.github/workflows/swift.yml': workflow,
    'apple/Shared.swift': 'a\n\n\n\n\nz\n' });
  git('push', '-q', 'origin', 'main');
  for (const [n, files] of Object.entries(prs)) {
    git('checkout', '-qb', `pr-${n}`, 'main');
    commit(files);
    git('push', '-q', 'origin', `HEAD:refs/pull/${n}/head`);
  }
  git('checkout', '-q', 'main');
  const script = (...args) => execFileSync(process.execPath, ['bin/swift-batch.mjs', ...args], { cwd: clone, env, encoding: 'utf8', stdio: 'pipe' });
  const state = () => JSON.parse(fs.readFileSync(stateFile, 'utf8'));
  // Runs one step after the batch's last run ended this way, and returns the fake GitHub afterwards.
  const step = (conclusion, more) => {
    fs.writeFileSync(stateFile, JSON.stringify({ ...state(), conclusion, ...more }));
    const log = script('auto');
    return { ...state(), log };
  };
  // Renames a batch branch on GitHub, as if it had been started under that name long enough ago to have lost its run.
  const age = (from, to) => {
    git('fetch', '-q', 'origin');
    git('checkout', '-q', '--detach', `origin/${from}`);
    execFileSync('git', ['commit', '-q', '--amend', '--no-edit'], { cwd: clone, env: { ...env, GIT_COMMITTER_DATE: '2020-01-01T00:00:00Z' } });
    git('push', '-q', 'origin', `:${from}`);
    git('push', '-q', 'origin', `HEAD:refs/heads/${to}`);
    git('checkout', '-q', 'main');
  };
  const branches = () => git('ls-remote', '--heads', 'origin', 'swift-batch/*').split('\n').filter(Boolean).map(l => l.split('refs/heads/')[1]);
  return { git, script, step, age, branches };
}
const batchCommit = comment => comment.match(/batch commit is (\w+)/)[1];

test('a batch runs the smoke sets once and passes every PR in it', t => {
  const { git, script, step } = fakeRepo(t, {
    348: { 'apple/GhostShellKit/A.swift': 'a\n', 'apple/Shared.swift': 'a\n\n\n\n\nz 348\n' },
    377: { 'apple/GhostShelliPhone/B.swift': 'b\n' },
    438: { 'apple/Shared.swift': 'a 438\n\n\n\n\nz\n' },
  });
  assert.deepEqual(step().dispatched, ['swift-batch/smoke-348-377-438 smoke=true']);

  const passed = step('success');
  assert.deepEqual(passed.labels, { 348: ['swift-passed'], 377: ['swift-passed'], 438: ['swift-passed'] });
  assert.match(passed.comments[438], /batch with #348, #377, #438 passed: .* Merge them in that order/);
  assert.equal(passed.dispatched.length, 1);

  // The first PR merges, and the one behind it still passes its check.
  git('merge', '-q', '--squash', 'pr-348');
  git('commit', '-qm', 'Squashed 348');
  git('push', '-q', 'origin', 'main');
  git('checkout', '-q', 'pr-438');
  git('rebase', '-q', 'main');
  git('push', '-qf', 'origin', 'HEAD:refs/pull/438/head');
  script('check', '438', batchCommit(passed.comments[438]));
});

test('a failed batch halves until the PR that broke it runs alone', t => {
  const { step } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' }, 377: { 'apple/GhostShelliPhone/B.swift': 'b\n' } });
  step();
  const halved = step('failure');
  assert.deepEqual(halved.labels, { 348: ['swift-ready'], 377: ['swift-ready'] });
  assert.equal(halved.dispatched.at(-1), 'swift-batch/smoke-348 smoke=true');
  const alone = step('failure');
  assert.deepEqual(alone.labels, { 348: ['swift-failed'], 377: ['swift-ready'] });
  assert.match(alone.comments[348], /failed with only this PR in it/);
  assert.equal(alone.dispatched.at(-1), 'swift-batch/smoke-377 smoke=true');
});

test('an iphone batch started before the smoke run finishes as one phase', t => {
  const { step, age, branches } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' } });
  step();
  age('swift-batch/smoke-348', 'swift-batch/iphone-348');
  const passed = step('success');
  assert.deepEqual(passed.labels, { 348: ['swift-passed'] });
  assert.equal(passed.dispatched.length, 1);
  assert.deepEqual(branches(), []);
});

test('a finished mac batch passes nothing, and its PRs go in a smoke batch', t => {
  const { step, age, branches } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' } });
  step();
  age('swift-batch/smoke-348', 'swift-batch/mac-348');
  const after = step('success');
  assert.deepEqual(after.labels, { 348: ['swift-ready'] });
  assert.equal(after.dispatched.at(-1), 'swift-batch/smoke-348 smoke=true');
  assert.deepEqual(branches(), ['swift-batch/smoke-348']);
});

test('an old iphone batch passes when only the known page shots failed', t => {
  const { step, age, branches } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' } });
  step();
  age('swift-batch/smoke-348', 'swift-batch/iphone-348');
  const passed = step('failure', { jobs: [{ name: 'iphone-parity', conclusion: 'failure' }],
    log: 'iphone-parity\tUNKNOWN STEP\t2026-12-24T10:39:18.4786140Z composer/4-composer-error: Timeout' });
  assert.deepEqual(passed.labels, { 348: ['swift-passed'] });
  assert.equal(passed.reruns, undefined);
  assert.deepEqual(branches(), []);
});

test('a batch that lost its run gets a smoke run again, and says what the lookup found', t => {
  const { step, age, branches } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' } });
  step();
  age('swift-batch/smoke-348', 'swift-batch/smoke-348');
  const lost = step(undefined, { lost: true });
  assert.deepEqual(lost.dispatched, ['swift-batch/smoke-348 smoke=true', 'swift-batch/smoke-348 smoke=true']);
  assert.match(lost.log, /swift-batch\/smoke-348 has no swift\.yml dispatch on \w{8}, so it gets a smoke run again\. Its newest runs: \[\]/);
  // An old branch's swift.yml has no smoke input, so its PRs go in a new batch.
  age('swift-batch/smoke-348', 'swift-batch/iphone-348');
  assert.equal(step().dispatched.at(-1), 'swift-batch/smoke-348 smoke=true');
  assert.deepEqual(branches(), ['swift-batch/smoke-348']);
});

test('a batch whose run has queued for over an hour with no runner is left alone', t => {
  const { step, age, branches } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' } });
  step();
  age('swift-batch/smoke-348', 'swift-batch/smoke-348');
  const queued = step(undefined, { status: 'queued', createdAt: new Date(Date.now() - 2 * 3600e3).toISOString() });
  assert.deepEqual(queued.dispatched, ['swift-batch/smoke-348 smoke=true']);
  assert.deepEqual(queued.labels, { 348: ['swift-ready'] });
  assert.deepEqual(branches(), ['swift-batch/smoke-348']);
});

test('a step reruns a failed nightly, then opens one issue for it', t => {
  const { script, step } = fakeRepo(t, {});
  const night = (id, conclusion, more) => ({ databaseId: id, status: 'completed', conclusion, attempt: 1, displayTitle: NIGHTLY_TITLE,
    url: `https://github.com/o/r/actions/runs/${id}`, headSha: `sha${id}`, createdAt: `2026-12-2${id}T12:30:00Z`, ...more });
  const older = [night(6, 'failure'), night(5, 'success')];

  const first = step(undefined, { nightlies: [night(7, 'failure'), ...older] });
  assert.deepEqual(first.reruns, ['7']);
  assert.equal(first.issues, undefined);
  assert.match(script('nightly'), /failed, waiting for its rerun/);

  const going = step(undefined, { nightlies: [night(7, '', { status: 'in_progress', attempt: 2 }), ...older] });
  assert.equal(going.reruns.length, 1);
  assert.match(script('nightly'), /Nightly of 27 Dec 2026: rerunning\./);

  const twice = [night(7, 'failure', { attempt: 2 }), ...older];
  const opened = step(undefined, { nightlies: twice });
  assert.equal(opened.issues.length, 1);
  assert.equal(opened.issues[0].label, 'nightly-failed');
  assert.match(opened.issues[0].body, /git log sha5\.\.sha7/);

  const again = step(undefined, { nightlies: twice });
  assert.equal(again.issues.length, 1);
  assert.equal(again.reruns.length, 1);
  assert.match(script('nightly'), /: failed\. \S+\nIssue: https:\/\/issue\.invalid\/9/);
  assert.deepEqual(again.dispatched, []);

  // The next night fails too, so the open issue gets one comment, and keeps it once closed.
  const next = [night(8, 'failure', { attempt: 2 }), ...twice];
  const commented = step(undefined, { nightlies: next });
  assert.equal(commented.issues.length, 1);
  assert.equal(commented.issueComments.length, 1);
  assert.match(commented.issueComments[0].body, /actions\/runs\/8\)[^]*- shots[^]*git log sha5\.\.sha8/);
  assert.equal(step(undefined, { nightlies: next }).issueComments.length, 1);
  const closed = step(undefined, { nightlies: next, issues: [{ ...commented.issues[0], state: 'closed' }] });
  assert.equal(closed.issueComments.length, 1);
  assert.equal(closed.issues.length, 1);
});

test('a step leaves a nightly cancelled by hand or never started alone, and reruns one GitHub dropped', t => {
  const { script, step } = fakeRepo(t, {});
  const night = conclusion => [{ databaseId: 7, status: 'completed', conclusion, attempt: 1, displayTitle: NIGHTLY_TITLE,
    url: 'https://github.com/o/r/actions/runs/7', headSha: 'sha7', createdAt: '2026-12-27T12:30:00Z' }];
  const byHand = [{ name: 'mac-shots', conclusion: 'cancelled', steps: [{ conclusion: 'success' }, { conclusion: 'cancelled' }] }];
  for (const [conclusion, jobs] of [['cancelled', byHand], ['startup_failure', []]]) {
    const after = step(undefined, { nightlies: night(conclusion), jobs });
    assert.equal(after.reruns, undefined, conclusion);
    assert.equal(after.issues, undefined, conclusion);
    assert.match(script('nightly'), new RegExp(`: ${conclusion}\\. `));
  }
  const dropped = [{ name: 'mac-shots', conclusion: 'cancelled', steps: [] }];
  assert.deepEqual(step(undefined, { nightlies: night('cancelled'), jobs: dropped }).reruns, ['7']);
});

test('a run fails only on the known page shots, or only on jobs GitHub dropped', () => {
  const ok = { name: 'build-and-test', conclusion: 'success', steps: [{ conclusion: 'success' }] };
  const parity = { name: 'iphone-parity', conclusion: 'failure', steps: [{ conclusion: 'failure' }] };
  const line = shot => `iphone-parity\tUNKNOWN STEP\t2026-12-24T10:39:18.4786140Z ${shot}: locator.waitFor: Timeout 15000ms exceeded.`;
  const known = ['FAILED:', line('composer/4-composer-error'), line('termstates/8-terminal-error'), line('groups/11-chip-error')].join('\n');
  assert.ok(onlyKnownFailures([ok, parity], known));
  assert.ok(!onlyKnownFailures([ok, parity], `${known}\n${line('chats/3-chat-empty')}`));
  assert.ok(!onlyKnownFailures([ok, parity], 'FAILED:'));
  assert.ok(!onlyKnownFailures([{ ...ok, name: 'iphone-shots (se, light)', conclusion: 'failure' }, parity], known));
  const dropped = { name: 'mac-shots', conclusion: 'cancelled', steps: [] };
  assert.ok(onlyDropped([ok, dropped]));
  assert.ok(!onlyDropped([ok, dropped, parity]));
  assert.ok(!onlyDropped([{ ...dropped, steps: [{ conclusion: 'success' }, { conclusion: 'cancelled' }] }]));
});

test('each failed job gets one rerun, and a job GitHub dropped gets another try', () => {
  const job = (name, conclusion) => ({ name, conclusion, steps: conclusion === 'cancelled' ? [] : [{ conclusion }] });
  const ok = job('build-and-test', 'success');
  // https://github.com/kulesy/ghostshell/actions/runs/51720187293, where 16pro dark first ran on attempt 3.
  const first = [ok, job('iphone-shots (se, dark)', 'failure'), job('iphone-shots (16pro, dark)', 'cancelled')];
  const second = [ok, job('iphone-shots (se, dark)', 'cancelled'), job('iphone-shots (16pro, dark)', 'cancelled')];
  const third = [ok, job('iphone-shots (se, dark)', 'failure'), job('iphone-shots (16pro, dark)', 'failure')];
  assert.ok(rerunsFailed([first]));
  assert.ok(rerunsFailed([first, second]));
  assert.ok(!rerunsFailed([first, second, third]), 'se dark failed twice, so the run fails');
  const late = [ok, job('iphone-shots (16pro, dark)', 'failure')];
  assert.ok(rerunsFailed([first, second, late]), '16pro dark failed once, on attempt 3');
  const parity = conclusion => job('iphone-parity', conclusion);
  assert.ok(rerunsFailed([[...second, parity('failure')], [...late, parity('failure')]]), 'parity failed only beside its shots');
  assert.ok(!rerunsFailed([[ok, parity('failure')], [ok, parity('failure')]]));
  const twice = [ok, job('iphone-shots (se, dark)', 'failure')];
  assert.ok(!rerunsFailed([twice, twice]));
  assert.ok(!rerunsFailed([twice, second, twice]));
  assert.ok(rerunsFailed([second, second, second, second]));
  assert.ok(!rerunsFailed([second, second, second, second, second]));
  assert.ok(rerunsFailed([[ok, job('web-shots', 'failure'), job('parity', 'failure')], [ok, job('web-shots', 'success'), job('parity', 'failure')]]), 'parity failed once beside its web shots');
  const needs = Object.fromEntries([...workflow.matchAll(/^ {2}([\w-]+):\n {4}needs: \[runner, ([\w, -]+)\]$/gm)]
    .filter(m => m[1].endsWith('parity')).map(m => [m[1], m[2].split(', ')]));
  assert.deepEqual(NEEDS, needs);
});

test('a rebase keeps the run unless main changed one of the PR\'s Swift files', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'swift-batch-test-'));
  const env = { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@example.invalid', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@example.invalid' };
  const git = (...args) => execFileSync('git', args, { cwd: dir, env, encoding: 'utf8' }).trim();
  const write = (file, text) => { fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true }); fs.writeFileSync(path.join(dir, file), text); };
  const commit = (file, text) => { write(file, text); git('add', '.'); git('commit', '-qm', file); };

  git('init', '-qb', 'main');
  write('apple/B.swift', 'b\n');
  write('ui/app.js', 'u\n');
  commit('apple/A.swift', 'a\n\n\n\n\nz\n');
  git('checkout', '-qb', 'pr');
  commit('apple/A.swift', 'a pr\n\n\n\n\nz\n');
  const tested = git('rev-parse', 'HEAD');

  git('checkout', '-q', 'main');
  commit('apple/B.swift', 'b main\n');
  commit('ui/app.js', 'u main\n');
  git('checkout', '-q', 'pr');
  git('rebase', '-q', 'main');
  assert.deepEqual(changedSinceRun({ tested, head: 'pr', base: 'main', paths, cwd: dir }), []);

  git('checkout', '-q', 'main');
  commit('apple/A.swift', 'a\n\n\n\n\nz main\n');
  git('checkout', '-q', 'pr');
  git('rebase', '-q', 'main');
  assert.deepEqual(changedSinceRun({ tested, head: 'pr', base: 'main', paths, cwd: dir }), ['apple/A.swift']);

  commit('apple/A.swift', 'a pr fixed\n\n\n\n\nz main\n');
  assert.deepEqual(changedSinceRun({ tested: git('rev-parse', 'HEAD~1'), head: 'pr', base: 'main', paths, cwd: dir }), ['apple/A.swift']);
  fs.rmSync(dir, { recursive: true, force: true });
});

test('the Mac watcher bounds each gh call, logs each poll and stops when GitHub keeps failing', () => {
  const block = workflow.slice(workflow.indexOf('\n  mac-watch:\n'));
  const script = block.slice(block.indexOf('        run: |\n') + 15, block.indexOf('\n\n')).replace(/^ {10}/gm, '');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mac-watch-test-'));
  const stub = (name, body) => fs.writeFileSync(path.join(dir, name), `#!/bin/sh\n${body}\n`, { mode: 0o755 });
  stub('sleep', ':');
  stub('timeout', `echo "$1 $2" >> "${dir}/calls"; shift; exec "$@"`);
  const run = gh => {
    stub('gh', gh);
    fs.rmSync(path.join(dir, 'calls'), { force: true });
    const out = execFileSync('bash', ['-c', script], { env: { ...process.env, PATH: `${dir}:${process.env.PATH}`, GITHUB_REPOSITORY: 'o/r', GITHUB_RUN_ID: '1' }, encoding: 'utf8', timeout: 10_000 });
    return { out, calls: fs.readFileSync(path.join(dir, 'calls'), 'utf8').trim().split('\n') };
  };

  const done = run("printf 'completed\\ncompleted\\n'");
  assert.deepEqual(done.calls, ['60 gh', '60 gh']);
  assert.equal(done.out, 'Mac jobs: 2 completed\nMac jobs: 2 completed\n');

  const broken = run('exit 1');
  assert.equal(broken.calls.length, 10);
  assert.match(broken.out, /\(10 in a row\)\.\nGiving up on watching the Mac\.\n$/);
  fs.rmSync(dir, { recursive: true, force: true });
});

test('the Mac watcher moves a waiting run to GitHub only when no run has a job on the Mac', () => {
  const block = workflow.slice(workflow.indexOf('\n  mac-watch:\n'));
  const script = block.slice(block.indexOf('        run: |\n') + 15, block.indexOf('\n\n')).replace(/^ {10}/gm, '');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mac-watch-idle-'));
  // The fake gh runs the script's own --jq. Both runs show as queued, so a list filtered to another status is empty.
  fs.writeFileSync(path.join(dir, 'gh'), `#!/bin/bash
if [[ "$1" == workflow ]]; then echo "started: $*"; exit; fi
case "$2" in
  */actions/runs/*/jobs*) id=\${2#*/actions/runs/}; cat "${dir}/\${id%%/*}.json" ;;
  *status=*) echo '{"workflow_runs":[]}' ;;
  *) echo '{"workflow_runs":[{"id":1,"status":"queued"},{"id":2,"status":"queued"},{"id":3,"status":"completed"}]}' ;;
esac | jq -r "$4"
`, { mode: 0o755 });
  fs.writeFileSync(path.join(dir, 'timeout'), '#!/bin/sh\nshift; exec "$@"\n', { mode: 0o755 });
  // Each sleep moves bash's clock on at once, and the watch ends after 40 minutes.
  const clock = 'sleep() { SECONDS=$((SECONDS + $1)); (( SECONDS < 2400 )) || exit 0; }\n';
  const watch = (own, other) => {
    const jobs = statuses => JSON.stringify({ jobs: statuses.map(status => ({ status, labels: ['ghostshell-mac'] })) });
    fs.writeFileSync(path.join(dir, '1.json'), jobs(own));
    fs.writeFileSync(path.join(dir, '2.json'), jobs(other));
    return execFileSync('bash', ['-c', clock + script], { env: { ...process.env, PATH: `${dir}:${process.env.PATH}`,
      GITHUB_REPOSITORY: 'o/r', GITHUB_RUN_ID: '1', GITHUB_REF_NAME: 'b', GITHUB_EVENT_NAME: 'push' }, encoding: 'utf8', timeout: 20_000 });
  };
  assert.doesNotMatch(watch(['queued'], ['queued', 'in_progress']), /started:/);
  assert.doesNotMatch(watch(['queued', 'in_progress'], ['queued']), /started:/);
  assert.match(watch(['queued'], ['queued', 'completed']), /started: workflow run swift\.yml --ref b -R o\/r -f runner=github$/m);
  fs.rmSync(dir, { recursive: true, force: true });
});
