// What the model menu says of a chat's Remote Control, which lets the CLI reach and be reached by the owner's sessions elsewhere. `remote` is
// { on, state, error } from the chat's status, and `pick(kind, value)` is what a row does, as in model-rules.js.
export const CONNECTED = 'Connected. Also listed on claude.ai and in the Claude app';

function noteFor({ state, error }) {
  if (state === 'connected') return CONNECTED;
  if (state === 'failed') return error || 'Could not connect.';
  return 'Connecting';
}

export function remoteMenu({ remote, pick }) {
  const items = [{ label: 'Remote Control', switch: remote.on, run: () => pick('remote', !remote.on) }];
  // A group draws only rows, so the note follows it.
  return [{ group: 'Remote Control', heading: false, items }, ...(remote.on ? [{ note: noteFor(remote) }] : [])];
}

// Whether the prompt box's model button says "Remote".
export const isRemote = remote => remote?.state === 'connected';
