// One open chat: the transcript, the live event stream and every action on them. It is plain data and functions, so
// the components only draw what is in its store and call what it returns.
import { accountList, loadAccounts } from './account-store.js';
import { api } from './api.js';
import { postChip } from './chip-post.js';
import { mergeContext } from './context-rules.js';
import { pinsOnStart } from './group-rules.js';
import { HOME } from './env.js';
import { leadingMentions } from './files.js';
import { payload } from './images.js';
import { createStore } from './store.js';
import { heardAgents } from './subagent-rules.js';
import { createTerminal } from './terminal-state.js';
import { waitingOnForm } from './ask-form-rules.js';
import { absorb, prepend } from './thread.js';

const enc = encodeURIComponent;

// The first message of a session started here shows as a bubble until its transcript has it.
let startedHere = null;

// A bubble that is still being sent and the transcript's copy of it are one message when the words and the number of images and files match.
// With files attached, the transcript's copy has their mentions taken out and the words are the typed ones. With none, the words may start
// with a mention the owner typed, which the transcript takes out as well and counts as a file.
const sameMessage = (item, m) => {
  const typed = m.files?.length ? { paths: [], text: m.text } : leadingMentions(m.text);
  return item.kind === 'user' && item.text.trim() === typed.text.trim() && (item.images?.length || 0) === m.images.length
    && (item.files?.length || 0) === (m.files?.length || 0) + typed.paths.length;
};

// When the turn began by this page's clock. A later report can only move it earlier, so a slow one never steps the timer back.
const began = work => (work ? Date.now() - work.turnMs : 0);

// A finished block is kept until the transcript has it, so the text does not vanish before its saved row arrives.
const thought = (shown, d) => (d.done
  ? (shown?.id === d.id ? { ...shown, done: true } : shown)
  : { id: d.id, done: false, text: (shown?.id === d.id ? shown.text : '') + d.text });

// Desktop can name a session's connectors after the chat opened, as when the chat moves to Desktop, so each reply brings them.
// Every row compares the names, so names equal to the ones held are not set again.
const sameNames = (a, b) => {
  const keys = Object.keys(a || {});
  return keys.length === Object.keys(b || {}).length && keys.every(k => Object.hasOwn(b, k) && b[k] === a[k]);
};

// The CLI holds at most 100 messages at once, so keeping that many counts a burst that ended together in full.
const ENDED_KEPT = 100;

// A transcript changes all through a turn, so the window is counted at most this often.
const CONTEXT_EVERY = 5000;

// A chat's pane is built again each time the owner opens another chat, so the holds that ended undelivered wait here by chat id.
const endedByChat = new Map();

const OPEN_FAILED = 'Could not open this session: ';

