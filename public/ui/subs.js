// The Sub sessions tab of a chat's side panel: the sessions nested under the chat, or the group's own sessions in a group's chat. Each is a
// card with its state, when it last moved, what to do next about it and its roll-up, and it opens to the whole reply and the
// sessions under it, to any depth. Summaries are read for the lines on screen only, and again for a line when it moves.
import { md } from '../md.mjs';
import { api } from './api.js';
import { DOT_LABEL, STATE_LABEL, when } from './format.js';
import { closeSession, isRunning, subsRunning } from './close.js';
import { flipped, groupOfSession } from './group-rules.js';
import { chevron, emptyNote, enc, LIVE } from './group-status.js';
import { useStore } from './hooks.js';
import { html, useEffect, useLayoutEffect, useMemo, useReducer, useRef, useState } from './html.js';
import { draw, icons } from './menu.js';
import { UNTITLED } from './order.js';
import { mainPull, statusOf } from './pull-rules.js';
import { pullsOn, pullStore, usePullNeeds } from './pulls.js';
import { createStore } from './store.js';
import { batchesOf, drawnRows, KEPT, linesOf, nextStep, partsOf, pillOf, splitWaiting, staleIds, stampOf, summaryLine, trim, withPulls } from './sub-panel-rules.js';
import { rollupLine, rollupOf } from './sub-rules.js';
import { say } from './toast.js';
import { everyRow } from './tree.js';

// Lucide's list-tree, as the header button and the tab draw it.
export const LIST_TREE = ['M21 12h-8', 'M21 6H8', 'M21 18h-8', 'M3 6v4c0 1.1.9 2 2 2h3', 'M3 10v6c0 1.1.9 2 2 2h3'];

// The page's list of sessions, which app.js keeps here so the panel can read what is nested without the chat being handed the list.
export const sessionIndex = createStore({ ix: null });

// The page's `archive(id, archived, { stop })`, which app.js keeps here for the same reason. A card shows no Archive button without it.
// `close` is the sidebar's archive flow for the open chat, which the list sets. `refresh` loads the list again.
export const sessionActions = createStore({ archive: null, close: null, refresh: null });

// Where the focus goes once an archive has moved a card: `to()` finds the element, and `root` is the tab it was asked in, so another tab ignores it.
const landing = createStore({ root: null, to: null });
let leftAt = 0;
// The ids an archive request is out for. Only one goes at a time, so a held key or a double click archives one card and its Undo stays reachable.
const archiving = new Set();
const archiveButton = id => document.querySelector(`[data-archive-card="${CSS.escape(id)}"]`);
const titleLink = id => document.querySelector(`[data-sub-card="${CSS.escape(id)}"]`);
const land = (root, to) => { if (root.isConnected) landing.set({ root, to }); };

// Each card's reply box by session id, as `{ open, text, sending, problem }`. It lives out here because a card is drawn afresh when its session moves to another part of the tab. It is kept in memory only, so a reload loses it.
const boxes = createStore({});
const NO_BOX = {};
const setBox = (id, patch) => boxes.set(all => ({ [id]: { ...all[id], ...patch } }));
// The id of the box just opened, which takes the focus. A box drawn afresh takes it only if it had it.
let opening = null;
const replyButton = id => document.querySelector(`[data-reply-card="${CSS.escape(id)}"]`);
const replyText = id => document.querySelector(`[data-reply-text="${CSS.escape(id)}"]`);
const sameInNewCard = el => (el.dataset.replyText ? replyText(el.dataset.replyText) : el.dataset.replyCard ? replyButton(el.dataset.replyCard) : null);

const hasKeyboard = () => matchMedia('(pointer: fine)').matches;

function flipBox(id) {
  const open = !boxes.get()[id]?.open;
  opening = open ? id : null;
  setBox(id, { open });
}

