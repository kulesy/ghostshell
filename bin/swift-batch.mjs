// Batches the PRs labelled swift-ready onto one Swift smoke run and squash merges them when it passes, watches the
// nightly run on main, and says whether a passed Swift run still counts for a PR after a rebase. See Shipping in
// CLAUDE.md, https://github.com/kulesy/ghostshell/issues/407 and https://github.com/kulesy/ghostshell/issues/478.
//   node bin/swift-batch.mjs auto                  one step of the batch and the nightly, run by .github/workflows/swift-batch.yml
//   node bin/swift-batch.mjs nightly               where the latest nightly run stands, changing nothing
//   node bin/swift-batch.mjs check <pr> <commit>   the commit the passed run tested, or the PR's batch commit
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const run = (cmd, args, cwd = ROOT) => execFileSync(cmd, args, { cwd, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'] }).trim();
const git = (args, cwd) => run('git', args, cwd);
const gh = args => run('gh', args);
const lines = text => text.split('\n').filter(Boolean);

// The Swift files are the paths that start a Swift app run on push.
export function swiftPaths(workflow) {
  const block = workflow.match(/^ {2}push:\n {4}paths:\n((?: {6}- .*\n)+)/m);
  if (!block) throw new Error('No push paths in .github/workflows/swift.yml');
  const paths = lines(block[1]).map(line => line.trim().slice(2).replace(/^'|'$/g, ''));
  const odd = paths.find(p => p.includes('*') && !/^[^*]+\/\*\*$/.test(p));
  if (odd) throw new Error(`swift-batch only understands exact paths and folder/**, not ${odd}`);
  return paths;
}

export const isSwift = (file, paths) => paths.some(p => (p.endsWith('/**') ? file.startsWith(p.slice(0, -2)) : file === p));

// The PR's own Swift files that differ between the tested commit and its head. None means the run still counts.
export function changedSinceRun({ tested, head, base, paths, cwd = ROOT }) {
  // Markdown under apple/ is never built, so a change to it leaves the run standing.
  const mine = new Set(lines(git(['diff', '--name-only', `${base}...${head}`], cwd))
    .filter(f => isSwift(f, paths) && !/^apple\/.*\.md$/.test(f)));
  return lines(git(['diff', '--name-only', tested, head], cwd)).filter(f => mine.has(f));
}

// A batch branch is swift-batch/smoke-<pr>-<pr>..., and its name is the batch's whole state. mac and iphone are the
// phases of batches started before the smoke run, which still finish.
export function parseBatch(branch) {
  const m = branch.match(/^swift-batch\/(smoke|mac|iphone)-(\d+(?:-\d+)*)$/);
  return m && { branch, phase: m[1], prs: m[2].split('-') };
}

const fetchPr = n => {
  git(['fetch', '-q', 'origin', `pull/${n}/head`]);
  return git(['rev-parse', 'FETCH_HEAD']);
};
const filesOf = head => lines(git(['diff', '--name-only', `origin/main...${head}`]));
const paths = () => swiftPaths(fs.readFileSync(path.join(ROOT, '.github/workflows/swift.yml'), 'utf8'));
const fail = message => { console.error(message); process.exit(1); };
const push = (sha, branch) => git(['push', '-q', '--force', 'origin', `${sha}:refs/heads/${branch}`]);
const remove = branch => git(['push', '-q', 'origin', '--delete', branch]);
// The Node run too, because the token's push of the batch branch starts none, so nothing else tests the PRs together.
const dispatch = branch => {
  gh(['workflow', 'run', 'node.yml', '--ref', branch]);
  gh(['workflow', 'run', 'swift.yml', '--ref', branch, '-f', 'smoke=true']);
};
// REST, because gh pr edit's GraphQL call can fail on the workflow's token.
const relabel = (n, add) => {
  gh(['api', '-X', 'POST', `repos/{owner}/{repo}/issues/${n}/labels`, '-f', `labels[]=${add}`]);
  for (const old of ['swift-ready', 'swift-passed', 'swift-failed'].filter(l => l !== add)) {
    try { gh(['api', '-X', 'DELETE', `repos/{owner}/{repo}/issues/${n}/labels/${old}`]); } catch {} // already gone
  }
};
// NOTE: [28 Dec 2026] EK - lib/batch-labels.mjs matches these labels, the github-actions author and the start of the
// conflict comment below, so change them together.
const drop = (n, why) => { gh(['pr', 'comment', n, '--body', `❌ ${why}`]); relabel(n, 'swift-failed'); };

// A ledger row, in the parity table or its Differences, is keyed by its id.
const rowId = line => line.match(/^\| (P?\d+\.\d+[a-z]*) \|/)?.[1];

// The side that changed a value, or null when both changed it differently. A missing row is undefined.
const pick3 = (base, ours, theirs) => (ours === theirs || theirs === base ? ours : ours === base ? theirs : null);
// A row both sides changed merges cell by cell, as two PRs often touch different cells of one row.
function mergeRow(base, ours, theirs) {
  const one = pick3(base, ours, theirs);
  if (one !== null || [base, ours, theirs].includes(undefined)) return one;
  const [b, o, t] = [base, ours, theirs].map(l => l.split(' | '));
  if (o.length !== b.length || t.length !== b.length) return null;
  const cells = b.map((c, i) => pick3(c, o[i], t[i]));
  return cells.includes(null) ? null : cells.join(' | ');
}

// One diff3 hunk merged row by row: a row takes the side that changed it, and other lines keep what either side added
// and lose what either side removed. Returns null when both sides changed one cell differently.
function mergeHunk(base, ours, theirs) {
  const rows = list => new Map(list.filter(rowId).map(l => [rowId(l), l]));
  const [b, o, t] = [base, ours, theirs].map(rows);
  const take = new Map();
  for (const id of new Set([...b.keys(), ...o.keys(), ...t.keys()])) {
    const row = mergeRow(b.get(id), o.get(id), t.get(id));
    if (row === null) return null;
    take.set(id, row);
  }
  const count = (list, l) => list.filter(m => m === l).length;
  const keep = new Map();
  for (const l of new Set([...ours, ...theirs].filter(l => !rowId(l)))) {
    keep.set(l, Math.max(0, count(ours, l) + count(theirs, l) - count(base, l)));
  }
  const out = [];
  const add = (l, at = out.length) => {
    const id = rowId(l);
    if (id ? take.get(id) === undefined || out.some(m => rowId(m) === id) : !keep.get(l)) return false;
    if (!id) keep.set(l, keep.get(l) - 1);
    out.splice(at, 0, id ? take.get(id) : l);
    return true;
  };
  for (const l of ours) add(l);
  // What only theirs has goes after the last row theirs shares with the result, or at the end.
  let at = out.length;
  for (const l of theirs) {
    const id = rowId(l), found = id ? out.findIndex(m => rowId(m) === id) : -1;
    if (found >= 0) at = found + 1;
    else if (add(l, at)) at++;
  }
  return out;
}

// Resolves a docs file left with diff3 conflict markers, and recounts a ledger's Rows line the way
// test/apple-parity.test.mjs counts it. Returns null when it can't, so the PR is left out of the batch.
export function mergeDocs(text) {
  const out = [];
  let hunk = null, merged = false;
  for (const l of text.split('\n')) {
    if (!hunk && l.startsWith('<<<<<<< ')) hunk = { part: 'ours', ours: [], base: [], theirs: [] };
    else if (hunk && l.startsWith('||||||| ')) hunk.part = 'base';
    else if (hunk && l === '=======') hunk.part = 'theirs';
    else if (hunk && l.startsWith('>>>>>>> ')) {
      const rows = mergeHunk(hunk.base, hunk.ours, hunk.theirs);
      if (!rows) return null;
      out.push(...rows);
      hunk = null;
      merged = true;
    } else (hunk ? hunk[hunk.part] : out).push(l);
  }
  // No markers means a conflict this can't read, such as a file one side deleted.
  if (hunk || !merged) return null;
  const ids = out.map(rowId).filter(Boolean);
  if (new Set(ids).size !== ids.length) return null;
  const header = out.findIndex(l => l.startsWith('- **Rows.** '));
  if (header < 0) return out.join('\n');
  const counts = {};
  for (const [, status] of out.join('\n').matchAll(/^\| P?\d+\.\d+ \| [^|]+ \| (\w+) \|/gm)) counts[status] = (counts[status] ?? 0) + 1;
  const order = [...out[header].matchAll(/(\w+) \d+/g)].map(m => m[1]).filter(s => counts[s]);
  const statuses = [...new Set([...order, ...Object.keys(counts)])];
  const total = Object.values(counts).reduce((a, c) => a + c, 0);
  out[header] = `- **Rows.** ${total}: ${statuses.map(s => `${s} ${counts[s]}`).join(', ')}.`;
  return out.filter((l, i) => i <= header || !l.startsWith('- **Rows.** ')).join('\n');
}

// Merges each PR onto main and starts the batch's smoke run. A PR that can't go in is dropped with a comment. Returns
// the PRs that went in.
function startBatch(prs) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'swift-batch-'));
  git(['worktree', 'add', '-q', '--detach', dir, 'origin/main']);
  const stacked = [];
  try {
    for (const n of prs) {
      const head = fetchPr(n);
      // The workflow's token can't push a change to a workflow file.
      const workflows = filesOf(head).filter(f => f.startsWith('.github/workflows/'));
      if (workflows.length) { drop(n, `This PR changes ${workflows.join(', ')}, so it can't go in a batch and needs its own Swift runs.`); continue; }
      try {
        git(['-c', 'merge.conflictStyle=diff3', 'merge', '-q', '--no-ff', '-m', `Stack #${n} at ${head.slice(0, 8)}`, head], dir);
        stacked.push(n);
      } catch {
        const files = lines(git(['diff', '--name-only', '--diff-filter=U'], dir));
        // The parity ledgers clash on most Mac PRs, so their rows merge and the PR stays in, unless both sides changed one cell.
        // The Swift run never reads the other docs, so they keep the batch's side.
        const ledgers = files.filter(f => /^docs\/parity[^/]*\.md$/.test(f));
        const merged = files.length && files.every(f => f.startsWith('docs/'))
          && ledgers.map(f => [f, mergeDocs(fs.readFileSync(path.join(dir, f), 'utf8'))]);
        if (merged && merged.every(([, text]) => text !== null)) {
          for (const [f, text] of merged) fs.writeFileSync(path.join(dir, f), text);
          const others = files.filter(f => !ledgers.includes(f));
          if (others.length) git(['checkout', '--ours', '--', ...others], dir);
          git(['commit', '-q', '-a', '--no-edit'], dir);
          stacked.push(n);
          continue;
        }
        try { git(['merge', '--abort'], dir); } catch {}
        const ahead = stacked.length ? ` or with ${stacked.map(s => `#${s}`).join(', ')}, which went in the batch ahead of it` : '';
        drop(n, `This PR conflicts with main${ahead}, in ${files.join(', ') || 'its merge'}. Rebase it on main, after those merge, then add swift-ready again.`);
      }
    }
    if (!stacked.length) return stacked;
    const branch = `swift-batch/smoke-${stacked.join('-')}`;
    push(git(['rev-parse', 'HEAD'], dir), branch);
    dispatch(branch);
    console.log(`Started ${branch}.`);
    return stacked;
  } finally {
    git(['worktree', 'remove', '--force', dir]);
  }
}

