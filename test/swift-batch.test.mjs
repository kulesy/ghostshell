// Run with `npm test`. The Swift batch, the nightly run's failures and which passed runs still count after a rebase.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { NEEDS, NEXT_STEP_JOB, NIGHTLY_TITLE, changedSinceRun, isNightly, isSwift, issueForRun, mergeDocs, mergeVerdict, nightlyIssue, nightlyVerdict,
  onlyDropped, onlyKnownFailures, parseBatch, rerunsFailed, retryJob, swiftPaths } from '../bin/swift-batch.mjs';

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

test("a push cancels the branch's run, and a second dispatch waits for it unless the watcher moves it to GitHub's Macs", () => {
  const expression = workflow.match(/^concurrency:\n {2}group: .*\n {2}cancel-in-progress: \$\{\{ (.*) \}\}$/m)[1];
  // The expression is also valid JavaScript, so this evaluates GitHub's rule as written.
  const cancels = (event_name, actor, runner) => new Function('github', 'inputs', `return ${expression}`)({ event_name, actor }, { runner });
  assert.equal(cancels('push', 'kulesy'), true);
  assert.equal(cancels('pull_request', 'someone'), true);
  assert.equal(cancels('workflow_dispatch', 'kulesy', 'auto'), false);
  assert.equal(cancels('workflow_dispatch', 'kulesy', 'github'), false);
  assert.equal(cancels('workflow_dispatch', 'github-actions[bot]', 'auto'), false);
  assert.equal(cancels('workflow_dispatch', 'github-actions[bot]', 'github'), true);
});

test("a Swift batch's Mac jobs get their own label when the Mac runner is on", () => {
  const block = workflow.slice(workflow.indexOf('\n  runner:\n'));
  assert.match(block, /^ {10}REF: \$\{\{ github\.ref \}\}$/m);
  const script = block.slice(block.indexOf('        run: |\n') + 15, block.indexOf('\n\n')).replace(/^ {10}/gm, '');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mac-pick-'));
  const pick = (REF, MODE, ASK = 'auto') => {
    const out = path.join(dir, 'output');
    fs.writeFileSync(out, '');
    execFileSync('bash', ['-ec', script], { env: { ...process.env, GITHUB_OUTPUT: out, EVENT: 'workflow_dispatch', ASK,
      BEAT: String(Math.floor(Date.now() / 1000)), MODE, REF } });
    return fs.readFileSync(out, 'utf8');
  };
  assert.equal(pick('refs/heads/swift-batch/1', 'mac'), 'label=ghostshell-mac-batch\n');
  assert.equal(pick('refs/heads/a-branch', 'mac'), 'label=ghostshell-mac\n');
  assert.equal(pick('refs/heads/swift-batch/1', 'off'), 'label=xcode-27\n');
  // mac-watch restarts a batch run with runner=github.
  assert.equal(pick('refs/heads/swift-batch/1', 'mac', 'github'), 'label=xcode-27\n');
  fs.rmSync(dir, { recursive: true, force: true });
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
  // https://github.com/kulesy/ghostshell/actions/runs/52517861877, where GitHub dropped three jobs beside two that failed twice.
  const shots = job('iphone-shots (se, light)');
  const both = [shots, { ...gone[0], id: 41 }];
  assert.equal(nightlyVerdict([[shots], both], ''), 'retry');
  assert.equal(retryJob([[shots], both]).id, 41);
  assert.equal(nightlyVerdict([[shots], both, both, both, both], ''), 'failed');
  // A job GitHub dropped again on its retry waits behind one that hasn't had a try yet.
  const dropped = (name, id, at) => ({ name, id, conclusion: 'cancelled', steps: [], completed_at: at });
  const third = [shots, dropped('mac-shots', 51, '2026-12-29T23:40:00Z'), dropped('iphone-shots (se, dark)', 52, '2026-12-29T21:35:54Z')];
  assert.equal(retryJob([[shots], both, third]).id, 52);
});

