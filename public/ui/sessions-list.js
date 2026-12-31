// The list of sessions on the left, for the view the projects sidebar picks. Home has the routines, the groups outside projects and the
// sessions started here or in a terminal, and a project has its groups. Pinned sessions show in every view. A row can be dragged
// onto a section to move it there, or onto another row to nest it under that one, and a group's header can be dragged among the groups
// or onto a project. Everything else is done from menus, so a phone can do it all.
import { useAccounts } from './account-list.js';
import { accountMenu as pinItems, rowAccountMenu, supportsAccounts, supportsSendReach } from './account-rules.js';
import { api } from './api.js';
import { ask } from './ask.js';
import { isRunning, stopQuestion, subsRunning } from './close.js';
import { computerList, runsOnItem, supportsLinkedComputers } from './computers.js';
import { dragRows, pointIn } from './drag.js';
import { forgetDrafts } from './draft.js';
import { HOME } from './env.js';
import { clean, NameForm } from './forms.js';
import { DOT_LABEL, duration, folderName, STATE_LABEL, when } from './format.js';
import { GroupChatHead, NewHereButton } from './group-button.js';
import { canGrab, orderNote, parseTarget, slotFor, slotTarget, viewTargets } from './group-drag-rules.js';
import { deleteDetail, groupById, newKeyRoute, newRoute, newUnderRoute, parseNewRoute, startsFrom, supportsGroupEdits, supportsGroupRename, supportsGroups, supportsProjectOrder } from './group-rules.js';
import { isWide, useClock, useLocal, useModifier, useStore } from './hooks.js';
import { Fragment, html, useEffect, useLayoutEffect, useRef, useState } from './html.js';
import { carriedOf, leavers, manyNestTargets, manyTargets, manyUndoNote, movedNote, nestedNote, pinnedNote, placeName, placeTo, refuseNest, topmost, unnestedNote } from './many-rules.js';
import { draw, icons, layerId, Menu, opener } from './menu.js';
import { UNTITLED } from './order.js';
import { ParentForm } from './parent-form.js';
import { anchorAt, archiveNote, extend, inOrder, NO_PICK, parentNote, parentUndoNote, prune, sessions, stayAfter, step, stopDetail, supportsMany, supportsNewParent, toggle as toggleRow, unarchiveNote, withSubs } from './pick.js';
import { ProjectsPanel, ProjectsToggle } from './projects.js';
import { byHeading, idleWords, isEarlierRun, retryTip, retryWords, routineFor, routineHash, routineMoveTargets, ROUTINES_HASH, supportsRoutineEdits, supportsRoutineProjects, titledRoutine, unrunRoutines } from './routine-rules.js';
import { ManageRoutines, moveToProject, renameRoutine, routineItems } from './routines.js';
import { ManageScheduled, scheduledItems } from './scheduled.js';
import { chipCount, CHIPS_HASH, supportsChips } from './chips-rules.js';
import { inSidebar, noteOf, ordered, scheduledHash, SCHEDULED_HASH, supportsScheduled } from './scheduled-rules.js';
import { groupsIn, HOME_VIEW, routinesIn, routineView } from './scopes.js';
import { findPlaces, findSessions } from './search-rules.js';
import { LoadState, Shell } from './shell.js';
import { archiveHint, keyHint, onMac, shortcut } from './shortcuts.js';
import { local } from './storage.js';
import { familyNote } from './sub-panel-rules.js';
import { descendantsOf } from './sub-rules.js';
import { sessionActions, sessionIndex } from './subs.js';
import { swipeRows } from './swipe.js';
import { say } from './toast.js';
import { dismissTooltip } from './tooltip.js';
import { archiveTarget, everyRow, findRow, LOOSE, LOOSE_NAMES, looseHome, moveTargets, neighbour, nestTargets, nextOpen, nextStop, rootOf, sessionTargets, settling, stayAbove, TITLE_MAX, withKids } from './tree.js';
import { askBox, endWalk, MODAL, stayInBox, walkKey, watchWalk } from './walk-focus.js';

// The target a row is while another is dragged over it, which only its middle half counts as. See targetAt in drag.js.
const NEST = 'nest:';

const sessionHash = id => `#/s/${encodeURIComponent(id)}`;

// Long enough that a held arrow key opens the session it rests on, not every one it passes.
const WALK_SETTLE_MS = 150;

// `drop` is whether a dragged row can nest here, and `over` whether it would land here now, which the row says at its right end, or `refused` when
// the drop would be turned away.
// A working row's time sits there too, from `turnStart`, which stampTurns puts on this page's clock. The mark is the server's `dot`.
// Where the session is and when it last ran: a mouse reads it in the row's tooltip and a touch screen, which has none, on a second line.
// The line stays in the row for a screen reader either way, so the CSS only hides it from the eye.
// `dot` stands in for the row's own mark, as a folded family's does. `note` stands in the row's end for a run that is not timed, with
// `tip` ahead of the tooltip, as a routine's queued retry does.
function RowLink({ r, title = r.title, dot = r.dot, note, tip, current, lifted, marked, picked, drop, over, refused }) {
  const timed = r.turnStart != null;
  useClock(timed, r.turnStart);
  const last = when(r.lastActivityAt);
  // A session on a linked computer opens on claude.ai, unless it has a card open, which GhostShell's own panel shows. Its folder and any
  // other state are not known, so the row names the computer instead.
  const remote = r.remote;
  const away = !!remote && !remote.waits;
  const where = away ? '' : [folderName(r.cwd, HOME), r.branch, DOT_LABEL[r.dot] ?? STATE_LABEL[r.state]].filter(Boolean).join(' · ');
  const at = title === last ? '' : last;
  const detail = [where, at].filter(Boolean).join(' · ');
  const noted = !!note && !over && !timed;
  const hover = [tip, remote && `Runs on ${remote.computer}`, detail].filter(Boolean).join(' · ');
  return html`<a class="row" href=${away ? remote.url : sessionHash(r.id)} target=${away ? '_blank' : null} rel=${away ? 'noopener noreferrer' : null} data-id=${r.id} draggable=${false} data-lifted=${lifted || null} data-menu=${marked || null} data-picked=${picked || null}
    data-drop=${drop ? NEST + r.id : null} data-drop-middle=${drop ? '' : null} data-over=${over || null} data-refused=${(over && refused) || null} aria-current=${current === r.id ? 'page' : null}
    data-tip=${hover || null} data-tip-side="right" data-tip-delay="700">
    ${dot ? html`<span class="row-dot" data-dot=${dot} aria-hidden="true">${dot === 'error' ? draw(icons.triangleAlert) : null}</span>` : null}
    <span class="row-title">${title || UNTITLED}</span>${picked ? html`<span class="sr">, selected</span>` : null}
    ${over ? html`<span class="row-nest">${refused ? "Can't nest" : 'Nest here'}</span>` : timed ? html`<span class="row-run" aria-hidden="true">${duration(Date.now() - r.turnStart)}</span>` : noted ? html`<span class="row-nest row-idle">${note}</span>` : remote ? html`<span class="row-nest row-remote">${draw(away ? icons.externalLink : icons.laptop)}<span class="sr">Runs on </span><span class="row-computer">${remote.computer}</span></span>` : null}
    ${detail && !noted ? html`<span class="row-meta">${where ? html`<span class="row-where">${where}</span>` : null}${at ? html`<time class="row-time">${where ? ' · ' : ''}${at}</time>` : null}</span>` : null}</a>`;
}

// The dots button at the end of a session's row, beside the link. It opens the row's menu under itself, for a pointer with no right
// click to use, and shows while the pointer is over the row or the focus is in it.
function RowMore({ r, title = r.title, tree }) {
  const label = `Actions for ${title || UNTITLED}`;
  const open = tree.shown?.key === 'row' && tree.shown.session === r.id;
  const trigger = opener((button, entry) => tree.rowMenu(r.id, button, entry));
  return html`<button class="more" type="button" aria-label=${label} data-tip=${label} aria-haspopup="menu" aria-expanded=${open} aria-controls=${open ? layerId(tree.shown.id) : null} data-state=${open ? 'open' : 'closed'} ...${trigger}>${dots()}</button>`;
}

// A row being renamed shows its form where the link was.
const Row = ({ tree, ...props }) => html`<li>${tree.renaming === props.r.id ? tree.sessionForm(props.r) : html`<${RowLink} ...${props} /><${RowMore} r=${props.r} tree=${tree} />`}</li>`;

const rowOf = id => `a.row[data-id="${CSS.escape(id)}"]`;

const dots = () => html`<svg viewBox="0 0 20 20" width="16" height="16" aria-hidden="true"><circle cx="4.5" cy="10" r="1.6" fill="currentColor"/><circle cx="10" cy="10" r="1.6" fill="currentColor"/><circle cx="15.5" cy="10" r="1.6" fill="currentColor"/></svg>`;

const chevron = () => draw(['m9 18 6-6-6-6'], 'chevron');

const Empty = ({ paths, title, action, children }) => html`<div data-slot="empty">
  <div data-slot="empty-header">
    <div data-slot="empty-icon" data-variant="icon">${draw(paths)}</div>
    <div data-slot="empty-title">${title}</div>
    <div data-slot="empty-description">${children}</div>
  </div>
  ${action ? html`<div data-slot="empty-content">${action}</div>` : null}
</div>`;

// The places a carried group can go when the projects sidebar is not on screen. It covers the header, so the list below never moves.
const MoveStrip = ({ targets, over }) => html`<div class="move-strip" aria-hidden="true">
  <span class="move-label">Move to</span>
  ${targets.map(t => html`<span key=${t.id} class="move-chip" data-drop=${t.id} data-over=${over === t.id || null}>${t.label}</span>`)}
</div>`;

// The header of a group. `menu` is { label, items } for the button at its end, or null for a header with no actions.
// The same menu opens on a right click, at the pointer, or the menu key, under the button. `chat` is the group, or a built-in section, when
// it has a session of its own: the header then opens that session, the chevron beside it folds the section, and a button starts a new session
// there if the section can hold one. Without `chat` the header folds the section. `extra` is another small button. A built-in section
// has no menu: none of a group's actions fits it. `handle` is the group's id when the header can be dragged. `form` is the rename box that
// takes the header's place, and a header with it has no handle, so it cannot be carried while the name is typed.
function Head({ id, name, count, open, toggle, menu, chat, extra, handle, form, current, tree }) {
  const pop = (button, point, entry) => tree.pop(id, menu, button, { point, entry });
  const trigger = opener((button, entry) => pop(button, null, entry));
  const shown = tree.shown?.key === id;
  if (form) return html`<div class="bar">${form}</div>`;
  const from = chat ? startsFrom(chat) : undefined;
  return html`<div class=${['bar', menu && 'has-menu', (from !== undefined || extra) && 'has-tool'].filter(Boolean).join(' ')} data-handle=${handle || null} onContextMenu=${menu && (e => { e.preventDefault(); pop(e.currentTarget.querySelector('.more[aria-haspopup]'), pointIn(e.currentTarget, e)); })}>
    ${chat
      ? html`<${GroupChatHead} group=${chat} name=${name} count=${count} current=${current === chat.session?.id} />`
      : html`<button class="group-head" type="button" data-key=${id} aria-expanded=${open} onClick=${() => toggle(id, open)}><span class="name">${name}</span> <span class="badge count">${count}</span>${chevron()}</button>`}
    ${from !== undefined ? html`<${NewHereButton} label=${`New session in ${chat.name}`} start=${() => newSession(from)} />` : null}
    ${extra}
    ${menu ? html`<button class="more" type="button" aria-label=${menu.label} data-tip=${menu.label} aria-haspopup="menu" aria-expanded=${shown} aria-controls=${shown ? layerId(tree.shown.id) : null} data-state=${shown ? 'open' : 'closed'} ...${trigger}>${dots()}</button>` : null}
    ${chat ? html`<${FoldButton} label=${`Sessions in ${name}`} open=${open} controls=${count ? `rows-${id}` : null} onClick=${() => toggle(id, open)} />` : null}
  </div>`;
}