// NOTE: [24 Dec 2026] EK - Shipping counts a nightly whose only failures are these page shots as a pass until
// https://github.com/kulesy/ghostshell/issues/311 closes. Remove this with it.
const KNOWN = ['composer-error', 'terminal-error', 'chip-error'];
export function onlyKnownFailures(jobs, log) {
  const bad = jobs.filter(j => !['success', 'skipped'].includes(j.conclusion));
  if (bad.length !== 1 || bad[0].name !== 'iphone-parity') return false;
  const shots = [...log.matchAll(/Z [\w-]+\/\d+-([\w-]+): /g)].map(m => m[1]);
  return shots.length > 0 && shots.every(s => KNOWN.includes(s));
}

const failed = jobs => jobs.filter(j => !['success', 'skipped'].includes(j.conclusion));
// A job GitHub dropped was cancelled before any step ran.
const wasDropped = j => j.conclusion === 'cancelled' && !j.steps?.some(st => st.conclusion && st.conclusion !== 'skipped');
export const onlyDropped = jobs => failed(jobs).every(wasDropped);
// Why a job didn't pass, for the nightly's issue. attemptsOf sets timedOut from the job's annotations.
const whyFailed = j => wasDropped(j) ? 'never ran, as no runner took it' : j.timedOut ? 'ran out of time' : 'failed';

