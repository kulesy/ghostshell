// Stacks finished Swift PRs on one batch branch and starts one Mac run for them all, and says whether a passed
// Swift run still counts for a PR after a rebase. See Shipping in CLAUDE.md and https://github.com/kulesy/ghostshell/issues/407.
//   node bin/swift-batch.mjs stack <pr> <pr> ...   the PRs in the order they will merge
//   node bin/swift-batch.mjs check <pr> <commit>   the commit the passed run tested, or the PR's commit on its batch branch
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const run = (cmd, args, cwd = ROOT) => execFileSync(cmd, args, { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();
const git = (args, cwd) => run('git', args, cwd);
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
  const mine = new Set(lines(git(['diff', '--name-only', `${base}...${head}`], cwd)).filter(f => isSwift(f, paths)));
  return lines(git(['diff', '--name-only', tested, head], cwd)).filter(f => mine.has(f));
}

const fetchPr = n => {
  git(['fetch', '-q', 'origin', `pull/${n}/head`]);
  return git(['rev-parse', 'FETCH_HEAD']);
};
const paths = () => swiftPaths(fs.readFileSync(path.join(ROOT, '.github/workflows/swift.yml'), 'utf8'));
const fail = message => { console.error(message); process.exit(1); };

async function stack(prs) {
  git(['fetch', '-q', 'origin', 'main']);
  const heads = prs.map(n => [n, fetchPr(n)]);
  const branch = `swift-batch/${prs.join('-')}`;
  const dir = path.join(os.tmpdir(), branch.replace('/', '-'));
  try { git(['worktree', 'remove', '--force', dir]); } catch {}
  git(['worktree', 'add', '-q', '--detach', dir, 'origin/main']);
  const rows = [];
  let conflict;
  try {
    for (const [n, head] of heads) {
      try {
        git(['-c', 'rerere.enabled=true', '-c', 'rerere.autoupdate=true', 'merge', '-q', '--no-ff', '-m', `Stack #${n} at ${head.slice(0, 8)}`, head], dir);
      } catch {
        const unresolved = git(['diff', '--name-only', '--diff-filter=U'], dir);
        if (unresolved) {
          const before = rows.map(r => `#${r.n}`).join(', ');
          conflict = `#${n} conflicts with main${before ? ` or with ${before}` : ''} in:\n  ${lines(unresolved).join('\n  ')}\n`
            + `Resolve them in ${dir} and run git commit --no-edit there, then run this command again, which replays the resolution. Nothing was pushed.`;
          break;
        }
        git(['commit', '-q', '--no-edit'], dir); // rerere replayed a resolution committed on an earlier try
      }
      rows.push({ n, head, commit: git(['rev-parse', 'HEAD'], dir) });
    }
    if (!conflict) git(['push', '-q', '--force', 'origin', `HEAD:refs/heads/${branch}`], dir);
  } finally {
    if (!conflict) git(['worktree', 'remove', '--force', dir]);
  }
  if (conflict) fail(conflict);

  // The push starts its own Swift run in the same concurrency group, so if it registered after the
  // dispatch it would cancel the Mac run. Wait for it, and the dispatch then cancels it instead.
  const tip = rows.at(-1).commit;
  if (lines(git(['diff', '--name-only', 'origin/main', tip])).some(f => isSwift(f, paths()))) {
    for (let i = 0; i < 40; i++) {
      const pushed = JSON.parse(run('gh', ['run', 'list', '-w', 'swift.yml', '-b', branch, '-e', 'push', '--json', 'headSha']));
      if (pushed.some(r => r.headSha === tip)) break;
      await new Promise(resolve => setTimeout(resolve, 3000));
    }
  }
  run('gh', ['workflow', 'run', 'swift.yml', '--ref', branch, '-f', 'mac=true']);

  console.log(`Pushed ${branch} and started its Mac run.`);
  for (const r of rows) console.log(`  #${r.n}  head ${r.head.slice(0, 8)}  batch commit ${r.commit.slice(0, 8)}`);
  console.log(`\nWhen it passes and a PR changes the iPhone app: gh workflow run swift.yml --ref ${branch} -f iphone=true`);
  console.log('Merge them in this order. Before each merge: node bin/swift-batch.mjs check <pr> <batch commit>');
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
  const numbers = args.length && args.every(a => /^\d+$/.test(a));
  if (command === 'stack' && numbers) await stack(args);
  else if (command === 'check' && args.length === 2 && /^\d+$/.test(args[0])) check(args[0], args[1]);
  else fail('Usage: node bin/swift-batch.mjs stack <pr> <pr> ...\n       node bin/swift-batch.mjs check <pr> <commit>');
}
