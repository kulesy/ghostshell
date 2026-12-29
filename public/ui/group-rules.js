// How a group's sessions fall into the parts of its status panel and of the list_group_sessions tool, as rules that need no page, so
// node can test them and the server shares them. The rows are the server's, as they sit in the index.
import { sectionById, sectionSessions, supportsSections } from './sections.js';
import { groupsIn, HOME_VIEW, viewIn } from './scopes.js';
import { findRow, rootOf, withKids } from './tree.js';

// A session that is not archived, waiting or working counts as recent when it was written to within this long.
export const RECENT_MS = 24 * 3600_000;

export const BUCKETS = [
  { key: 'needs', label: 'Needs you' },
  { key: 'working', label: 'Working' },
  { key: 'recent', label: 'Recent activity' },
  { key: 'idle', label: 'Idle' },
  { key: 'elsewhere', label: 'On another computer' },
  { key: 'archived', label: 'Archived' },
];

// The sessions of a group as the index lists them, with those nested under each. The archived ones are not in it.
export const membersOf = group => withKids(group.sessions);

// A session needs the owner while it waits on an approval, and when its mark says it is awaiting, as a Desktop session's does after a turn that ended in a question.
export function bucketOf(row, now = Date.now()) {
  if (row.archived) return 'archived';
  // A row for a session on another computer is filled in as idle, but nothing here knows its state unless it waits on a card.
  if (row.remote && row.state !== 'waiting') return 'elsewhere';
  if (row.state === 'waiting' || row.dot === 'awaiting') return 'needs';
  if (row.state === 'working') return 'working';
  return row.state === 'active' || now - row.lastActivityAt < RECENT_MS ? 'recent' : 'idle';
}

// `rows` is a flat list. Each bucket goes newest first.
export function bucketsOf(rows, now = Date.now()) {
  const buckets = Object.fromEntries(BUCKETS.map(b => [b.key, []]));
  for (const row of rows) buckets[bucketOf(row, now)].push(row);
  for (const list of Object.values(buckets)) list.sort((a, b) => (b.lastActivityAt - a.lastActivityAt) || (a.id < b.id ? -1 : 1));
  return buckets;
}

// "2 need you · 3 working · 12 recent · 140 more", leaving out a part that is empty. Idle and archived sessions are the more, and
// `archived` is given when the archived rows are not in `buckets`, as in the index.
export function summaryOf(buckets, archived = buckets.archived.length) {
  const more = buckets.idle.length + archived;
  const parts = [
    buckets.needs.length && `${buckets.needs.length} ${buckets.needs.length === 1 ? 'needs' : 'need'} you`,
    buckets.working.length && `${buckets.working.length} working`,
    buckets.recent.length && `${buckets.recent.length} recent`,
    more && `${more} more`,
  ].filter(Boolean);
  return parts.length ? parts.join(' · ') : 'No sessions yet';
}

// A server that can run group sessions says so on the list. An older one cannot, so the page shows nothing for them until it does.
export const supportsGroups = ix => !!ix?.features?.groupSessions;

// A server that can delete and order groups says so too. Against an older one the group menu keeps only its moves between projects.
export const supportsGroupEdits = ix => !!ix?.features?.groupEdits;
export const supportsProjectOrder = ix => !!ix?.features?.projectOrder;
export const supportsGroupRename = ix => !!ix?.features?.groupRename;

// A group's chat holds back a ranked update while its owner types. A server that does not say it takes the ping would answer it with a 404, and a
// section's chat is refused it.
export const typingOffered = (ix, id) => !!id && !!ix?.features?.groupUpdates && !!ix.groups?.some(g => g.session?.id === id);

// The most often the page sends the ping.
export const PING_MS = 10_000;
export const pingDue = (last, now = Date.now()) => now - last >= PING_MS;

// A built-in section as a group-shaped object over the sidebar's own lists, kept per list so renders see the same object. Only a list
// with `sections` has one, which an older server's does not.
const made = new WeakMap();

function sectionGroup(ix, id) {
  const entry = ix?.sections?.find(s => s.id === id);
  if (!entry || !sectionById(id)) return null;
  if (!made.has(ix)) made.set(ix, new Map());
  const byId = made.get(ix);
  if (!byId.has(id)) byId.set(id, { id, name: sectionById(id).name, session: entry.session, archived: entry.archived, sessions: sectionSessions(ix, id), section: true });
  return byId.get(id);
}

export const groupById = (ix, id) => (sectionById(id) ? sectionGroup(ix, id) : ix?.groups.find(g => g.id === id) ?? null);

// The address of the new session page, with the group the session will start in when one is chosen.
export const newRoute = group => (group ? `#/new/${encodeURIComponent(group)}` : '#/new');

// The address of the new session page that nests the session under a parent session.
export const newUnderRoute = parent => `#/new-under/${encodeURIComponent(parent)}`;

// The address of the new session page that starts in the folder of a session, and in its group when that group is in a project.
export const newBesideRoute = id => `#/new-beside/${encodeURIComponent(id)}`;