// NOTE: [25 Dec 2026] EK - Mirrors the parity jobs' needs: lines in .github/workflows/swift.yml, less runner. A parity job fails whenever
// its shots do, so that failure doesn't use up its own rerun.
export const NEEDS = { parity: ['mac-shots', 'web-shots'], 'iphone-parity': ['iphone-shots'] };

// Takes each attempt's jobs, oldest first. A job that ran and failed gets one rerun, because some tests are flaky, and a
// job GitHub dropped gets another try. A job that failed twice fails the run, so nothing reruns beside it.
export function rerunsFailed(attempts) {
  if (attempts.length >= 5) return false;
  const failures = name => attempts.filter(jobs => failed(jobs).some(j => j.name === name && !wasDropped(j))
    && !failed(jobs).some(up => NEEDS[name]?.includes(up.name.split(' (')[0]))).length;
  return failed(attempts.at(-1)).every(j => wasDropped(j) || failures(j.name) < 2);
}

// Every PR in a batch commit with its own commit, in stack order. An old iphone batch's name leaves out the PRs that
// passed after its Mac run.
const stackOf = sha => lines(git(['log', '--first-parent', '--reverse', '--format=%H %s', `origin/main..${sha}`]))
  .map(line => line.match(/^(\w+) Stack #(\d+) /)).filter(Boolean).map(m => ({ n: m[2], commit: m[1] }));

// What to do with one PR of a passed batch. `changed` is its Swift files on main that differ from what the batch tested.
export function mergeVerdict({ head, batched, suite, base = 'main', conflicts = false, changed = [] }) {
  if (base !== 'main') return { handBack: `it targets ${base}, not main` };
  if (head !== batched) return { handBack: `its head moved to ${head.slice(0, 8)} after the batch took it` };
  if (suite?.status !== 'completed' || suite.conclusion !== 'success') {
    const what = !suite ? 'never started' : suite.status === 'completed' ? "didn't pass" : "hadn't finished";
    return { handBack: `the Node suite on the batch ${what}${suite?.url ? `: ${suite.url}` : ''}` };
  }
  if (conflicts) return { handBack: 'it conflicts with main' };
  return changed.length ? { requeue: changed } : { merge: true };
}

// Squashes the head onto the latest main in a throwaway worktree, as the merge would, to see whether the run still counts.
function squashOnMain(head, tested) {
  git(['fetch', '-q', 'origin', 'main']);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'swift-batch-'));
  git(['worktree', 'add', '-q', '--detach', dir, 'origin/main']);
  try {
    try { git(['merge', '-q', '--squash', head], dir); } catch { return { conflicts: true }; }
    git(['commit', '-q', '--allow-empty', '-m', `Squash of ${head}`], dir);
    return { changed: changedSinceRun({ tested, head: 'HEAD', base: 'origin/main', paths: paths(), cwd: dir }) };
  } finally {
    git(['worktree', 'remove', '--force', dir]);
  }
}

