// Run with `npm test`. A passed Swift run still counts after a rebase when main touched none of the PR's Swift files.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { NEEDS, NEXT_STEP_JOB, changedSinceRun, isSwift, onlyDropped, onlyKnownFailures, parseBatch, rerunsFailed, swiftPaths } from '../bin/swift-batch.mjs';

const workflow = fs.readFileSync(new URL('../.github/workflows/swift.yml', import.meta.url), 'utf8');
const paths = swiftPaths(workflow);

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

test('a batch branch name holds its phase and PRs', () => {
  assert.deepEqual(parseBatch('swift-batch/iphone-344-351'), { branch: 'swift-batch/iphone-344-351', phase: 'iphone', prs: ['344', '351'] });
  assert.equal(parseBatch('swift-batch/mac-'), null);
  assert.equal(parseBatch('swift-passed/344-351'), null);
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
else if (line.startsWith('run list')) out([{ databaseId: 1, status: 'completed', conclusion: state.conclusion, attempt: 2, url: 'https://run.invalid/1' }]);
else if (line.includes('/attempts/')) out({ jobs: [{ name: 'shots', conclusion: 'failure', steps: [{ conclusion: 'failure' }] }] });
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
  const step = conclusion => {
    fs.writeFileSync(stateFile, JSON.stringify({ ...state(), conclusion }));
    script('auto');
    return state();
  };
  return { git, script, step };
}
const batchCommit = comment => comment.match(/batch commit is (\w+)/)[1];

test('a PR that skips the iPhone run passes and merges after the Mac run, ahead of the iPhone PRs it was batched with', t => {
  const { git, script, step } = fakeRepo(t, {
    348: { 'apple/GhostShellKit/A.swift': 'a\n', 'apple/Shared.swift': 'a\n\n\n\n\nz 348\n' },
    377: { 'apple/GhostShelliPhone/B.swift': 'b\n' },
    438: { 'apple/Shared.swift': 'a 438\n\n\n\n\nz\n' },
  });
  assert.deepEqual(step().dispatched, ['swift-batch/mac-438-348-377 mac=true']);

  const mac = step('success');
  assert.deepEqual(mac.labels, { 348: ['swift-ready'], 377: ['swift-ready'], 438: ['swift-passed'] });
  assert.match(mac.comments[438], /batch with #438 passed/);
  assert.doesNotMatch(mac.comments[438], /in that order/);
  assert.deepEqual(mac.dispatched.slice(1), ['swift-batch/iphone-348-377 iphone=true']);

  // The Mac-only PR merges while the iPhone run goes, and the PRs behind it still pass their check.
  script('check', '438', batchCommit(mac.comments[438]));
  git('merge', '-q', '--squash', 'pr-438');
  git('commit', '-qm', 'Squashed 438');
  git('push', '-q', 'origin', 'main');
  const iphone = step('success');
  assert.deepEqual(iphone.labels, { 348: ['swift-passed'], 377: ['swift-passed'], 438: ['swift-passed'] });
  assert.match(iphone.comments[377], /batch with #438, #348, #377 passed: .* Merge them in that order/);
  assert.equal(iphone.dispatched.length, 2);
  git('checkout', '-q', 'pr-348');
  git('rebase', '-q', 'main');
  git('push', '-qf', 'origin', 'HEAD:refs/pull/348/head');
  script('check', '348', batchCommit(iphone.comments[348]));
});

test('a batch whose PRs all need the iPhone run stays together until it ends', t => {
  const { step } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' }, 377: { 'apple/GhostShelliPhone/B.swift': 'b\n' } });
  step();
  const mac = step('success');
  assert.deepEqual(mac.labels, { 348: ['swift-ready'], 377: ['swift-ready'] });
  assert.deepEqual(mac.dispatched, ['swift-batch/mac-348-377 mac=true', 'swift-batch/iphone-348-377 iphone=true']);
  const iphone = step('success');
  assert.deepEqual(iphone.labels, { 348: ['swift-passed'], 377: ['swift-passed'] });
  assert.match(iphone.comments[348], /batch with #348, #377 passed/);
});

test('an iPhone PR that failed on top of a Mac-only PR runs alone before it gets the blame', t => {
  const { step } = fakeRepo(t, { 348: { 'apple/GhostShellKit/A.swift': 'a\n' }, 438: { 'apple/Shared.swift': 'm\n' } });
  step();
  step('success');
  const mixed = step('failure');
  assert.deepEqual(mixed.labels[348], ['swift-ready']);
  assert.equal(mixed.dispatched.at(-1), 'swift-batch/mac-348 mac=true');
  step('success');
  const alone = step('failure');
  assert.deepEqual(alone.labels[348], ['swift-failed']);
  assert.match(alone.comments[348], /failed with only this PR in it/);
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
