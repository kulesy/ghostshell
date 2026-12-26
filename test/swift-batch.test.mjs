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
  const needs = Object.fromEntries([...workflow.matchAll(/^ {2}([\w-]+):\n {4}needs: \[runner, ([\w-]+)\]$/gm)].map(m => [m[1], m[2]]));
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