// The batch's Node run, waited on for up to four minutes of the job's ten. Only tests set the pause.
function batchSuite(branch, sha) {
  for (let i = 0; ; i++) {
    const [suite] = JSON.parse(gh(['run', 'list', '-w', 'node.yml', '-b', branch, '-c', sha, '-e', 'workflow_dispatch', '-L', '1',
      '--json', 'status,conclusion,url']));
    if (!suite || suite.status === 'completed' || i === 16) return suite;
    run('sleep', [process.env.SWIFT_BATCH_SUITE_PAUSE ?? '15']);
  }
}

// A step that dies halfway repeats, so a merged PR is never merged again. Returns the PRs to batch again.
function mergePassed(prs, sha, branch) {
  const stack = stackOf(sha).filter(s => prs.includes(s.n));
  const numbers = list => list.map(s => `#${s.n}`).join(', ');
  const runs = JSON.parse(gh(['run', 'list', '-w', 'swift.yml', '-c', sha, '-e', 'workflow_dispatch', '--json', 'url,conclusion']))
    .map(r => r.url).join(' and ');
  const passed = `The Swift batch with ${numbers(stack)} passed: ${runs}.`;
  // Keeps the batch commits fetchable until the PRs close. Losing it costs only the check's fetch, so it never blocks the pass.
  try { push(sha, `swift-passed/${prs.join('-')}`); } catch (e) { console.warn(`Could not keep the batch commits: ${e.message}`); }
  // The relabel comes last, so a merged PR still labelled swift-ready is one a step died before reporting.
  const report = n => {
    gh(['pr', 'comment', n, '--body', `✅ ${passed} This PR is merged into main.`]);
    gh(['workflow', 'run', 'node.yml', '--ref', 'main']);
    relabel(n, 'swift-passed');
  };

  const suite = batchSuite(branch, sha);
  const merged = [], handedBack = [], requeued = [];
  for (const { n, commit } of stack) {
    const { state, headRefOid: head, labels, baseRefName: base } = JSON.parse(gh(['pr', 'view', n, '--json', 'state,headRefOid,labels,baseRefName']));
    if (state === 'MERGED') {
      merged.push(commit);
      if (labels.some(l => l.name === 'swift-ready')) report(n);
    }
    // Without swift-ready it has left the batch, or an earlier try of this step already handed it back.
    if (state !== 'OPEN' || !labels.some(l => l.name === 'swift-ready')) continue;
    const batched = git(['rev-parse', `${commit}^2`]);
    const judge = () => {
      const verdict = mergeVerdict({ head, batched, suite, base });
      return verdict.merge ? mergeVerdict({ head, batched, suite, base, ...squashOnMain(head, commit) }) : verdict;
    };
    // REST, for the same reason as relabel. `sha` makes GitHub refuse a head that has moved since.
    // A merge can go through and still answer with an error, so an error is checked against the PR's state.
    const merge = () => {
      try { gh(['api', '-X', 'PUT', `repos/{owner}/{repo}/pulls/${n}/merge`, '-f', 'merge_method=squash', '-f', `sha=${head}`]); return true; }
      catch (e) {
        console.warn(`Could not merge #${n}: ${e.message}`);
        return gh(['pr', 'view', n, '--json', 'state', '-q', '.state']) === 'MERGED';
      }
    };
    let verdict = judge();
    if (verdict.merge && !merge()) {
      // One retry, because GitHub can refuse a merge that lands seconds after the one before it as "Base branch was modified".
      // Main has moved then, so the PR is judged again first.
      run('sleep', ['5']);
      verdict = judge();
      if (verdict.merge && !merge()) verdict = { handBack: 'GitHub refused the merge' };
    }
    if (verdict.handBack) handedBack.push({ n, commit, why: verdict.handBack });
    else if (verdict.requeue) {
      gh(['pr', 'comment', n, '--body', `🔁 ${passed} These of this PR's Swift files on main no longer match what batch commit `
        + `${commit} tested: ${verdict.requeue.join(', ')}. It goes first in the next batch.`]);
      relabel(n, 'swift-ready');
      requeued.push(n);
    } else {
      git(['fetch', '-q', 'origin', 'main']);
      merged.push(commit);
      report(n);
    }
  }

  const inOrder = handedBack.length > 1 ? ` Merge ${numbers(handedBack)} in that order.` : '';
  for (const { n, commit, why } of handedBack) {
    gh(['pr', 'comment', n, '--body', `✅ ${passed} It didn't merge this PR, because ${why}.${inOrder} `
      + `This PR's batch commit is ${commit}, so run \`node bin/swift-batch.mjs check ${n} ${commit}\` before merging.`]);
    relabel(n, 'swift-passed');
  }

  // NOTE: [29 Dec 2026] EK - A merge by the workflow's token raises no push event, so these and report's node.yml dispatch
  // stand in for it. Add here any workflow that gets `on: push` to main.
  if (merged.length) {
    gh(['workflow', 'run', 'swift-nightly.yml', '--ref', 'main']);
    const swift = merged.some(c => lines(git(['diff', '--name-only', '--no-renames', `${c}^1...${c}^2`])).some(f => isSwift(f, paths())));
    if (swift) gh(['workflow', 'run', 'swift.yml', '--ref', 'main']);
  }
  return requeued;
}