test("a run's issue is found by its run link, and names the failed jobs and the commits to look through", () => {
  const run = { url: 'https://github.com/o/r/actions/runs/12', headSha: 'bbb', createdAt: '2026-12-28T12:30:00Z' };
  const jobs = [{ name: 'mac-shots', conclusion: 'failure', steps: [{ conclusion: 'failure' }] }, { name: 'build-and-test', conclusion: 'success' },
    { name: 'iphone-shots (se, dark)', conclusion: 'cancelled', steps: [] },
    { name: 'iphone-parity', conclusion: 'cancelled', steps: [{ conclusion: 'cancelled' }], timedOut: true }];
  const { title, body } = nightlyIssue(run, jobs, { headSha: 'aaa' });
  assert.equal(title, '🌙 Nightly | Swift run failed on 28 Dec 2026');
  assert.match(body, /- mac-shots: failed\n- iphone-shots \(se, dark\): never ran, as no runner took it\n- iphone-parity: ran out of time/);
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
const git = (...a) => require('node:child_process').execFileSync('git', a, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
const origin = (...a) => git('--git-dir', process.env.ORIGIN, ...a);
const save = () => fs.writeFileSync(process.env.FAKE_GH, JSON.stringify(state));
const merged = n => (state.merged || []).includes(n);
const label = line.match(/issues[/](\\d+)[/]labels(?:[/](.*)| -f labels..=(.*))$/);
if (line.startsWith('pr list')) out(Object.keys(state.labels).filter(n => state.labels[n].includes('swift-ready')).map(n => ({ number: Number(n), isCrossRepository: false })));
else if (line.startsWith('pr view') && line.includes('headRefOid')) out({ state: merged(args[2]) ? 'MERGED' : 'OPEN', headRefOid: origin('rev-parse', 'refs/pull/' + args[2] + '/head'), labels: state.labels[args[2]].map(name => ({ name })) });
else if (line.startsWith('pr view') && line.includes('state')) console.log(merged(args[2]) ? 'MERGED' : 'OPEN');
else if (line.startsWith('pr view')) out({ labels: state.labels[args[2]].map(name => ({ name })) });
else if (line.startsWith('pr comment')) state.comments[args[2]] = args[4];
else if (line.startsWith('workflow run') && args[4] === 'main') {
  if (state.dieOn === args[2]) { delete state.dieOn; save(); process.exit(1); }
  state.onMain = [...(state.onMain || []), args[2] + ' after ' + origin('log', '-1', '--format=%s', 'main')];
}
else if (line.startsWith('workflow run node.yml')) state.node = [...(state.node || []), args[4]];
else if (line.startsWith('workflow run')) state.dispatched.push(args[4] + ' ' + args[6]);
else if (line.startsWith('api -X PUT repos/{owner}/{repo}/pulls/')) {
  const n = args[3].split('/')[4], head = origin('rev-parse', 'refs/pull/' + n + '/head');
  // Main moves as the merge is refused.
  if (state.moveOnRefuse?.n === n) {
    const tree = process.env.ORIGIN + '-move';
    origin('worktree', 'add', '-q', '--detach', tree, 'main');
    fs.writeFileSync(tree + '/' + state.moveOnRefuse.file, state.moveOnRefuse.text);
    git('-C', tree, 'commit', '-qam', 'moved');
    origin('update-ref', 'refs/heads/main', git('-C', tree, 'rev-parse', 'HEAD'));
    origin('worktree', 'remove', '--force', tree);
    delete state.moveOnRefuse;
    save();
    process.exit(1);
  }
  if ((state.refuse || []).includes(n) || merged(n) || !args.includes('sha=' + head)) process.exit(1);
  const dir = process.env.ORIGIN + '-merge-' + n;
  origin('worktree', 'add', '-q', '--detach', dir, 'main');
  git('-C', dir, 'merge', '-q', '--squash', head);
  git('-C', dir, 'commit', '-qm', 'Squash #' + n);
  origin('update-ref', 'refs/heads/main', git('-C', dir, 'rev-parse', 'HEAD'));
  origin('worktree', 'remove', '--force', dir);
  state.merged = [...(state.merged || []), n];
  if ((state.errorAfterMerge || []).includes(n)) { save(); process.exit(1); }
}
// Only the run dispatched on the batch answers. Each look takes the next of batchSuite, and the last one stays.
else if (line.startsWith('run list -w node.yml')) {
  const runs = state.batchSuite || [{ status: 'completed', conclusion: 'success' }];
  const asked = line.includes(' -b swift-batch/') && line.includes(' -e workflow_dispatch ');
  out(asked ? [{ url: 'https://run.invalid/node', ...(runs.length > 1 ? runs.shift() : runs[0]) }] : []);
}
else if (line.startsWith('run list') && line.includes(' -b main ')) out(state.nightlies || []);
else if (line.startsWith('run list')) out(state.lost ? [] : [{ databaseId: 1, status: state.status || 'completed', conclusion: state.conclusion, attempt: 2, url: 'https://run.invalid/1', createdAt: state.createdAt }]);
else if (line.startsWith('run view') && line.endsWith('--json jobs')) out({ jobs: [{ name: 'mac-shots', status: state.status === 'queued' ? 'queued' : 'in_progress' }] });
else if (line.startsWith('run rerun')) state.reruns = [...(state.reruns || []), args[3] === '--job' ? args[2] + ' job ' + args[4] : args[2]];
else if (line.includes('/annotations')) out((state.annotations || {})[args[1].split('/')[4]] || []);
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
else if (label && label[3]) state.labels[label[1]] = [...new Set([...state.labels[label[1]], label[3]])];
else if (label) state.labels[label[1]] = state.labels[label[1]].filter(l => l !== label[2]);
save();
`;

function fakeRepo(t, prs, base = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'swift-batch-test-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const clone = path.join(dir, 'clone'), stateFile = path.join(dir, 'gh.json');
  fs.mkdirSync(path.join(dir, 'path'));
  fs.writeFileSync(path.join(dir, 'path/gh'), FAKE_GH, { mode: 0o755 });
  fs.writeFileSync(stateFile, JSON.stringify({ labels: Object.fromEntries(Object.keys(prs).map(n => [n, ['swift-ready']])), comments: {}, dispatched: [] }));
  const env = { ...process.env, PATH: `${path.join(dir, 'path')}${path.delimiter}${process.env.PATH}`, FAKE_GH: stateFile, ORIGIN: path.join(dir, 'origin'), SWIFT_BATCH_SUITE_PAUSE: '0',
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
    'apple/Shared.swift': 'a\n\n\n\n\nz\n', 'apple/notes.md': 'a\n\n\n\n\nz\n', ...base });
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
  // Someone else's commit reaching main after the batch started.
  const moveMain = files => { commit(files); git('push', '-q', 'origin', 'main'); };
  return { git, commit, script, step, age, branches, moveMain };
}
const batchCommit = comment => comment.match(/batch commit is (\w+)/)[1];

test('a batch runs the smoke sets once and merges every PR in it, in stack order', t => {
  const { step, branches } = fakeRepo(t, {
    348: { 'apple/GhostShellKit/A.swift': 'a\n', 'apple/Shared.swift': 'a\n\n\n\n\nz 348\n' },
    377: { 'apple/GhostShelliPhone/B.swift': 'b\n' },
    438: { 'apple/Shared.swift': 'a 438\n\n\n\n\nz\n' },
  });
  const first = step();
  assert.deepEqual(first.dispatched, ['swift-batch/smoke-348-377-438 smoke=true']);
  assert.deepEqual(first.node, ['swift-batch/smoke-348-377-438']);

  const passed = step('success');
  assert.deepEqual(passed.merged, ['348', '377', '438']);
  assert.deepEqual(passed.labels, { 348: ['swift-passed'], 377: ['swift-passed'], 438: ['swift-passed'] });
  assert.match(passed.comments[438], /batch with #348, #377, #438 passed: https:\/\/run\.invalid\/1\. This PR is merged into main\./);
  assert.deepEqual(passed.onMain, ['node.yml after Squash #348', 'node.yml after Squash #377', 'node.yml after Squash #438',
    'swift-nightly.yml after Squash #438', 'swift.yml after Squash #438']);
  assert.equal(passed.dispatched.length, 1);
  assert.deepEqual(branches(), []);
});

test('a merge that changes no Swift file starts no Swift run on main', t => {
  const { step } = fakeRepo(t, { 348: { 'ui.txt': 'u\n' } });
  step();
  assert.deepEqual(step('success').onMain, ['node.yml after Squash #348', 'swift-nightly.yml after Squash #348']);
});

test("a PR whose Swift file main changed is left unmerged and goes first in the next batch", t => {
  const { git, step, moveMain } = fakeRepo(t, {
    300: { 'apple/GhostShellKit/C.swift': 'c\n' },
    348: { 'apple/Shared.swift': 'a\n\n\n\n\nz 348\n' },
    377: { 'apple/GhostShelliPhone/B.swift': 'b\n' },
  });
  step(undefined, { labels: { 300: [], 348: ['swift-ready'], 377: ['swift-ready'] } });
  moveMain({ 'apple/Shared.swift': 'a main\n\n\n\n\nz\n' });
  const passed = step('success', { labels: { 300: ['swift-ready'], 348: ['swift-ready'], 377: ['swift-ready'] } });
  assert.deepEqual(passed.merged, ['377']);
  assert.deepEqual(passed.labels[348], ['swift-ready']);
  assert.match(passed.comments[348], /^🔁 [^]*no longer match what batch commit \w+ tested: apple\/Shared\.swift\. It goes first/);
  assert.equal(passed.dispatched.at(-1), 'swift-batch/smoke-348-300 smoke=true');
  // The new batch is stacked on the main that has this step's merge.
  git('fetch', '-q', 'origin');
  git('merge-base', '--is-ancestor', 'origin/main', 'origin/swift-batch/smoke-348-300');
});

test('a change on main to markdown under apple/ does not stop the merge', t => {
  const { step, moveMain } = fakeRepo(t, { 348: { 'apple/notes.md': 'a 348\n\n\n\n\nz\n' } });
  step();
  moveMain({ 'apple/notes.md': 'a\n\n\n\n\nz main\n' });
  assert.deepEqual(step('success').merged, ['348']);
});

// A small parity ledger, with rows numbered from 1.1 and a Pass log entry per note.
const ledger = ({ rows, notes = [] }) => ['# Ledger', '', '- **Rows.** stale.', '', '| # | Item | Status | Notes |', '|---|---|---|---|',
  ...rows.map(([status, note], i) => `| 1.${i + 1} | Item ${i + 1} | ${status} | ${note} |`), '', '## Pass log', '', ...notes.flatMap(n => [n, '']), 'End.', ''].join('\n');
// The file a diff3 merge leaves when both sides changed it.
const conflicted = (base, ours, theirs) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'swift-batch-docs-'));
  const files = Object.entries({ base, ours, theirs }).map(([name, text]) => { fs.writeFileSync(path.join(dir, name), text); return path.join(dir, name); });
  try { execFileSync('git', ['merge-file', '-p', '--diff3', files[1], files[0], files[2]], { encoding: 'utf8' }); assert.fail('expected a conflict'); }
  catch (e) { if (!e.stdout) throw e; return e.stdout; } finally { fs.rmSync(dir, { recursive: true, force: true }); }
};
const rowsOf = text => text.split('\n').filter(l => /^\| 1\.\d+ \|/.test(l));

test('a ledger conflict keeps both sides\' rows, merges a row cell by cell and recounts the Rows line', () => {
  const base = ledger({ rows: [['missing', 'a'], ['missing', 'b'], ['direct', 'c']] });
  const ours = ledger({ rows: [['direct', 'a'], ['missing', 'b'], ['direct', 'c ours'], ['partial', 'new ours']], notes: ['Ours ran.'] });
  const theirs = ledger({ rows: [['missing', 'a'], ['direct', 'b'], ['partial', 'c']], notes: ['Theirs ran.'] });
  const merged = mergeDocs(conflicted(base, ours, theirs));
  assert.deepEqual(rowsOf(merged), ['| 1.1 | Item 1 | direct | a |', '| 1.2 | Item 2 | direct | b |', '| 1.3 | Item 3 | partial | c ours |',
    '| 1.4 | Item 4 | partial | new ours |']);
  assert.match(merged, /^- \*\*Rows\.\*\* 4: direct 2, partial 2\.$/m);
  assert.equal(merged.match(/^- \*\*Rows/gm).length, 1);
  assert.match(merged, /Ours ran\.\n\nTheirs ran\.\n\nEnd\./);
  assert.doesNotMatch(merged, /^(<<<<<<<|=======|>>>>>>>)/m);
});

test('a ledger conflict that both sides made in one cell, or one new row id, leaves the PR out', () => {
  const base = ledger({ rows: [['missing', 'a'], ['missing', 'b']] });
  assert.equal(mergeDocs(conflicted(base, ledger({ rows: [['direct', 'a'], ['missing', 'b']] }), ledger({ rows: [['partial', 'a'], ['missing', 'b']] }))), null);
  assert.equal(mergeDocs(conflicted(base, ledger({ rows: [['missing', 'a'], ['missing', 'b'], ['direct', 'ours']] }),
    ledger({ rows: [['missing', 'a'], ['missing', 'b'], ['direct', 'theirs']] }))), null);
  assert.equal(mergeDocs('a file one side deleted, with no markers\n'), null);
});

test('a batch of two PRs that edit one ledger keeps both PRs and both sides\' rows, and the batch\'s side of other docs', t => {
  const base = { 'docs/parity.md': ledger({ rows: [['missing', 'a'], ['missing', 'b']] }), 'docs/guide.md': 'Run it.\n' };
  const { git, step } = fakeRepo(t, {
    348: { 'apple/GhostShellKit/A.swift': 'a\n', 'docs/guide.md': 'Run it with npm.\n',
      'docs/parity.md': ledger({ rows: [['direct', 'a'], ['missing', 'b'], ['partial', 'new 348']] }) },
    377: { 'apple/GhostShellKit/B.swift': 'b\n', 'docs/guide.md': 'Run it with node.\n', 'docs/parity.md': ledger({ rows: [['missing', 'a'], ['translated', 'b']] }) },
  }, base);
  const first = step();
  assert.deepEqual(first.dispatched, ['swift-batch/smoke-348-377 smoke=true']);
  assert.deepEqual(first.labels, { 348: ['swift-ready'], 377: ['swift-ready'] });
  git('fetch', '-q', 'origin');
  const batched = git('show', 'origin/swift-batch/smoke-348-377:docs/parity.md');
  assert.deepEqual(rowsOf(batched), ['| 1.1 | Item 1 | direct | a |', '| 1.2 | Item 2 | translated | b |', '| 1.3 | Item 3 | partial | new 348 |']);
  assert.match(batched, /^- \*\*Rows\.\*\* 3: direct 1, translated 1, partial 1\.$/m);
  assert.equal(git('show', 'origin/swift-batch/smoke-348-377:docs/guide.md'), 'Run it with npm.');
});

test('a batch keeps two PRs whose only clash is in a doc that is not a ledger, with the batch\'s side of it', t => {
  const { git, step } = fakeRepo(t, {
    348: { 'apple/GhostShellKit/A.swift': 'a\n', 'docs/guide.md': 'Run it with npm.\n' },
    377: { 'apple/GhostShellKit/B.swift': 'b\n', 'docs/guide.md': 'Run it with node.\n' },
  }, { 'docs/guide.md': 'Run it.\n' });
  assert.deepEqual(step().dispatched, ['swift-batch/smoke-348-377 smoke=true']);
  git('fetch', '-q', 'origin');
  assert.equal(git('show', 'origin/swift-batch/smoke-348-377:docs/guide.md'), 'Run it with npm.');
});

test('a batch leaves out a PR whose ledger edit clashes with one ahead of it in a cell, with the usual conflict comment', t => {
  const base = { 'docs/parity.md': ledger({ rows: [['missing', 'a'], ['missing', 'b']] }) };
  const { step } = fakeRepo(t, {
    348: { 'apple/GhostShellKit/A.swift': 'a\n', 'docs/parity.md': ledger({ rows: [['direct', 'a'], ['missing', 'b']] }) },
    377: { 'apple/GhostShellKit/B.swift': 'b\n', 'docs/parity.md': ledger({ rows: [['partial', 'a'], ['missing', 'b']] }) },
  }, base);
  const first = step();
  assert.deepEqual(first.dispatched, ['swift-batch/smoke-348 smoke=true']);
  assert.deepEqual(first.labels, { 348: ['swift-ready'], 377: ['swift-failed'] });
  assert.match(first.comments[377], /^❌ This PR conflicts with main or with #348, which went in the batch ahead of it, in docs\/parity\.md\. Rebase it on main/);
});

test('a PR the batch cannot merge is handed back to its session with the check to run', t => {
  const { git, commit, script, step, moveMain } = fakeRepo(t, {
    348: { 'apple/GhostShellKit/A.swift': 'a\n' },
    377: { 'apple/GhostShelliPhone/B.swift': 'b\n' },
    400: { 'ui.txt': 'pr\n' },
    410: { 'apple/GhostShellKit/D.swift': 'd\n' },
    438: { 'apple/GhostShellKit/E.swift': 'e\n' },
  });
  step();
  git('checkout', '-q', 'pr-377');
  commit({ 'late.txt': 'late\n' });
  git('push', '-qf', 'origin', 'HEAD:refs/pull/377/head');
  git('checkout', '-q', 'main');
  moveMain({ 'ui.txt': 'main\n' });

  const passed = step('success', { refuse: ['348', '410'] });
  assert.deepEqual(passed.merged, ['438']);
  assert.deepEqual(passed.labels, Object.fromEntries(['348', '377', '400', '410', '438'].map(n => [n, ['swift-passed']])));
  const why = { 348: /GitHub refused the merge/, 377: /its head moved to \w{8}/, 400: /it conflicts with main/, 410: /GitHub refused the merge/ };
  for (const [n, reason] of Object.entries(why)) {
    assert.match(passed.comments[n], reason, n);
    assert.match(passed.comments[n], /Merge #348, #377, #400, #410 in that order\. This PR's batch commit is \w+, so run `node bin\/swift-batch\.mjs check/, n);
  }

  git('checkout', '-q', 'pr-348');
  git('pull', '-q', '--rebase', 'origin', 'main');
  git('push', '-qf', 'origin', 'HEAD:refs/pull/348/head');
  script('check', '348', batchCommit(passed.comments[348]));
});

