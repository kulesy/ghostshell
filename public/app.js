import { api } from './ui/api.js';
import { AskHost } from './ui/ask.js';
import { loadAccounts } from './ui/account-list.js';
import { supportsAccounts, supportsPins, supportsSendReach } from './ui/account-rules.js';
import { AccountsPane, AutoBanner, ChromeBanner, OutBanner } from './ui/accounts.js';
import { supportsBanners } from './ui/banner-rules.js';
import { LoginBanner, UpdateBanner, useBanners } from './ui/banners.js';
import { ChatPane } from './ui/chat.js';
import { renamerFor } from './ui/chat-rename.js';
import { groupById, groupOfSession, parseNewRoute } from './ui/group-rules.js';
import { GroupPane } from './ui/group.js';
import { checkUploads, keepDrafts, NEW } from './ui/draft.js';
import { useModifier } from './ui/hooks.js';
import { Fragment, html, render, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from './ui/html.js';
import { guessMany } from './ui/many-rules.js';
import { PasskeyOffer, PasskeysPane, usePasskeyOffer } from './ui/passkeys.js';
import { SettingsPane } from './ui/settings.js';
import { useProjects } from './ui/projects.js';
import { ReloadBar, useReload } from './ui/reload.js';
import { useRenewal } from './ui/renew.js';
import { routineRoute } from './ui/routine-rules.js';
import { RoutinesPane } from './ui/routines.js';
import { ChipsPane } from './ui/chips.js';
import { chipCount, CHIPS_HASH, supportsChips } from './ui/chips-rules.js';
import { ScheduledPane } from './ui/scheduled.js';
import { scheduledRoute, supportsScheduled } from './ui/scheduled-rules.js';
import { newHere, newHome, SessionList } from './ui/sessions-list.js';
import { Shell } from './ui/shell.js';
import { keyHint, shortcut } from './ui/shortcuts.js';
import { Spotlight } from './ui/spotlight.js';
import { sessionActions, sessionIndex } from './ui/subs.js';
import { ToastHost } from './ui/toast.js';
import { installTooltips } from './ui/tooltip.js';
import { busyOf, withoutFamily } from './ui/sub-rules.js';
import { findRow, listedIds, nestRow, placeRow, sortByTitle, stampTurns, unnestRow } from './ui/tree.js';
import { ViewerHost } from './ui/viewer.js';

// #/ is the list, #/s/<id> a session, #/g/<id> a group's own session, #/new an empty chat for a session not started yet (#/new/<id> with a group chosen to start it in, #/new-under/<id> nested under a parent session, #/new-beside/<id> in the folder of a session),
// #/passkeys the passkeys, #/accounts the Claude accounts, #/settings the settings and #/routines the routines, with #/routines/new to add one and #/routines/<id> to edit one. #/scheduled is the same for scheduled sessions. #/chips lists the chips waiting.
function parseRoute(hash) {
  try {
    if (hash.startsWith('#/s/')) return { name: 'session', id: decodeURIComponent(hash.slice(4)) };
    if (hash.startsWith('#/g/')) return { name: 'group', id: decodeURIComponent(hash.slice(4)) };
  } catch {}
  const fresh = parseNewRoute(hash);
  if (fresh) return { name: 'new', group: fresh.group, parent: fresh.parent ?? null, beside: fresh.beside ?? null };
  const routines = routineRoute(hash);
  if (routines) return { name: 'routines', ...routines };
  const scheduled = scheduledRoute(hash);
  if (scheduled) return { name: 'scheduled', ...scheduled };
  if (hash === CHIPS_HASH) return { name: 'chips' };
  return { name: hash === '#/passkeys' ? 'passkeys' : hash === '#/accounts' ? 'accounts' : hash === '#/settings' ? 'settings' : 'list' };
}

function App() {
  const [hash, setHash] = useState(location.hash);
  const [ix, setIx] = useState(null);
  const [error, setError] = useState('');
  const [routines, setRoutines] = useState(null);
  const [routinesError, setRoutinesError] = useState('');
  const [scheduled, setScheduled] = useState(null);
  const [scheduledError, setScheduledError] = useState('');
  const [chips, setChips] = useState(null);
  const [chipsError, setChipsError] = useState('');
  const [ready, setReady] = useState(false);
  const [finding, setFinding] = useState(false);
  const now = useRef({});
  now.current = { ix, chips: hash === CHIPS_HASH };
  useLayoutEffect(() => { sessionIndex.set({ ix }); }, [ix]);
  const latest = useRef(0);
  const shown = useRef(0);
  const routinesShown = useRef({ asked: 0, drawn: 0 });
  const scheduledShown = useRef({ asked: 0, drawn: 0 });
  const chipsShown = useRef({ asked: 0, drawn: 0 });
  const writing = useRef(0);
  const taking = useRef(new Set());
  const [offering, stopOffering] = usePasskeyOffer();
  const banners = useBanners(supportsBanners(ix));
  const mod = useModifier();
  // The banners poll carries the accounts' state, so a sign in, a sign out or a switch reaches the picks without a chat being reopened.
  useEffect(() => { if (supportsPins(ix) && banners.banners) loadAccounts(); }, [banners.banners]);
  const flipKey = useRef(null);
  useRenewal();

  // A list is drawn only if it is newer than the one on screen, so a slow answer cannot put an older list back, and once a load
  // finishes the screen shows its list or a newer one.
  const loadIndex = useCallback(async () => {
    const mine = ++latest.current;
    const hiding = [...taking.current];
    try {
      const loaded = await api('api/sessions');
      const arrived = Date.now();
      // A list asked for in the middle of an archive batch still has the rows the batch has not reached, which would flicker back.
      const next = hiding.reduce((list, id) => withoutFamily(list, id), sortByTitle(loaded));
      if (mine > shown.current) { shown.current = mine; setIx(stampTurns(next, now.current.ix, arrived)); setError(''); }
    } catch (e) {
      if (!now.current.ix) setError(e.message);
    }
  }, []);

  // The routines come from their own request, and an answer older than the one on screen is dropped, as the list's is.
  const loadRoutines = useCallback(async () => {
    const mine = ++routinesShown.current.asked;
    try {
      const loaded = await api('api/routines');
      if (mine > routinesShown.current.drawn) { routinesShown.current.drawn = mine; setRoutines(loaded); setRoutinesError(''); }
    } catch (e) {
      setRoutinesError(e.message);
    }
  }, []);

  // After a change to a routine, both show it: the routines and the sessions its runs start.
  const refreshRoutines = useCallback(() => Promise.all([loadRoutines(), loadIndex()]), []);

  // The scheduled sessions load the same way, and only from a server that has them.
  const loadScheduled = useCallback(async () => {
    if (!supportsScheduled(now.current.ix)) return;
    const mine = ++scheduledShown.current.asked;
    try {
      const loaded = await api('api/scheduled');
      if (mine > scheduledShown.current.drawn) { scheduledShown.current.drawn = mine; setScheduled(loaded); setScheduledError(''); }
    } catch (e) {
      setScheduledError(e.message);
    }
  }, []);

  // After a change to a scheduled session, both show it: the entries and the session it started.
  const refreshScheduled = useCallback(() => Promise.all([loadScheduled(), loadIndex()]), []);

  // The chips of every session load the same way, and only from a server that has them.
  const loadChips = useCallback(async () => {
    if (!supportsChips(now.current.ix)) return;
    const mine = ++chipsShown.current.asked;
    try {
      const loaded = await api('api/chips');
      if (mine > chipsShown.current.drawn) { chipsShown.current.drawn = mine; setChips(loaded.chips); setChipsError(''); }
    } catch (e) {
      setChipsError(e.message);
    }
  }, []);

  // After a Start or a Dismiss, both show it: the chips and the count in the sidebar.
  const refreshChips = useCallback(() => Promise.all([loadChips(), loadIndex()]), []);

  // A session's route waits for a list, so the session opens with its name already known, unless the first load fails.
  useEffect(() => { loadIndex().then(() => setReady(true)); loadRoutines(); }, []);
  const hasScheduled = supportsScheduled(ix);
  useEffect(() => { if (hasScheduled) loadScheduled(); }, [hasScheduled]);
  // The page's list follows the count the poll carries, so a chip made, started or dismissed elsewhere shows without a reload.
  const hasChips = supportsChips(ix);
  const waiting = chipCount(ix);
  const chipsOpen = hash === CHIPS_HASH;
  useEffect(() => { if (hasChips && chipsOpen) loadChips(); }, [hasChips, chipsOpen, waiting]);
  useEffect(() => { checkUploads(); }, []);

  // A drop shows at once and the server's list then replaces the guess. If the server refuses, the row goes back and the reason is returned.
  // The old list goes back only while none has been drawn since, or it would undo that one. The reload puts the row back then.
  // A row's menu can outlive the row when a reload takes it away, so a session that is no longer listed is refused here. It resolves
  // once the server's list is drawn, so the focus can go back to the row where that list puts it.
  const place = useCallback(async (id, section) => {
    const before = now.current.ix;
    const pin = section === 'pinned';
    if (!findRow(before, id)) return `${pin ? 'Not pinned' : 'Not moved'}: that session is no longer in the list.`;
    const guess = placeRow(before, id, section);
    if (guess === before) return '';
    const group = before.groups.some(g => g.id === section) ? section : null;
    const mark = ++latest.current;
    setIx(guess);
    shown.current = mark;
    writing.current++;
    try {
      await api(pin ? 'api/layout/pin' : 'api/layout/move', pin ? { id, pinned: true } : { id, group });
      return '';
    } catch (e) {
      if (shown.current === mark) setIx(before);
      return `${pin ? 'Not pinned' : 'Not moved'}: ${e.message}`;
    } finally {
      writing.current--;
      await loadIndex();
    }
  }, []);

  // Nesting shows at once as a drop does, and the server's list then replaces the guess. A `parent` of null takes the row out of its
  // parent. It resolves with the reason when the server refuses, or an empty string, and a nesting that changes nothing sends nothing.
  const nest = useCallback(async (id, parent) => {
    const before = now.current.ix;
    const refused = parent ? 'Not nested' : 'Not moved out';
    if (!findRow(before, id) || (parent && !findRow(before, parent))) return `${refused}: that session is no longer in the list.`;
    const guess = parent ? nestRow(before, id, parent) : unnestRow(before, id);
    if (guess === before) return '';
    const mark = ++latest.current;
    setIx(guess);
    shown.current = mark;
    writing.current++;
    try {
      await api('api/layout/nest', { id, parent });
      return '';
    } catch (e) {
      if (shown.current === mark) setIx(before);
      return `${refused}: ${e.message}`;
    } finally {
      writing.current--;
      await loadIndex();
    }
  }, []);

  // Several sessions placed or nested at once, in one write, as place and nest do for one. `to` is what the server takes: { group }, { pinned: true },
  // { parent } or { parent: null }. It resolves with { problem, undo, count }: the reason when the server refuses, the token that takes the change
  // back, and how many sessions it changed. A change that moves nothing sends nothing.
  const placeMany = useCallback(async (ids, to) => {
    const before = now.current.ix;
    const refused = to.parent ? 'Not nested' : to.parent === null ? 'Not moved out' : to.pinned ? 'Not pinned' : 'Not moved';
    if (!ids.every(id => findRow(before, id)) || (to.parent && !findRow(before, to.parent))) return { problem: `${refused}: a session is no longer in the list.`, count: 0 };
    const guess = guessMany(before, ids, to);
    if (guess === before) return { problem: '', count: 0 };
    const mark = ++latest.current;
    setIx(guess);
    shown.current = mark;
    writing.current++;
    try {
      const { undo, count } = await api('api/layout/many', { ids, to });
      return { problem: '', undo, count };
    } catch (e) {
      if (shown.current === mark) setIx(before);
      return { problem: `${refused}: ${e.message}`, count: 0 };
    } finally {
      writing.current--;
      await loadIndex();
    }
  }, []);

  // Archiving takes the row out at once and puts it back if the server refuses, while no other list has been drawn since. Unarchiving
  // waits for the server's list, because the server says where the session lands. It resolves with { problem, stopped, running, subs }:
  // the reason when the server refuses, whether it stopped a chat that was running, `running` as { self, subs } when it refused because a chat
  // in the family was running and `stop` was false, which leaves it archived by no one, and how many sub sessions went or came back with it. The server's
  // list is drawn before it resolves.
  const archive = useCallback(async (id, archived, { stop = true } = {}) => {
    const before = now.current.ix;
    const mark = archived ? ++latest.current : 0;
    if (archived) {
      setIx(withoutFamily(before, id));
      shown.current = mark;
    }
    writing.current++;
    try {
      const reply = await api('api/layout/archive', stop ? { id, archived } : { id, archived, stop: false });
      return { problem: '', stopped: !!reply.stopped, running: false, subs: reply.subs ?? 0 };
    } catch (e) {
      if (archived && shown.current === mark) setIx(before);
      return { problem: `${archived ? 'Not archived' : 'Not unarchived'}: ${e.message}`, stopped: false, running: busyOf(e), subs: 0 };
    } finally {
      writing.current--;
      await loadIndex();
    }
  }, []);
  useLayoutEffect(() => { sessionActions.set({ archive, refresh: loadIndex }); }, [archive]);

  // Archives or unarchives several sessions one after another, one request each, and loads the list once at the end. Archiving takes
  // every row out at once, and the rows the server refused come back at once. It resolves with { done, stopped, subs, failed }: the ids the
  // server took, how many running chats it stopped, how many sub sessions went with them, and { id, message, running } for each it refused.
  const archiveAll = useCallback(async (ids, archived, { stop = true } = {}) => {
    const before = now.current.ix;
    const without = gone => gone.reduce((list, id) => withoutFamily(list, id), before);
    const mark = archived ? ++latest.current : 0;
    if (archived) {
      setIx(without(ids));
      shown.current = mark;
    }
    writing.current++;
    if (archived) ids.forEach(id => taking.current.add(id));
    const done = [];
    const failed = [];
    let stopped = 0;
    let subs = 0;
    try {
      for (const id of ids) {
        try {
          const reply = await api('api/layout/archive', stop ? { id, archived } : { id, archived, stop: false });
          done.push(id);
          stopped += reply.stoppedCount ?? (reply.stopped ? 1 : 0);
          subs += reply.subs ?? 0;
        } catch (e) {
          taking.current.delete(id);
          failed.push({ id, message: e.message, running: busyOf(e) });
        }
      }
      if (archived && failed.length && shown.current === mark) setIx(without(done));
      return { done, stopped, subs, failed };
    } finally {
      writing.current--;
      ids.forEach(id => taking.current.delete(id));
      await loadIndex();
    }
  }, []);

  // A change to a project or group. It resolves with { problem, made, status }: the reason and the HTTP status when the server refuses, or an
  // empty string and the project or group the server made, changed or removed. Either way the list is loaded again before it resolves.
  const edit = useCallback(async (path, body) => {
    writing.current++;
    try {
      return { problem: '', made: await api(path, body) };
    } catch (e) {
      return { problem: e.message, made: null, status: e.status };
    } finally {
      writing.current--;
      await loadIndex();
    }
  }, []);

  useEffect(() => {
    const refresh = () => { if (!document.hidden && !writing.current) { loadIndex(); loadRoutines(); loadScheduled(); if (now.current.chips) loadChips(); } };
    const timer = setInterval(refresh, 15_000);
    const onHash = () => setHash(location.hash);
    document.addEventListener('visibilitychange', refresh);
    window.addEventListener('hashchange', onHash);
    // A hash set between the first draw and this effect fires no event this listener hears.
    onHash();
    return () => {
      clearInterval(timer);
      document.removeEventListener('visibilitychange', refresh);
      window.removeEventListener('hashchange', onHash);
    };
  }, []);

  // Ctrl+N starts a session, Ctrl+K finds one and Ctrl+B shows or hides the projects sidebar. Cmd+K and Cmd+B work too, and so does
  // Cmd+N in the installed app. The list takes Cmd+A, because it knows which row has the focus.
  useEffect(() => {
    const onKey = e => {
      const asked = shortcut(e);
      if (asked !== 'new' && asked !== 'new-home' && asked !== 'find' && asked !== 'projects') return;
      e.preventDefault();
      if (asked === 'new') { setFinding(false); newHere(); }
      else if (asked === 'new-home') { setFinding(false); newHome(); }
      else if (asked === 'projects') flipKey.current();
      else setFinding(open => !open);
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, []);

  const parsed = useMemo(() => parseRoute(hash), [hash]);
  // A group's session has a route of its own, so a link to it by its id opens the group, and the address is changed to match.
  const owner = parsed.name === 'session' ? groupOfSession(ix, parsed.id) : null;
  useEffect(() => { if (owner) location.replace(`#/g/${encodeURIComponent(owner.id)}`); }, [owner?.id]);
  const route = useMemo(() => (owner ? { name: 'group', id: owner.id } : parsed), [parsed, owner?.id]);
  // The Accounts pane can dismiss the Chrome banner, so the sidebar reads again when it is left.
  const onAccounts = route.name === 'accounts';
  useEffect(() => { if (!onAccounts) banners.load(); }, [onAccounts, banners.load]);
  // A new session needs no list, so it opens at once.
  const view = route.name !== 'list' && (route.name === 'new' || ready || ix) ? 'chat' : 'list';
  const id = route.name === 'session' ? route.id : null;
  const row = findRow(ix, id);
  const renamer = useMemo(() => renamerFor({ kind: 'session', id, edit }), [id, edit]);
  // A group's session is not a row, but the list and the projects still follow it as the chat on screen.
  const groupSession = route.name === 'group' ? groupById(ix, route.id)?.session?.id ?? null : null;
  const current = view === 'chat' ? id ?? groupSession : null;
  const reloadBar = useReload(ix, current ?? (view === 'chat' && route.name === 'new' ? NEW : null));
  // Drafts are pruned once a page load, against the first list the server sends. A later list can be a guess that hides a session for a
  // moment, such as an archive the server then refuses.
  const pruned = useRef(false);
  useLayoutEffect(() => {
    if (!ix || pruned.current) return;
    pruned.current = true;
    keepDrafts(listedIds(ix), current);
  }, [ix, current]);
  // A view picked where a chat has the screen puts the list there. The route is set in state at once, so the list is on screen when
  // the focus moves to it.
  const toList = () => {
    if (view === 'list') return;
    location.hash = '#/';
    setHash(location.hash);
  };
  const projects = useProjects(ix, current, hash, toList);
  useEffect(() => { if (view === 'list') document.title = 'GhostShell'; }, [view]);

  // A view picked in the search, or a group in one.
  const showView = (viewId, groupId) => {
    setFinding(false);
    projects.show(viewId, groupId);
  };

  // Ctrl+B or Cmd+B. The search closes with the focus on the button that opens the sidebar, once the search has let go of the focus.
  flipKey.current = () => {
    setFinding(false);
    if (finding && projects.wide) queueMicrotask(() => projects.opener.current?.focus());
    projects.flip();
  };

  return html`<${Fragment}>
  <div class="app" id="app" data-view=${view}>
    <${SessionList} ix=${ix} projects=${projects} error=${error} current=${current} place=${place} nest=${nest} placeMany=${placeMany} edit=${edit} archive=${archive} archiveAll=${archiveAll} onFind=${() => setFinding(true)} passkeys=${route.name === 'passkeys'} accountsOpen=${route.name === 'accounts'} settingsOpen=${route.name === 'settings'}
      routines=${routines} routinesOpen=${route.name === 'routines'} refreshRoutines=${refreshRoutines}
      scheduled=${scheduled} scheduledOpen=${route.name === 'scheduled'} refreshScheduled=${refreshScheduled} chipsOpen=${chipsOpen}
      banner=${html`<${LoginBanner} ...${banners} />${supportsAccounts(ix) ? html`<${OutBanner} ...${banners} /><${AutoBanner} ...${banners} />${route.name !== 'accounts' ? html`<${ChromeBanner} chrome=${banners.banners?.chrome} load=${banners.load} />` : null}` : null}<${UpdateBanner} ...${banners} />${offering ? html`<${PasskeyOffer} onDone=${stopOffering} />` : null}`} />
    <main class="chat" id="chat">
      ${reloadBar ? html`<${ReloadBar} />` : null}
      <section class="empty" id="empty" hidden=${view !== 'list'}>
        <div class="emblem" aria-hidden="true"><${Shell} class="emblem-shell" /><span class="emblem-shadow"></span></div>
        <p>Pick a session, press <kbd>${keyHint(mod, 'K')}</kbd> to find one, <kbd>${keyHint(mod, 'N')}</kbd> to start a new one, or <kbd>${keyHint(mod, 'N', true)}</kbd> to start one in Home.</p>
      </section>
      ${view === 'chat' && route.name === 'passkeys' ? html`<${PasskeysPane} />` : null}
      ${view === 'chat' && route.name === 'accounts' && supportsAccounts(ix) ? html`<${AccountsPane} />` : null}
      ${view === 'chat' && route.name === 'settings' && supportsSendReach(ix) ? html`<${SettingsPane} />` : null}
      ${view === 'chat' && route.name === 'routines' ? html`<${RoutinesPane} ix=${ix} route=${route} routines=${routines} error=${routinesError} reload=${loadRoutines} refresh=${refreshRoutines} />` : null}
      ${view === 'chat' && chipsOpen ? html`<${ChipsPane} ix=${ix} chips=${chips} error=${chipsError} reload=${loadChips} refresh=${refreshChips} />` : null}
      ${view === 'chat' && route.name === 'scheduled' ? html`<${ScheduledPane} ix=${ix} route=${route} scheduled=${scheduled} error=${scheduledError} reload=${loadScheduled} refresh=${refreshScheduled} />` : null}
      ${view === 'chat' && route.name === 'group' ? html`<${GroupPane} key=${route.id} id=${route.id} ix=${ix} refreshIndex=${loadIndex} edit=${edit} />` : null}
      ${view === 'chat' && route.name !== 'passkeys' && route.name !== 'accounts' && route.name !== 'settings' && route.name !== 'routines' && route.name !== 'scheduled' && route.name !== 'chips' && route.name !== 'group' ? html`<${ChatPane} key=${id ?? 'new'} id=${id} row=${row} title=${row?.title} refreshIndex=${loadIndex} group=${route.name === 'new' ? route.group : null} parent=${route.name === 'new' ? route.parent : null} beside=${route.name === 'new' ? route.beside : null} rename=${renamer} />` : null}
    </main>
  </div>
  <${Spotlight} open=${finding} ix=${ix} routines=${routines} scheduled=${scheduled} archive=${archive} onShow=${showView} onClose=${() => setFinding(false)} />
  <${ViewerHost} />
  <${AskHost} />
  <${ToastHost} />
<//>`;
}

installTooltips();
document.getElementById('boot').remove();
document.getElementById('unsupported').remove();
render(html`<${App} />`, document.getElementById('root'));
