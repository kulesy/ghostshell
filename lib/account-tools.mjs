// The tools that switch the active Claude account and move the pins on sessions, groups, projects and routines. Each write goes through a callback the server
// hands the chat in `subs`, which is the code the Accounts page and the pin routes run, so a tool and the owner's click cannot disagree. Results hold names and ids, never an email.
import { cleanName } from './layout.mjs';
import { count, refusal } from './groups.mjs';
import { groupNamed, idOf, idsOf, named, plain, projectNamed, routineNamed, rowOf } from './layout-tools.mjs';

export const USE_NAME = 'use_account';
export const PIN_NAME = 'pin_account';
const ONE_ACCOUNT = 'There is only one account, so there is nothing to switch to or pin to.';
const KINDS = [['session', 'session_id'], ['group', 'group'], ['project', 'project'], ['routine', 'routine']];

// The one account `wanted` names, by id or by name without regard to case, or null for none or for a name two accounts share.
export function accountNamed(wanted, list) {
  const key = wanted.trim();
  const hits = list.filter(a => a.id === key || (key && cleanName(a.name).toLowerCase() === cleanName(key).toLowerCase()));
  return hits.length === 1 ? hits[0] : null;
}

const label = account => `"${plain(account.name)}"`;

function pick(value, list, field) {
  if (typeof value !== 'string' || !cleanName(value)) throw refusal(`Give the account as ${field}, by its name or id from the Accounts page.`);
  const found = accountNamed(value, list);
  if (found) return found;
  const same = list.filter(a => cleanName(a.name).toLowerCase() === cleanName(value).toLowerCase());
  if (same.length > 1) throw refusal(`${field} "${plain(value)}" matches ${same.length} accounts, so it is ambiguous. ${idsOf(same)}`);
  throw refusal(`There is no account called "${plain(value)}". The accounts are ${list.map(label).join(', ')}.`);
}

// The server's 400, 404 and 409 sentences say what is wrong and pass on as refusals. Anything else is a failure.
async function through(run) {
  try {
    return await run();
  } catch (err) {
    throw err.status ? refusal(err.message) : err;
  }
}

const counts = n => `${count(n.sessions, 'session')}, ${count(n.groups, 'group')}, ${count(n.projects, 'project')} and ${count(n.routines, 'routine')}`;
const total = n => n.sessions + n.groups + n.projects + n.routines;

export async function useAccount(args, subs, accounts) {
  if (accounts.length < 2) throw refusal(ONE_ACCOUNT);
  const account = pick(args.account, accounts, 'account');
  const switched = await through(() => subs.useAccount(account.id));
  if (!switched) return `${label(account)} is already the active account. Nothing changed.`;
  return `Switched the active account to ${label(account)}. Anything with no pin starts on it from now. A turn that is running keeps its account, and idle chats on another account stop.`;
}

// The item a single call names, as { kind, id, name } for its reply and its card, or a refusal.
function itemOf(args, subs, groups) {
  const given = KINDS.filter(([, field]) => args[field] != null);
  if (given.length !== 1) throw refusal('Give exactly one of session_id, group, project and routine, with account. Or give from and to to move every pin on one account.');
  const [kind, field] = given[0];
  if (kind === 'session') {
    const id = idOf(args);
    return { kind, id, name: named(rowOf(subs, id), id) };
  }
  if (typeof args[field] !== 'string' || !cleanName(args[field])) throw refusal(`Give the ${kind} as ${field}, by its name or its id.`);
  const picked = kind === 'group' ? groupNamed(args.group, groups, PIN_NAME, idsOf) : kind === 'project' ? projectNamed(args.project, subs.projects(), PIN_NAME) : routineNamed(args.routine, subs.routines(), PIN_NAME);
  if (picked.refusal) throw refusal(picked.refusal);
  const item = picked[kind];
  return { kind, id: item.id, name: `"${plain(item.name)}" [${item.id}]` };
}

