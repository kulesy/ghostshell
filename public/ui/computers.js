// The computers a project's sessions can run on: the project menu's list of them, and the question asked when the linked one is offline.
import { chipAccount } from './account-rules.js';
import { accountList, loadAccounts } from './account-store.js';
import { api } from './api.js';
import { ask } from './ask.js';
import { HOME } from './env.js';
import { tilde } from './format.js';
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

// Asked when the linked computer is not online. It names what a start on this Mac would use, and resolves with that for the start to post, or null to start nothing.
// `mac` is the server's `offline`: the `folder`, with more than one account the `accountCard` and the chip's `account`, or `cannot` with why this Mac cannot
// start it. `changed` says an earlier answer no longer holds.
export async function askHere({ computer, folder, account, accountCard, cannot }, changed = false) {
  let line = null;
  if (accountCard) {
    await loadAccounts(true);
    line = chipAccount({ card: accountCard, accounts: accountList.get().accounts, named: account ?? null });
  }
  const why = cannot || (line && !line.ok ? (line.state === 'signedOut' ? `${line.name} is signed out. Sign it in first.` : 'The account it would start on is no longer listed.') : '');
  const lead = changed ? 'The folder or account changed, so nothing was started.' : 'Nothing was started.';
  return new Promise(resolve => ask({
    heading: `${computer} is offline`,
    detail: why ? `Nothing was started, and it can't start on this Mac. ${why}`
      : [lead, `Start this session on this Mac instead, in ${folder === HOME ? 'your home folder' : tilde(folder, HOME)}?`, line?.line, line?.replaces].filter(Boolean).join(' '),
    action: why ? null : 'Start on this Mac',
    calm: true,
    run: () => resolve({ folder, account: line?.post }),
    declined: () => resolve(null),
  }));
}
