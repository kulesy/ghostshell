// Computers that run `claude remote-control`, sessions opened on one, and the rows GhostShell keeps for them.
// See docs/adr/20261225-sessions-on-a-linked-computer.md.
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const SESSION_URL = /^https:\/\/claude\.ai\/code\/session_\w+$/;
// `--cloud` attaches to a session instead of starting one when its value is only a session id or a claude.ai address.
export const attaches = text => /^(?:(?:session|cse)_\w+|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}|(?:https?:\/\/)?(?:[\w-]+\.)*claude\.ai\/\S*)$/i.test(text.trim());

// Claude Code labels a computer `HOST:folder:abcd`. Anthropic's own cloud environments have plain names.
const COMPUTER = /^([^:]+):(.*):[0-9a-f]{4}$/;
const MENU_ROW = /^[ \t]*(?:❯[ \t]*)?(.*?)[ \t]*(env_\w{10,})/gm;
// Both commands draw only on a terminal. The shell gives it a size, says which process claude will be and becomes it.
const SHELL = ['/bin/sh', '-c', 'stty cols 220 rows 200 2>/dev/null; echo "pid:$$:"; exec "$@"', 'x'];
const SESSION_VARS = /^(?:CLAUDECODE$|CLAUDE_CODE_(?:SESSION_ID|CHILD_SESSION|MESSAGING_|ENTRYPOINT))/;
// The settings file of the card mailbox, which also tells its process apart from a chat's (lib/restart.mjs).
export const MAILBOX_SETTINGS = 'ghostshell-mailbox.json';

const refuse = (status, message) => Object.assign(new Error(message), { status });
// What a session on a computer waits on, from its cards' { tool, summary } lines, or ''.
export const waitsOn = ([first, ...rest]) => (first ? `${[first.tool, first.summary].filter(Boolean).join(' ')}${rest.length ? ` (and ${rest.length} more)` : ''}` : '');
// All that is known here of a session on a computer is the cards it sent, so no list or message says whether it is running or done.
export const elsewhereState = ({ computer, waits }) => `runs on ${computer}, ${waits ? `waiting on an approval in GhostShell: ${waits}` : 'state not known here'}`;
// What every path to a chat on this Mac says for a session that has none.
export const runsElsewhere = ({ computer, url, waits }) => `This session runs on ${computer}, ${waits ? `and waits on an approval in GhostShell: ${waits}` : 'so its state is not known here'}. Open it on claude.ai: ${url}`;

// The folder GhostShell's own claude calls run in, and the environment an account's call gets there.
export const computersDir = stateDir => path.join(stateDir, 'computers');
export function linkedEnv(accounts, account, stateDir) {
  accounts.prepare(account);
  fs.mkdirSync(computersDir(stateDir), { recursive: true, mode: 0o700 });
  const env = Object.fromEntries(Object.entries(accounts.envFor(account)).filter(([key]) => !SESSION_VARS.test(key)));
  return { ...env, TERM: 'xterm-256color' };
}

