// The tools of an ordinary chat that reach the sessions nested under it, at any depth. As with a group's tools, the server hands each chat
// callbacks for what it may reach, so nothing here imports the server or the runner.
import { mainPull, statusOf } from '../public/ui/pull-rules.js';
import { descendantsOf, rollupLine, rollupOf, treeOf } from '../public/ui/sub-rules.js';
import { bare, cardSummary, count, listLine, LIST_LIMIT, oneLine, readSession, refusal, whole } from './groups.mjs';
import { label, SESSION_TAG } from './notices.mjs';
import { runsElsewhere } from './computers.mjs';

const NOT_BELOW = 'That session is not a sub session of this session, nor one its chips started beside it. Use list_sub_sessions to see the ones you can reach.';

const MESSAGE_MAX = 20_000;

// What a session waits on, one line each, for the page and the tools to show.
export const pendingLines = pending => pending.map(p => ({ tool: oneLine(p.tool, 80), summary: oneLine(cardSummary(p), 200) }));

// What a session reaches: those below it at any depth, and those its chips started beside it, which `startedBy` names.
export const reachOf = (rows, self) => {
  const below = self ? descendantsOf(rows, self.id) : [];
  return { below, beside: self ? rows.filter(r => r.startedBy === self.id && !below.some(b => b.id === r.id)) : [] };
};

// The card's one-line pull request status for a row, from `pulls` (a map of id to the pull requests the server read), or nothing without a main one.
function pullLine(pulls, row) {
  const main = mainPull(pulls?.get(row.id));
  return main ? `PR: ${statusOf(main, row).text} ${main.url}` : '';
}

// `subs.lookup({ archived })` gives this session's own row (null when it has none yet) and the rows of the index, with `parent` running
// through the archived sessions only when `archived` is set.
export function listSubSessions(args, subs, now = Date.now(), pulls = null) {
  const asked = args.include_archived === true;
  const { self, rows } = subs.lookup({ archived: asked });
  const { below, beside } = reachOf(rows, self);
  const name = self ? `Session "${oneLine(self.title, 80) || 'Untitled'}"` : 'This session';
  if (!below.length && !beside.length) return `${name} has no sub sessions.`;
  const roll = rollupOf(rows, self.id, now);
  const flags = [roll.needs && `${roll.needs} ${roll.needs === 1 ? 'needs' : 'need'} you`, roll.working && `${roll.working} working`, roll.elsewhere && `${roll.elsewhere} on another computer`].filter(Boolean);
  const archived = below.filter(row => row.archived).length;
  const aside = beside.length ? `${beside.length} started beside it` : '';
  const head = below.length
    ? `${name}: ${count(roll.total, 'sub session')}${flags.length ? ` (${flags.join(', ')})` : ''}${archived ? `, ${archived} archived` : ''}${aside && `, ${aside}`}`
    : `${name}: no sub sessions, ${aside}`;

  const limit = whole(args.limit, LIST_LIMIT);
  const lines = [];
  let shown = 0;
  const walk = (nodes, depth) => {
    for (const { row, subs: under } of nodes) {
      if (shown >= limit) return;
      shown++;
      const pad = '  '.repeat(depth);
      lines.push(`${pad}${listLine(row, now)}`);
      const rolled = rollupLine(rollupOf(rows, row.id, now));
      if (rolled) lines.push(`${pad}  ${rolled}`);
      const pr = pullLine(pulls, row);
      if (pr) lines.push(`${pad}  ${pr}`);
      const said = subs.summary(row.id, row.cwd)?.line;
      if (said) lines.push(`${pad}  "${oneLine(said, 200)}"`);
      walk(under, depth + 1);
    }
  };
  walk(treeOf(rows, self.id, now), 0);
  if (beside.length && shown < limit) {
    lines.push(`${lines.length ? '\n' : ''}Started from this session's chips, beside it:`);
    for (const row of beside) {
      if (shown >= limit) break;
      shown++;
      lines.push(listLine(row, now));
      const pr = pullLine(pulls, row);
      if (pr) lines.push(`  ${pr}`);
      const said = subs.summary(row.id, row.cwd)?.line;
      if (said) lines.push(`  "${oneLine(said, 200)}"`);
    }
  }
  const cut = below.length + beside.length - shown;
  return [head, lines.join('\n'), cut && `… and ${cut} more, past the limit of ${limit}.`].filter(Boolean).join('\n\n');
}

// The pull requests of the rows the list will show, or null when `subs.pulls` fails: a broken gh must not break the list.
async function pullsOfShown(args, subs, now) {
  try {
    const { self, rows } = subs.lookup({ archived: args.include_archived === true });
    const flat = nodes => nodes.flatMap(({ row, subs: under }) => [row, ...flat(under)]);
    const shown = self ? [...flat(treeOf(rows, self.id, now)), ...reachOf(rows, self).beside].slice(0, whole(args.limit, LIST_LIMIT)) : [];
    return shown.length ? await subs.pulls(shown) : null;
  } catch {
    return null;
  }
}