test("a batch whose Node run failed merges nothing and hands every PR back, naming the run", t => {
  const { step } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' }, 377: { 'ui.txt': 'u\n' } });
  step();
  const passed = step('success', { batchSuite: [{ status: 'completed', conclusion: 'failure' }] });
  assert.equal(passed.merged, undefined);
  assert.deepEqual(passed.labels, { 348: ['swift-passed'], 377: ['swift-passed'] });
  for (const n of [348, 377]) assert.match(passed.comments[n], /the Node suite on the batch didn't pass: https:\/\/run\.invalid\/node\./);
});

test('a batch waits for its Node run to finish before it merges', t => {
  const { step } = fakeRepo(t, { 348: { 'ui.txt': 'u\n' } });
  step();
  const waiting = { status: 'in_progress', conclusion: '' };
  assert.deepEqual(step('success', { batchSuite: [waiting, waiting, { status: 'completed', conclusion: 'success' }] }).merged, ['348']);
});

test('a PR that lost swift-ready has left the batch, so it is not merged', t => {
  const { step } = fakeRepo(t, { 348: { 'ui.txt': 'u\n' }, 377: { 'other.txt': 'o\n' } });
  step();
  const passed = step('success', { labels: { 348: [], 377: ['swift-ready'] } });
  assert.deepEqual(passed.merged, ['377']);
  assert.deepEqual(passed.labels[348], []);
  assert.equal(passed.comments[348], undefined);
});

test('a refused merge checks the Swift files again, and requeues the PR when main changed them', t => {
  const { step } = fakeRepo(t, { 348: { 'apple/Shared.swift': 'a\n\n\n\n\nz 348\n' } });
  step();
  const passed = step('success', { moveOnRefuse: { n: '348', file: 'apple/Shared.swift', text: 'a main\n\n\n\n\nz\n' } });
  assert.equal(passed.merged, undefined);
  assert.deepEqual(passed.labels[348], ['swift-ready']);
  assert.match(passed.comments[348], /^🔁 [^]*apple\/Shared\.swift/);
});

test('a merge that went through but answered with an error counts as merged', t => {
  const { step } = fakeRepo(t, { 348: { 'ui.txt': 'u\n' } });
  step();
  const passed = step('success', { errorAfterMerge: ['348'] });
  assert.match(passed.comments[348], /This PR is merged into main/);
  assert.deepEqual(passed.onMain, ['node.yml after Squash #348', 'swift-nightly.yml after Squash #348']);
});

test('a step that dies after a merge reports it on the next one, and merges nothing twice', t => {
  const { step, branches } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' }, 377: { 'ui.txt': 'u\n' } });
  step();
  assert.throws(() => step('success', { dieOn: 'node.yml' }));
  const after = step('success');
  assert.deepEqual(after.merged, ['348', '377']);
  assert.deepEqual(after.labels, { 348: ['swift-passed'], 377: ['swift-passed'] });
  assert.match(after.comments[348], /This PR is merged into main/);
  assert.deepEqual(after.onMain.slice(-2), ['swift-nightly.yml after Squash #377', 'swift.yml after Squash #377']);
  assert.deepEqual(branches(), []);
});

test("a PR merges only on the batched head, with the batch's Node suite green, when the run still counts", () => {
  const ok = { head: 'a'.repeat(40), batched: 'a'.repeat(40), suite: { status: 'completed', conclusion: 'success' } };
  assert.deepEqual(mergeVerdict(ok), { merge: true });
  assert.deepEqual(mergeVerdict({ ...ok, changed: ['apple/A.swift'] }), { requeue: ['apple/A.swift'] });
  assert.match(mergeVerdict({ ...ok, conflicts: true }).handBack, /conflicts with main/);
  assert.match(mergeVerdict({ ...ok, head: 'b'.repeat(40) }).handBack, /head moved to bbbbbbbb/);
  assert.match(mergeVerdict({ ...ok, suite: undefined }).handBack, /Node suite on the batch never started/);
  assert.match(mergeVerdict({ ...ok, suite: { status: 'in_progress', conclusion: '' } }).handBack, /Node suite on the batch hadn't finished/);
  assert.match(mergeVerdict({ ...ok, suite: { status: 'completed', conclusion: 'skipped' } }).handBack, /Node suite on the batch didn't pass/);
  assert.match(mergeVerdict({ ...ok, base: 'other' }).handBack, /targets other, not main/);
});

test('a dispatched Node suite run tests the last commit on main, and elsewhere what changed since main', t => {
  const node = read('.github/workflows/node.yml');
  const block = node.slice(node.indexOf('      - id: diff\n'));
  const script = block.slice(block.indexOf('        run: |\n') + 15, block.indexOf('\n  #')).replace(/^ {10}/gm, '');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'node-changes-test-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const env = { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@example.invalid', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@example.invalid' };
  const git = (...args) => execFileSync('git', args, { cwd: dir, env });
  const commit = (file, text) => {
    fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), text);
    git('add', file);
    git('commit', '-qm', file);
  };
  git('init', '-qb', 'main');
  commit('bin/test.mjs', "const MAC_ONLY = [\n  'a.test.mjs',\n];\n");
  commit('docs/a.md', 'a\n');
  const mac = ref => {
    const output = path.join(dir, 'output');
    fs.writeFileSync(output, '');
    execFileSync('bash', ['-e', '-c', script], { cwd: dir, env: { ...env, EVENT: 'workflow_dispatch', GITHUB_REF: ref, MAIN: 'main', GITHUB_OUTPUT: output } });
    return fs.readFileSync(output, 'utf8').trim();
  };
  assert.equal(mac('refs/heads/main'), 'mac=false');
  // With no main to count from, it runs.
  assert.equal(mac('refs/heads/a-branch'), 'mac=true');
  git('update-ref', 'refs/remotes/origin/main', 'HEAD');
  commit('docs/b.md', 'b\n');
  assert.equal(mac('refs/heads/a-branch'), 'mac=false');
  commit('ui.js', 'u\n');
  commit('docs/c.md', 'c\n');
  assert.equal(mac('refs/heads/a-branch'), 'mac=true');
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
  assert.deepEqual(passed.merged, ['348']);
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
  assert.deepEqual(lost.node, ['swift-batch/smoke-348', 'swift-batch/smoke-348']);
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
  // A job over its time limit also leaves the run cancelled, and gets its rerun.
  const late = [{ ...byHand[0], id: 5 }];
  const annotations = { 5: [{ message: 'The job has exceeded the maximum execution time of 45m0s' }] };
  assert.deepEqual(step(undefined, { nightlies: night('cancelled'), jobs: late, annotations, reruns: [] }).reruns, ['7']);
});

test('a step retries one job GitHub dropped beside a job that failed twice, then opens the issue', t => {
  const { script, step } = fakeRepo(t, {});
  const night = attempt => [{ databaseId: 7, status: 'completed', conclusion: 'failure', attempt, displayTitle: NIGHTLY_TITLE,
    url: 'https://github.com/o/r/actions/runs/7', headSha: 'sha7', createdAt: '2026-12-27T12:30:00Z' }];
  const jobs = [{ id: 3, name: 'iphone-shots (se, light)', conclusion: 'failure', steps: [{ conclusion: 'failure' }] },
    { id: 4, name: 'mac-shots', conclusion: 'cancelled', steps: [] }];
  assert.deepEqual(step(undefined, { nightlies: night(2), jobs }).reruns, ['7 job 4']);
  assert.match(script('nightly'), /failed, waiting to retry a job no runner took/);
  const after = step(undefined, { nightlies: night(5), jobs, reruns: [] });
  assert.deepEqual(after.reruns, []);
  assert.match(after.issues[0].body, /- mac-shots: never ran, as no runner took it/);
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

  // Markdown under apple/ is never built.
  commit('apple/README.md', 'pr\n');
  assert.deepEqual(changedSinceRun({ tested: git('rev-parse', 'HEAD~1'), head: 'pr', base: 'main', paths, cwd: dir }), []);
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
  // A batch run's label only starts with ghostshell-mac.
  assert.match(block, /^ {4}if: startsWith\(needs\.runner\.outputs\.label, 'ghostshell-mac'\) && /m);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mac-watch-idle-'));
  // The fake gh runs the script's own --jq. Both runs show as queued, so a list filtered to another status is empty.
  fs.writeFileSync(path.join(dir, 'gh'), `#!/bin/bash
if [[ "$1" == workflow || "$1" == run ]]; then echo "started: $*"; exit; fi
case "$2" in
  */actions/runs/*/jobs*) id=\${2#*/actions/runs/}; cat "${dir}/\${id%%/*}.json" ;;
  *branch=b*) cat "${dir}/branch.json" ;;
  *status=*) echo '{"workflow_runs":[]}' ;;
  *) echo '{"workflow_runs":[{"id":1,"status":"queued"},{"id":2,"status":"queued"},{"id":3,"status":"completed"}]}' ;;
esac | jq -r "$4"
`, { mode: 0o755 });
  fs.writeFileSync(path.join(dir, 'timeout'), '#!/bin/sh\nshift; exec "$@"\n', { mode: 0o755 });
  // Each sleep moves bash's clock on at once, and the watch ends after 40 minutes.
  const clock = 'sleep() { SECONDS=$((SECONDS + $1)); (( SECONDS < 2400 )) || exit 0; }\n';
  const watch = (own, other, waiting = [], { ownLabel = 'ghostshell-mac', otherLabel = 'ghostshell-mac' } = {}) => {
    const jobs = (statuses, label) => JSON.stringify({ jobs: statuses.map(status => ({ status, labels: [label] })) });
    fs.writeFileSync(path.join(dir, '1.json'), jobs(own, ownLabel));
    fs.writeFileSync(path.join(dir, '2.json'), jobs(other, otherLabel));
    // The branch's runs: this one, an older finished one, and any newer ones waiting behind it.
    const branch = [{ id: 1, status: 'queued' }, { id: 0, status: 'completed' }, { id: 9, status: 'in_progress', display_title: 'Swift app nightly' }, ...waiting.map(id => ({ id, status: 'pending' }))];
    fs.writeFileSync(path.join(dir, 'branch.json'), JSON.stringify({ workflow_runs: branch }));
    return execFileSync('bash', ['-c', clock + script], { env: { ...process.env, PATH: `${dir}:${process.env.PATH}`,
      GITHUB_REPOSITORY: 'o/r', GITHUB_RUN_ID: '1', GITHUB_REF_NAME: 'b', GITHUB_EVENT_NAME: 'push' }, encoding: 'utf8', timeout: 20_000 });
  };
  assert.doesNotMatch(watch(['queued'], ['queued', 'in_progress']), /started:/);
  assert.doesNotMatch(watch(['queued', 'in_progress'], ['queued']), /started:/);
  assert.match(watch(['queued'], ['queued', 'completed']), /started: workflow run swift\.yml --ref b -R o\/r -f runner=github$/m);
  // A restart would drop a run started by hand that waits behind this one, so this run stops for it instead.
  const stopped = watch(['queued'], ['queued', 'completed'], [4]);
  assert.match(stopped, /started: run cancel 1 -R o\/r$/m);
  assert.doesNotMatch(stopped, /started: workflow run/);
  // The concurrency rule knows the watcher's restart by its actor, which only this job's token gives it.
  assert.match(block, /^ {10}GH_TOKEN: \$\{\{ github\.token \}\}$/m);
  const batch = 'ghostshell-mac-batch';
  assert.doesNotMatch(watch(['queued'], ['in_progress'], [], { otherLabel: batch }), /started:/);
  assert.match(watch(['queued'], ['queued'], [], { ownLabel: batch }), /started:/);
  fs.rmSync(dir, { recursive: true, force: true });
});