// NOTE: [25 Dec 2026] EK - The id of the last job in .github/workflows/swift.yml, which starts the next step while its
// own run still shows as running. Renaming it there makes each step skip a finished batch until the schedule runs.
export const NEXT_STEP_JOB = 'next-batch-step';
const RUN_FIELDS = 'databaseId,status,conclusion,attempt,url,displayTitle,headSha,createdAt';

// Waits up to three minutes for a run whose only unfinished job is the one that started this step.
function settle(last) {
  for (let i = 0; i < 18 && last.status !== 'completed'; i++) {
    const { jobs } = JSON.parse(gh(['run', 'view', String(last.databaseId), '--json', 'jobs']));
    if (jobs.some(j => j.name !== NEXT_STEP_JOB && j.status !== 'completed')) break;
    run('sleep', ['10']);
    last = JSON.parse(gh(['run', 'view', String(last.databaseId), '--json', RUN_FIELDS]));
  }
  return last;
}

// A job or step over its timeout-minutes, which GitHub says only in the job's annotations.
const TIMED_OUT = /exceeded the maximum execution time|has timed out/;
const timedOut = j => JSON.parse(gh(['api', `repos/{owner}/{repo}/check-runs/${j.id}/annotations`])).some(a => TIMED_OUT.test(a.message));
// Each attempt's jobs, oldest first.
const attemptsOf = ({ databaseId, attempt }) => Array.from({ length: attempt }, (_, i) =>
  JSON.parse(gh(['api', `repos/{owner}/{repo}/actions/runs/${databaseId}/attempts/${i + 1}/jobs?per_page=100`])).jobs
    .map(j => failed([j]).length && !wasDropped(j) ? { ...j, timedOut: timedOut(j) } : j));
const rerun = ({ databaseId }) => gh(['run', 'rerun', String(databaseId), '--failed']);
// A job GitHub dropped may have no log to fetch, and an empty log never counts as a known failure.
const failedLog = ({ databaseId }) => {
  try { return gh(['run', 'view', String(databaseId), '--log-failed']); } catch { return ''; }
};

