// The computers a project's sessions can run on: the project menu's list of them, and the question asked when the linked one is offline.
import { api } from './api.js';
import { ask } from './ask.js';
import { icons } from './menu.js';
import { createStore } from './store.js';
import { rootOf } from './tree.js';

export const supportsLinkedComputers = ix => !!ix?.features?.linkedComputers;

// The computer a new session will start on, as /api/new works it out: through its group's project, or else its parent's. Null is this Mac.
export function draftComputer(ix, group, parent) {
  const up = !group && parent ? rootOf(ix, parent) : null;
  const held = ix?.groups.find(g => g.id === group || (up && g.sessions.some(r => r.id === up.id)));
  return ix?.projects?.find(p => p.id === held?.project)?.runsOn ?? null;
}

// `computers` is null until the first answer, and again while the list is read afresh.
export const computerList = createStore({ computers: null, failed: [] });

let loading = false;

async function loadComputers() {
  if (loading) return;
  loading = true;
  computerList.set({ computers: null, failed: [] });
  try {
    const { computers, failed } = await api('api/computers');
    computerList.set({ computers, failed });
  } catch (err) {
    computerList.set({ computers: [], failed: [{ error: err.message }] });
  } finally {
    loading = false;
  }
}

// The "Runs on" item of a project's menu: this Mac, the computers online now, and the linked one even when it is not among them.
// `pick(id)` links the project to a computer, or to none with null.
export function runsOnItem(project, { computers, failed }, pick) {
  const linked = project.runsOn ?? null;
  const row = (computer, value) => {
    const id = computer?.id ?? null;
    const checked = id === (linked?.id ?? null);
    return { id: id ?? 'here', label: computer?.name ?? 'This Mac', value, checked, run: checked ? undefined : () => pick(id) };
  };
  const listed = computers ?? [];
  const missing = linked && !listed.some(c => c.id === linked.id);
  const notes = computers === null
    ? ['Looking for computers']
    : [...(listed.length || failed.length ? [] : ['No computer is online. Run claude remote-control on one.']), ...failed.map(f => (f.account ? `${f.account}: ${f.error}` : f.error))];
  return {
    label: 'Runs on', icon: icons.laptop, value: linked?.name ?? 'This Mac', onOpen: loadComputers,
    items: [
      row(null),
      ...listed.map(c => row(c, c.folder)),
      ...(missing ? [row(linked, computers && 'Offline')] : []),
      ...(notes.length ? [{ separator: true }, ...notes.map(note => ({ note }))] : []),
    ],
  };
}

// Resolves true when the owner wants a start run on this Mac, asked when the linked computer is not online.
export const askHere = computer => new Promise(resolve => ask({
  heading: `${computer} is offline`,
  detail: 'Nothing was started. Start this session on this Mac instead?',
  action: 'Start on this Mac',
  calm: true,
  run: () => resolve(true),
  declined: () => resolve(false),
}));