// The screen as text. The CLI moves the cursor where a space or a new line would be.
const plain = out => out
  .replace(/\x1b\[(\d*)C/g, (_, n) => ' '.repeat(Number(n) || 1))
  .replace(/\x1b\[\d*G/g, ' ')
  .replace(/\x1b\[[\d;]*H/g, '\n')
  .replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, '')
  .replace(/\x1b\[[\d;?<>=]*[a-zA-Z]|\x1b[()][A-Z0-9]|\x1b[78=>]/g, '')
  .replace(/\r+\n?/g, '\n');

export function computersIn(screen) {
  return [...screen.matchAll(MENU_ROW)].flatMap(([, label, id]) => {
    const [, name, folder] = COMPUTER.exec(label) ?? [];
    return name ? [{ id, name, folder }] : [];
  });
}

// `script` is the terminal wrapper, and a test passes '' to run claude without one.
export function makeComputers({ stateDir, claude, accounts, signedOut, script = '/usr/bin/script', listMs = 25_000, startMs = 60_000 }) {
  // A trusted folder that is in no repo, since `--cloud` uploads the repo it is run in.
  const cwd = computersDir(stateDir);
  const reading = new Map();

  // Runs claude until it exits, `enough` says the screen holds what is wanted, or `ms` pass. Its processes are gone or going when it resolves.
  function run(account, args, { ms, enough }) {
    const env = linkedEnv(accounts, account, stateDir);
    const argv = [...(script ? [script, '-q', '/dev/null'] : []), ...SHELL, claude, ...args];
    return new Promise(resolve => {
      const child = spawn(argv[0], argv.slice(1), { cwd, env, stdio: ['ignore', 'pipe', 'pipe'], detached: true });
      let out = '';
      let timedOut = false;
      let settling = null;
      // `script` puts claude in a session of its own, so its group is stopped by its own id as well.
      const signal = name => {
        const inner = Number(/pid:(\d+):/.exec(out)?.[1]);
        for (const pid of [-child.pid, ...(inner > 1 ? [-inner, inner] : [])]) {
          try { process.kill(pid, name); } catch { /* gone already */ }
        }
      };
      const stop = () => {
        signal('SIGTERM');
        setTimeout(() => signal('SIGKILL'), 2000).unref();
      };
      const finish = () => {
        clearTimeout(timer);
        clearTimeout(settling);
        resolve({ screen: plain(out), timedOut });
      };
      const timer = setTimeout(() => { timedOut = true; stop(); setTimeout(finish, 3000).unref(); }, ms);
      const take = chunk => {
        out = (out + chunk).slice(-200_000);
        if (!settling && enough?.(plain(out))) settling = setTimeout(stop, 700);
      };
      child.stdout.setEncoding('utf8').on('data', take);
      child.stderr.setEncoding('utf8').on('data', take);
      child.on('error', e => { out += e.message; finish(); });
      child.on('close', () => { if (child.pid) stop(); finish(); });
    });
  }

  const untrusted = screen => (/trust this folder/i.test(screen) ? `Claude Code asks to trust ${cwd}. Run claude there once and accept.` : null);
  const lastLine = screen => screen.split('\n').map(line => line.trim()).filter(line => line && !/^pid:\d+:$/.test(line)).at(-1)?.slice(0, 200) ?? '';

  // The /remote-env menu, which starts no session. It is killed once its rows are up.
  async function menu(account) {
    const args = ['--setting-sources', '', '--strict-mcp-config', '--permission-mode', 'default', '/remote-env'];
    const { screen } = await run(account, args, { ms: listMs, enough: text => /env_\w{10,}|trust this folder/i.test(text) });
    if (!/env_\w{10,}/.test(screen)) throw refuse(502, untrusted(screen) ?? `claude did not list the environments of ${account.name}. ${lastLine(screen)}`.trim());
    return computersIn(screen).map(computer => ({ ...computer, account: account.id }));
  }

  // One menu at a time for an account, shared by whoever asks while it is up.
  function menuOf(account) {
    if (!reading.has(account.id)) reading.set(account.id, menu(account).finally(() => reading.delete(account.id)));
    return reading.get(account.id);
  }

  return {
    // The computers online now on the account with `only`, or on every signed in account. An account that could not be asked is named in `failed`.
    async list(only) {
      const asked = accounts.list().filter(a => (only === undefined || a.id === only) && !signedOut(a));
      const answers = await Promise.allSettled(asked.map(menuOf));
      const computers = answers.flatMap(a => (a.status === 'fulfilled' ? a.value : []));
      return {
        computers: computers.filter((c, i) => computers.findIndex(other => other.id === c.id) === i),
        failed: answers.flatMap((a, i) => (a.status === 'rejected' ? [{ account: asked[i].name, error: a.reason.message }] : [])),
        asked: asked.length,
      };
    },

    // Opens a session on `computer`, an entry of list(). Answers its address, or throws with words the owner can act on.
    async start({ computer, title, prompt }) {
      const account = accounts.find(computer.account);
      if (!account) throw refuse(409, `The account ${computer.name} is on is no longer listed.`);
      const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'ghostshell-cloud-'));
      const log = path.join(temp, 'debug.log');
      try {
        const args = [`--cloud=${prompt}`, `--name=${title}`, '--settings', JSON.stringify({ remote: { defaultEnvironmentId: computer.id } }), '--permission-mode', 'default', '--debug-file', log];
        const { screen, timedOut } = await run(account, args, { ms: startMs });
        const url = [...screen.matchAll(/View:\s*(https:\/\/claude\.ai\/code\/session_\w+)/g)].at(-1)?.[1];
        if (!url) {
          if (untrusted(screen)) throw refuse(502, untrusted(screen));
          if (timedOut) throw refuse(504, `${computer.name} did not answer in time. The session may have opened, so look on claude.ai before you try again.`);
          throw refuse(502, `claude did not open a session on ${computer.name}. ${lastLine(screen)}`.trim());
        }
        // NOTE: [25 Dec 2026] EK - With the computer gone, the CLI opens a session in Anthropic's cloud and exits 0 (checked on CLI 2.1.358).
        // Only its debug log says where the session is.
        let debug = '';
        try { debug = fs.readFileSync(log, 'utf8'); } catch { /* no log, so nothing is confirmed */ }
        const [, kind, id] = [...debug.matchAll(/created session: environment_kind=(\w+) environment_id=(env_\w+)/g)].at(-1) ?? [];
        if (!kind) throw refuse(502, `GhostShell could not tell whether the session opened on ${computer.name}. Check it on claude.ai: ${url}`);
        if (kind !== 'bridge' || id !== computer.id) throw refuse(502, `The session did not open on ${computer.name}. It opened elsewhere, so close it on claude.ai: ${url}`);
        return url;
      } finally {
        fs.rmSync(temp, { recursive: true, force: true });
      }
    },
  };
}

// The sessions opened on a computer, in a file of their own: started.json drops a row with no transcript after ten minutes.
export function makeRemoteRows(stateDir) {
  const file = path.join(stateDir, 'remote-sessions.json');
  const read = () => {
    try {
      return JSON.parse(fs.readFileSync(file, 'utf8')).filter(r => typeof r?.id === 'string' && SESSION_URL.test(r.url));
    } catch (e) {
      if (e.code !== 'ENOENT') console.error(`remote-sessions.json cannot be read: ${e.message}`);
      return [];
    }
  };
  return {
    read,
    // `cards` is false for a session started without the tag, whose permission cards stay on claude.ai.
    add({ id = randomUUID(), url, title, computer, folder, account, cards }) {
      if (!SESSION_URL.test(url)) throw new Error('Not a claude.ai session address.');
      const row = { id, url, title, computer, folder, account, cards, at: Date.now() };
      const have = read();
      // A file that cannot be read is moved aside, so a new row never writes over the ones in it.
      if (!have.length && fs.existsSync(file)) {
        try { JSON.parse(fs.readFileSync(file, 'utf8')); } catch { fs.renameSync(file, `${file}.bad-${row.at}`); }
      }
      const temp = `${file}.${process.pid}.tmp`;
      fs.writeFileSync(temp, `${JSON.stringify([...have, row], null, 2)}\n`);
      fs.renameSync(temp, file);
      return row;
    },
  };
}