// `toast` shows a note on the screen. The page passes it in so this file loads without the page's components.
export function createChat({ id = null, draft = false, row = null, refreshIndex, pins = () => false, toast = () => {}, offline = async () => null }) {
  const first = !draft && startedHere?.id === id ? startedHere : null;
  if (first) startedHere = null;
  // Until a new session starts, the box holds its settings here; the ones left alone follow the home folder's defaults.
  const touched = draft ? new Set() : null;
  const store = createStore({
    items: [], orphans: new Map(), chips: new Map(), forms: new Map(), accountDefault: null, computerDefault: null, start: 0, end: 0, hasEarlier: false, loaded: false, failed: false, fileLinks: false, terminal: false,
    status: draft ? { state: 'idle', pending: [], mode: null, model: null, shownModel: null, effort: null, fast: false } : null,
    live: '', think: null, work: null, turnStart: 0, outside: null, outsideStart: 0, agents: null, holdsEnded: endedByChat.get(id) || [],
    group: null, parent: null, folder: HOME, sending: first ? [{ text: first.text, images: first.images, files: first.files }] : [], notice: '', refused: null, usageOut: false, starting: false, loadingEarlier: false,
    session: row && { title: row.title, cwd: row.cwd, branch: row.branch, routine: row.routine, remote: row.remote },
    jump: 0, earlierSeq: 0, context: null,
  });
  const state = store.get;
  // A new session has no id until it starts, so it has no terminal.
  const term = draft ? null : createTerminal({ id, enabled: () => state().terminal });
  let closed = false;
  let es = null;
  let fetching = false;
  let again = false;
  // Once a turn ends the streamed text stays up until the transcript has the real message, so it never blinks out.
  let ended = false;
  let earlier = null;
  let contextAt = -Infinity;
  let contextTimer = 0;
  // Each count is numbered as it is asked, and `shown` is the number of the one on show.
  let sent = 0;
  let shown = 0;
  const asking = {};

  const keepEnded = holdsEnded => { endedByChat.set(id, holdsEnded); return { holdsEnded }; };
  const notice = text => store.set({ notice: text || '', usageOut: false });
  const patchStatus = patch => store.set(s => ({ status: { ...s.status, ...patch } }));
  const onVisible = () => { if (!document.hidden) fetchNew(); };

  async function loadChips() {
    try {
      const { chips, accountDefault, computerDefault } = await api(`api/sessions/${enc(id)}/chips`);
      return { chips: new Map(chips.map(ch => [ch.toolUseId, ch])), accountDefault: accountDefault ?? null, computerDefault: computerDefault ?? null };
    } catch { return null; }
  }

  async function loadForms() {
    try {
      const { forms } = await api(`api/sessions/${enc(id)}/forms`);
      return new Map(forms.map(f => [f.toolUseId, f]));
    } catch { return null; }
  }

  const keepForm = f => store.set(s => ({ forms: new Map(s.forms).set(f.toolUseId, f) }));

  async function load() {
    try {
      const r = await api(`api/sessions/${enc(id)}/messages`);
      if (closed) return;
      store.set(s => ({ session: r.session || s.session, fileLinks: r.fileLinks === true, terminal: r.terminal === true }));
      const thread = absorb({ items: [], orphans: new Map() }, r.items);
      const [chips, forms] = await Promise.all([loadChips(), loadForms()]);
      if (closed) return;
      store.set(s => ({
        ...thread, ...chips, ...(forms && { forms }), start: r.start, end: r.end, hasEarlier: r.hasEarlier, loaded: true, failed: false,
        sending: s.sending.filter(m => !thread.items.some(i => sameMessage(i, m))),
      }));
    } catch (e) {
      if (closed) return;
      store.set({ failed: true });
      notice(`${OPEN_FAILED}${e.message}`);
    }
  }

  // A chip's account line goes stale when an account signs in or out or is renamed or removed, or a pin moves, so the cards are asked for again.
  const accountsKey = () => JSON.stringify(accountList.get().accounts?.map(a => [a.id, a.name, a.signedOut, a.active]));
  let accountsSeen = '';
  async function reloadChips() {
    if (!state().loaded || !state().items.some(i => /__spawn_task$/.test(i.name || ''))) return;
    const chips = await loadChips();
    if (!closed && chips) store.set(chips);
  }
  function onAccounts() {
    const now = accountsKey();
    if (now === accountsSeen) return;
    accountsSeen = now;
    reloadChips();
  }
  let unwatch = () => {};

  async function open() {
    document.addEventListener('visibilitychange', onVisible);
    if (!draft) { accountsSeen = accountsKey(); unwatch = accountList.subscribe(onAccounts); }
    if (draft) {
      loadDefaults(HOME);
      return;
    }
    await load();
    if (!closed) connect();
  }

  // The event stream is already connected, so a retry only asks for the history again.
  async function retry() {
    if (!state().failed) return;
    store.set(s => ({ failed: false, notice: s.notice.startsWith(OPEN_FAILED) ? '' : s.notice }));
    await load();
    if (closed || state().failed) return;
    // Events that came in while the history was missing were dropped, and a reply that finished meanwhile is a row now.
    store.set({ live: '', think: null });
    fetchNew();
  }

  function close() {
    closed = true;
    clearTimeout(contextTimer);
    es?.close();
    document.removeEventListener('visibilitychange', onVisible);
    unwatch();
  }

  // ---- the live event stream ---------------------------------------------------------------------------

  function connect() {
    es = new EventSource(`api/sessions/${enc(id)}/events`);
    const on = (type, fn) => es.addEventListener(type, e => { if (!closed) fn(JSON.parse(e.data || '{}')); });
    on('status', s => { ended = false; store.set({ status: s, live: s.live || '', think: s.think || null, work: s.work || null, turnStart: began(s.work), outside: s.outside || null, outsideStart: began(s.outside), notice: '', refused: null, usageOut: false }); fetchNew(); refreshContext(); });
    // Capcom's own work takes over from a turn another app was running, and the old line must not flash back when its turn ends.
    on('state', d => { patchStatus({ state: d.state }); store.set(d.state === 'idle' ? { work: null, turnStart: 0 } : { outside: null, outsideStart: 0 }); });
    on('delta', d => { const fresh = ended; ended = false; store.set(s => ({ live: (fresh ? '' : s.live) + d.text })); });
    on('think', d => store.set(s => ({ think: thought(s.think, d) })));
    // A turn that begins here reloads the list, so its row's time starts with this line. The state cannot tell, as send() sets it first.
    on('work', d => { const begun = d && d.startedAt !== state().work?.startedAt; store.set(s => ({ work: d, turnStart: s.work ? Math.min(s.turnStart, began(d)) : began(d) })); if (begun) refreshIndex(); });
    // Another app's turn beginning or ending reloads the list, so the row's time keeps up with this line.
    on('subagents', d => store.set(s => ({ agents: heardAgents(s.agents, d?.agents) })));
    on('outside', d => { const turned = (d?.startedAt ?? null) !== (state().outside?.startedAt ?? null); store.set(s => ({ outside: d, outsideStart: !d ? 0 : s.outside?.startedAt === d.startedAt ? Math.min(s.outsideStart, began(d)) : began(d) })); if (turned) refreshIndex(); });
    on('changed', () => { fetchNew(); refreshContext(); });
    // A card sent again, as a linked computer's is when it changes, keeps its place.
    on('approval', p => store.set(({ status }) => {
      const pending = status?.pending || [];
      const same = x => x.requestId === p.requestId;
      return { status: { ...status, pending: pending.some(same) ? pending.map(x => (same(x) ? p : x)) : [...pending, p] } };
    }));
    on('approval-resolved', d => store.set(s => ({ status: { ...s.status, pending: (s.status?.pending || []).filter(x => x.requestId !== d.requestId) } })));
    on('hold', h => store.set(s => ({ status: { ...s.status, holds: [...(s.status?.holds || []).filter(x => x.id !== h.id), h] } })));
    on('hold-ended', d => store.set(s => ({
      status: { ...s.status, holds: (s.status?.holds || []).filter(x => x.id !== d.id) },
      ...(d.state === 'dropped' && keepEnded([...s.holdsEnded.filter(x => x.id !== d.id), d].slice(-ENDED_KEPT))),
    })));
    // The process starts, or its background jobs change. The status event would reset the live text, so this is its own.
    on('process', d => patchStatus({ running: d.running, account: d.account, jobs: d.jobs }));
    on('mode', d => patchStatus({ mode: d.mode }));
    // A held message is drawn from this list, so the echo of the send that made it goes.
    on('held', d => store.set(s => {
      const added = d.added?.items.findLast(i => i.kind === 'user');
      const echo = added ? s.sending.findIndex(m => sameMessage({ ...added, images: Array(d.added.images) }, m)) : -1;
      return { status: { ...s.status, held: d.held }, ...(echo >= 0 && { sending: s.sending.filter((_, n) => n !== echo) }) };
    }));
    on('model', d => { patchStatus({ model: d.model, shownModel: d.model }); refreshContext(); });
    on('fast', d => patchStatus({ fast: d.fast }));
    on('remote', d => patchStatus({ remote: d }));
    on('effort', d => patchStatus({ effort: d.effort }));
    on('turn-end', d => { ended = true; if (d.error) { notice(d.message || 'The last turn ended with an error.'); if (d.usageOut) { store.set({ usageOut: true }); loadAccounts(true); } } fetchNew(); refreshIndex(); refreshContext(); });
    on('terminal', d => { if (state().terminal) term.apply(d); });
    on('error', d => notice(d.message));
    on('exit', () => { patchStatus({ running: false, state: 'idle', pending: [], holds: [], jobs: 0 }); store.set({ work: null, turnStart: 0 }); refreshContext(); });
    es.onerror = () => { if (!closed) notice(es.readyState === EventSource.CLOSED ? 'Lost contact with the Mac.' : ''); };
  }

  // ---- reading the transcript --------------------------------------------------------------------------

  // One fetch at a time: an event that arrives meanwhile asks for another once this one is done.
  async function fetchNew() {
    if (!state().loaded) return;
    if (fetching) { again = true; return; }
    fetching = true;
    try {
      const r = await api(`api/sessions/${enc(id)}/messages?after=${state().end}`);
      if (closed) return;
      // Chips are loaded first so a new chip never shows as open for a moment when it is already settled.
      const chips = r.items.some(i => /__(spawn|dismiss)_task$/.test(i.name || '')) ? await loadChips() : null;
      const forms = waitingOnForm([...state().items, ...r.items], state().forms) ? await loadForms() : null;
      if (closed) return;
      const over = ended;
      const clearLive = over || r.items.some(i => i.kind === 'assistant');
      ended = false;
      const names = r.session?.connectors;
      store.set(s => {
        const thread = absorb(r.reset ? { items: [], orphans: new Map() } : s, r.items);
        const saved = s.think?.done && r.items.some(i => i.kind === 'thinking' && i.msgId === s.think.id);
        return {
          ...thread, ...chips, ...(forms && { forms }), end: r.end,
          ...(r.reset && { start: r.start, hasEarlier: r.hasEarlier }),
          ...(s.session && names && !sameNames(names, s.session.connectors) && { session: { ...s.session, connectors: names } }),
          sending: s.sending.filter(m => !r.items.some(i => sameMessage(i, m))),
          ...(clearLive && { live: '' }),
          ...((over || saved) && { think: null }),
        };
      });
    } catch (e) {
      notice(e.message);
    } finally {
      fetching = false;
      if (again) { again = false; fetchNew(); }
    }
  }

  // ---- the context window ------------------------------------------------------------------------------

  // How full the window is. The server asks Claude when Capcom runs the chat and reads the transcript when it does not. A failed ask
  // leaves the last figure on show, and a draft has no window yet.
  function loadContext(detail = 'summary') {
    if (draft) return Promise.resolve(null);
    asking[detail] ??= (async () => {
      try {
        // A reply asked for before the one on show is out of date, so it is dropped. A full count dropped so is asked for once more,
        // inside this promise, so that whoever waits on it gets the parts.
        for (let retry = detail === 'full'; ; retry = false) {
          const n = ++sent;
          const reply = await api(`api/sessions/${enc(id)}/context`, { detail });
          if (closed) return null;
          if (n > shown) {
            shown = n;
            const context = mergeContext(state().context, reply, detail);
            if (context !== state().context) store.set({ context });
            return context;
          }
          if (!retry) return state().context;
        }
      } catch {
        return null;
      } finally {
        asking[detail] = null;
      }
    })();
    return asking[detail];
  }

  // The plan's usage rows, which belong to the account and not to this chat, and the account's name when the server lists more than one. A failed ask or a draft gives null.
  async function loadPlan() {
    if (draft) return null;
    try {
      const reply = await api(`api/sessions/${enc(id)}/plan`, {});
      return Array.isArray(reply?.limits) && reply.limits.length ? { rows: reply.limits, account: typeof reply.account === 'string' ? reply.account : '' } : null;
    } catch {
      return null;
    }
  }

  // The chat's MCP servers, as { running, servers }, or null for a draft or a failed ask.
  async function loadMcp() {
    if (draft) return null;
    try {
      const reply = await api(`api/sessions/${enc(id)}/mcp`, {});
      return typeof reply?.running === 'boolean' ? reply : null;
    } catch {
      return null;
    }
  }

  // Resolves with the fresh list. A refusal throws with the server's words, and its `data` holds the fresh list when the server could still read it.
  async function reloadMcp(name) {
    return api(`api/sessions/${enc(id)}/mcp-reload`, { name });
  }

  // A count that comes sooner than CONTEXT_EVERY after the last one waits for it, and the many that arrive while it waits are one.
  function refreshContext() {
    // The server answers no context for a session on a linked computer.
    if (draft || closed || state().session?.remote) return;
    const wait = Math.min(CONTEXT_EVERY, contextAt + CONTEXT_EVERY - Date.now());
    if (wait > 0) {
      contextTimer ||= setTimeout(() => { contextTimer = 0; refreshContext(); }, wait);
      return;
    }
    contextAt = Date.now();
    loadContext();
  }

  async function loadEarlier() {
    store.set({ loadingEarlier: true });
    try {
      const r = await api(`api/sessions/${enc(id)}/messages?before=${state().start}`);
      if (closed) return;
      store.set(s => ({ ...prepend(s, r.items), start: r.start, hasEarlier: r.hasEarlier, earlierSeq: s.earlierSeq + 1 }));
    } catch (e) {
      notice(e.message);
    } finally {
      if (!closed) store.set({ loadingEarlier: false });
    }
  }

  // The viewer's pictures from before the loaded messages. The answer is kept for this `start`, so the viewer opens at once the
  // next time, and dropped when it fails so the next open asks again.
  function earlierImages() {
    const { start } = state();
    if (earlier?.start !== start) {
      const asked = api(`api/sessions/${enc(id)}/images?before=${start}`).then(r => r.items, err => {
        if (earlier?.asked === asked) earlier = null;
        throw err;
      });
      earlier = { start, asked };
    }
    return earlier.asked;
  }

  // ---- talking to Claude -------------------------------------------------------------------------------

  // Sent while Claude works, a message redirects it without stopping: Claude reads it before its next step.
  // `stay` leaves the chat scrolled where it is, for a message sent from a widget the owner is still using. `form` is { id, skipped }
  // for the answers to a form, which the server settles with the send.
  async function send(text, images, mode, files = [], { stay = false, form } = {}) {
    const message = { text, images, files };
    store.set(s => ({ sending: [...s.sending, message], notice: '', refused: null, usageOut: false, jump: stay ? s.jump : s.jump + 1 }));
    try {
      const { unarchived, form: settled, queued, ...status } = await api(`api/sessions/${enc(id)}/send`, { text, mode, ...(images.length && { images: payload(images) }), ...(files.length && { files: files.map(f => f.id) }), ...(form && { form }) });
      if (settled && !closed) keepForm(settled);
      // Each change of fast mode and of Remote Control reaches the page over SSE, and a reply can be older than the last one.
      // A held message is drawn from the status, so its echo goes.
      if (!closed) store.set(s => ({ status: { ...status, ...(s.status && { fast: s.status.fast, remote: s.status.remote }) }, ...(queued && { sending: s.sending.filter(m => m !== message) }) }));
      if (unarchived) refreshIndex();
      return true;
    } catch (err) {
      // A 409 for a blocked pin shows the notice with its buttons, and the text stays in the box because this returns false.
      const blocked = err.status === 409 ? err.data?.blocked : null;
      // A 409 for a form settled somewhere else carries its record, so the card shows how it was settled.
      if (err.status === 409 && err.data?.form && !closed) keepForm(err.data.form);
      if (!closed) store.set(s => ({ sending: s.sending.filter(m => m !== message), ...(blocked ? { refused: blocked } : { notice: `Not sent: ${err.message}` }) }));
      if (blocked && !closed) refreshIndex();
      return false;
    }
  }

  // A widget's button sends its text as the owner's message, in the mode the prompt box would use for a plain message.
  const prompt = text => send(text, [], state().status?.mode, [], { stay: true });

  // The answers to a form, or the note that it was skipped, sent the same way. Resolves false when the send failed, so the form keeps its answers.
  const form = (formId, text, skipped) => send(text, [], state().status?.mode, [], { stay: true, form: { id: formId, skipped } });

  async function stop() {
    try { await api(`api/sessions/${enc(id)}/stop`, {}); } catch (e) { notice(e.message); }
  }

  // Resolves true once the server has the answer, so a card can leave its buttons off and wait for the event that clears it.
  async function decide(requestId, decision, answers) {
    const card = state().status?.pending?.find(p => p.requestId === requestId);
    try {
      const reply = await api(`api/sessions/${enc(id)}/approve`, { requestId, decision, ...(decision === 'answer' && { answers }) });
      // A linked computer's card is locked by `answering`, whose event a dropped stream loses, so the reply sets it too. An event since then is newer.
      const answering = card?.remote && reply.pending?.find(p => p.requestId === requestId);
      if (answering) store.set(s => ({ status: { ...s.status, pending: s.status.pending.map(p => (p === card ? answering : p)) } }));
      return true;
    } catch (err) {
      notice(err.message);
      return false;
    }
  }

  // Allows or denies a held message. Resolves with nothing once the server has the answer, so the card can wait for the event that clears it, or with why it failed.
  async function decideHold(hold, decision, holdId) {
    try {
      await api(`api/sessions/${enc(id)}/hold`, { hold, holdId, decision });
      return '';
    } catch (err) {
      // A hold that has ended takes its card with it, so the chat says why.
      // A changed one keeps its card, which says so itself.
      if (err.status === 410 && !err.data?.changed) notice(err.message);
      return err.message;
    }
  }

  const dismissHold = ids => store.set(s => keepEnded(s.holdsEnded.filter(d => !ids.includes(d.id))));

  // A 409 carries the chip as it is now, for the card to show: settled somewhere else, or starting somewhere the card did not say. Resolves true when the card has moved on,
  // false when the press failed, and the server's words when it refused the account the card posted, which the card shows itself.
  const chip = (action, tool, folder, account, computer) => postChip(action, { ...tool.input, sessionId: id, toolUseId: tool.id }, folder, account, {
    keep: c => store.set(s => ({ chips: new Map(s.chips).set(tool.id, c) })),
    refresh: refreshIndex,
    notice,
    offline,
    computer,
    redraw: reloadChips,
  });

  // Pins `at` ({ kind, id }) to an account or clears it. The notice for a pin that blocked this chat goes, and a refusal throws for the caller to show.
  async function repin(at, account, overflow) {
    await api('api/layout/account', { ...at, account, ...(overflow !== undefined && { overflow }) });
    store.set({ refused: null });
    patchStatus({ blocked: null });
    await refreshIndex();
  }

  // ---- the settings under the prompt box ---------------------------------------------------------------

  function setDraft(patch) {
    for (const k of Object.keys(patch)) touched.add(k === 'shownModel' ? 'model' : k);
    patchStatus(patch);
  }

  // Claude can refuse a switch, so a failed one puts the picker back where it was.
  async function setMode(mode) {
    if (draft) return setDraft({ mode });
    const before = state().status?.mode;
    patchStatus({ mode });
    try {
      await api(`api/sessions/${enc(id)}/mode`, { mode });
    } catch (err) {
      if (closed) return;
      patchStatus({ mode: before });
      notice(err.message);
    }
  }

  // The change shows at once and applies from Claude's next request, even mid-turn. When Claude refuses it, the page shows the status
  // Capcom answers with, which holds a later pick that went through, and puts the old value back only when there is none.
  // `kind` is 'model', 'effort', 'fast' or 'remote', and the last two have a value of true or false.
  async function pick(kind, value, pinned) {
    if (kind === 'account' && !draft) {
      try { await repin({ kind: 'session', id }, value); } catch (err) { notice(err.message); }
      return;
    }
    if (kind === 'overflow' && !draft) {
      try { await repin({ kind: 'session', id }, pinned, value); } catch (err) { notice(err.message); }
      return;
    }
    const patch = kind === 'model' ? { model: value, shownModel: value }
      : kind === 'remote' ? { remote: { on: value, state: value ? 'connecting' : 'off', error: '' } }
        : { [kind]: value };
    if (draft) return setDraft(patch);
    const before = state().status || {};
    patchStatus(patch);
    try {
      const status = await api(`api/sessions/${enc(id)}/${kind}`, { [kind]: value });
      // The connection can move on while the reply travels, so the page keeps what it last heard.
      if (!closed) store.set(s => ({ status: kind === 'remote' ? { ...status, remote: s.status.remote } : status }));
      if (kind === 'model') refreshContext();
    } catch (err) {
      if (closed) return;
      if (err.data?.status) store.set({ status: err.data.status });
      else patchStatus(Object.fromEntries(Object.keys(patch).map(k => [k, before[k]])));
      notice(err.message);
    }
  }

  // ---- starting a session ------------------------------------------------------------------------------

  // A new session starts the way Desktop would start one in its folder: its mode there, and its effort.
  const applyDefaults = d => patchStatus({ ...(!touched.has('mode') && { mode: d.mode }), ...(!touched.has('model') && { model: d.model, shownModel: d.shownModel }), ...(!touched.has('effort') && { effort: d.effort }) });

  async function loadDefaults(cwd) {
    try {
      const d = await api(`api/defaults?cwd=${enc(cwd)}`);
      if (!closed && state().folder === cwd) applyDefaults(d);
    } catch {}
  }

  // The folder changes when a parent's row loads. Defaults of the old folder go, and a slow answer for it is dropped.
  function setFolder(cwd) {
    if (cwd === state().folder) return;
    store.set({ folder: cwd });
    applyDefaults({ mode: null, model: null, shownModel: null, effort: null });
    loadDefaults(cwd);
  }

  // The first message goes to the new session; the page follows once the list knows about it.
  // `on` is the computer the draft said it starts on, null for this Mac. `mac` is what the offline question named, for a session whose project is linked to a
  // computer and that starts on this Mac instead.
  async function startNew(text, images, onCreated, files = [], on, mac = null) {
    if (state().starting) return;
    const s = state().status;
    const { group, parent, folder } = state();
    store.set({ starting: true, notice: '' });
    let goHere = null;
    // The server places the session in its group when it starts it, so the group's pin applies to its first turn. Pinned is a section and is pinned after.
    const joins = group && !pinsOnStart(group) && pins();
    // A linked computer takes none of the picks, and a start brought back to this Mac takes this Mac's defaults, so neither posts any.
    const picks = mac || on ? {} : {
      ...(s.mode && { mode: s.mode }), ...(touched.has('account') && s.account && { account: s.account }),
      ...(touched.has('model') && { model: s.shownModel }), ...(touched.has('effort') && { effort: s.effort }), ...(touched.has('fast') && { fast: s.fast }),
    };
    try {
      const { id: created, notNested } = await api('api/new', {
        cwd: mac?.folder ?? folder, ...(parent && { parent }), text, confirmComputer: on, ...picks, ...(joins && { group }), ...(mac && { here: true, confirmCwd: mac.folder, ...mac.account }),
        ...(images.length && { images: payload(images) }), ...(files.length && { files: files.map(f => f.id) }),
      });
      onCreated();
      let notPlaced = null;
      // Placed before this function reads the list; a refresh elsewhere can still draw it ungrouped for a moment. A failure still opens it.
      const pinning = pinsOnStart(group);
      if (group && !joins) {
        try { await (pinning ? api('api/layout/pin', { id: created, pinned: true }) : api('api/layout/move', { id: created, group })); } catch (err) { notPlaced = err; }
      }
      startedHere = { id: created, text, images, files };
      await refreshIndex();
      location.hash = `#/s/${enc(created)}`;
      if (notNested) toast('Started the session, but could not nest it under its parent.', { problem: true });
      if (notPlaced) toast(`Started the session, but could not ${pinning ? 'pin it' : 'put it in the group'}: ${notPlaced.message}`, { problem: true });
    } catch (err) {
      if (err.data?.offline) goHere = await offline(err.data.offline, !!mac);
      else {
        // A project's link changed under the draft, so the list is read again for it to say where it starts now.
        if (err.data?.moved) await refreshIndex();
        notice(err.message);
      }
    } finally {
      if (!closed) store.set({ starting: false });
    }
    // The box still holds the words, because nothing was started.
    if (goHere) return startNew(text, images, onCreated, files, on, goHere);
  }

  // Where the page loads an image from, given the ref the transcript put on it.
  const imageUrl = ref => `api/sessions/${enc(id)}/images/${enc(ref)}`;
  const fileUrl = path => `api/sessions/${enc(id)}/file?path=${enc(path)}`;

  return {
    id, draft: draft ? { touched } : null, store, term, open, close, fetchNew, loadEarlier, earlierImages, loadContext, loadPlan, loadMcp, reloadMcp, retry, reloadChips,
    send, prompt, form, stop, decide, decideHold, dismissHold, chip, setMode, pick, repin, setFolder, startNew, notice, imageUrl, fileUrl,
  };
}