// The list, with each session's pull request status when the context can read them (it answers at once when it cannot).
export function listSubSessionsWithPulls(args, subs, now = Date.now()) {
  if (!subs.pulls) return listSubSessions(args, subs, now);
  return pullsOfShown(args, subs, now).then(pulls => listSubSessions(args, subs, now, pulls));
}

// Any session below this one at any depth, or started beside it by one of its chips, archived ones included. Every other id gets one answer, so the reply tells nothing about it.
export function readSubSession(args, subs, now = Date.now()) {
  const { self, rows } = subs.lookup({ archived: true });
  const { below, beside } = reachOf(rows, self);
  const row = typeof args.session_id === 'string' ? [...below, ...beside].find(r => r.id === args.session_id) : null;
  if (!row) throw refusal(NOT_BELOW);
  return readSession(row, args, subs.pending(row.id), now);
}

// The text the page already draws as a message from another session. It has a tag of its own because the CLI holds the tag of its peer messages.
// Quotes and angle brackets would end the attributes early, and the notice's title keeps 60 characters of the name, so the sender's title is cut
// to leave room for what follows it. `label` adds three dots to a name it cuts.
const attribute = (text, limit) => label(text, limit).replace(/["<>]/g, '');
// What the sender is to the receiver, shown after its name in the notice's title.
const PARENT = ' (your parent session)';
const OTHER = ' (another session)';
// A closing tag inside the message would end the wrapper early, so it is written with a backslash and stays text.
const CLOSING = new RegExp(`</(?=${SESSION_TAG})`, 'gi');
// `from` and `name` are already safe to put in an attribute.
export const sessionMessage = (from, name, message) => `<${SESSION_TAG} from="${from}" from-name="${name}">\n${message.replace(CLOSING, '<\\/')}\n</${SESSION_TAG}>`;
const peerText = (self, message, relation) => sessionMessage(attribute(self.id, 60), `${attribute(self.title, 60 - relation.length - 3) || 'A session'}${relation}`, message);

// What the reply to a send points at for reading the session back. A group's or section's chat passes its own, whose `has` says whether it can read an id.
const SUB_READER = { read: 'read_sub_session', reaches: 'sub sessions and the sessions its chips started' };

// Delivery goes through `subs.send(row, text)`, which resumes the session if it has no process and answers with the state it was in.
// Any session in the index can be sent to except the sender. Archived sessions are refused, as sending would unarchive them, which is the owner's call through unarchive_session.
export function sendSession(args, subs, reader = null) {
  const { read, reaches } = reader ?? SUB_READER;
  const { self, rows } = subs.lookup({ archived: true });
  if (!self) throw refusal('This session is not in the list of sessions yet, so it cannot send a message. Try again once it has a reply.');
  const row = typeof args.session_id === 'string' ? rows.find(r => r.id === args.session_id) : null;
  if (!row) throw refusal('No session with that id on this Mac. Use find_sessions to look one up by its title.');
  if (row.id === self.id) throw refusal('A session cannot send a message to itself.');
  if (row.remote) throw refusal(`Refused: ${runsElsewhere(row.remote)}. You can message it by name with SendMessage.`);
  const { message } = args;
  if (typeof message !== 'string' || !message.trim()) throw refusal('Give the message to send as message.');
  if (message.length > MESSAGE_MAX) throw refusal(`That message is ${message.length} characters, over the limit of ${MESSAGE_MAX}. Shorten it, or point to a file.`);
  const name = `"${oneLine(row.title, 80) || 'Untitled'}" [${row.id}]`;
  if (row.archived) throw refusal(`Refused: ${name} is archived. Unarchive it with unarchive_session, which the owner approves, then send again.`);
  const reach = reachOf(rows, self);
  const below = reach.below.some(r => r.id === row.id);
  const was = subs.send(row, peerText(self, message.trim(), below ? PARENT : OTHER));
  if (was === 'elsewhere') throw refusal(`Refused: ${name} looks to be running in another app, and a second process on its transcript could corrupt it. Try again once it has stopped.`);
  const later = (reader ? reader.has(row.id) : below || reach.beside.some(r => r.id === row.id))
    ? `This call did not wait for a reply: use ${read} later to see it.`
    : `This call did not wait for a reply, and ${read} reaches only ${reaches}, so you cannot read it. The owner sees the reply in that session's own chat.`;
  if (was === 'held') return `Queued for ${name}. GhostShell is waiting to restart, and delivers it once it is back. ${later}`;
  if (was === 'working') return `Queued for ${name}. It is running a turn, which this does not interrupt, and it reads your message before its next step. ${later}`;
  if (was === 'waiting') return `Queued for ${name}. It is waiting for its owner to approve something, and it reads your message once that is settled. ${later}`;
  return `Delivered to ${name}. It was idle, so it has started a turn to read your message. ${later}`;
}

// What the approval card shows: who the message is for and how it starts.
export function sendSummary(input, subs) {
  let to = typeof input?.session_id === 'string' ? input.session_id : '';
  try {
    const row = subs.lookup({ archived: true }).rows.find(r => r.id === to);
    if (row) to = bare(row.title, 80) || 'Untitled';
  } catch {}
  return `to "${bare(to, 80)}": ${oneLine(input?.message, 200)}`;
}

// Whether a session is in the caller's own tree: its parent, a session below it, or a sibling under the same parent, and the caller
// itself when `self` is set. A send there, or a rename or move, needs no card. Worked out from the links as they are now, archived ones included,
// and never from anything the model says about the target.
export function inOwnTree(subs, sessionId, { self: withSelf = false } = {}) {
  try {
    const { self, rows } = subs.lookup({ archived: true });
    if (!self || typeof sessionId !== 'string') return false;
    if (sessionId === self.id) return withSelf;
    const row = rows.find(r => r.id === sessionId);
    if (!row) return false;
    // A head the list shows under an archived root has no parent there, so the other heads under that root are not its siblings.
    const up = rows.find(r => r.id === self.parent);
    if (up && !up.archived && (row.id === up.id || row.parent === up.id)) return true;
    return descendantsOf(rows, self.id).some(r => r.id === row.id);
  } catch {
    return false;
  }
}

// The project a session is in, or null for Home: its group's, else, for a routine run in no group or family, the one its routine is mapped to.
// `rows` hold archived sessions too, and a run under an archived parent is in no family, as the list shows it under Routines.
export function projectOf(subs, groups, rows, row) {
  const up = row.parent && rows.find(r => r.id === row.parent);
  if (!row.group && (!up || up.archived) && row.routine) return subs.routineProject?.(row.routine) ?? null;
  return groups.find(g => g.id === row.group)?.project ?? null;
}

// Send only, and on top of inOwnTree: the session that made the caller's chip, the session that chip opened under, and the maker's family root (its live
// parent, else itself when top level). Read from the chip itself, so a chip session the owner moved into a group, which loses its links, still reaches them.
// The target must be a listed session of the caller's project that is no group's or section's chat, routine run or archived one. Nothing but the id comes from the model.
export function inChipFamily(subs, groups, sessionId) {
  try {
    const { self, rows } = subs.lookup({ archived: true });
    const chip = self && subs.chipOf?.(self.id);
    if (!chip || typeof sessionId !== 'string' || sessionId === self.id) return false;
    const maker = rows.find(r => r.id === chip.maker);
    const up = maker && rows.find(r => r.id === maker.parent);
    const family = [chip.maker, chip.nestUnder, up && !up.archived ? up.id : null];
    const target = family.includes(sessionId) ? rows.find(r => r.id === sessionId) : null;
    return !!target && !target.archived && !target.groupSession && !target.routine && projectOf(subs, groups, rows, target) === projectOf(subs, groups, rows, self);
  } catch {
    return false;
  }
}

// Whether the owner's setting lets a send to this session go with no card: any listed, unarchived session other than the caller for `any`, and for `project` one
// whose project is the caller's. A group's own chat is in its group's project, and a section's chat or a group that is gone is in none. Home is a project of its own.
// The project comes from the server's rows and groups, never from the model, and any failure asks.
export function inReach(subs, groups, reach, sessionId) {
  try {
    if (reach !== 'any' && reach !== 'project') return false;
    const { self, rows } = subs.lookup({ archived: true });
    const target = self && typeof sessionId === 'string' && sessionId !== self.id ? rows.find(r => r.id === sessionId) : null;
    if (!target || target.archived) return false;
    if (reach === 'any') return true;
    if (!target.groupSession) return (projectOf(subs, groups, rows, target) ?? null) === (projectOf(subs, groups, rows, self) ?? null);
    const group = groups.find(g => g.id === target.groupSession);
    return !!group && (group.project ?? null) === (projectOf(subs, groups, rows, self) ?? null);
  } catch {
    return false;
  }
}

// Why a chip made by this session may not open under `parentId`, or null when it may. The parent must be a listed session in the caller's
// project (Home is a project of its own) and in the caller's family, or be the project's main session: a top level session in a group of that
// project. A nested session's group is its family root's, so that group's project is the session's.
export function chipParentRefusal(subs, groups, parentId) {
  const { self, rows } = subs.lookup({ archived: true });
  if (!self) return 'spawn_task cannot place a chip under a session: this session is not listed yet.';
  const target = rows.find(r => r.id === parentId);
  if (!target) return `spawn_task parent ${oneLine(parentId, 80)} is not a session. Use an id from find_sessions or list_sub_sessions.`;
  if (target.groupSession || target.routine) return 'spawn_task parent cannot be the chat of a group or section, or a routine run, which hold no sessions.';
  const name = `spawn_task parent "${oneLine(target.title, 80)}"`;
  if (target.archived) return `${name} is archived. Unarchive it with unarchive_session first, or leave parent out.`;
  const project = projectOf(subs, groups, rows, self);
  if (project !== projectOf(subs, groups, rows, target)) return `${name} is in another project from this session, and a chip opens only within its own project.`;
  const main = project && !target.parent && groups.find(g => g.id === target.group)?.project === project;
  if (main || inOwnTree(subs, target.id, { self: true })) return null;
  return `${name} is not in this session's family. Use this session, its parent, a sibling, one of its sub sessions or this project's main session, or leave parent out.`;
}