// The new session page an address names, as { group }, under a parent { group: null, parent }, or beside a session { group: null, beside }, or null when it is another page. An id that cannot be decoded is none.
export function parseNewRoute(hash) {
  if (hash === '#/new') return { group: null };
  const prefix = ['#/new-under/', '#/new-beside/', '#/new/'].find(p => hash.startsWith(p));
  if (!prefix) return null;
  let id = null;
  try { id = decodeURIComponent(hash.slice(prefix.length)) || null; } catch {}
  return prefix === '#/new-under/' ? { group: null, parent: id } : prefix === '#/new-beside/' ? { group: null, beside: id } : { group: id };
}

// Where a session started beside this one begins: its folder, and its group when that group is in a project, so the chat lists under that project.
// A pinned session or one in a Home group gives its folder alone. Null while the list lacks the session or it has no folder.
export function besideDraft(ix, id) {
  const row = findRow(ix, id);
  if (!row?.cwd) return null;
  const root = rootOf(ix, id);
  const group = root.pinned ? null : ix.groups.find(g => g.id === root.group);
  return { cwd: row.cwd, group: group && viewIn(ix, group.project) !== HOME_VIEW ? group.id : null };
}

// Where Ctrl+N goes. A session in a project group starts beside it, a group's chat in a project starts in that group, and a new session page
// in a project or under a parent stays. Any other page, and a new session page in Home, starts in the first group of the project the list
// shows, `view`. With none, a session with a folder starts beside it and the rest open the plain page in Home.
// NOTE: [18 Nov 2026] EK - The Mac app's `SidebarOutline.newSessionGroup` takes the same first group, so change the two together.
export function newKeyRoute(ix, hash, view = HOME_VIEW) {
  const open = ix ? viewIn(ix, view) : HOME_VIEW;
  const first = open !== HOME_VIEW ? groupsIn(ix, open)[0] : null;
  const inProject = group => !!group && viewIn(ix, group.project) !== HOME_VIEW;
  const fresh = parseNewRoute(hash);
  if (fresh) {
    if ('parent' in fresh) return hash;
    const placed = 'beside' in fresh ? !!besideDraft(ix, fresh.beside)?.group : inProject(ix?.groups.find(g => g.id === fresh.group));
    return placed || !first ? hash : newRoute(first.id);
  }
  let id = null;
  try { id = decodeURIComponent(hash.slice(4)); } catch {}
  const beside = hash.startsWith('#/s/') ? besideDraft(ix, id) : null;
  if (beside?.group) return newBesideRoute(id);
  const group = hash.startsWith('#/g/') ? ix?.groups.find(g => g.id === id) : null;
  if (inProject(group)) return newRoute(group.id);
  return first ? newRoute(first.id) : beside ? newBesideRoute(id) : newRoute();
}

// The group a new session starts in: the one the address names while it is a group the owner made, or Pinned, which pins it. Before the list
// has loaded the address is taken as it stands, and no other built-in section counts.
export function draftGroup(ix, id) {
  if (!id) return null;
  if (sectionById(id)) return pinsOnStart(id) ? id : null;
  return !ix || ix.groups.some(g => g.id === id) ? id : null;
}

// Whether a new session page that names this section pins the session it starts, as Pinned's chat does.
export const pinsOnStart = id => sectionById(id)?.place === 'pin';

// What the new session button on a header starts a session in: its group, Pinned, or no group for Started here, which a session in no group
// shows in. Ungrouped is loose too, but it lists Claude Desktop's sessions, and the other sections hold none started here, so each has no
// button and this is undefined.
export function startsFrom(group) {
  if (!group.section) return group.id;
  if (pinsOnStart(group.id)) return group.id;
  return group.id === 'started' ? null : undefined;
}

// The group or section whose own session this is, or null. A link to that session opens it.
export function groupOfSession(ix, id) {
  if (!id) return null;
  const entry = ix?.sections?.find(s => s.session?.id === id);
  return entry ? sectionGroup(ix, entry.id) : ix?.groups.find(g => g.session?.id === id) ?? null;
}

// What a group's pane shows: its chat when the list has the group, and else why not. A section needs a server that knows them as well.
export function paneOf(ix, id) {
  if (!ix) return 'unloaded';
  if (!supportsGroups(ix) || (sectionById(id) && !supportsSections(ix))) return 'unsupported';
  return groupById(ix, id) ? 'ready' : 'missing';
}

// The state that lights a group's button in the sidebar: its session at work or waiting for the owner, else none.
export const litState = session => (session?.state === 'working' || session?.state === 'waiting' ? session.state : null);

// What the question before a group is deleted says: where its sessions go, what happens to its chat, and that nothing is deleted. The
// count is the one the group's header shows.
export function deleteDetail(group) {
  const count = membersOf(group).length;
  const lit = litState(group.session);
  return [
    count ? `${count === 1 ? '1 session becomes' : `${count} sessions become`} ungrouped.` : 'It has no sessions.',
    ...(group.session ? [lit ? `Its chat is ${lit === 'waiting' ? 'waiting for you' : 'working'}, so it stops, and is hidden with its transcript kept.` : 'Its chat is hidden, and its transcript is kept.'] : []),
    ...(count || group.session ? ['No session is deleted.'] : []),
  ].join(' ');
}

// A fold kept per group: a group is in the map only while it is not in its usual state, so the browser keeps no entry for the rest.
export function flipped(all, id) {
  const { [id]: was, ...rest } = all;
  return was ? rest : { ...rest, [id]: true };
}
