// set_remote_control switches a chat's Remote Control, as the model menu does. Once on, anyone signed in to the chat's Claude account can read and message it,
// so the owner's card says that. See docs/adr/20261028-layout-tools-for-sessions.md.
import { bare, oneLine, refusal } from './groups.mjs';
import { idOf, named, rowOf } from './layout-tools.mjs';

const WARNING = 'Anyone signed in to the Claude account it runs on can then read and message it at claude.ai/code.';

// Never throws, and only an `on` of exactly false drops the warning.
export function remoteSummary(input, subs, sessionId) {
  const asked = input && typeof input === 'object' ? input : {};
  const on = asked.on !== false;
  const id = typeof asked.session_id === 'string' ? asked.session_id.trim() : asked.session_id;
  let session = 'this chat';
  if (id != null && id !== sessionId) {
    const shown = typeof id === 'string' ? bare(id, 80) : '';
    let row;
    try { row = rowOf(subs, id); } catch {}
    session = row ? named(row) : `an unknown session${shown ? ` [${shown}]` : ''}`;
  }
  return `switch ${on ? 'on' : 'off'} Remote Control for ${session}${on ? `\n${WARNING}` : ''}`;
}

export async function setRemoteControl(args, { subs, sessionId }) {
  if (typeof args.on !== 'boolean') throw refusal('Give on as true or false.');
  const id = args.session_id == null ? sessionId : idOf(args);
  let done;
  try {
    done = await subs.remote(id, args.on);
  } catch (err) {
    throw err.status ? refusal(err.message) : err;
  }
  const { was, state, error } = done;
  const who = id === sessionId ? 'this chat' : named(rowOf(subs, id), id);
  if (!args.on) return was.on ? `Switched Remote Control off for ${who}.` : `Remote Control is already off for ${who}. Nothing changed.`;
  if (state === 'connected') {
    return was.on && was.state === 'connected'
      ? `Remote Control is already on and connected for ${who}. Nothing changed.`
      : `Remote Control is on and connected for ${who}.`;
  }
  if (state === 'failed') return `Remote Control could not connect for ${who}: ${oneLine(error, 300)}\nThe switch stays on. Call again to retry.`;
  if (state === 'off') return `Remote Control was switched off for ${who} before it connected.`;
  return `Remote Control is switched on for ${who} but still connecting, so it is not known yet whether it will connect.`;
}