async function sendReply(id, name) {
  const { text = '', sending } = boxes.get()[id];
  if (sending || !text.trim()) return;
  setBox(id, { sending: true, problem: '' });
  try {
    // No `mode`, which leaves a running chat on its mode and starts any other on the session's own, as its chat's prompt box would.
    await api(`api/sessions/${enc(id)}/send`, { text: text.trim() });
    const at = document.activeElement;
    if (at === document.body || replyText(id)?.form.contains(at)) replyButton(id)?.focus({ preventScroll: true });
    setBox(id, { open: false, text: '', sending: false });
    say(`Sent to ${name}`);
  } catch (e) {
    // Only for someone who has left the box, which says why itself. Near the foot of the list a toast would sit on top of Send. A hidden panel tab keeps its box, with no offsetParent.
    if (!replyText(id)?.offsetParent) say(`Not sent to ${name}: ${e.message}`);
    setBox(id, { open: true, sending: false, problem: e.message });
  }
  sessionActions.get().refresh?.();
}

const NOTHING = { line: '', pending: [] };
const NONE = new Set();
const NO_PULLS = new Map();

// What the server last said of each session and the reply it last read in full, each with the stamp of the row it was read for.
const said = new Map();
const replies = new Map();
// The ids a request is out for, so a refresh that lands first does not ask again.
const asking = new Set();
// The tabs on a page, each told when a request answers, so it asks again for what it skipped while that request was out and is still stale.
const listening = new Set();

// `drawn` is the ids on screen, which are kept past the limit so that none is asked for again.
function keep(map, id, value, drawn = NONE) {
  map.delete(id);
  map.set(id, value);
  trim(map, drawn, KEPT);
}

function useSummaries(rows, ix) {
  const [round, again] = useReducer(n => n + 1, 0);
  const [failed, setFailed] = useState(false);
  const mounted = useRef(true);
  const latest = useRef(rows);
  latest.current = rows;
  useEffect(() => {
    listening.add(again);
    return () => { listening.delete(again); mounted.current = false; };
  }, []);
  const stale = staleIds(rows, said);
  useEffect(() => {
    // An answer can land between the render and this effect, so what is stale is worked out again here.
    const ids = staleIds(rows, said).filter(id => !asking.has(id));
    if (!ids.length) return;
    const stamps = new Map(rows.map(row => [row.id, stampOf(row)]));
    for (const batch of batchesOf(ids)) {
      batch.forEach(id => asking.add(id));
      api(`api/summaries?ids=${batch.map(enc).join(',')}`).then(
        reply => {
          const drawn = new Set(latest.current.map(row => row.id));
          for (const id of batch) keep(said, id, { ...NOTHING, ...reply.summaries?.[id], stamp: stamps.get(id) }, drawn);
          if (mounted.current) setFailed(false);
          return true;
        },
        () => {
          if (mounted.current) setFailed(true);
          return false;
        },
      ).then(answered => {
        batch.forEach(id => asking.delete(id));
        // A failed request waits for the next refresh of the list, so a server that is down is not asked again at once.
        if (answered) listening.forEach(ask => ask());
      });
    }
  }, [stale.join(','), ix, round]);
  return failed;
}

// The whole of a session's latest reply, read when its line is opened and again when the session moves while it stays open. A tab out of sight asks for nothing.
function Reply({ row, active }) {
  const stamp = stampOf(row);
  const [got, setGot] = useState(() => replies.get(row.id) ?? null);
  const [problem, setProblem] = useState('');
  useEffect(() => {
    const have = replies.get(row.id);
    if (have?.stamp === stamp) { setGot(have); return undefined; }
    if (!active) return undefined;
    let stale = false;
    api(`api/summaries?ids=${enc(row.id)}&detail=1`).then(
      reply => {
        keep(replies, row.id, { stamp, reply: reply.summaries?.[row.id]?.reply ?? '' });
        if (!stale) { setGot(replies.get(row.id)); setProblem(''); }
      },
      e => { if (!stale) setProblem(e.message); },
    );
    return () => { stale = true; };
  }, [row.id, stamp, active]);
  const markup = useMemo(() => (got?.reply ? md(got.reply) : ''), [got?.reply]);
  if (!got) return problem ? html`<p class="status-note" role="alert">Could not load the reply: ${problem}</p>` : html`<p class="status-note" role="status">Loading the reply</p>`;
  if (!got.reply) return html`<p class="status-note">No reply yet.</p>`;
  // file-doc keeps Run off the blocks of a reply that belongs to another session, as it does for a file in the panel.
  return html`<div class="msg claude file-doc sub-reply" tabindex="0" role="region" aria-label=${`Latest reply of ${row.title || UNTITLED}`} dangerouslySetInnerHTML=${{ __html: markup }}></div>`;
}