export async function pinAccount(args, subs, groups, accounts) {
  if (accounts.length < 2) throw refusal(ONE_ACCOUNT);
  if (args.from !== undefined || args.to !== undefined) return movePins(args, subs, accounts);
  if (!Object.hasOwn(args, 'account')) throw refusal('Give account, by its name or id, or null to clear the pin.');
  const item = itemOf(args, subs, groups);
  const account = args.account === null ? null : pick(args.account, accounts, 'account');
  await through(() => subs.pinAccount(item.kind, item.id, account?.id ?? null));
  if (!account) return `Cleared the pin on the ${item.kind} ${item.name}, and its overflow account with it. It follows what it falls under again: its group, its project or the active account.`;
  return `Pinned the ${item.kind} ${item.name} to ${label(account)}. Its next process starts there, and a turn that is running keeps its account.`;
}

// Every pin on `from` to `to`, or all cleared when `to` is null. An overflow account equal to `to` is cleared by the same write, since a pin may not overflow onto itself.
async function movePins(args, subs, accounts) {
  if (args.account !== undefined || KINDS.some(([, field]) => args[field] != null)) throw refusal('Give either from and to, or one item with account, not both.');
  if (args.from === undefined || !Object.hasOwn(args, 'to')) throw refusal('Give from, and to as an account or null to clear every pin on from.');
  const from = pick(args.from, accounts, 'from');
  const to = args.to === null ? null : pick(args.to, accounts, 'to');
  if (to?.id === from.id) throw refusal(`Pins on ${label(from)} are already on ${label(to)}. Nothing changed.`);
  const had = subs.pinsOn(from.id);
  if (!total(had)) return `Nothing is pinned to ${label(from)}. Nothing changed.`;
  let moved;
  try {
    moved = await subs.movePins(from.id, to?.id ?? null);
  } catch (err) {
    if (!err.status) throw err;
    throw refusal(`${err.message}${err.moved && total(err.moved) ? ` Stopped part way: ${counts(err.moved)} had already ${to ? 'moved' : 'been cleared'}.` : ' Nothing changed.'}`);
  }
  return `${to ? `Moved every pin on ${label(from)} to ${label(to)}` : `Cleared every pin on ${label(from)}`}: ${counts(moved)}. ${to ? `An overflow account of ${label(to)} was cleared, since a pin cannot overflow onto itself.` : 'Their overflow accounts were cleared too.'} A turn that is running keeps its account.`;
}

// What the approval card shows for each write: the account by name and the item by title, with what happens to it. Built from what the call names alone, so it never throws.
export function accountSummary(tool, input, subs, groups, accounts) {
  const asked = input && typeof input === 'object' ? input : {};
  const find = value => (typeof value === 'string' && value.trim() ? accountNamed(value, accounts) : null);
  const show = (value, found) => (found ? label(found) : typeof value === 'string' && value.trim() ? `"${plain(value)}"` : 'an account');
  try {
    if (tool === USE_NAME) return `switch the active account to ${show(asked.account, find(asked.account))}`;
    if (asked.from !== undefined || asked.to !== undefined) {
      const from = find(asked.from);
      const had = from ? ` (${counts(subs.pinsOn(from.id))})` : '';
      return asked.to === null ? `clear every pin on ${show(asked.from, from)}${had}` : `move every pin on ${show(asked.from, from)} to ${show(asked.to, find(asked.to))}${had}`;
    }
    const [kind, field] = KINDS.find(([, f]) => asked[f] != null) ?? [];
    if (!kind) return 'change a pin';
    let item;
    try { ({ name: item } = itemOf(asked, subs, groups)); } catch { item = `"${plain(String(asked[field]))}"`; }
    return asked.account === null ? `clear the pin on the ${kind} ${item}` : `pin the ${kind} ${item} to ${show(asked.account, find(asked.account))}`;
  } catch {
    return tool === USE_NAME ? 'switch the active account' : 'change a pin';
  }
}
