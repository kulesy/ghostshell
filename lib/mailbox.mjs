// One Claude Code process per linked account that other sessions on the account send their permission cards to, and the sends back.
// Every prompt it gets is blocked by a hook, so it costs no model turn and the card is read from the block notice.
// See docs/adr/20261229-cards-from-a-linked-computer.md.
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { computersDir, linkedEnv, MAILBOX_SETTINGS, SESSION_URL } from './computers.mjs';

const BLOCK = fileURLToPath(new URL('./mailbox-block.mjs', import.meta.url));
const NAME = 'GhostShell cards';
const BLOCKED = 'UserPromptSubmit operation blocked by hook';
const MAX_LINE = 8 * 1024 * 1024;
const CONNECT_MS = 30_000;
const MAX_BACKOFF_MS = 60_000;
const SETTLED_MS = 60_000;
const CLOSE_MS = 5000;
const SEND_MS = 30_000;

// `wanted` answers the ids of the accounts that need a mailbox now, and `onPrompt` gets each prompt a mailbox blocked.
export function makeMailboxes({ stateDir, claude, accounts, signedOut, wanted, onPrompt, backoffMs, log = console.error }) {
  const file = path.join(stateDir, 'mailboxes.json');
  const cwd = computersDir(stateDir);
  const settings = path.join(cwd, MAILBOX_SETTINGS);
  const boxes = new Map();
  let closed = false;

  const stored = () => {
    try { return JSON.parse(fs.readFileSync(file, 'utf8')) || {}; } catch (e) {
      if (e.code !== 'ENOENT') log(`mailboxes.json cannot be read: ${e.message}`);
      return {};
    }
  };
  const store = (id, entry) => {
    const temp = `${file}.${process.pid}.tmp`;
    fs.writeFileSync(temp, `${JSON.stringify({ ...stored(), [id]: entry }, null, 2)}\n`, { mode: 0o600 });
    fs.renameSync(temp, file);
  };

  const usable = id => {
    const account = accounts.find(id);
    return account && !signedOut(account) ? account : null;
  };

  const answerWaiters = (box, value) => { for (const resolve of box.waiters.splice(0)) resolve(value); };

  // NOTE: [29 Dec 2026] EK - Never SIGKILL: a message sent to a session killed that way reports success and is lost.
  // One ended by SIGTERM or end of input refuses sends until it is resumed, so the sender retries.
  const close = child => {
    child.stdin.end();
    setTimeout(() => child.kill('SIGTERM'), CLOSE_MS).unref();
  };

  function read(box, child, line) {
    let m;
    try { m = JSON.parse(line); } catch { return; }
    if (box.child !== child || !m) return;
    if (m.type === 'control_response' && m.response?.request_id === 'r1') {
      const url = m.response.response?.session_url;
      if (m.response.subtype !== 'success' || !SESSION_URL.test(url)) return close(child);
      clearTimeout(box.connecting);
      box.session = url.slice(url.lastIndexOf('/') + 1);
      box.since = box.connected = Date.now();
      store(box.account.id, { uuid: box.uuid, url });
      answerWaiters(box, box.session);
    } else if (m.type === 'assistant') {
      // A turn costs money and means the hook did not run, so this mailbox is not started again.
      log(`The card mailbox of ${box.account.name} ran a model turn, so GhostShell stopped it. Its block hook did not run.`);
      box.halted = true;
      box.since = 0;
      answerWaiters(box, null);
      child.kill('SIGTERM');
    } else if (m.type === 'system' && m.subtype === 'informational' && typeof m.content === 'string' && m.content.includes(BLOCKED)) {
      onPrompt(box.account.id, m.content);
    } else if (m.type === 'system' && m.subtype === 'bridge_state') {
      if (m.state === 'failed') close(child);
      else if (m.state === 'disconnected') box.since = 0;
      else if ((m.state === 'ready' || m.state === 'connected') && box.session) box.since ||= Date.now();
    }
  }

  function start(box) {
    clearTimeout(box.retry);
    box.retry = null;
    const { account } = box;
    try {
      const env = linkedEnv(accounts, account, stateDir);
      const hook = { type: 'command', command: process.execPath, args: [BLOCK] };
      fs.writeFileSync(settings, JSON.stringify({ hooks: { UserPromptSubmit: [{ hooks: [hook] }] } }), { mode: 0o600 });
      store(account.id, { ...stored()[account.id], uuid: box.uuid });
      const args = ['-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose', '--tools', '',
        '--permission-mode', 'default', '--strict-mcp-config', '--setting-sources', '', '--settings', settings, box.resume ? '--resume' : '--session-id', box.uuid];
      const child = spawn(claude, args, { cwd, env, stdio: ['pipe', 'pipe', 'ignore'] });
      box.child = child;
      box.connected = 0;
      let buffer = '';
      // A character can be split between two chunks, which setEncoding joins.
      child.stdout.setEncoding('utf8');
      child.stdout.on('data', chunk => {
        buffer += chunk;
        if (!chunk.includes('\n')) {
          if (buffer.length > MAX_LINE) buffer = '';
          return;
        }
        const lines = buffer.split('\n');
        buffer = lines.pop();
        for (const line of lines) {
          try { read(box, child, line); } catch (e) { log(`The card mailbox of ${account.name} could not read a line: ${e.message}`); }
        }
      });
      child.stdin.on('error', () => {});
      child.on('error', e => log(`The card mailbox of ${account.name} did not start: ${e.message}`));
      child.on('close', () => gone(box, child));
      child.stdin.write(`${JSON.stringify({ type: 'control_request', request_id: 'r1', request: { subtype: 'remote_control', enabled: true, name: NAME } })}\n`);
      box.connecting = setTimeout(() => close(child), CONNECT_MS);
      box.connecting.unref();
    } catch (e) {
      log(`The card mailbox of ${account.name} did not start: ${e.message}`);
      again(box);
    }
  }

  function again(box) {
    box.child = null;
    box.since = 0;
    if (closed || box.halted || boxes.get(box.account.id) !== box) return;
    box.retry = setTimeout(() => start(box), box.wait);
    box.retry.unref();
    box.wait = Math.min(box.wait * 2, MAX_BACKOFF_MS);
  }

  function gone(box, child) {
    if (box.child !== child) return;
    clearTimeout(box.connecting);
    // Which of --resume and --session-id the CLI takes depends on whether it kept the transcript, so a start that fails tries the other.
    if (!box.connected) box.resume = !box.resume;
    else {
      box.resume = true;
      if (Date.now() - box.connected > SETTLED_MS) box.wait = backoffMs;
    }
    box.session = null;
    again(box);
  }

  function ensure(id) {
    const have = boxes.get(id);
    if (have) return have;
    const account = !closed && usable(id);
    if (!account) return null;
    const entry = stored()[id];
    const box = { account, uuid: entry?.uuid ?? randomUUID(), resume: !!entry?.url, child: null, session: null, since: 0, connected: 0, wait: backoffMs, retry: null, connecting: null, halted: false, waiters: [] };
    boxes.set(id, box);
    start(box);
    return box;
  }

  function stop(id) {
    const box = boxes.get(id);
    boxes.delete(id);
    clearTimeout(box.retry);
    clearTimeout(box.connecting);
    answerWaiters(box, null);
    if (box.child) close(box.child);
  }

  return {
    // Starts the mailboxes that are wanted and stops the rest.
    sync() {
      const want = wanted();
      for (const id of boxes.keys()) if (!want.has(id) || !usable(id)) stop(id);
      for (const id of want) ensure(id);
    },
    // The mailbox's session id once it is connected, or null when it is not within `ms`.
    ready(id, ms) {
      const box = ensure(id);
      if (!box || box.halted) return Promise.resolve(null);
      if (box.session) return Promise.resolve(box.session);
      if (!box.child) start(box);
      return new Promise(resolve => {
        const done = value => { clearTimeout(timer); resolve(value); };
        const timer = setTimeout(() => { box.waiters.splice(box.waiters.indexOf(done), 1); resolve(null); }, ms);
        box.waiters.push(done);
      });
    },
    // When the account's mailbox last connected, or 0 while it is not connected.
    since: id => boxes.get(id)?.since ?? 0,
    // Sends `text` to a session on claude.ai, answering whether the CLI says it arrived.
    send(id, session, text) {
      const account = usable(id);
      if (!account) return Promise.resolve(false);
      return new Promise(resolve => {
        const env = linkedEnv(accounts, account, stateDir);
        const child = spawn(claude, ['-p', '--cloud', session], { cwd, env, stdio: ['pipe', 'ignore', 'ignore'], timeout: SEND_MS });
        child.on('error', () => resolve(false));
        child.on('close', code => resolve(code === 0));
        child.stdin.on('error', () => {});
        child.stdin.end(text);
      });
    },
    // For the server's exit, where only a signal still gets out.
    stopAll() {
      closed = true;
      for (const box of boxes.values()) box.child?.kill('SIGTERM');
    },
  };
}