function Words({ text }) {
  const [before, words, after] = splitWaiting(text);
  return html`${before}${words ? html`<span class="sub-need">${words}</span>` : null}${after}`;
}

// The pull request's status and link, or only the link when `said` is the id of the next-step line that has said the status already.
function Status({ id, pull, row, said }) {
  const { text, tone } = statusOf(pull, row);
  return html`<div class="sub-pull">
    ${said ? null : html`<p class="sub-status" id=${id} data-tone=${tone}>${text}</p>`}
    <a class="pull-link" href=${pull.url} target="_blank" rel="noopener noreferrer" aria-describedby=${said || id}>${pull.url}</a>
  </div>`;
}

function ReplyBox({ row, name, box, id }) {
  const form = useRef(null);
  const area = useRef(null);
  // Send sits under the text, so near the foot of the list the whole box is brought into view as it opens and grows.
  const show = () => form.current.scrollIntoView({ block: 'nearest' });
  useLayoutEffect(() => {
    if (opening !== row.id) return;
    opening = null;
    area.current.focus();
    show();
  }, []);
  const shown = useRef(box.problem);
  useLayoutEffect(() => {
    if (box.problem && box.problem !== shown.current) show();
    shown.current = box.problem;
  }, [box.problem]);
  // Enter sends where there is a keyboard, as in the chat's prompt box.
  const onKeyDown = e => {
    // Esc goes no further, or the panel would close and the open chat would stop.
    if (e.key === 'Escape' && !e.isComposing) {
      e.preventDefault();
      flipBox(row.id);
      replyButton(row.id)?.focus();
    } else if (e.target === area.current && e.key === 'Enter' && !e.shiftKey && !e.isComposing && hasKeyboard()) {
      e.preventDefault();
      if (!e.repeat) form.current.requestSubmit();
    }
  };
  // Send is disabled while it sends, which would drop the focus to the page, where Esc stops the open chat. A touch screen has no Esc, and the focus would raise its keyboard.
  const submit = e => {
    e.preventDefault();
    if (hasKeyboard()) area.current.focus({ preventScroll: true });
    sendReply(row.id, name);
  };
  const notes = [row.state === 'waiting' && `${id}-wait`, box.problem && `${id}-problem`].filter(Boolean).join(' ');
  return html`<form class="sub-send" id=${id} ref=${form} onKeyDown=${onKeyDown} onSubmit=${submit}>
    <textarea class="input" ref=${area} rows="2" data-reply-text=${row.id} aria-label=${`Message to ${name}`} aria-describedby=${notes || null} aria-invalid=${box.problem ? 'true' : null} placeholder="Message" value=${box.text ?? ''} readOnly=${!!box.sending} onInput=${e => { setBox(row.id, { text: e.currentTarget.value }); show(); }}></textarea>
    ${row.state === 'waiting' ? html`<p class="sub-send-note" id=${`${id}-wait`}>It's waiting on a card in its chat, so this reaches it after you answer that.</p>` : null}
    ${box.problem ? html`<p class="sub-send-note" id=${`${id}-problem`} data-tone="error" role="alert">Not sent: ${box.problem}</p>` : null}
    <button class="btn" data-size="xs" type="submit" disabled=${!!box.sending || !box.text?.trim()}>${box.sending ? 'Sending' : 'Send'}</button>
  </form>`;
}

// The cards after and before the card `li` that stay, nearest first, so the focus can move to one when the card goes.
function neighbours(li) {
  const cards = [...li.closest('.subs').querySelectorAll('[data-sub-card]')].filter(el => !li.contains(el));
  const side = want => cards.filter(el => li.compareDocumentPosition(el) & want).map(el => el.dataset.subCard);
  return [side(Node.DOCUMENT_POSITION_FOLLOWING)[0], side(Node.DOCUMENT_POSITION_PRECEDING).at(-1)].filter(Boolean);
}

function Line({ node, shared }) {
  const { row, subs } = node;
  const { rows, opened, active, flip, known, archive } = shared;
  const open = !!opened[row.id];
  const box = useStore(boxes, all => all[row.id]) ?? NO_BOX;
  const heard = said.get(row.id);
  const roll = rollupLine(rollupOf(rows, row.id));
  const name = row.title || UNTITLED;
  // A session on another computer is replied to on claude.ai. Its title opens there too, unless it has a card open, as its row in the list does.
  const { remote } = row;
  const away = !!remote && !remote.waits;
  const state = remote && row.state !== 'waiting' ? null : DOT_LABEL[row.dot] ?? STATE_LABEL[row.state];
  const pill = pillOf(row);
  const main = mainPull(known.get(row.id)?.pulls);
  const step = nextStep(row, heard, main);
  const running = isRunning(row);
  const below = subsRunning(rows, row.id);
  const body = `sub-${row.id}`;
  const close = button => {
    if (archiving.size) return;
    const root = button.closest('.subs');
    // A session's children move up into its place, so they are the first to take the focus.
    const near = [...rows.filter(r => r.parent === row.id).map(r => r.id), ...neighbours(button.closest('li.sub'))];
    const other = () => near.map(titleLink).find(Boolean) ?? root.querySelector('.subs-sum') ?? root;
    let left = false;
    closeSession({
      archive, id: row.id, title: name, running, subsRunning: below,
      leaving: () => { left = true; leftAt = Date.now(); archiving.add(row.id); land(root, other); },
      settled: () => archiving.delete(row.id),
      stayed: () => { left = false; leftAt = 0; land(root, () => archiveButton(row.id) ?? other()); },
      back: () => (left ? null : archiveButton(row.id)) ?? other(),
    });
  };
  const under = `${body}-subs`;
  const sendBox = `${body}-send`;
  const showSubs = open && subs.length > 0;
  const controls = [!remote && body, showSubs && under].filter(Boolean).join(' ');
  return html`<li class=${open ? 'sub open' : 'sub'}>
    <div class="sub-card">
      <div class="sub-head">
        <a class="sub-title" href=${away ? remote.url : `#/s/${enc(row.id)}`} target=${away ? '_blank' : null} rel=${away ? 'noopener noreferrer' : null} data-sub-card=${row.id}>${name}${state ? html`<span class="sr">, ${state}</span>` : null}</a>
        <time class="status-time">${when(row.lastActivityAt)}</time>
      </div>
      <span class="sub-pill" data-tone=${pill.tone}>${pill.label}</span>
      ${step?.from === 'said' ? html`<p class="sub-said">${step.text}</p>` : null}
      ${step && step.from !== 'said' ? html`<p class="sub-status sub-next" id=${`${body}-next`} data-tone=${step.tone}>${step.text}</p>` : null}
      ${main && step?.from !== 'pending' ? html`<${Status} id=${`${body}-status`} pull=${main} row=${row} said=${step?.from === 'pull' ? `${body}-next` : null} />` : null}
      <div class="sub-foot">
        ${roll ? html`<p class="sub-roll"><${Words} text=${roll} /></p>` : null}
        <div class="sub-acts">
          ${remote
            ? html`<a class="btn sub-answer" data-variant="ghost" data-size="xs" href=${remote.url} target="_blank" rel="noopener noreferrer">${draw(icons.externalLink)}Open on claude.ai</a>`
            : html`<button class="btn sub-answer" data-variant="ghost" data-size="xs" type="button" data-reply-card=${row.id} aria-expanded=${!!box.open} aria-controls=${box.open ? sendBox : null} aria-label=${`Reply to ${name}`} data-tip=${`Reply to ${name}`} onClick=${() => flipBox(row.id)}>${draw(icons.messageSquare)}Reply</button>`}
          ${archive ? html`<button class="btn sub-archive" data-variant="ghost" data-size="xs" type="button" data-archive-card=${row.id} aria-label=${`${running || below ? 'Stop and archive' : 'Archive'} ${name}`} data-tip=${`${running || below ? 'Stop and archive' : 'Archive'} ${name}`} onClick=${e => (e.detail > 1 ? null : close(e.currentTarget))}>${draw(icons.archive)}Archive</button>` : null}
          ${!remote || subs.length ? html`<button class="btn sub-fold" data-variant="ghost" data-size="xs" type="button" aria-expanded=${open} aria-controls=${open ? controls : null} aria-label=${`Details of ${name}`} data-tip=${`Details of ${name}`} onClick=${() => flip(row.id)}>Details${chevron()}</button>` : null}
        </div>
      </div>
      ${open && !remote ? html`<div class="sub-open" id=${body}><${Reply} row=${row} active=${active} /></div>` : null}
      ${box.open && !remote ? html`<${ReplyBox} row=${row} name=${name} box=${box} id=${sendBox} />` : null}
    </div>
    ${showSubs ? html`<div class="sub-under" id=${under}><${Lines} nodes=${subs} shared=${shared} label=${`Sub sessions of ${name}`} /></div>` : null}
  </li>`;
}

const Lines = ({ nodes, shared, label }) => html`<ul class="sub-lines" aria-label=${label}>${nodes.map(node => html`<${Line} key=${node.row.id} node=${node} shared=${shared} />`)}</ul>`;

function Section({ label, nodes, shared }) {
  return html`<section class="status-part">
    <h3 class="status-heading">${`${label} (${nodes.length})`}</h3>
    <${Lines} nodes=${nodes} shared=${shared} />
  </section>`;
}

// Every session at the level, idle ones too. Archived sessions are not in the page's list, so the tab never shows them.
const PARTS = [...LIVE, ['idle', 'Idle'], ['elsewhere', 'On another computer']];

// `active` is whether the tab is on show, since the panel keeps its tabs mounted and a tab out of sight asks the server for nothing.
export function SubsTab({ ctrl, active }) {
  const id = ctrl.id;
  const ix = useStore(sessionIndex, s => s.ix);
  const group = groupOfSession(ix, id);
  const [opened, setOpened] = useState({});
  const needs = usePullNeeds(ix);
  const archive = useStore(sessionActions, s => s.archive);
  const root = useRef(null);
  const landed = useStore(landing, s => (s.root === root.current ? s.to : null));
  const heard = useStore(pullStore, s => s.known);
  const known = pullsOn(ix) ? heard : NO_PULLS;
  const lines = useMemo(() => (ix ? linesOf(ix, id, undefined, needs) : []), [ix, id, needs]);
  const rows = useMemo(() => (ix ? everyRow(ix).map(row => withPulls(row, needs)) : []), [ix, needs]);
  const parts = useMemo(() => partsOf(lines), [lines]);
  const shown = PARTS.flatMap(([key]) => parts[key]);
  const failed = useSummaries(active ? drawnRows(shown, opened) : [], ix);
  // The last card going can take the tab and the panel with it, and then the focus has nowhere to land but the message box.
  useEffect(() => () => {
    landing.set({ root: null, to: null });
    if (Date.now() - leftAt < 5000) setTimeout(() => { if (document.activeElement === document.body) document.getElementById('text')?.focus(); });
  }, []);
  // The list loading again can move a card, so the reply box or button in use keeps the focus.
  const using = document.activeElement;
  useLayoutEffect(() => {
    if (using && !using.isConnected) {
      const same = sameInNewCard(using);
      same?.focus({ preventScroll: true });
      if (using.dataset.replyText) same?.setSelectionRange(using.selectionStart, using.selectionEnd);
    }
    if (!landed || !root.current) return;
    landed()?.focus({ preventScroll: true });
    landing.set({ root: null, to: null });
  });
  if (!ix) return null;
  const shared = { rows, opened, active, known, archive, flip: key => setOpened(all => flipped(all, key)) };
  const summary = summaryLine(ix, id, undefined, needs);
  // A held Enter or Space repeats on whatever has the focus, which would archive card after card as each one goes.
  const held = e => { if (e.repeat && (e.key === 'Enter' || e.key === ' ') && e.target.tagName !== 'TEXTAREA') e.preventDefault(); };
  return html`<div class="subs" tabindex="-1" ref=${root} onKeyDown=${held}>
    ${summary ? html`<p class="subs-sum" tabindex="-1"><${Words} text=${summary} /></p>` : null}
    ${PARTS.map(([key, label]) => (parts[key].length ? html`<${Section} key=${key} label=${label} nodes=${parts[key]} shared=${shared} />` : null))}
    ${group && !lines.length ? html`<p class="status-note">${emptyNote(group)}</p>` : null}
    ${failed ? html`<p class="status-note" role="status">Could not read what these sessions last said.</p>` : null}
  </div>`;
}
