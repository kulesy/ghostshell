// `npm test`: runs the suite with at most 4 files at once (2 on CI), at background priority on a Mac. Node runs every file at once without --test-concurrency,
// and each file starts a server and a browser. A full run (no file named) waits for any other full run on the Mac, so worktrees take turns.
//   npm test                                  the whole suite
//   npm test -- test/lock.test.mjs            only that file, with no lock
//   npm test -- --mac-only                    the files in MAC_ONLY below
//   npm test -- --not-mac-only                every other file, which is what CI runs on Linux
//   npm test -- --test-name-pattern=foo       other `node --test` flags pass through; give a flag's value after `=`
// See https://github.com/kulesy/ghostshell/issues/151.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { acquire } from '../lib/lock.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const LOCK = '/tmp/ghostshell-node-test.lock';
// A CI runner has few cores, and four files each starting a server and a browser starve each other into timeouts.
const CONCURRENCY = process.env.CI ? 2 : 4;

// Off macOS these fail, skip or pass without checking anything, so CI runs them on a Mac. A file that isn't listed runs on Linux.
// NOTE: [25 Dec 2026] EK - The `changes` job in .github/workflows/node.yml reads these names as text, so keep each one in single quotes between the brackets. See https://github.com/kulesy/ghostshell/issues/412.
const MAC_ONLY = [
  'apple-watch-build.test.mjs', // plutil reads the built plist
  'file-audio-page.test.mjs', // reads the macOS system log to prove no sound played
  'group-session.test.mjs', // a folder spelled in another case, which needs a filesystem that ignores case
  'group-tools.test.mjs', // the same
  'linked-computer-script.test.mjs', // the real `script` wrapper, whose arguments differ on Linux
  'restart-wait-api.test.mjs', // runs bin/restart.mjs, which drives launchd and exits off macOS
  'restart.test.mjs', // the same
  'routines.test.mjs', // a folder spelled in another case
  'terminal.test.mjs', // runs each shell it finds, and a Linux runner has no zsh or ksh
  'uploads.test.mjs', // textutil and osascript (PDFKit) read the documents
];

const SPLITS = { '--mac-only': n => MAC_ONLY.includes(n), '--not-mac-only': n => !MAC_ONLY.includes(n) };
const args = process.argv.slice(2).filter(a => !SPLITS[a]);
const inSplit = SPLITS[process.argv.slice(2).find(a => SPLITS[a])] ?? (() => true);
const named = args.filter(a => !a.startsWith('-'));
const full = !named.length;
const all = fs.readdirSync(path.join(root, 'test')).filter(n => n.endsWith('.test.mjs')).sort();
// A renamed file would otherwise drop out of the list and move to Linux unnoticed.
const gone = MAC_ONLY.filter(n => !all.includes(n));
if (gone.length) { console.error(`MAC_ONLY in bin/test.mjs names a file that is not in test/: ${gone.join(', ')}`); process.exit(1); }
const files = full ? all.filter(inSplit).map(n => path.join('test', n)) : [];

const node = ['--test', ...(args.some(a => a.startsWith('--test-concurrency')) ? [] : [`--test-concurrency=${CONCURRENCY}`]), ...args, ...files];
// taskpolicy -b lowers CPU and disk priority for the run and everything it starts, so the Mac stays usable. A CI runner has nothing to share.
const background = process.platform === 'darwin' && !process.env.CI;
const [command, ...commandArgs] = background ? ['taskpolicy', '-b', process.execPath, ...node] : [process.execPath, ...node];

let child = null;
// Before the lock is taken, so a signal while waiting exits (and the exit handler in lock.mjs gives the lock back). Once the suite runs, it is passed on and its exit ends this.
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => { if (child) child.kill(signal); else process.exit(128 + os.constants.signals[signal]); });
}

const release = full ? await acquire(LOCK, { what: 'the full Node test suite', checkout: root }) : () => {};
child = spawn(command, commandArgs, { cwd: root, stdio: 'inherit' });
const code = await new Promise(resolve => {
  child.on('error', error => { console.error(`Could not start ${command}: ${error.message}`); resolve(1); });
  child.on('close', (status, signal) => resolve(status ?? 128 + os.constants.signals[signal]));
});
release();
process.exit(code);