// NOTE: [28 Dec 2026] EK - The mac and iphone phases are transition code for batches started before
// https://github.com/kulesy/ghostshell/pull/451. Remove it once no swift-batch/mac-* or swift-batch/iphone-* branch is left.
// Moves one batch on by one event. Returns the PRs it finished with, the batches still running afterwards, and any PRs to
// batch again first.
function advance({ branch, phase, prs }) {
  const still = { done: [], running: [{ phase, prs }] };
  const sha = git(['rev-parse', `origin/${branch}`]);
  let [last] = JSON.parse(gh(['run', 'list', '-w', 'swift.yml', '-b', branch, '-c', sha, '-e', 'workflow_dispatch', '-L', '1',
    '--json', RUN_FIELDS]));
  if (!last) {
    // A dispatch takes a few seconds to show, so only a batch older than five minutes has lost its run.
    if (Date.now() / 1000 - Number(git(['log', '-1', '--format=%ct', sha])) <= 300) return still;
    if (phase === 'smoke') {
      // The lookup above came back empty, so log the branch's newest runs unfiltered to show why.
      let recent;
      try { recent = gh(['run', 'list', '-w', 'swift.yml', '-b', branch, '-L', '3', '--json', 'databaseId,status,event,headSha,createdAt']); }
      catch (e) { recent = `unknown (${e.message.split('\n')[0]})`; }
      console.log(`${branch} has no swift.yml dispatch on ${sha.slice(0, 8)}, so it gets a smoke run again. Its newest runs: ${recent}`);
      dispatch(branch);
      return still;
    }
    // An old batch's swift.yml has no smoke input, so GitHub would refuse the run. Its PRs go in a new batch instead.
    remove(branch);
    return { done: [], running: [] };
  }
  last = settle(last);
  if (last.status !== 'completed') return still;
  // An old mac batch ran no iPhone test, so its PRs join a new batch instead.
  if (phase === 'mac') { remove(branch); return { done: [], running: [] }; }
  let passed = last.conclusion === 'success';
  const attempts = passed ? [] : attemptsOf(last);
  // Shipping's https://github.com/kulesy/ghostshell/issues/311 page shots still pass an old iphone batch.
  if (!passed && phase === 'iphone') passed = onlyKnownFailures(attempts.at(-1), failedLog(last));
  if (!passed) {
    if (rerunsFailed(attempts)) { rerun(last); return still; }
    if (onlyDropped(attempts.at(-1))) {
      remove(branch);
      console.log(`GitHub dropped ${branch}'s jobs five times. Its PRs stay ready for the next batch.`);
      return { done: [], running: [] };
    }
  }
  // An old iphone batch down to one PR can still hold the PRs that passed after its Mac run, so that PR runs again on its own.
  const alone = stackOf(sha).length <= 1;
  const requeue = passed ? mergePassed(prs, sha, branch) : [];
  const done = passed || alone ? prs.filter(n => !requeue.includes(n)) : [];
  if (!passed && alone) drop(prs[0], `The Swift batch run failed with only this PR in it: ${last.url}. Fix it, then add swift-ready again.`);
  remove(branch); // after the results, so a step that dies halfway repeats rather than losing them
  if (passed || alone) return { done, running: [], requeue };
  // Halving finds the PR that broke it. The other half keeps swift-ready and goes in the next batch.
  const half = prs.slice(0, Math.ceil(prs.length / 2));
  console.log(`${branch} failed: ${last.url}. Trying ${half.join(', ')} on their own.`);
  const stacked = startBatch(half);
  return { done, running: stacked.length ? [{ phase: 'smoke', prs: stacked }] : [] };
}

// The title run-name in .github/workflows/swift.yml gives a nightly run, which is the only mark gh run list shows.
export const NIGHTLY_TITLE = 'Swift app nightly';
export const isNightly = run => run.displayTitle === NIGHTLY_TITLE;
const NIGHTLY_LABEL = 'nightly-failed';

// The job a nightly retries once it has no reruns left, so a job GitHub dropped beside one that failed twice still runs.
// The one dropped longest ago goes first, so a job GitHub keeps dropping can't take every retry. A job an attempt didn't
// rerun keeps its completed_at there.
export const retryJob = attempts => attempts.length < 5 ? attempts.at(-1).filter(wasDropped)
  .reduce((first, j) => !first || j.completed_at < first.completed_at ? j : first, undefined) : undefined;