function Section({ id, name, count, collapsed, toggle, drop, over, lifted, line, menu, chat, extra, handle, form, current, tree, children }) {
  const open = !collapsed[id];
  return html`<section class="group" data-section=${id} data-drop=${drop ? id : null} data-over=${over || null} data-lifted=${lifted || null} data-line=${line || null}>
    <${Head} id=${id} name=${name} count=${count} open=${open} toggle=${toggle} menu=${menu} chat=${chat} extra=${extra} handle=${handle} form=${form} current=${current} tree=${tree} />
    ${open && children ? html`<ul class="rows" id=${`rows-${id}`}>${children}</ul>` : null}</section>`;
}

// The button at the end of a row that folds the rows nested under it in and out. The list it controls is drawn only while it is open.
const FoldButton = ({ label, open, controls, onClick }) => html`<button class="fold" type="button" aria-expanded=${open} aria-controls=${open ? controls : null} aria-label=${label} data-tip=${label} onClick=${onClick}>${chevron()}</button>`;

// The latest run of a routine, with the earlier ones folded away until asked for.
// A routine's row opens its latest run and shows the routine's title. The arrow at its end folds the earlier runs out underneath, each by its date.
function Routine({ g, routine, rowProps, open, onToggle, tree }) {
  const earlier = g.earlier.length;
  const runs = `${earlier} earlier run${earlier > 1 ? 's' : ''}`;
  const renaming = tree.renaming === g.latest.id;
  const title = g.title ?? g.latest.title;
  const list = `runs-${g.latest.id}`;
  const queued = routine?.enabled === true && routine.retry ? routine : null;
  return html`<li class=${earlier ? 'has-fold' : null}>
    ${renaming ? tree.sessionForm(g.latest) : html`<${RowLink} r=${g.latest} title=${title} note=${queued && retryWords(queued.retry)} tip=${queued && retryTip(queued)} ...${rowProps(g.latest)} /><${RowMore} r=${g.latest} title=${title} tree=${tree} />`}
    ${earlier && !renaming ? html`<${FoldButton} label=${runs} open=${open} controls=${list} onClick=${() => onToggle(g.name)} />` : null}
    ${earlier && open ? html`<ul class="sub-rows earlier-runs" id=${list}>${g.earlier.map(r => html`<${Row} key=${r.id} r=${r} title=${when(r.lastActivityAt)} ...${rowProps(r)} tree=${tree} />`)}</ul>` : null}
  </li>`;
}

// A group of routines in the Routines section. Its heading folds their rows away, and the fold is kept with the sections' under a key no
// section or group id can take. The list's id is the heading's place in the section, so a name never reaches the DOM as an id.
function RoutineHeading({ name, index, count, collapsed, toggle, children }) {
  const key = `routine-heading:${name}`;
  const open = !collapsed[key];
  const list = `rows-routines-${index}`;
  return html`<li class="routine-heading">
    <button class="group-head" type="button" aria-expanded=${open} aria-controls=${open ? list : null} onClick=${() => toggle(key, open)}><span class="name">${name}</span> <span class="badge count">${count}</span>${chevron()}</button>
    ${open ? html`<ul class="rows" id=${list}>${children}</ul>` : null}
  </li>`;
}

// A routine that has no run in the list. Its row opens the routine, and it has the menu a run's row has for its routine, by the dots
// button or a right click. It is not a session, so it has no data-id and the selecting, archiving and dragging of rows leave it alone.
function IdleRoutine({ r, editable, tree }) {
  const key = `routine:${r.id}`;
  const label = `Actions for ${r.title}`;
  const open = tree.shown?.key === key;
  const trigger = opener((button, entry) => tree.pop(key, tree.routineMenu(r), button, { entry }));
  const popAt = e => {
    e.preventDefault();
    tree.pop(key, tree.routineMenu(r), e.currentTarget.querySelector('.more'), { point: pointIn(e.currentTarget, e) });
  };
  return html`<li onContextMenu=${popAt}>
    <a class="row" href=${editable ? routineHash(r.id) : ROUTINES_HASH} data-idle=${r.id} draggable=${false} data-menu=${open || null}
      data-tip=${retryTip(r)} data-tip-side="right" data-tip-delay="700">
      <span class="row-title">${r.title}</span><span class="row-nest row-idle">${idleWords(r)}</span></a>
    <button class="more" type="button" aria-label=${label} data-tip=${label} aria-haspopup="menu" aria-expanded=${open} aria-controls=${open ? layerId(tree.shown.id) : null} data-state=${open ? 'open' : 'closed'} ...${trigger}>${dots()}</button>
  </li>`;
}

// A scheduled session that has not started, or one that was skipped and stays with its reason. Its row opens its form, and the menu is the
// one the Scheduled sessions page has. It is not a session, so like an idle routine it has no data-id.
function ScheduledRow({ s, tree }) {
  const key = `scheduled:${s.id}`;
  const label = `Actions for ${s.title}`;
  const open = tree.shown?.key === key;
  const note = noteOf(s);
  const trigger = opener((button, entry) => tree.pop(key, tree.scheduledMenu(s), button, { entry }));
  const popAt = e => {
    e.preventDefault();
    tree.pop(key, tree.scheduledMenu(s), e.currentTarget.querySelector('.more'), { point: pointIn(e.currentTarget, e) });
  };
  return html`<li onContextMenu=${popAt}>
    <a class="row" href=${s.status === 'pending' ? scheduledHash(s.id) : SCHEDULED_HASH} data-scheduled=${s.id} draggable=${false} data-menu=${open || null}
      data-tip=${note.text} data-tip-side="right" data-tip-delay="700">
      <span class="row-title">${s.title}</span><span class="row-nest row-idle" data-tone=${note.tone}>${note.text}</span></a>
    <button class="more" type="button" aria-label=${label} data-tip=${label} aria-haspopup="menu" aria-expanded=${open} aria-controls=${open ? layerId(tree.shown.id) : null} data-state=${open ? 'open' : 'closed'} ...${trigger}>${dots()}</button>
  </li>`;
}

// A session with others nested under it. Its row opens it, and the arrow at its end folds the nested ones in and out underneath.
// While one of them is carried (`holds`), their list takes a drop as a nest under this session, so letting go anywhere in it leaves
// the carried session where it is, instead of falling through to the section and taking it out.
// Folded, the row takes the mark of the most urgent session under it when that outranks its own, and the arrow says what is under it.
function Family({ r, rowProps, holds, open, onToggle, tree }) {
  const count = r.children.length;
  const note = open ? null : familyNote(r);
  const nested = note?.label ?? `${count} nested session${count > 1 ? 's' : ''}`;
  const renaming = tree.renaming === r.id;
  const list = `family-${r.id}`;
  return html`<li class="has-fold">
    ${renaming ? tree.sessionForm(r) : html`<${RowLink} r=${r} dot=${note?.dot} ...${rowProps(r)} /><${NewHereButton} label=${`New session under ${r.title || UNTITLED}`} start=${() => newUnder(r.id)} /><${RowMore} r=${r} tree=${tree} />`}
    ${renaming ? null : html`<${FoldButton} label=${nested} open=${open} controls=${list} onClick=${() => onToggle(r.id)} />`}
    ${open ? html`<ul class="sub-rows" id=${list} aria-label=${`Nested under ${r.title || UNTITLED}`} data-drop=${holds ? NEST + r.id : null}>${r.children.map(c => html`<${Row} key=${c.id} r=${c} ...${rowProps(c)} tree=${tree} />`)}</ul>` : null}
  </li>`;
}

// While a row is dragged, every section that can take it is shown, so an empty Pinned or group is still a place to drop it.
// A group always shows, empty or not, so one that was just made can be found and filled.
// Over a row, the row is the target and no section is. The carried row and the ones nested under it dim, and take no drop.
// A drag that carries a selection (`drag.ids`) dims every picked row with its family, and keeps them as targets so a drop on one says it cannot nest.
// `carry` is a group carried by its header instead: it dims, and a line marks the place among the groups it would land in.
function Sections({ ix, view, current, collapsed, toggle, folded, toggleFold, openRoutines, toggleRoutine, routines, routinesOpen, scheduled, scheduledOpen, drag, carry, tree, picked, newKey }) {
  const carried = drag && findRow(ix, drag.id);
  const many = drag?.ids ?? null;
  const lifting = many ? withKids(many.map(id => findRow(ix, id)).filter(Boolean)) : carried ? [carried, ...(carried.children ?? [])] : [];
  const together = new Set(lifting.map(r => r.id));
  const nesting = drag?.over?.startsWith(NEST) ? drag.over.slice(NEST.length) : null;
  const refusal = many && nesting ? refuseNest(ix, many, nesting) : '';
  const over = nesting ? null : drag?.over;
  const lands = over && carried && !many && LOOSE.includes(over) ? looseHome(carried) ?? over : over;
  const marked = tree.shown?.session;
  const rowProps = r => ({ current, lifted: together.has(r.id), marked: r.id === marked, picked: picked.has(r.id), drop: many ? !r.routine : !!carried && !together.has(r.id) && !r.routine, over: r.id === nesting, refused: r.id === nesting && !!refusal });
  const holders = new Set((many ?? [drag?.id]).map(id => findRow(ix, id)?.parent).filter(Boolean));
  const rows = list => list.map(r => (r.children
    ? html`<${Family} key=${r.id} r=${r} rowProps=${rowProps} holds=${holders.has(r.id)} open=${!folded[r.id]} onToggle=${toggleFold} tree=${tree} />`
    : html`<${Row} key=${r.id} r=${r} ...${rowProps(r)} tree=${tree} />`));
  const section = (id, name, list, body, { drop = true, always = false, menu = null, chat = null, extra = null, handle = null, form = null, lifted = false, line = null } = {}) => {
    if (!list.length && !always && !(drag && drop)) return null;
    return html`<${Section} key=${id} id=${id} name=${name} count=${withKids(list).length} collapsed=${collapsed} toggle=${toggle} drop=${drop && !carry} over=${lands === id} lifted=${lifted} line=${line} menu=${menu} chat=${chat} extra=${extra} handle=${handle} form=${form} current=${current} tree=${tree}>${list.length ? body : drag ? html`<li class="drop-hint">Drop here</li>` : null}<//>`;
  };
  const home = view === HOME_VIEW;
  const project = ix.projects.find(p => p.id === view);
  const groups = groupsIn(ix, view);
  const place = parseTarget(carry?.over);
  const grab = canGrab({ edits: supportsGroupEdits(ix), count: groups.length, targets: viewTargets(ix.projects, view).length });
  const group = g => section(g.id, g.name, g.sessions, rows(g.sessions), {
    always: true,
    menu: tree.groupMenu(g),
    chat: supportsGroups(ix) ? g : null,
    handle: grab ? g.id : null,
    form: tree.renamingGroup === g.id ? tree.groupRenameForm(g) : null,
    lifted: carry?.id === g.id,
    line: place?.beside === g.id ? place.side : null,
  });
  const adding = !!project && tree.form?.kind === 'group' && tree.form.project === project.id;
  const idle = unrunRoutines(ix, routines).filter(r => routineView(ix, r.id) === view);
  const here = routinesIn(ix, view);
  const waiting = home && supportsScheduled(ix) ? ordered(inSidebar(scheduled?.scheduled)) : [];
  const routineRows = ({ runs, idle }) => [
    ...runs.map(g => html`<${Fragment} key=${g.name}><${Routine} g=${g} routine=${routines?.routines?.find(r => r.id === g.name)} rowProps=${rowProps} open=${openRoutines.has(g.name)} onToggle=${toggleRoutine} tree=${tree} /><//>`),
    ...idle.map(r => html`<${IdleRoutine} key=${`idle:${r.id}`} r=${r} editable=${supportsRoutineEdits(ix)} tree=${tree} />`),
  ];
  const { loose, headings } = byHeading(here, idle);
  const parts = [
    home && supportsScheduled(ix) && section('scheduled', 'Scheduled', waiting, waiting.map(s => html`<${ScheduledRow} key=${s.id} s=${s} tree=${tree} />`),
      { drop: false, extra: html`<${ManageScheduled} current=${scheduledOpen} />` }),
    section('routines', 'Routines', [...here, ...idle], [
      ...routineRows(loose),
      ...headings.map((h, i) => html`<${RoutineHeading} key=${`heading:${h.name}`} name=${h.name} index=${i} count=${h.runs.length + h.idle.length} collapsed=${collapsed} toggle=${toggle}>${routineRows(h)}<//>`),
    ], { drop: false, chat: home ? groupById(ix, 'routines') : null, extra: html`<${ManageRoutines} current=${routinesOpen} />` }),
    section('pinned', 'Pinned', ix.pinned, rows(ix.pinned), { chat: groupById(ix, 'pinned') }),
    ...groups.map(group),
    adding && tree.groupForm(project),
    project && !groups.length && !adding && html`<${Empty} paths=${icons.folderPlus} title="No groups yet" action=${html`<button class="btn new-group" data-variant="outline" data-size="sm" type="button" onClick=${() => tree.newGroup(project, ['.new-group'])}>New group</button>`}>Make one with New group, or move one here from a group's menu in Home.<//>`,
    home && section('started', LOOSE_NAMES.started, ix.started, rows(ix.started), { chat: groupById(ix, 'started') }),
    home && section('ungrouped', LOOSE_NAMES.ungrouped, ix.ungrouped, rows(ix.ungrouped), { chat: groupById(ix, 'ungrouped') }),
    home && section('other', LOOSE_NAMES.other, ix.other, rows(ix.other), { chat: groupById(ix, 'other') }),
  ].filter(Boolean);
  return parts.length ? parts : html`<${Empty} paths=${icons.messageSquarePlus} title="No sessions found">Press <kbd>${newKey}</kbd> to start one.<//>`;
}

