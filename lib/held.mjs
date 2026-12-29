// While a restart waits, a new turn is kept here instead of started: one file per message in the state folder, so the restart loses
// none, and delivered once GhostShell is back or the restart stops waiting. See docs/always-on.md "Restart the service".
import fs from 'node:fs';
import path from 'node:path';
import { restartNote } from './resume.mjs';
import { sessionMessage } from './subs.mjs';
import { userItems } from './transcripts.mjs';

export const HELD_DIR = 'held';
// Strictest first. A held message is never delivered to a chat in a mode looser than the one it was sent in.
const MODES = ['plan', 'manual', 'acceptEdits', 'auto', 'bypassPermissions'];

const isText = v => typeof v === 'string';
const isBlocks = list => Array.isArray(list) && list.every(f => isText(f?.mediaType) && isText(f?.data));
const isMessage = m => isText(m?.id) && /^[\w-]{1,200}$/.test(m.id) && isText(m.text) && Number.isFinite(m.at) && MODES.includes(m.mode)
  && isBlocks(m.images) && isBlocks(m.documents) && (m.restarted === undefined || (Array.isArray(m.restarted?.jobs) && m.restarted.jobs.every(isText)));

// The drain lasts `leaseMs` from the last call of drain(), so a restart worker that gave up or died frees the messages soon after.
// `open(id, mode)` gives the chat to deliver to, or in words why it cannot be reached yet. `changed(id, added)` hears that a session's
// held messages changed, with the one that was added.
export function makeHeld({ stateDir, leaseMs, open, changed, log = console.log, warn = console.error }) {
  const dir = path.join(stateDir, HELD_DIR);
  const uploadsDir = path.resolve(stateDir, 'uploads');
  // Each file's message as a page shows it, in the order held. The pictures and files are read again when it is delivered.
  const index = new Map();
  const logged = new Set();
  // Why a session's first held message could not go when last tried, in words for the page. The rest of its messages wait behind it.
  const stuck = new Map();
  const delivering = new Set();
  // Names are numbers that only grow, so sorting them gives the order held, also within one millisecond and after the clock goes back.
  let last = 0;
  let lease = null;

  const draining = () => lease !== null;

  const once = (name, why) => {
    const line = `The held message ${path.join(dir, name)} is not delivered yet: ${why}.`;
    if (logged.has(line)) return;
    logged.add(line);
    warn(line);
  };

  const shownAs = (name, m) => {
    const items = userItems(m.text, undefined, uploadsDir);
    return { key: name, id: m.id, at: m.at, images: m.images.length, documents: m.documents.length, items: items.length ? items : [{ kind: 'user', text: '' }] };
  };

  // The message in a file, or null for one that is gone or is no message, which is left in place. It throws when the file cannot be read for now.
  function read(name) {
    let text;
    try {
      text = fs.readFileSync(path.join(dir, name), 'utf8');
    } catch (e) {
      if (e.code !== 'ENOENT') throw e;
      index.delete(name);
      return null;
    }
    let message = null;
    try { message = JSON.parse(text); } catch { /* said below */ }
    if (isMessage(message)) return message;
    index.delete(name);
    warn(`Left the held message ${path.join(dir, name)} in place, as it is not one GhostShell can read.`);
    return null;
  }

  function write(name, message) {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    fs.chmodSync(dir, 0o700);
    const file = path.join(dir, name);
    const temp = `${file}.tmp`;
    fs.writeFileSync(temp, JSON.stringify(message), { mode: 0o600 });
    fs.renameSync(temp, file);
    index.set(name, shownAs(name, message));
  }

  let names = [];
  try {
    names = fs.readdirSync(dir).filter(n => n.endsWith('.json')).sort();
  } catch (e) {
    if (e.code !== 'ENOENT') warn(`Could not read the held messages in ${dir}: ${e.message}`);
  }
  for (const name of names) {
    if (/^\d{16}\.json$/.test(name)) last = Math.max(last, Number.parseInt(name, 10));
    try {
      const message = read(name);
      if (message) index.set(name, shownAs(name, message));
    } catch (e) {
      once(name, e.message);
    }
  }

  const list = id => [...index].filter(([, m]) => m.id === id).map(([name, m]) => ({ name, ...m }));
  const has = id => [...index.values()].some(m => m.id === id);
  const shown = id => [...index.values()].filter(m => m.id === id).map(({ id: _, ...m }) => ({ ...m, ...(stuck.has(id) && { why: stuck.get(id) }) }));

  const blocked = (id, name, why) => {
    once(name, why);
    if (stuck.get(id) === why) return;
    stuck.set(id, why);
    changed(id);
  };

  // One message at a time and in order. The first that cannot go stops the rest of its session, to be tried again later.
  async function deliver(id) {
    if (delivering.has(id)) return;
    delivering.add(id);
    let name;
    try {
      while (!draining()) {
        name = list(id)[0]?.name;
        if (!name) break;
        const message = read(name);
        if (!message) {
          changed(id);
          continue;
        }
        const chat = open(id, message.mode);
        if (typeof chat === 'string') {
          blocked(id, name, chat);
          break;
        }
        if (MODES.indexOf(chat.mode) > MODES.indexOf(message.mode)) {
          await chat.setMode(message.mode);
          // A restart can have started waiting meanwhile.
          continue;
        }
        const note = message.restarted ? sessionMessage('ghostshell', 'GhostShell', restartNote(message.restarted.jobs)) : '';
        chat.deliver(message.text, message.images, message.documents, note);
        if (!await chat.begun) {
          blocked(id, name, 'Claude Code did not start');
          break;
        }
        // Removed only now that Claude Code has begun a turn, so a failure keeps it. One that cannot be removed is not sent again by this process.
        index.delete(name);
        stuck.delete(id);
        try { fs.unlinkSync(path.join(dir, name)); } catch (e) { warn(`Could not remove the delivered message ${path.join(dir, name)}: ${e.message}`); }
        changed(id);
      }
    } catch (e) {
      blocked(id, name, e.message);
    } finally {
      delivering.delete(id);
    }
  }

  const deliverAll = () => {
    if (draining()) return;
    for (const id of new Set([...index.values()].map(m => m.id))) deliver(id);
  };

  return {
    draining,
    has,
    shown,
    deliverAll,

    // Starts the drain, or renews it.
    drain() {
      if (!lease) log('A restart is waiting, so new turns are held until it is done.');
      clearTimeout(lease);
      lease = setTimeout(() => {
        lease = null;
        log('No restart came, so new turns start again.');
        deliverAll();
      }, leaseMs);
      lease.unref();
    },

    // Keeps a chat's message instead of sending it, and says whether it did. A message to a chat mid-turn steers that turn, so it
    // passes, unless the chat has one held already, which it must not overtake. A message that cannot be written throws.
    hold(chat, { text, images, documents }) {
      if (!has(chat.id) && !(draining() && chat.state === 'idle')) return false;
      last = Math.max(Date.now() * 1000, last + 1);
      const name = `${String(last).padStart(16, '0')}.json`;
      // A mode this list does not know is kept as the one that asks the most.
      write(name, { id: chat.id, at: Date.now(), mode: MODES.includes(chat.mode) ? chat.mode : 'manual', text, images, documents });
      const { id: _, ...added } = index.get(name);
      changed(chat.id, added);
      if (!draining()) setImmediate(() => deliver(chat.id));
      return true;
    },

    // Puts the note of a restart that ended the session's process in front of its first held message, so it goes as one message. False
    // when there is none to put it on, and the note then goes by itself.
    restarted(id, jobs) {
      const name = list(id)[0]?.name;
      if (!name) return false;
      try {
        const message = read(name);
        if (!message) return false;
        write(name, { ...message, restarted: { jobs: [...(message.restarted?.jobs ?? []), ...jobs] } });
        return true;
      } catch (e) {
        warn(`Could not add the restart note to ${path.join(dir, name)}: ${e.message}`);
        return false;
      }
    },
  };
}