// What a nightly that didn't succeed calls for: passed, rerun, retry, dropped or failed. Takes each attempt's jobs, oldest
// first, and the last attempt's failed log. Only a failed one gets an issue, as a job GitHub dropped blames no PR.
export function nightlyVerdict(attempts, log) {
  const jobs = attempts.at(-1);
  if (onlyKnownFailures(jobs, log)) return 'passed';
  if (rerunsFailed(attempts)) return 'rerun';
  if (retryJob(attempts)) return 'retry';
  return onlyDropped(jobs) ? 'dropped' : 'failed';
}

// The issue that already reports the run, by the run link in its body or a comment, so no step reports a run twice.
export function issueForRun(issues, id, comments = []) {
  const link = new RegExp(`/actions/runs/${id}(?!\\d)`);
  return issues.find(i => !i.pull_request && (link.test(i.body ?? '')
    || comments.some(c => c.issue_url.endsWith(`/issues/${i.number}`) && link.test(c.body ?? ''))));
}

const dayOf = run => new Date(run.createdAt).toLocaleDateString('en-AU', { timeZone: 'Australia/Sydney', day: 'numeric', month: 'short', year: 'numeric' });

export function nightlyIssue(run, jobs, lastPassed) {
  const repo = run.url.replace(/\/actions\/runs\/.*/, '');
  const range = lastPassed && `${lastPassed.headSha}..${run.headSha}`;
  return {
    title: `🌙 Nightly | Swift run failed on ${dayOf(run)}`,
    body: [
      `The [nightly Swift run](${run.url}) on main failed, and a rerun did not clear it.`,
      `Failed jobs:\n\n${failed(jobs).map(j => `- ${j.name}: ${whyFailed(j)}`).join('\n')}`,
      range
        ? `Commits since the last passed nightly ([compare](${repo}/compare/${lastPassed.headSha}...${run.headSha})):\n\n\`\`\`\ngit log ${range}\n\`\`\``
        : `No earlier nightly passed, so there is no commit range. This run tested ${run.headSha}.`,
    ].join('\n\n'),
  };
}

const nightlies = () => JSON.parse(gh(['run', 'list', '-w', 'swift.yml', '-b', 'main', '-e', 'workflow_dispatch', '-L', '100',
  '--json', RUN_FIELDS])).filter(isNightly);
const nightlyIssues = () => JSON.parse(gh(['api', `repos/{owner}/{repo}/issues?labels=${NIGHTLY_LABEL}&state=all&per_page=100`]));
const passedNightly = run => run.conclusion === 'success'
  || (run.conclusion === 'failure' && onlyKnownFailures(attemptsOf(run).at(-1), failedLog(run)));

function stateOf(run) {
  if (run.status !== 'completed') return { state: run.attempt > 1 ? 'rerunning' : 'running' };
  if (run.conclusion === 'success') return { state: 'passed' };
  // Every issue comment since the run began, so a run stays reported after its issue closes.
  const comments = JSON.parse(gh(['api', '--paginate', '--slurp', `repos/{owner}/{repo}/issues/comments?since=${run.createdAt}&per_page=100`])).flat();
  const issue = issueForRun(nightlyIssues(), run.databaseId, comments);
  if (issue) return { state: 'failed', issue };
  // A run cancelled by hand, or one that never started, is left alone. GitHub dropping its jobs, or a job running out
  // of time, also reads as cancelled.
  if (!['failure', 'cancelled'].includes(run.conclusion)) return { state: run.conclusion };
  const attempts = attemptsOf(run);
  const bad = failed(attempts.at(-1));
  if (run.conclusion === 'cancelled' && !(bad.length && bad.every(j => wasDropped(j) || j.timedOut))) return { state: 'cancelled' };
  return { state: nightlyVerdict(attempts, failedLog(run)), attempts };
}

function reportFailure(run) {
  const { title, body } = nightlyIssue(run, attemptsOf(run).at(-1), nightlies().filter(r => r.createdAt < run.createdAt).find(passedNightly));
  const open = nightlyIssues().find(i => !i.pull_request && i.state === 'open');
  if (open) return gh(['api', '-X', 'POST', `repos/{owner}/{repo}/issues/${open.number}/comments`, '-f', `body=${body}`]);
  try {
    gh(['api', '-X', 'POST', 'repos/{owner}/{repo}/labels', '-f', `name=${NIGHTLY_LABEL}`, '-f', 'color=b60205']);
  } catch {} // already there
  gh(['api', '-X', 'POST', 'repos/{owner}/{repo}/issues', '-f', `title=${title}`, '-f', `body=${body}`, '-f', `labels[]=${NIGHTLY_LABEL}`]);
}