// The arrows walk the list like a tree: up and down through headers and rows, left and right to fold a section or the sessions
// nested under a row. Up and down also open the session they land on (see `landed`), and Enter opens the focused row, as a link does.
// With nothing focused, up or down starts at the open session.
const STOPS = '.group-head, a.row[data-id], a.row[data-idle], a.row[data-scheduled]';

// A header's menu button and a row's menu and fold buttons belong to the header or row beside them, so the arrows carry on from there.
function stopBeside(el) {
  if (el?.matches?.('.more, .fold')) return el.closest('.bar')?.querySelector('.group-head') ?? el.parentElement.querySelector(':scope > a.row');
  return el;
}

// `landed(id, held)` hears the session an up or down arrow came to, or null for a stop that is not one and for Home and End. `held` is e.repeat.
function walk(e, box, landed) {
  if (e.altKey || e.ctrlKey || e.metaKey || e.shiftKey || !box || document.activeElement?.closest?.('input, textarea, form')) return;
  const stops = [...box.querySelectorAll(STOPS)];
  const at = stops.indexOf(stopBeside(document.activeElement));
  // focus() alone would put a stop that was out of view in the middle of the list, so the list scrolls only as far as its nearest edge.
  const go = el => { e.preventDefault(); el.focus({ preventScroll: true }); el.scrollIntoView({ block: 'nearest' }); };
  const to = nextStop(stops.length, at, e.key, Math.max(stops.indexOf(box.querySelector('a.row[aria-current="page"]')), 0));
  if (to >= 0) {
    go(stops[to]);
    landed?.(e.key.startsWith('Arrow') ? stops[to].dataset.id ?? null : null, e.repeat);
    return;
  }
  const here = stops[at];
  if (!here || (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft')) return;
  const opening = e.key === 'ArrowRight';
  const item = here.parentElement;
  const fold = here.matches('[aria-expanded]') ? here : item.querySelector(':scope > .fold');
  // A nested row goes left to the row it is nested under, and a row with its fold open goes right to the first one nested under it.
  const owner = item.parentElement.closest('.sub-rows')?.parentElement.querySelector(':scope > a.row');
  if (fold && (fold.getAttribute('aria-expanded') === 'true') !== opening) { e.preventDefault(); fold.click(); }
  else if (!opening && owner) go(owner);
  else if (opening) {
    const first = item.querySelector(':scope > :is(.sub-rows, .rows) a.row');
    if (first) go(first);
  } else {
    // A row under a routine heading goes up to that heading, and a heading to the section's own head, which has nowhere to go.
    const up = [here.closest('.routine-heading')?.querySelector(':scope > .group-head'), here.closest('.group')?.querySelector('.group-head')].find(head => head && head !== here);
    if (up) go(up);
  }
}

// Opens a new session, in a group when one is given. When a new session page is open already the cursor goes to its message box, because
// that page is not mounted again and the box only takes the focus when it is.
const openDraft = to => {
  const open = !!parseNewRoute(location.hash);
  if (location.hash !== to) location.hash = to;
  if (open) document.getElementById('text')?.focus();
};
const newSession = group => openDraft(newRoute(group));
export const newUnder = parent => openDraft(newUnderRoute(parent));
// What Ctrl+N and the New session items do: start in the project the list shows, beside what is on screen.
export const newHere = () => openDraft(newKeyRoute(sessionIndex.get().ix, location.hash, local.get('scope', null)));
// What Ctrl+Shift+N and New session in Home do: start in the home folder, whatever is open.
export const newHome = () => openDraft(newRoute());

// The Move to items for `targets` (see sessionTargets), with each project's groups under its name. What follows the projects' groups is Home's,
// and takes a heading of its own so the sections read alike. `choice(label, section, where)` makes one item.
function placeItems(targets, choice) {
  const entries = targets.map(t => (t.group
    ? { group: t.group, items: t.items.map(i => choice(i.label, i.section, `${i.label} in ${t.group}`)) }
    : choice(t.label, t.section, t.label)));
  const lastProject = targets.map(t => !!t.group).lastIndexOf(true);
  const tail = lastProject >= 0 ? entries.splice(lastProject + 1) : [];
  if (tail.length) entries.push({ group: 'Home', items: tail });
  return entries.flatMap((entry, n) => (n && (entry.group || entries[n - 1].group) ? [{ separator: true }, entry] : [entry]));
}

// A note about something that did not work, which shows with a warning. No reason means no note, and clears an older one.
const problemNote = text => say(text, { problem: true });

// `projects` is the projects sidebar's state, which the app owns because the search changes it as well.
// `place(id, section)` moves a dropped row and resolves with the reason when the server refuses, or an empty string. `nest(id, parent)`
// does the same for a row nested under another, or taken out of its parent when `parent` is null. `placeMany(ids, to)` does it for several in one
// write and resolves with { problem, undo, count }, where `to` is { group }, { pinned: true }, { parent } or { parent: null }.
// `edit(path, body)` sends a change to projects or groups and resolves with { problem, made }, where `made` is the project or
// group the server made, changed or removed. `archive(id, archived, { stop })` archives or unarchives a session and resolves with
// { problem, stopped, running }: the reason when the server refuses, whether it stopped a chat that was running, and whether it
// refused because one was running and `stop` was false. `archiveAll(ids, archived, { stop })` does that for several, one after another,
// and resolves with { done, stopped, failed }: the ids it took, how many were running chats it stopped, and { id, message, running } for
// each it refused.
export function SessionList({ ix, projects, error, current, place, nest, placeMany, edit, archive, archiveAll, onFind, passkeys, accountsOpen, settingsOpen, routines, routinesOpen, refreshRoutines, scheduled, scheduledOpen, refreshScheduled, chipsOpen, banner }) {
  const [collapsed, setCollapsed] = useLocal('collapsed', {});
  const [folded, setFolded] = useLocal('folded', {});
  const { view } = projects;
  const accounts = useAccounts(ix);
  const computers = useStore(computerList, s => s);
  const mod = useModifier();
  const [openRoutines, setOpenRoutines] = useState(new Set());
  const [drag, setDrag] = useState(null);
  const [lift, setLift] = useState(null);
  const [form, setForm] = useState(null);
  const [shown, setShown] = useState(null);
  const [back, setBack] = useState(null);
  const [after, setAfter] = useState(null);
  const [pick, setPick] = useState(NO_PICK);
  const [making, setMaking] = useState(null);
  const nav = useRef(null);
  const box = useRef(null);
  const signOut = useRef(null);
  const opened = useRef(0);
  const latestPlace = useRef(place);
  latestPlace.current = place;
  // A question's answer runs an archive from the render that asked it, so the focus rule reads the list as it is now.
  const latestIx = useRef(ix);
  latestIx.current = ix;
  const latestForm = useRef(form);
  latestForm.current = form;
  const latestNest = useRef(null);
  const latestMenu = useRef(null);
  const latestKey = useRef(null);
  const latestSwipe = useRef(null);
  const latestStep = useRef(null);
  const latestFlip = useRef(null);
  const latestLand = useRef(null);
  const settle = useRef(null);
  settle.current ||= settling(id => {
    if (location.hash !== sessionHash(id)) location.hash = sessionHash(id);
    askBox(id);
  }, WALK_SETTLE_MS);
  const latestSlot = useRef(null);
  const latestDrop = useRef(null);
  const latestHeader = useRef(null);
  const latestProjectSlot = useRef(null);
  const latestProjectDrop = useRef(null);
  const latestProjectMenu = useRef(null);
  const latestClose = useRef(null);
  const latestMany = useRef(null);
  const carrying = useRef(null);
  const pointer = useRef('mouse');
  const toggle = (id, open) => setCollapsed(all => ({ ...all, [id]: open }));
  const toggleRoutine = name => setOpenRoutines(all => { const next = new Set(all); if (!next.delete(name)) next.add(name); return next; });
  // Only a folded family is kept, so the browser does not collect an entry for every session that was ever folded.
  const fold = (id, on) => setFolded(all => ({ ...Object.fromEntries(Object.entries(all).filter(([key]) => key !== id)), ...(on && { [id]: true }) }));
  const toggleFold = id => fold(id, !folded[id]);
  const drawnIds = () => [...box.current.querySelectorAll('a.row[data-id]')].map(a => a.dataset.id);
  const drawnSections = () => [...box.current.querySelectorAll('section.group')].map(el => ({ id: el.dataset.section, rows: [...el.querySelectorAll('a.row[data-id]')].map(a => a.dataset.id) }));
  // The session and everything below it, which archiving it takes away together.
  const familyOf = id => [id, ...descendantsOf(everyRow(latestIx.current), id).map(r => r.id)];
  // The ids an archive is out for. The list lacks them from the optimistic removal until the reply, which the watcher below must not take for an archive from elsewhere.
  const flying = useRef(new Set());
  // { from, to }: the window is on `from` and the newest archive of the session on screen is sending it to `to`. A second archive counts from `to`.
  const heading = useRef(null);
  const seen = useRef(null);

  // The family of the chat on screen opens once for each chat, as its row arrives, so a session started into a folded family is in
  // view. A family folded while the chat is open stays folded.
  const unfolded = useRef(null);
  useEffect(() => {
    if (!current) { unfolded.current = null; return; }
    if (unfolded.current === current || !findRow(ix, current)) return;
    unfolded.current = current;
    const root = rootOf(ix, current);
    if (root.id !== current && folded[root.id]) fold(root.id, false);
  }, [current, ix]);

  useEffect(() => dragRows(box.current, {
    onStart: (id, kind) => {
      carrying.current = kind === 'row' ? latestMany.current.picked(id) : null;
      setDrag({ id, kind, over: null, ids: carrying.current });
    },
    onOver: over => setDrag(d => d && { ...d, over }),
    onEnd: async (id, to, kind) => {
      const ids = carrying.current;
      carrying.current = null;
      setDrag(null);
      if (!to) return;
      if (kind === 'group') return latestDrop.current(id, to);
      if (ids) return latestMany.current.drop(ids, to);
      problemNote(to.startsWith(NEST) ? await latestNest.current(id, to.slice(NEST.length)) : await latestPlace.current(id, to));
    },
    onMenu: (id, grip, point, kind) => (kind === 'group' ? latestHeader : latestMenu).current(id, grip, point),
    slot: (x, y, id) => latestSlot.current(x, y, id),
    count: id => latestMany.current.picked(id)?.length ?? 1,
  }), []);

  // A project is dragged in the projects sidebar, which is drawn only while it is open.
  const orderable = supportsProjectOrder(ix) && ix.projects.length > 1;
  useEffect(() => (projects.open && orderable && projects.box.current ? dragRows(projects.box.current, {
    onStart: id => setLift({ id, over: null }),
    onOver: over => setLift(l => l && { ...l, over }),
    onEnd: (id, to) => {
      setLift(null);
      if (to) latestProjectDrop.current(id, to);
    },
    onMenu: (id, grip, point) => latestProjectMenu.current(id, grip, point),
    slot: (x, y, id) => latestProjectSlot.current(x, y, id),
  }) : undefined), [projects.open, projects.wide, orderable]);

  useEffect(() => swipeRows(box.current, {
    row: 'a.row[data-id]',
    leaves: row => latestSwipe.current.leaves(row.dataset.id),
    active: () => latestSwipe.current.active(),
    onSwipe: row => latestSwipe.current.archive(row.dataset.id),
  }), []);

  // With no chat open and nothing focused, up or down steps into the list. With a chat open they are left to scroll it. Alt with up or
  // down opens the session below or above from anywhere, and the plain arrows open the one they land on.
  useEffect(() => {
    // The prompt box holds the focus right after a walk, while the list keeps its keys. The row of the session being walked acts for them.
    const fromBox = e => {
      const pending = settle.current.pending();
      const row = box.current.querySelector(pending ? rowOf(pending) : 'a.row[aria-current="page"]');
      // With the row gone, such as a session archived elsewhere, the box gets the key back.
      if (!row && e.key !== 'Enter') return endWalk();
      e.preventDefault();
      if (e.key === 'Enter') return settle.current.flush();
      row.focus({ preventScroll: true });
      if (e.metaKey) latestKey.current(e);
      else if (e.shiftKey) latestStep.current(e);
      else walk(e, box.current, latestLand.current);
      if (document.activeElement === row && !e.metaKey) stayInBox();
    };
    const onKey = e => {
      if (walkKey(e)) return fromBox(e);
      const asked = shortcut(e);
      if (asked === 'archive') return latestKey.current(e);
      if (asked === 'next' || asked === 'previous') return latestFlip.current(e, asked);
      const el = document.activeElement;
      if (box.current?.contains(el)) return e.shiftKey ? latestStep.current(e) : walk(e, box.current, latestLand.current);
      const idle = (!el || el === document.body) && !document.getElementById('session');
      if (idle && (e.key === 'ArrowDown' || e.key === 'ArrowUp')) walk(e, box.current, latestLand.current);
    };
    document.addEventListener('keydown', onKey);
    const unwatch = watchWalk();
    return () => { document.removeEventListener('keydown', onKey); unwatch(); };
  }, []);

  // Each view starts at the top of the list. A form left open in the view before closes, so a group is never made in a view that is
  // off screen and a form does not come back with its view, except the group form that New group here opens along with the pick, which
  // is scrolled back into sight. New project and a project's rename are in the sidebar, so they stay. This comes before the effects
  // that move the focus, so a header they focus scrolls into sight after the jump to the top.
  useLayoutEffect(() => {
    box.current.scrollTop = 0;
    box.current.querySelector(':scope > .name-form')?.scrollIntoView({ block: 'nearest' });
    // Pinned rows show in every view, so pruning alone would carry their selection into the next.
    setPick(NO_PICK);
    setForm(open => (open && (open.kind === 'project' || open.kind === 'rename' || (open.kind === 'group' && open.project === view)) ? open : null));
  }, [view]);

  // Focus goes to the project or group a closed form made, or back to what it replaced or came from, as soon as the list has been
  // drawn without the form. The first selector that matches wins, so when the list could not be loaded again focus goes to the next
  // one rather than to the page. The sidebar is searched only while it is open, because a sheet that is closing is still in the page and
  // must not take the focus. It scrolls into view, so `focus()` must never be given preventScroll.
  useLayoutEffect(() => {
    if (back === null) return;
    back.map(to => nav.current.querySelector(to) || (projects.open ? projects.box.current?.querySelector(to) : null)).find(Boolean)?.focus();
    setBack(null);
  }, [back]);

  // A view picked in the search gets the focus on its first group, or the New group button of a project with none, then on the first
  // header, then on the opener, once the list shows it. A group picked gets it on its own header, unfolded if it was folded. A focus
  // still waiting for a row gives way to it.
  useLayoutEffect(() => {
    if (!projects.landing) return;
    const { view: landed, group } = projects.landing;
    const groups = ix ? groupsIn(ix, landed) : [];
    const found = groups.find(g => g.id === group);
    if (found && collapsed[found.id]) toggle(found.id, false);
    const first = landed && groups[0];
    const to = (found && nav.current.querySelector(headOf(found.id))) || (first && nav.current.querySelector(headOf(first.id))) || (landed && nav.current.querySelector('.new-group'))
      || box.current.querySelector('.group-head') || projects.opener.current;
    to?.focus();
    setAfter(null);
    projects.settle();
  }, [projects.landing]);

  // Once a row has left the list, the focus goes to the row above it at its own level or to a header, so the keyboard stays in the list.
  // Below 56rem an open chat hides the list, so it waits until the list shows, and a focus that something else hides the list from is
  // dropped. A key asks for the ring, because after a click the browser gives none. A ring meant for the first header goes to the
  // Projects button when no header is left. Below 56rem a view picked in the search closes the chat in the same render, and the view's
  // header keeps the focus.
  useLayoutEffect(() => {
    if (!after || projects.landing) return;
    const el = box.current.querySelector(after.to) ?? (after.to === '.group-head' ? projects.opener.current : null);
    if (el && !el.getClientRects().length) {
      if (!current) setAfter(null);
      return;
    }
    // Closing a question hands the focus back to this row, and focus() ignores a row that has it, so the ring needs a blur first.
    if (after.ring && el === document.activeElement) el.blur();
    el?.focus({ preventScroll: true, focusVisible: after.ring || undefined });
    el?.scrollIntoView({ block: 'nearest' });
    setAfter(null);
  }, [after, current]);

  // A rename form lasts only as long as its row is drawn. A reload can take the row away (archived elsewhere, folded among a
  // routine's earlier runs, past the newest 60), and the form is then dropped rather than coming back unasked later. A project's rename
  // form goes when a reload no longer lists the project, and a group's when its header is no longer drawn.
  useLayoutEffect(() => {
    if ((form?.kind === 'session' || form?.kind === 'rename-group') && !box.current?.querySelector('.name-form')) setForm(null);
    if (form?.kind === 'rename' && ix && !ix.projects.some(p => p.id === form.project)) setForm(null);
  });

  // The selection only holds rows that are drawn, so a fold, a reload or a rename form takes its rows out of it, and so does an open chat
  // that hides the list below 56rem, whose rows stay in the page. The update works on the selection as it stands, so a view change that
  // cleared it a moment ago is not undone by a prune of the one before.
  useLayoutEffect(() => {
    const drawn = box.current.getClientRects().length ? drawnIds() : [];
    if (prune(pick, drawn) !== pick) setPick(now => prune(now, drawn));
  });

  useLayoutEffect(() => { sessionActions.set({ close: options => latestClose.current(options) }); }, []);

  // An archive made elsewhere (a tool, another tab) takes the open session out of the list, and the window then opens the next session
  // as the list stood before. The archived list confirms it, because a list also drops a session past its newest 60 or when its id changes.
  // The focus is left alone, since nothing here was done from this tab.
  useLayoutEffect(() => {
    const before = seen.current;
    seen.current = ix ? { ix, sections: drawnSections() } : null;
    if (!before || !ix || !current || flying.current.has(current) || !findRow(before.ix, current) || findRow(ix, current)) return;
    const gone = everyRow(before.ix).map(r => r.id).filter(id => !findRow(ix, id));
    const next = nextOpen(before.ix, before.sections, gone);
    const row = findRow(before.ix, current);
    const head = gone.includes(row.parent) ? rootOf(before.ix, current) : row;
    api('api/archived').then(({ archived }) => {
      if (!archived?.some(r => r.id === current) || location.hash !== sessionHash(current)) return;
      const landed = next ? sessionHash(next) : '#/';
      location.replace(landed);
      if (next) box.current?.querySelector(rowOf(next))?.scrollIntoView({ block: 'nearest' });
      say(`Archived “${head.title || UNTITLED}”.`, { action: undoAction({ id: head.id, title: head.title || UNTITLED, landed, open: current }) });
    }, () => {});
  });

  // The form for a new parent belongs to the rows picked when it opened, so a pick that changes closes it.
  useLayoutEffect(() => {
    if (making && (making.ids.length !== pick.ids.length || !making.ids.every(id => pick.ids.includes(id)))) setMaking(null);
  }, [pick]);

  // Sends one change to the layout. It resolves with what the server made, changed or removed, or with null when it refused,
  // and then shows the reason at the top of the list.
  async function change(path, body) {
    const { problem, made } = await edit(path, body);
    problemNote(problem);
    return problem ? null : made;
  }

  // The Account submenu of a session, group or project, from the one rule the composer uses too.
  const pinMenu = (kind, id, pin, row = null, overflow = null) => {
    const pick = account => change('api/layout/account', { kind, id, account });
    const pickOverflow = spare => change('api/layout/account', { kind, id, account: pin, overflow: spare });
    return row ? rowAccountMenu({ ix, accounts, row, pick, pickOverflow, icon: icons.circleUser }) : pinItems({ ix, accounts, pin, overflow, pick, pickOverflow, icon: icons.circleUser });
  };

  // The row that takes the focus once `ids` leave: the one above them at their level of the tree, or else the next one in the list.
  const focusAfter = ids => {
    const order = drawnIds();
    return stayAbove(latestIx.current, order, ids) ?? stayAfter(order, ids);
  };

  // Starts a change that takes the row out of its place and resolves with what `start` resolves with and `to`, the row that takes the
  // focus. The focus moves on to it at once, with its ring if `ring`, and back to the row if the change is refused, or to what `back`
  // gives. With no row left, a ring goes to the first header, or to the Projects button when no header is left, so the keyboard stays in
  // the list and a press too many archives nothing.
  async function leaving(id, start, ring = false, to = focusAfter([id]), back) {
    const done = start();
    setAfter(to ? { to: rowOf(to), ring } : ring ? { to: '.group-head', ring } : null);
    const result = await done;
    if (result.problem) {
      setAfter(back ? null : { to: rowOf(id), ring });
      if (back && !result.running) back()?.focus({ focusVisible: ring || undefined });
    }
    return { ...result, to };
  }

  // Sends an archive of `gone`, the sessions in `ids` and everything below them, and resolves with what `send(to)` does, `to` being the row that
  // takes the focus. `land(at = open)` moves the window off the archived session `at` if it is still there, and returns the address it went to.
  async function archiving(ids, gone, send) {
    if (gone.includes(settle.current.pending())) settle.current(null);
    const here = heading.current?.from === location.hash ? heading.current.to : location.hash;
    const open = gone.find(g => location.hash === sessionHash(g)) ?? gone.find(g => here === sessionHash(g));
    const to = open ? nextOpen(latestIx.current, drawnSections(), gone) : focusAfter(ids);
    if (open) heading.current = { from: location.hash, to: to ? sessionHash(to) : '#/' };
    gone.forEach(g => flying.current.add(g));
    let reply;
    let going;
    try {
      reply = await send(to);
      going = heading.current;
    } finally {
      gone.forEach(g => flying.current.delete(g));
      if (!flying.current.size) heading.current = null;
    }
    // A newer archive's address wins over this one's. Replacing the place keeps Back from returning to the archived chat.
    const land = (at = open) => {
      if (!at || location.hash !== sessionHash(at)) return null;
      const landed = going?.from === location.hash ? going.to : reply.to ? sessionHash(reply.to) : '#/';
      heading.current = null;
      location.replace(landed);
      return landed;
    };
    return { ...reply, open, land };
  }

  // Archives a session and the sessions below it, and says so with a way to undo it, or says why it could not. When the session on screen
  // is among them, the window opens the next session in the list, and Undo reopens it while the page is still there. `ask` asks first
  // about a chat in the family that turns out to be running, and `back` is where the focus returns if it is declined or refused.
  async function archiveRow(id, title, { ask: askFirst = false, ring = false, back } = {}) {
    const { problem, stopped, running, subs, open, land } = await archiving([id], familyOf(id), to => leaving(id, () => archive(id, true, { stop: !askFirst }), ring, to, back));
    if (running) {
      // A focus still waiting for a hidden list would move later. Cancel finds the row, a new element, by its id.
      setAfter(null);
      return confirmStop(id, title, { back: back ?? (() => box.current.querySelector(rowOf(id))), ring, busy: running });
    }
    if (problem) return problemNote(problem);
    const landed = land();
    say(`${stopped ? 'Stopped and archived' : 'Archived'} “${title}”${withSubs(subs)}.`, { action: undoAction({ id, title, landed, open }) });
  }

  // `busy` is { self, subs }: what the server found running when it refused for that. Without it the list says.
  function confirmStop(id, title, { back, ring, busy } = {}) {
    const self = busy ? busy.self : isRunning(findRow(latestIx.current, id) ?? {});
    const subs = busy ? busy.subs : subsRunning(everyRow(latestIx.current), id);
    ask({ action: 'Stop and archive', title, detail: stopQuestion(subs, self), back, run: () => archiveRow(id, title, { ring, back }) });
  }

  // The header's Archive button, which runs the row's flow. A running chat, or one with a running chat below it, is asked about first.
  latestClose.current = ({ id, title, running, below, ring, back }) => archiveOrAsk({ id, title }, { ring, back, busy: running || below ? { self: running, subs: below } : undefined });

  // A session with a chat running in it or below it is asked about first, since archiving it stops them.
  const stopsFirst = r => isRunning(r) || subsRunning(everyRow(ix), r.id);

  function archiveOrAsk(r, { ring = false, back, busy } = {}) {
    const title = r.title || UNTITLED;
    if (busy || stopsFirst(r)) confirmStop(r.id, title, { ring, back, busy });
    else archiveRow(r.id, title, { ask: true, ring, back });
  }

  // The same for several rows leaving together. The focus goes to the row above the topmost of them, or back to them if none went.
  async function leavingAll(ids, start, ring = false, to = focusAfter(ids)) {
    const done = start();
    setAfter(to ? { to: rowOf(to), ring } : ring ? { to: '.group-head', ring } : null);
    const result = await done;
    if (!result.done.length) setAfter({ to: ids.map(rowOf).join(', '), ring });
    return { ...result, to };
  }

  // The menu entry says what the toast will: the picked sessions that are not under another picked one, and the sub sessions that go with them.
  function archiveLabel(ids) {
    const all = everyRow(ix);
    const rows = topmost(ix, ids);
    return `Archive ${sessions(rows.length)}${withSubs(rows.reduce((n, r) => n + descendantsOf(all, r.id).length, 0))}`;
  }

  // Archives the picked sessions. A picked session below another picked one goes with that one, so only the topmost are sent. One goes the
  // way any archive does, so its note and Undo are the same. Several with a running chat among them or below them are asked about once, and
  // Cancel leaves the selection as it was.
  function archiveMany(ids, { ring = false, back } = {}) {
    const all = everyRow(ix);
    const rows = topmost(ix, ids);
    if (rows.length < 2) {
      const [r] = rows;
      if (r) archiveOrAsk(r, { ring, back });
      return;
    }
    const running = rows.filter(isRunning).length;
    const below = rows.reduce((n, r) => n + subsRunning(all, r.id), 0);
    const every = rows.map(r => r.id);
    if (!running && !below) return archiveBatch(every, { ring });
    ask({ action: 'Stop and archive', title: sessions(every.length), detail: stopDetail(running, below), back, run: () => archiveBatch(every, { stop: true, ring }) });
  }

  // Sends the batch and says what happened, with one Undo for the sessions that went. A chat that turned out to be running when none
  // were meant to be stopped is asked about once more, and `tally` carries what the first round did into the note after it. Its `kin` is
  // the family of each session sent, taken before the list lost them, and its `reopen` is the session that was on screen, the one of
  // the batch that took it, and the hash the page was left on.
  async function archiveBatch(ids, { stop = false, ring = false, tally = { count: ids.length, done: [], stopped: 0, subs: 0, refused: [], reopen: null, kin: {} } } = {}) {
    setPick(NO_PICK);
    const kin = { ...tally.kin, ...Object.fromEntries(ids.map(id => [id, familyOf(id)])) };
    const { done, stopped, subs, failed, land } = await archiving(ids, ids.flatMap(id => kin[id]), to => leavingAll(ids, () => archiveAll(ids, true, { stop }), ring, to));
    const busy = failed.filter(f => f.running);
    const running = busy.map(f => f.id);
    const all = { ...tally, kin, done: [...tally.done, ...done], stopped: tally.stopped + stopped, subs: tally.subs + subs, refused: [...tally.refused, ...failed.filter(f => !f.running)] };
    // The session on screen, or one below a session that went, is left for the next one in the list, and Undo reopens it while the page is there.
    const shown = all.reopen?.open ?? all.done.flatMap(id => kin[id]).find(g => location.hash === sessionHash(g));
    const landed = shown && land(shown);
    if (landed) all.reopen = { id: all.done.find(id => kin[id].includes(shown)), open: shown, landed };
    const settled = all.count - running.length;
    if (settled) {
      const note = archiveNote({ archived: all.done.length, total: settled, stopped: all.stopped, subs: all.subs, reason: all.refused[0]?.message });
      say(note, { problem: all.done.length < settled, action: all.done.length ? undoManyAction(all.done, all.reopen) : undefined });
    }
    if (!running.length) return;
    setAfter(null);
    // The server says for each refused session whether it is running itself and how many below it are.
    const itself = busy.filter(f => f.running.self).length;
    const below = busy.reduce((n, f) => n + f.running.subs, 0);
    ask({ action: 'Stop and archive', title: sessions(running.length), detail: stopDetail(itself, below), back: () => box.current.querySelector(running.map(rowOf).join(', ')), run: () => archiveBatch(running, { stop: true, ring, tally: all }) });
  }

  // Moves a session the way a drop does, and says where it went or why it did not. `where` names the place in the note.
  async function moveRow(id, title, section, where) {
    const { problem } = await leaving(id, async () => ({ problem: await latestPlace.current(id, section) }));
    say(problem || (section === 'pinned' ? `Pinned “${title}”.` : `Moved “${title}” to ${where}.`), { problem: !!problem });
  }

  // A family opens when a session joins it, so the row is there to be seen where it went. This is the one way a drop and a menu nest.
  latestNest.current = (id, parent) => {
    const root = parent && rootOf(ix, parent);
    if (root) fold(root.id, false);
    return nest(id, parent);
  };

  // Nests a session the way a drop does, or takes it out of its parent when `parent` is null, and says where it went or why it did not.
  async function nestSession(id, title, parent, parentTitle) {
    const { problem } = await leaving(id, async () => ({ problem: await latestNest.current(id, parent) }));
    say(problem || (parent ? `Nested “${title}” under “${parentTitle}”.` : `Moved “${title}” out of “${parentTitle}”.`), { problem: !!problem });
  }

  // Moves, pins, nests or takes out the picked sessions in one write, as a drop does, and says what happened with one Undo. The selection stays,
  // so the next action can follow. `focus` is the row the focus returns to, which a menu on it leaves behind when the row is drawn elsewhere.
  async function changeMany(ids, to, note, { focus } = {}) {
    const root = to.parent && rootOf(ix, to.parent);
    if (root) fold(root.id, false);
    const { problem, undo, count } = await placeMany(ids, to);
    problemNote(problem);
    if (focus) setAfter({ to: rowOf(focus) });
    if (!problem && count) say(note(count), { action: manyUndoAction({ undo, count }) });
  }

  const moveMany = (ids, section, where = placeName(ix, carriedOf(ix, ids), section), options) =>
    changeMany(ids, placeTo(ix, section), n => (section === 'pinned' ? pinnedNote(n) : movedNote(n, where)), options);

  const nestMany = (ids, parent, options) => {
    const root = rootOf(ix, parent);
    if (!root) return problemNote('Not nested: that session is no longer in the list.');
    return changeMany(ids, { parent: root.id }, n => nestedNote(n, root.title || UNTITLED), options);
  };

  // The server spends the token before it restores, so a failed Undo has nothing to retry and shows no button.
  async function undoMoved(note) {
    const { problem } = await edit('api/layout/many/undo', { undo: note.undo });
    if (problem) return say(`Not undone: ${problem}`, { problem: true });
    say(manyUndoNote(note.count));
  }

  const manyUndoAction = note => ({ label: 'Undo', onClick: () => undoMoved(note) });

  // What the pick bar's Move menu and the selection's row menu list: Move to and Nest under with a search, Move out of the parent when some
  // picked session is nested, and New parent session. Every drag has its way here, for the keyboard and a phone.
  function selectionItems(chosen, { focus } = {}) {
    const newParent = chosen.length > 1 && supportsNewParent(ix) ? [{ label: 'New parent session', icon: icons.indentIncrease, run: () => startParent(chosen) }] : [];
    if (!supportsMany(ix)) return newParent;
    const carried = carriedOf(ix, chosen);
    const targets = manyTargets(ix, carried);
    const choice = (label, section, where) => ({ label, run: () => moveMany(chosen, section, where, { focus }) });
    const places = placeItems(targets, choice);
    const under = manyNestTargets(ix, chosen);
    const nestItem = t => ({ label: t.title || UNTITLED, run: () => nestMany(chosen, t.id, { focus }) });
    const out = leavers(ix, carried);
    return [
      ...(places.length ? [{ label: 'Move to', icon: icons.folderInput, items: places, find: q => findPlaces(targets, q).map(p => ({ ...choice(p.label, p.section, p.where), value: p.value })), findLabel: 'Search places' }] : []),
      ...(under.length ? [{ label: 'Nest under', icon: icons.indentIncrease, items: under.map(nestItem), find: q => findSessions(under, q).map(f => nestItem(f.row)), findLabel: 'Search sessions' }] : []),
      ...(out.rows.length ? [{ label: out.parent ? `Move out of “${out.parent.title || UNTITLED}”` : 'Move out of parent', icon: icons.indentDecrease, run: () => changeMany(chosen, { parent: null }, unnestedNote, { focus }) }] : []),
      ...newParent,
    ];
  }

  latestMany.current = {
    picked: id => { const chosen = inOrder(pick, drawnIds()); return supportsMany(ix) && chosen.length > 1 && chosen.includes(id) ? chosen : null; },
    drop: (ids, target) => {
      if (!target.startsWith(NEST)) return moveMany(ids, target);
      const parent = target.slice(NEST.length);
      const refusal = refuseNest(ix, ids, parent);
      return refusal ? problemNote(refusal) : nestMany(ids, parent);
    },
  };

  // Gives a session a title of its own, or the routine its new title when the row is a routine's. The form keeps what was sent, so a
  // reload that draws the row somewhere else draws the form there with it, ready to try again.
  async function renameRow(r, text, away) {
    const mine = f => f?.kind === 'session' && f.session === r.id;
    setForm(f => (mine(f) ? { ...f, sent: text } : f));
    const routine = titledRoutine(ix, r.id);
    const done = routine ? await renameRoutine(routine.name, clean(text), refreshRoutines) : await change('api/layout/rename', { id: r.id, title: clean(text) });
    if (done) closeSaved(mine, away, rowOf(r.id));
    return !!done;
  }

  // Reopens a session whose archive left the page on `landed`, if the page is still there.
  const reopenAt = (id, landed) => {
    if (landed && (location.hash || '#/') === landed) location.hash = sessionHash(id);
  };

  // Takes an archive back, puts the focus on the row that returns, and reopens the session if its archive closed it and the page is
  // still where the archive left it. If the server refuses, the note keeps its Undo button to try again.
  async function undo({ id, title, landed, open = id }) {
    const { problem, subs } = await archive(id, false);
    if (!problem) {
      setAfter({ to: rowOf(id) });
      reopenAt(open, landed);
    }
    if (problem) say(problem, { problem: true, action: undoAction({ id, title, landed, open }) });
    else say(`Unarchived “${title}”${withSubs(subs)}.`);
  }

  const undoAction = note => ({ label: 'Undo', onClick: () => undo(note) });

  // Takes a batch back with one reload at the end, and puts the focus on the first row that returns. A session that did not come back
  // keeps an Undo button on the note to try again.
  async function undoMany({ ids, reopen }) {
    const { done, subs, failed } = await archiveAll(ids, false);
    if (done.length) {
      setAfter({ to: done.map(rowOf).join(', ') });
      if (reopen && done.includes(reopen.id)) reopenAt(reopen.open, reopen.landed);
    }
    const note = { restored: done.length, total: ids.length, subs, reason: failed[0]?.message };
    if (failed.length) say(unarchiveNote(note), { problem: true, action: undoManyAction(failed.map(f => f.id), reopen) });
    else say(unarchiveNote(note));
  }

  const undoManyAction = (ids, reopen) => ({ label: 'Undo', onClick: () => undoMany({ ids, reopen }) });

  // Opens the form that names a new parent for the picked rows, where the pick bar was. `back` is where the focus returns to if it is cancelled.
  const startParent = ids => {
    const rows = ids.map(id => findRow(ix, id)).filter(Boolean);
    if (rows.length > 1) setMaking({ ids: rows.map(r => r.id) });
  };

  const closeMaking = (away, ...focus) => { setMaking(null); if (!away) setBack(focus); };

  // Makes the new parent. On success the pick ends, the family opens and the focus goes to the parent's row, and the note offers Undo.
  // A refusal says why and leaves the pick and the form as they were.
  async function makeParent(text, place, { ring }) {
    const ids = making.ids;
    const { problem, made } = await edit('api/layout/parent', { ids, title: clean(text), ...(place && { place }) });
    if (problem) {
      problemNote(problem);
      return false;
    }
    setPick(NO_PICK);
    setMaking(null);
    fold(made.id, false);
    setAfter({ to: rowOf(made.id), ring });
    say(parentNote(made.title, ids.length), { action: undoParentAction({ id: made.id, title: made.title, ids }) });
    return true;
  }

  // Takes a new parent back. The page goes off the parent if it was open. A failed Undo keeps its button to try again only when the server
  // could not do it, and not when it refuses, as when another tab took it back or the ten minutes are over.
  async function undoParent(note) {
    const { problem, made, status } = await edit('api/layout/parent/undo', { id: note.id });
    if (problem) return say(`Not undone: ${problem}`, { problem: true, ...(!status || status >= 500 ? { action: undoParentAction(note) } : {}) });
    if (location.hash === sessionHash(note.id)) location.hash = '#/';
    setAfter({ to: note.ids.map(rowOf).join(', ') });
    say(parentUndoNote(note.title, made));
  }

  const undoParentAction = note => ({ label: 'Undo', onClick: () => undoParent(note) });

  // The menu of a row, opened by a right click or a long press at the pointer, or by the menu key under the row. Move to and Nest under
  // open a menu beside it with a search box. A chat the list shows running is stopped as it is archived, and the item says so. Archive
  // on a chat that turns out to be running asks first, as the key does.
  latestMenu.current = (id, row, point, entry = null) => {
    const r = findRow(ix, id);
    if (!r) return;
    const title = r.title || UNTITLED;
    const chosen = inOrder(pick, drawnIds());
    // A menu on a row outside the selection ends it, as in Finder, and a menu on a row inside it is the whole selection's.
    if (chosen.length && !chosen.includes(id)) setPick(NO_PICK);
    if (chosen.length > 1 && chosen.includes(id)) {
      const back = () => box.current.querySelector(rowOf(id));
      return setShown({
        id: ++opened.current,
        key: 'row',
        session: id,
        anchor: row,
        point,
        entry,
        label: `Actions for ${sessions(chosen.length)}`,
        items: [
          ...selectionItems(chosen, { focus: id }),
          { separator: true },
          { label: archiveLabel(chosen), icon: icons.archive, danger: chosen.some(c => { const row = findRow(ix, c); return row && (isRunning(row) || subsRunning(everyRow(ix), c) > 0); }), hint: archiveHint(), run: () => archiveMany(chosen, { back }) },
          { label: 'Clear selection', icon: icons.x, run: () => setPick(NO_PICK) },
        ],
      });
    }
    const picked = chosen.includes(id);
    const below = subsRunning(everyRow(ix), id);
    const running = isRunning(r) || below > 0;
    const targets = sessionTargets(ix, r);
    const parent = findRow(ix, r.parent);
    const under = nestTargets(ix, r);
    const nestItem = t => ({ label: t.title || UNTITLED, run: () => nestSession(id, title, t.id, t.title || UNTITLED) });
    const choice = (label, section, where) => ({ label, run: () => moveRow(id, title, section, where) });
    const places = placeItems(targets, choice);
    const routine = routineFor(ix, routines, id);
    setShown({
      id: ++opened.current,
      key: 'row',
      session: id,
      anchor: row,
      point,
      entry,
      label: `Actions for ${title}`,
      items: [
        ...(routine ? [...routineItems(routine, { editable: supportsRoutineEdits(ix), moves: routineMoves(routine), refresh: refreshRoutines, back: () => box.current.querySelector(rowOf(id)) }), { separator: true }] : []),
        ...(isEarlierRun(ix, id) ? [] : [{ label: 'Rename', icon: icons.pencil, run: () => setForm({ kind: 'session', session: id }) }]),
        ...(parent ? [{ label: `Move out of “${parent.title || UNTITLED}”`, icon: icons.indentDecrease, run: () => nestSession(id, title, null, parent.title || UNTITLED) }] : []),
        ...(under.length ? [{ label: 'Nest under', icon: icons.indentIncrease, items: under.map(nestItem), find: q => findSessions(under, q).map(f => nestItem(f.row)), findLabel: 'Search sessions' }] : []),
        ...(places.length ? [{ label: 'Move to', icon: icons.folderInput, items: places, find: q => findPlaces(targets, q).map(p => ({ ...choice(p.label, p.section, p.where), value: p.value })), findLabel: 'Search places' }] : []),
        ...(r.remote ? [] : pinMenu('session', id, r.accountPin, r)),
        { label: picked ? 'Deselect' : 'Select', icon: icons.squareCheck, run: () => setPick(p => toggleRow(p, id)) },
        { separator: true },
        { label: running ? 'Stop and archive' : 'Archive', icon: icons.archive, danger: running, hint: archiveHint(), run: () => (below ? confirmStop(id, title) : archiveRow(id, title, { ask: !running })) },
      ],
    });
  };

  // Cmd+A archives the selection, or else the row with the focus ring, or else the open session. A click leaves a stale focus with no
  // ring, so it is ignored. An open menu takes the key for its own row or none, or the selection when its row is in it, and a ring on
  // anything else in the list or the sidebar takes it for none. A search, a form in the list or the projects sidebar, or nothing to
  // archive leaves the key to the browser.
  latestKey.current = e => {
    const el = document.activeElement;
    const inList = !!(nav.current?.contains(el) || projects.box.current?.contains(el));
    const ringed = inList && el.matches(':focus-visible');
    const row = ringed && el.matches('a.row[data-id]');
    const target = archiveTarget({
      modal: !!document.querySelector(MODAL),
      menu: shown && { session: shown.key === 'pick' ? pick.ids[0] : shown.session },
      form: inList && !!el.closest('form'),
      ringed: row ? el.dataset.id : null,
      ringedOther: ringed && !row,
      current,
      listed: id => !!findRow(ix, id),
      picked: inOrder(pick, drawnIds()),
    });
    if (!target) return;
    e.preventDefault();
    if (e.repeat || target.id === null) return;
    if (shown) {
      if (shown.anchor.isConnected) shown.anchor.focus({ preventScroll: true });
      setShown(null);
    }
    if (target.ids) return archiveMany(target.ids, { ring: true });
    archiveOrAsk(findRow(ix, target.id), { ring: true });
  };

  latestSwipe.current = {
    leaves: id => { const r = findRow(ix, id); return !r || !stopsFirst(r); },
    active: () => !pick.ids.length,
    archive: id => { const r = findRow(ix, id); if (r) archiveOrAsk(r); },
  };

  // Shift+Down and Shift+Up from a row move the focus to the next or the one before and pick the rows from the anchor to it.
  latestStep.current = e => {
    if (e.altKey || e.ctrlKey || e.metaKey || document.activeElement?.closest?.('input, textarea, form')) return;
    const from = stopBeside(document.activeElement);
    if (!from?.matches?.('a.row[data-id]') || (e.key !== 'ArrowDown' && e.key !== 'ArrowUp')) return;
    e.preventDefault();
    const go = step(pick, drawnIds(), from.dataset.id, e.key);
    if (!go) return;
    setPick(go.state);
    const to = box.current.querySelector(rowOf(go.to));
    to.focus({ preventScroll: true });
    to.scrollIntoView({ block: 'nearest' });
  };

  // Plain arrows only move the focus while rows are picked, which they step between, and below 56rem, where an open chat hides the list.
  // The row's tooltip, which the focus has just shown, goes with the open session, as a press on the row would close it.
  latestLand.current = (id, held) => {
    if (pick.ids.length || !isWide()) return;
    // Each step drops the last ask, so a box that mounts late cannot take the focus from a header the walk has moved on to.
    askBox(null);
    settle.current(id, held);
    if (id) dismissTooltip();
  };

  // Alt with down or up opens the next or previous session in the list, from the walk's target while one settles, else from the session
  // the address names, which is ahead of the marked row until the page has drawn, else from the marked row, else the first. The focus
  // follows only when it is in the list, and a dialog, a name box anywhere or a selection is left alone.
  latestFlip.current = (e, asked) => {
    const el = document.activeElement;
    if (document.querySelector(MODAL) || el?.closest('.name-form')) return;
    const rows = [...box.current.querySelectorAll('a.row[data-id]')];
    if (!rows.length) return;
    e.preventDefault();
    const hashed = rows.find(r => location.hash === sessionHash(r.dataset.id))?.dataset.id;
    const from = settle.current.pending() ?? hashed ?? box.current.querySelector('a.row[aria-current="page"]')?.dataset.id;
    const to = nextStop(rows.length, rows.findIndex(r => r.dataset.id === from), asked === 'next' ? 'ArrowDown' : 'ArrowUp');
    if (to < 0) return;
    if (box.current.contains(el)) {
      rows[to].focus({ preventScroll: true });
      dismissTooltip();
    }
    // The first row has its section header above it, which the nearest edge alone would leave hidden. Tall Scheduled and Routines lists
    // can push the row below the fold even from the top, so the row is brought into view after.
    if (to === 0) box.current.scrollTop = 0;
    rows[to].scrollIntoView({ block: 'nearest' });
    settle.current(rows[to].dataset.id, e.repeat);
  };

  // Esc in the list ends a selection, unless a menu, dialog or tooltip has used it or the focus is in a text field. It is marked used, so
  // the composer's Esc, which hears it next, does not also stop the open chat's turn.
  const escapeList = e => {
    if (e.key !== 'Escape' || e.defaultPrevented || e.isComposing || !pick.ids.length || e.target.closest?.('input, textarea, select, [contenteditable]')) return;
    e.preventDefault();
    setPick(NO_PICK);
  };

  // Shift picks the rows from the anchor to the row clicked and Cmd, or Ctrl off a Mac, picks that row alone, and neither opens it. A
  // tap on a phone picks too while anything is picked. A plain click opens the row as a link does, makes it the anchor and ends the
  // selection. Ctrl-click on a Mac is the context menu.
  const clickRow = e => {
    const row = e.target.closest?.('a.row[data-id]');
    if (!row || e.altKey || (onMac() && e.ctrlKey)) return;
    // The second click of a double click, which renames the row, opens no second tab.
    if (row.target && e.detail > 1) return e.preventDefault();
    const id = row.dataset.id;
    const range = e.shiftKey;
    if (!range && !(onMac() ? e.metaKey : e.ctrlKey) && !(pointer.current === 'touch' && e.detail > 0 && pick.ids.length)) {
      // WebKit leaves a clicked link unfocused, so the arrows would have nowhere to start.
      if (pointer.current !== 'touch') row.focus({ preventScroll: true, focusVisible: false });
      return setPick(p => anchorAt(p, id));
    }
    e.preventDefault();
    window.getSelection()?.removeAllRanges();
    row.focus({ preventScroll: true });
    setPick(p => (range ? extend(p, drawnIds(), id) : toggleRow(p, id)));
  };

  // A Shift press would start a text selection through the rows before the click picks them.
  const pressRow = e => { if (e.shiftKey && e.target.closest?.('a.row[data-id]')) e.preventDefault(); };

  // The Clear button goes with the selection, so the focus moves to the anchor row.
  const clearPick = () => {
    setPick(NO_PICK);
    if (pick.anchor) setAfter({ to: rowOf(pick.anchor) });
  };

  const closeForm = (...focus) => { setForm(null); setBack(focus); };
  // A name box that lost the focus is closed with nowhere to hand it back, because the person put it somewhere else.
  const closeFormAway = (away, ...focus) => closeForm(...(away ? [] : focus));
  // A save resolves after the person may have opened another box, which stays open. `mine` picks out the form that saved.
  const closeSaved = (mine, away, ...focus) => { if (mine(latestForm.current)) closeFormAway(away, ...focus); };
  const headOf = id => `.group-head[data-key="${CSS.escape(id)}"]`;
  const scopeOf = id => (id ? `.scope[data-key="${CSS.escape(id)}"]` : '.scope.home');
  // A button's menu closes when its button is pressed again. A key that asks for the first or last item (`entry`) opens it afresh.
  // A `rail` menu is a project's, drawn by the sidebar.
  const pop = (key, { label, items }, anchor, { entry = null, point = null, rail = false } = {}) =>
    setShown(open => (open?.key === key && !entry ? null : { id: ++opened.current, key, anchor, point, entry, label, items, rail }));

  // A new session needs nothing from the list, so the + opens before the list has loaded, with only New session until it has.
  // An open + menu gains New group when the list arrives. The group goes in the view on screen, and New project is in the sidebar.
  const addMenu = {
    label: 'New session or group',
    items: [
      { label: 'New session', icon: icons.messageSquarePlus, hint: keyHint(mod, 'N'), run: newHere },
      { label: 'New session in Home', icon: icons.messageSquarePlus, hint: keyHint(mod, 'N', true), run: newHome },
      ...(ix ? [{ label: 'New group', icon: icons.folderPlus, run: () => setForm({ kind: 'group', project: view, back: ['.add'] }) }] : []),
    ],
  };

  const addTrigger = opener((button, entry) => pop('add', addMenu, button, { entry }));

  const moveTrigger = opener((button, entry) => pop('pick', { label: 'Move the selection', items: selectionItems(inOrder(pick, drawnIds())) }, button, { entry }));

  // The pages a person opens now and then sit in one menu, so the footer keeps to one line at any width. Sign out submits the footer's form.
  const accountMenu = {
    label: 'Account',
    items: [
      ...(supportsAccounts(ix) ? [{ label: 'Accounts', icon: icons.users, current: accountsOpen, run: () => { location.hash = '#/accounts'; } }] : []),
      { label: 'Passkeys', icon: icons.keyRound, current: passkeys, run: () => { location.hash = '#/passkeys'; } },
      ...(supportsSendReach(ix) ? [{ label: 'Settings', icon: icons.slidersHorizontal, current: settingsOpen, run: () => { location.hash = '#/settings'; } }] : []),
      { separator: true },
      { label: 'Sign out', icon: icons.logOut, run: () => signOut.current.requestSubmit() },
    ],
  };
  const accountTrigger = opener((button, entry) => pop('account', accountMenu, button, { entry }));

  // A moved group leaves the view on screen, so the note says where it went and the focus goes to the group beside it.
  async function moveGroup(g, project) {
    const beside = neighbour(groupsIn(ix, view).map(x => x.id), g.id);
    const to = ix.projects.find(p => p.id === project)?.name ?? 'Home';
    const moved = await change('api/layout/group/move', { id: g.id, project });
    if (moved) say(`Moved “${g.name}” to ${to}.`);
    setBack(moved ? [beside && headOf(beside), '.add'].filter(Boolean) : [headOf(g.id)]);
  }

  // A routine moved leaves the view on screen, so the note says where it went. Its menu offers the move only on a server that has it.
  async function moveRoutine(r, project) {
    const to = ix.projects.find(p => p.id === project)?.name ?? 'Home';
    const moved = await change('api/layout/routine/move', { id: r.id, project });
    if (moved) say(`Moved “${r.title}” to ${to}.`);
  }
  const routineMoves = r => (supportsRoutineProjects(ix) && ix.projects.length ? moveToProject(routineMoveTargets(ix, r.id), project => moveRoutine(r, project)) : null);

  // A group moved up or down is drawn somewhere else by the new order, so the focus follows its header.
  async function orderGroup(g, beside, side, note = `Moved “${g.name}” ${side === 'before' ? 'up' : 'down'}.`) {
    const moved = await change('api/layout/group/order', { id: g.id, [side]: beside });
    if (moved) say(note);
    setBack([headOf(g.id)]);
  }

  // The sidebar draws a project that moved somewhere else, so the focus follows its row.
  async function orderProject(p, beside, side, note = `Moved “${p.name}” ${side === 'before' ? 'up' : 'down'}.`) {
    const moved = await change('api/layout/project/order', { id: p.id, [side]: beside });
    if (moved) say(note);
    setBack([scopeOf(p.id)]);
  }

  async function addProject(name, away) {
    const { problem, made } = await edit('api/layout/project/add', { name });
    if (!made) return problem || 'Could not add the project.';
    // A name saved by clicking away leaves the view where that click took it.
    if (!away) projects.pick(made.id);
    closeSaved(f => f?.kind === 'project', away, scopeOf(made.id), '.new-group', '.add');
    return '';
  }

  async function addGroup(name, project, away) {
    const made = await change('api/layout/group/add', { name, project });
    if (made) closeSaved(f => f?.kind === 'group' && (f.project ?? null) === project, away, headOf(made.id), '.add');
    return !!made;
  }

  // Asks before a project goes, and says what happens to its groups. Cancel has the focus, so Enter does no harm. A view whose project is
  // gone falls back to Home by itself, which closes the sheet and, unlike a pick, leaves a chat under it open. Afterwards the focus goes
  // to the row of the view in use, or to the + button once the sheet has closed. Over a chat the + is hidden, so the sheet gives the
  // focus back to where it was.
  function deleteProject(p) {
    const groups = ix.groups.filter(g => g.project === p.id).length;
    const routinesHere = Object.values(ix.routineProjects ?? {}).filter(id => id === p.id).length;
    const moving = [groups && (groups === 1 ? 'group' : `${groups} groups`), routinesHere && (routinesHere === 1 ? 'routine' : `${routinesHere} routines`)].filter(Boolean);
    const detail = moving.length ? `Its ${moving.join(' and ')} ${groups + routinesHere === 1 ? 'moves' : 'move'} to Home. No group, routine or session is deleted.` : 'It has no groups.';
    ask({
      action: 'Delete project',
      title: p.name,
      detail,
      back: () => projects.box.current?.querySelector(scopeOf(p.id)) ?? nav.current.querySelector('.add'),
      run: async () => {
        if (!(await change('api/layout/project/remove', { id: p.id }))) return;
        setBack([scopeOf(view === p.id ? HOME_VIEW : view), '.add']);
      },
    });
  }

  // Asks before a group goes, and says what happens to its sessions and its chat. Cancel has the focus, so Enter does no harm. A deleted
  // group's chat is left for the list, and the focus goes to the header beside it, or to the + button.
  function deleteGroup(g) {
    const beside = neighbour(groupsIn(ix, view).map(x => x.id), g.id);
    ask({
      action: 'Delete group',
      title: g.name,
      detail: deleteDetail(g),
      back: () => box.current.querySelector(headOf(g.id)) ?? nav.current.querySelector('.add'),
      run: async () => {
        const onScreen = [`#/g/${encodeURIComponent(g.id)}`, g.session && sessionHash(g.session.id)].includes(location.hash);
        const gone = await change('api/layout/group/remove', { id: g.id });
        if (!gone) return;
        if (onScreen) location.hash = '#/';
        say(`Deleted “${g.name}”${gone.stopped ? ' and stopped its chat' : ''}.`);
        setBack([beside && headOf(beside), '.add'].filter(Boolean));
      },
    });
  }

  function projectMoves(p) {
    if (!supportsProjectOrder(ix)) return [];
    const ids = ix.projects.map(x => x.id);
    const at = ids.indexOf(p.id);
    return [
      ...(at > 0 ? [{ label: 'Move up', icon: icons.arrowUp, run: () => orderProject(p, ids[at - 1], 'before') }] : []),
      ...(at >= 0 && at < ids.length - 1 ? [{ label: 'Move down', icon: icons.arrowDown, run: () => orderProject(p, ids[at + 1], 'after') }] : []),
    ];
  }

  const tree = {
    form,
    shown,
    pop,
    renaming: form?.kind === 'session' ? form.session : null,
    shut: () => setShown(null),
    renamingProject: form?.kind === 'rename' ? form.project : null,
    cancelRename: () => closeForm(scopeOf(form.project)),
    renamingGroup: form?.kind === 'rename-group' ? form.group : null,
    rowMenu: (id, button, entry) => (shown?.session === id && shown.anchor === button && !entry ? setShown(null) : latestMenu.current(id, button, null, entry)),
    newGroup: (p, back) => { projects.pick(p.id); setForm({ kind: 'group', project: p.id, back }); },
    sessionForm: r => { const routine = titledRoutine(ix, r.id); return html`<${NameForm} label=${routine ? 'Rename routine' : 'Rename session'} value=${form.sent ?? routine?.title ?? r.title} was=${routine?.title ?? r.title} max=${TITLE_MAX} onCancel=${away => closeFormAway(away, rowOf(r.id))} onSubmit=${(text, away) => renameRow(r, text, away)} />`; },
    routineMenu: r => ({
      label: `Actions for ${r.title}`,
      items: routineItems(r, { editable: supportsRoutineEdits(ix), moves: routineMoves(r), refresh: refreshRoutines, back: () => box.current.querySelector(`a.row[data-idle="${CSS.escape(r.id)}"]`) }),
    }),
    scheduledMenu: s => ({
      label: `Actions for ${s.title}`,
      items: scheduledItems(s, { refresh: refreshScheduled, back: () => box.current.querySelector(`a.row[data-scheduled="${CSS.escape(s.id)}"]`) }),
    }),
    groupMenu: g => {
      const moves = moveTargets(ix.projects, g).map(t => ({ label: t.label, run: () => moveGroup(g, t.project) }));
      if (!supportsGroupEdits(ix)) return moves.length ? { label: `Move ${g.name}`, items: moves } : null;
      const ids = groupsIn(ix, view).map(x => x.id);
      const at = ids.indexOf(g.id);
      // Each part has its icons so the labels line up, and a part that is empty leaves no separator behind.
      const parts = [
        supportsGroupRename(ix) ? [{ label: 'Rename', icon: icons.pencil, run: () => setForm({ kind: 'rename-group', group: g.id }) }] : [],
        [{ label: 'New session', icon: icons.messageSquarePlus, run: () => newSession(g.id) }],
        [
          ...(at > 0 ? [{ label: 'Move up', icon: icons.arrowUp, run: () => orderGroup(g, ids[at - 1], 'before') }] : []),
          ...(at >= 0 && at < ids.length - 1 ? [{ label: 'Move down', icon: icons.arrowDown, run: () => orderGroup(g, ids[at + 1], 'after') }] : []),
        ],
        moves.map(m => ({ ...m, icon: icons.folderInput })),
        pinMenu('group', g.id, g.account, null, g.overflow),
        [{ label: 'Delete group', icon: icons.trash, danger: true, run: () => deleteGroup(g) }],
      ].filter(part => part.length);
      return { label: `Actions for ${g.name}`, items: parts.flatMap((part, n) => (n ? [{ separator: true }, ...part] : part)) };
    },
    groupRenameForm: g => html`<${NameForm} label="Rename group" value=${g.name} onCancel=${away => closeFormAway(away, headOf(g.id))}
      onSubmit=${async (name, away) => {
        const done = await change('api/layout/group/rename', { id: g.id, name });
        if (done) closeSaved(f => f?.kind === 'rename-group' && f.group === g.id, away, headOf(g.id));
        return !!done;
      }} />`,
    projectMenu: p => ({
      label: `Actions for ${p.name}`,
      items: [
        { label: 'New group here', icon: icons.folderPlus, run: () => tree.newGroup(p, [scopeOf(p.id), '.add']) },
        { label: 'Rename', icon: icons.pencil, run: () => setForm({ kind: 'rename', project: p.id }) },
        ...projectMoves(p),
        ...pinMenu('project', p.id, p.account, null, p.overflow),
        ...(supportsLinkedComputers(ix) ? [runsOnItem(p, computers, computer => change('api/layout/runs-on', { id: p.id, computer }))] : []),
        { separator: true },
        { label: 'Delete project', icon: icons.trash, danger: true, run: () => deleteProject(p) },
      ],
    }),
    groupForm: p => html`<${NameForm} label=${`New group in ${p.name}`} placeholder="New group" onSubmit=${(name, away) => addGroup(name, p.id, away)} onCancel=${away => closeFormAway(away, ...form.back)} />`,
    renameForm: p => html`<${NameForm} label="Rename project" value=${p.name} onCancel=${away => closeFormAway(away, scopeOf(p.id))}
      onSubmit=${async (name, away) => {
        const done = await change('api/layout/project/rename', { id: p.id, name });
        if (done) closeSaved(f => f?.kind === 'rename' && f.project === p.id, away, scopeOf(p.id));
        return !!done;
      }} />`,
  };

  // An open project menu is drawn from what is true now, so the computers show in it as their list arrives.
  const project = shown?.rail && ix?.projects.find(p => p.id === shown.key);
  if (project) tree.shown = { ...shown, items: tree.projectMenu(project).items };

  // Where a carried header would land among the groups of the view, from where they are drawn now.
  latestSlot.current = (x, y, id) => {
    if (!supportsGroupEdits(ix)) return null;
    const all = groupsIn(ix, view).map(g => [g.id, box.current.querySelector(`.bar[data-handle="${CSS.escape(g.id)}"]`)]);
    const order = all.filter(([, bar]) => bar).map(([gid]) => gid);
    const bars = all.map(([, bar]) => bar).filter(Boolean);
    if (all.length - bars.length > 1 || !bars.length) return null;
    const list = box.current.getBoundingClientRect();
    const mids = Object.fromEntries(order.map((gid, n) => { const r = bars[n].getBoundingClientRect(); return [gid, r.top + r.height / 2]; }));
    const area = { left: list.left, right: list.right, top: bars[0].closest('.group').getBoundingClientRect().top, bottom: bars.at(-1).closest('.group').getBoundingClientRect().bottom };
    return slotTarget(slotFor({ order, carried: id, mids, area, at: { x, y } }));
  };

  latestDrop.current = (id, to) => {
    const g = groupById(ix, id);
    const target = parseTarget(to);
    const beside = target?.side && groupById(ix, target.beside);
    if (!g) return;
    if (beside) orderGroup(g, beside.id, target.side, orderNote(g.name, beside.name, target.side));
    else if (target && target.move !== undefined) moveGroup(g, target.move);
  };

  latestHeader.current = (id, bar, point) => {
    const g = groupById(ix, id);
    const menu = g && tree.groupMenu(g);
    if (menu) pop(id, menu, bar.querySelector('.more[aria-haspopup]'), { point });
  };

  latestProjectSlot.current = (x, y, id) => {
    const rail = projects.box.current;
    const order = ix.projects.map(p => p.id);
    const rows = order.map(pid => rail?.querySelector(`.scope[data-project="${CSS.escape(pid)}"]`));
    if (rows.some(row => !row)) return null;
    const rects = rows.map(row => row.getBoundingClientRect());
    const list = rail.querySelector('.scopes').getBoundingClientRect();
    const mids = Object.fromEntries(order.map((pid, n) => [pid, rects[n].top + rects[n].height / 2]));
    return slotTarget(slotFor({ order, carried: id, mids, area: { left: list.left, right: list.right, top: rects[0].top, bottom: rects.at(-1).bottom }, at: { x, y } }));
  };

  latestProjectDrop.current = (id, to) => {
    const p = ix.projects.find(x => x.id === id);
    const target = parseTarget(to);
    const beside = target?.side && ix.projects.find(x => x.id === target.beside);
    if (p && beside) orderProject(p, beside.id, target.side, orderNote(p.name, beside.name, target.side));
  };

  latestProjectMenu.current = (id, grip, point) => {
    const p = ix.projects.find(x => x.id === id);
    if (p) pop(id, tree.projectMenu(p), grip, { point, rail: true });
  };

  const groupDrag = drag?.kind === 'group' ? drag : null;
  const strip = ix && groupDrag && !projects.open ? viewTargets(ix.projects, view) : [];

  const topForm = form?.kind === 'group' && !form.project
    ? html`<${NameForm} label="New group" placeholder="New group" onCancel=${away => closeFormAway(away, '.add')} onSubmit=${(name, away) => addGroup(name, null, away)} />`
    : null;

  // A double click on a row's link renames it, after the first click has opened it as usual. A click with a modifier is left alone.
  const renameAt = e => {
    if (e.altKey || e.ctrlKey || e.metaKey || e.shiftKey) return;
    const id = e.target.closest?.('a.row[data-id]')?.dataset.id;
    if (id && !isEarlierRun(ix, id)) setForm({ kind: 'session', session: id });
  };

  return html`<${Fragment}>
  <${ProjectsPanel} ix=${ix} projects=${projects} routines=${routines} tree=${tree} carry=${groupDrag} lift=${lift} creating=${form?.kind === 'project'} onNew=${() => setForm({ kind: 'project' })}
    onCancel=${away => closeFormAway(away, '.new-project')} onCreate=${addProject} />
  <nav class="list" aria-label="Sessions" ref=${nav} onKeyDown=${escapeList}>
    <header class="list-head">
      <${ProjectsToggle} projects=${projects} />
      <div class="brand"><${Shell} class="brand-mark" /><h1>GhostShell</h1></div>
      <div class="list-actions">
        <button class="btn add" data-variant="ghost" data-size="icon-sm" type="button" aria-label=${addMenu.label} data-tip=${addMenu.label} data-tip-key=${keyHint(mod, 'N')} aria-haspopup="menu" aria-expanded=${shown?.key === 'add'} aria-controls=${shown?.key === 'add' ? layerId(shown.id) : null} data-state=${shown?.key === 'add' ? 'open' : 'closed'} ...${addTrigger}><svg viewBox="0 0 20 20" width="16" height="16" aria-hidden="true"><path d="M10 4v12M4 10h12" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg></button>
        <button class="btn find" data-variant="ghost" data-size="icon-sm" type="button" aria-label="Find a session" data-tip="Find a session" data-tip-key=${keyHint(mod, 'K')} onClick=${onFind}><svg viewBox="0 0 20 20" width="16" height="16" aria-hidden="true"><circle cx="8.5" cy="8.5" r="5.5" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M12.6 12.6 17 17" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/></svg></button>
      </div>
      ${strip.length ? html`<${MoveStrip} targets=${strip} over=${groupDrag.over} />` : null}
    </header>
    ${supportsChips(ix) && (chipCount(ix) || chipsOpen) ? html`<a class="btn chips-tab" data-variant="ghost" data-size="sm" href=${CHIPS_HASH} aria-current=${chipsOpen ? 'page' : null}>${draw(icons.inbox)}<span class="chips-tab-label">Chips</span><span class="chips-count" aria-label=${`${chipCount(ix)} waiting`}>${chipCount(ix)}</span></a>` : null}
    <p class="problem" id="problem" hidden=${!ix?.problem}>${ix?.problem ? `${ix.problem}.` : ''}</p>
    <div class="offers">${banner}</div>
    ${topForm}
    <div class="sections" id="sections" ref=${box} onDblClick=${renameAt} onClick=${clickRow} onMouseDown=${pressRow} onPointerDown=${e => { pointer.current = e.pointerType; }}>
      ${ix
        ? html`<${Sections} ix=${ix} view=${view} current=${current} collapsed=${collapsed} toggle=${toggle} folded=${folded} toggleFold=${toggleFold} openRoutines=${openRoutines} toggleRoutine=${toggleRoutine} routines=${routines} routinesOpen=${routinesOpen} scheduled=${scheduled} scheduledOpen=${scheduledOpen} drag=${drag?.kind === 'row' ? drag : null} carry=${groupDrag} tree=${tree} picked=${new Set(pick.ids)} newKey=${keyHint(mod, 'N')} />`
        : error ? html`<p class="quiet pad">Could not load sessions: ${error}</p>` : html`<${LoadState}>Loading sessions</${LoadState}>`}
    </div>
    <span class="sr" role="status">${pick.ids.length ? `${pick.ids.length} selected` : ''}</span>
    ${pick.ids.length && making
      ? html`<${ParentForm} rows=${making.ids.map(id => findRow(ix, id)).filter(Boolean)} groups=${ix.groups} onCreate=${makeParent} onCancel=${away => closeMaking(away, '.pick-new')} />`
      : pick.ids.length
      ? html`<div class="pick-bar" role="group" aria-label="Selection">
        <span class="pick-count">${pick.ids.length} selected</span>
        ${supportsMany(ix)
          ? html`<button class="btn pick-new" data-variant="outline" data-size="sm" type="button" aria-haspopup="menu" aria-expanded=${shown?.key === 'pick'} aria-controls=${shown?.key === 'pick' ? layerId(shown.id) : null} data-state=${shown?.key === 'pick' ? 'open' : 'closed'} ...${moveTrigger}>${draw(icons.folderInput)}Move</button>`
          : pick.ids.length > 1 && supportsNewParent(ix) ? html`<button class="btn pick-new" data-variant="outline" data-size="sm" type="button" onClick=${() => startParent(inOrder(pick, drawnIds()))}>${draw(icons.indentIncrease)}New parent</button>` : null}
        <button class="btn" data-variant="outline" data-size="sm" type="button" onClick=${e => archiveMany(inOrder(pick, drawnIds()), { ring: e.detail === 0 })}>${draw(icons.archive)}Archive</button>
        <button class="btn" data-variant="ghost" data-size="icon-sm" type="button" aria-label="Clear selection" data-tip="Clear selection" onClick=${clearPick}>${draw(icons.x)}</button>
      </div>`
      : null}
    <footer class="list-foot">
      <div class="foot-links">
        <a class="btn" data-variant="ghost" data-size="sm" href="#/routines" aria-current=${routinesOpen ? 'page' : null}>Routines</a>
        ${supportsScheduled(ix) ? html`<a class="btn" data-variant="ghost" data-size="sm" href=${SCHEDULED_HASH} aria-current=${scheduledOpen ? 'page' : null}>Scheduled</a>` : null}
      </div>
      <button class="btn foot-account" data-variant="ghost" data-size="icon-sm" type="button" aria-label="Account" data-tip="Account" data-current=${accountsOpen || passkeys || settingsOpen ? '' : null} aria-haspopup="menu" aria-expanded=${shown?.key === 'account'} aria-controls=${shown?.key === 'account' ? layerId(shown.id) : null} data-state=${shown?.key === 'account' ? 'open' : 'closed'} ...${accountTrigger}>${draw(icons.circleUser)}</button>
      <form method="post" action="logout" hidden ref=${signOut} onSubmit=${forgetDrafts}></form>
    </footer>
    <${Menu} menu=${shown && !shown.rail ? (shown.key === 'add' ? { ...shown, items: addMenu.items } : shown) : null} onClose=${() => setShown(null)} />
  </nav>
<//>`;
}