// Reruns the latest nightly's failed jobs, or reports it on an issue once a rerun hasn't cleared it. GitHub takes one
// job's rerun at a time, so each step retries one dropped job and the step its run's end starts retries the next.
function stepNightly() {
  let [run] = nightlies();
  if (!run) return;
  run = settle(run);
  const { state, issue, attempts } = stateOf(run);
  if (state === 'rerun') rerun(run);
  else if (state === 'retry') gh(['run', 'rerun', String(run.databaseId), '--job', String(retryJob(attempts).id)]);
  else if (state === 'failed' && !issue) reportFailure(run);
}

function reportNightly() {
  const [run] = nightlies();
  if (!run) return console.log('No nightly run yet.');
  const { state, issue } = stateOf(run);
  const says = { rerun: 'failed, waiting for its rerun', retry: 'failed, waiting to retry a job no runner took', dropped: 'dropped by GitHub' }[state] ?? state;
  console.log(`Nightly of ${dayOf(run)}: ${says}. ${run.url}`);
  if (state === 'failed') console.log(issue ? `Issue: ${issue.html_url}` : 'No issue yet.');
}

// Each step moves every batch on by one event. Nothing waits, so the workflow runs it on each label, each finished
// Swift run and a schedule, and a missed event costs only time.
function stepBatches() {
  git(['fetch', '-q', '--prune', 'origin', 'main', '+refs/heads/swift-batch/*:refs/remotes/origin/swift-batch/*',
    '+refs/heads/swift-passed/*:refs/remotes/origin/swift-passed/*']);
  const refs = lines(git(['for-each-ref', '--format=%(refname:lstrip=3)', 'refs/remotes/origin/swift-batch', 'refs/remotes/origin/swift-passed']));
  for (const branch of refs.filter(r => r.startsWith('swift-passed/'))) {
    const open = branch.slice('swift-passed/'.length).split('-').some(n => gh(['pr', 'view', n, '--json', 'state', '-q', '.state']) === 'OPEN');
    if (!open) remove(branch);
  }

  const results = refs.map(parseBatch).filter(Boolean).map(advance);
  const running = results.flatMap(r => r.running);
  // One new batch at a time, though an old iphone batch holds up only its own PRs. A halved batch restarts anyway, to
  // keep its halving. Each batch stacks on main, and a session's check after its rebase catches a PR whose Swift files
  // another batch changed.
  if (running.some(b => b.phase !== 'iphone')) return;
  const skip = new Set([...results.flatMap(r => r.done), ...running.flatMap(b => b.prs)]);
  const ready = JSON.parse(gh(['pr', 'list', '--label', 'swift-ready', '--state', 'open', '-L', '100', '--json', 'number,isCrossRepository']))
    .filter(p => !skip.has(String(p.number)));
  for (const p of ready.filter(p => p.isCrossRepository)) drop(String(p.number), 'Only PRs from branches in this repo go in a Swift batch.');
  const sorted = ready.filter(p => !p.isCrossRepository).map(p => String(p.number)).sort((a, b) => a - b);
  // A passed PR that main moved under has already waited for one run, so it goes first.
  const again = results.flatMap(r => r.requeue ?? []).filter(n => sorted.includes(n));
  const queue = [...again, ...sorted.filter(n => !again.includes(n))];
  if (queue.length) startBatch(queue);
  else console.log('Nothing to batch.');
}

function auto() {
  // A batch step that fails still leaves the nightly looked at.
  try { stepBatches(); } finally { stepNightly(); }
}

function check(n, tested) {
  git(['fetch', '-q', 'origin', 'main']);
  const head = fetchPr(n);
  try { git(['cat-file', '-e', `${tested}^{commit}`]); } catch { git(['fetch', '-q', 'origin', tested]); }
  try { git(['merge-base', '--is-ancestor', 'origin/main', head]); } catch { fail(`#${n} is not rebased on main yet.`); }
  const files = changedSinceRun({ tested, head, base: 'origin/main', paths: paths() });
  if (files.length) fail(`#${n} needs a new Swift run. These of its Swift files changed since ${tested.slice(0, 8)}:\n  ${files.join('\n  ')}`);
  console.log(`The run on ${tested.slice(0, 8)} still counts for #${n}. None of its Swift files changed since.`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [command, ...args] = process.argv.slice(2);
  if (command === 'auto' && !args.length) auto();
  else if (command === 'nightly' && !args.length) reportNightly();
  else if (command === 'check' && args.length === 2 && /^\d+$/.test(args[0]) && /^[0-9a-f]{7,40}$/.test(args[1])) check(args[0], args[1]);
  else fail('Usage: node bin/swift-batch.mjs auto\n       node bin/swift-batch.mjs nightly\n       node bin/swift-batch.mjs check <pr> <commit>');
}
