// What the Accounts pane and the banners about accounts say, as rules that need no page, so node can test them. Times are the page's own clock.
import { endWords, SOON } from './banner-rules.js';
import { pinsOnStart } from './group-rules.js';
import { everyRow, findRow, rootOf } from './tree.js';

export const supportsAccounts = ix => !!ix?.features?.accounts;
export const supportsSendReach = ix => !!ix?.features?.sendReach;

export const signInLine = a => (a.signedOut ? 'Signed out' : a.endsAt ? `Signed in until ${endWords(a.endsAt)}` : 'Signed in');

// A signed out account, or one whose sign-in ends within five days, gets a Sign in button.
export const needsSignIn = (a, now = Date.now()) => a.signedOut || (a.endsAt !== null && a.endsAt - now <= SOON);

export const planAsOf = at => new Date(at).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });

export const sameAccountWords = (a, list) => {
  const other = list.accounts.find(x => x.id === a.sameAs);
  return other ? `This is the same Claude account as ${other.name}. The browser approved the sign-in page with the account it already had. Sign in again and approve it with a different account.` : '';
};

export const waitingWords = a => `Approve the sign-in page in the browser on the Mac, with the Claude account you want for ${a.name}.`;

// The sidebar banner for an active account that is out of usage and has another to go to, or null.
export function outBanner(accounts) {
  const out = accounts?.out;
  if (!out) return null;
  return {
    id: 'banner-out',
    tone: 'warning',
    title: `${out.name} is out of usage`,
    text: out.text,
    to: out.to,
    label: `Switch to ${out.to.name}`,
  };
}

// The notice that GhostShell switched by itself, or null.
export function autoBanner(accounts) {
  const auto = accounts?.auto;
  if (!auto?.from || !auto.to) return null;
  return {
    id: 'banner-auto',
    tone: null,
    title: `Switched to ${auto.to.name}`,
    text: `${auto.from.name} ran out of usage, so new messages now go to ${auto.to.name}.`,
  };
}

// The banner that Chrome's Claude extension is not on the account just switched to, or null while the check runs or when there is nothing to say.
// `on` is the account Chrome is on, when it is known.
export function chromeBanner(chrome) {
  if (!chrome?.state) return null;
  const { to, on, email, opened } = chrome;
  const elsewhere = chrome.state === 'elsewhere';
  const who = email || `the ${to.name} account`;
  return {
    id: 'banner-chrome',
    tone: elsewhere ? 'warning' : null,
    title: elsewhere ? `Chrome is still on ${on.name}` : `Check Chrome is on ${to.name}`,
    text: elsewhere
      ? `Chats on ${to.name} can't use Chrome until the Claude extension is on ${to.name} too.`
      : `Chrome may be closed, or on another account. Chats on ${to.name} reach Chrome only when the Claude extension is on ${to.name} too.`,
    steps: elsewhere ? ['Press Log out in the settings.', `Log in with ${who}, picking it on the sign-in page.`] : ['Open the settings. If Chrome was only closed, this banner clears.', `If it stays, press Log out, then log in with ${who}.`],
    warning: "Logging out deletes the extension's saved shortcuts and scheduled tasks.",
    label: 'Open in Chrome on the Mac',
    progress: opened ? `Opened on the Mac. This clears once Chrome is on ${to.name}.` : '',
  };
}

export const supportsPins = ix => !!ix?.features?.accountPins;

// Every pin and linked computer the list shows, as one string that changes when one does, so a chip card drawn from them is asked for again.
export const pinsKey = ix => (ix ? JSON.stringify([ix.groups.map(g => [g.id, g.account, g.overflow]), (ix.projects ?? []).map(p => [p.id, p.account, p.overflow, p.runsOn?.id]), everyRow(ix).filter(r => r.accountPin).map(r => [r.id, r.accountPin, r.accountOverflow])]) : '');

// A pick shows when the server pins and there is a choice to make, or when something is already pinned, so a single-account page is as it was.
export const offersPick = (ix, accounts, pinned) => supportsPins(ix) && (!!pinned || (accounts?.length ?? 0) > 1);

export const PICK_NOTE = 'Takes effect at the next start. A running turn keeps its account.';
export const CHROME_NOTE = 'Chrome works only on the account its extension is signed into.';

export const accountName = (accounts, id) => accounts?.find(a => a.id === id)?.name ?? '';

// The name of the account Chrome is on, when the survey proved it for `a` and that account is still listed, else an empty string.
const chromeOnName = (accounts, a) => (a.chromeOn ? accountName(accounts, a.chromeOn) : '');

// The line under the pick: definite when the survey found Chrome on another account, else the static limit.
export function chromeNote(accounts) {
  const name = (accounts ?? []).map(a => chromeOnName(accounts, a)).find(Boolean);
  return name ? `Chrome is on ${name}, so work on another account can't reach it.` : CHROME_NOTE;
}

// The Account menu's items for something pinned to `pin` (an id, or none). `follows` says whom "Active account" runs as. `pick(id)` takes an id or null.
// A signed out account cannot be picked, but stays marked when it is the pin, and a pin to an account no longer listed shows as removed.
// `pickOverflow(id)` takes an id or null. The overflow choices show under a pin that holds its own, with more than one account to choose from.
// `none` words the item that clears the pin, and `notes: false` leaves out the notes about a running chat, for a menu on something that has not started.
export function accountItems({ accounts, pin, overflow = null, follows, pick, pickOverflow, none = 'Active account', notes = true }) {
  const row = a => ({
    id: `account:${a.id}`,
    label: a.name,
    value: a.signedOut ? 'Signed out' : chromeOnName(accounts, a) ? 'No Chrome' : null,
    checked: a.id === pin,
    disabled: a.signedOut && a.id !== pin,
    run: a.id === pin ? undefined : () => pick(a.id),
  });
  const spare = a => ({ ...row(a), id: `overflow:${a.id}`, checked: a.id === overflow, disabled: a.signedOut && a.id !== overflow, run: a.id === overflow ? undefined : () => pickOverflow(a.id) });
  const others = (accounts ?? []).filter(a => a.id !== pin);
  const pinName = accountName(accounts, pin);
  const spill = pickOverflow && pin && pinName && (accounts?.length ?? 0) > 1
    ? [{ group: `If ${pinName} runs out`, items: [...others.map(spare), { id: 'overflow:', label: `Stay on ${pinName}`, checked: !overflow, run: overflow ? () => pickOverflow(null) : undefined }] }]
    : [];
  return [
    { id: 'account:', label: none, value: follows || null, checked: !pin, run: pin ? () => pick(null) : undefined },
    ...(accounts ?? []).map(row),
    ...(pin && !pinName ? [{ id: `account:${pin}`, label: 'Removed account', checked: true }] : []),
    ...spill,
    ...(notes ? [{ separator: true }, { note: PICK_NOTE }, { note: chromeNote(accounts) }] : []),
  ];
}

// The row of a chat in the index: a session wherever it sits, or a group's own chat, or null.
export const rowFor = (ix, id) => (id && ix ? findRow(ix, id) ?? (ix.groups ?? []).find(g => g.session?.id === id)?.session ?? null : null);

// The small label in a chat: the account it runs on, shown only when more than one is listed.
export const accountLabel = (accounts, id) => ((accounts?.length ?? 0) > 1 ? accountName(accounts, id) : '');

// The account a new session will run on, as /api/new works it out: its own pick, then the pinned account of the parent it nests under, then the pin of the group it
// joins, then that group's project, then the active account. `group` counts only when the page sends it, which is for a group of the list and not for Pinned.
export function draftAccount({ ix, accounts, group, parent, pick }) {
  if (pick) return { account: pick, from: 'session' };
  const up = parent ? rootOf(ix, parent) : null;
  if (up?.account && up.accountFrom !== 'active') return { account: up.account, from: 'parent' };
  const held = group && !pinsOnStart(group) && supportsPins(ix) ? (ix.groups ?? []).find(g => g.id === group) : null;
  if (held?.account) return { account: held.account, from: 'group' };
  const project = held && (ix.projects ?? []).find(p => p.id === held.project)?.account;
  if (project) return { account: project, from: 'project' };
  return { account: accounts?.find(a => a.active)?.id ?? null, from: 'active' };
}

// Whom "Active account" runs as for a session row: nobody in particular when the session holds its own pin.
const rowFollows = (accounts, row) => (row.accountPin ? '' : accountName(accounts, row.account));

// The account a chat's process runs on when that is not the one its row says, or null. The row's account is where the next process starts, and a process stays on
// its own until the chat is idle, so the two differ for a while. `status` is the chat's status, and a chat that is stopped has no process to differ.
export const runningApart = (row, status) => (status?.running && status.account && row?.account && status.account !== row.account ? status.account : null);

// The line a chat shows while it runs on the overflow of an account that is out of usage, or an empty string. It adds the Chrome limit when the survey proved
// Chrome is on another account than the one the chat runs on. Both lines of a pin state the row's account as the running one, so neither shows while the process is elsewhere.
export function spillLine(row, accounts, status) {
  if (runningApart(row, status)) return '';
  const from = accountName(accounts, row?.accountSpill);
  const to = accountName(accounts, row?.account);
  if (!from || !to) return '';
  const away = chromeOnName(accounts, accounts.find(a => a.id === row.account));
  return `${from} is out of usage, so this session runs on ${to} until ${from} resets.${away ? ` Chrome is on ${away}, so it can't reach Chrome.` : ''}`;
}

// Why a chat shows one account and runs on another, as one line, or an empty string when the two are the same. A blocked row or a wanted account that is out of usage
// moves nothing, so only where the chat is says anything. Otherwise it says when the move happens: at the end of the turn, once a card is answered, when a background
// job ends, or on the next message, which also stops the job when the account the job runs on is out and the other is not.
export function runningLine(row, status, accounts) {
  const on = runningApart(row, status);
  const was = accountName(accounts, on);
  const to = accountName(accounts, row?.account);
  if (!on || !was || !to) return '';
  const stay = `Still on ${was}`;
  if (row.blocked || accounts.find(a => a.id === row.account)?.out) return `${stay}.`;
  if (status.pending?.some(p => !p.queued)) return `${stay} until you answer the request, then it moves to ${to}.`;
  if (status.state !== 'idle') return `${stay} until this turn ends, then it moves to ${to}.`;
  if (!status.jobs) return `${stay}. Your next message moves it to ${to}.`;
  const jobs = status.jobs > 1;
  if (accounts.find(a => a.id === on)?.out) return `${was} is out of usage. Your next message moves this session to ${to} and stops its background ${jobs ? 'jobs' : 'job'}.`;
  return `${stay} until its background ${jobs ? 'jobs end' : 'job ends'}, then it moves to ${to}.`;
}

// What the composer shows for a chat: whether it offers the pick, the chat's own pin, the account it runs on (for the label), and whom "Active account" follows.
// `picked` is a draft's own pick, `group` the group it will start in and `parent` the session it will nest under. A group's own chat has a row for the label but no pick of its own.
// A chat's label is the account its process runs on, which is not its row's account while it finishes a turn or holds a job there. `status` is the chat's.
export function chatAccount({ ix, accounts, draft, id, group, parent, picked, status }) {
  if (draft) {
    const pin = picked ?? null;
    return {
      offered: !!accounts && offersPick(ix, accounts, !!pin),
      pin,
      shown: draftAccount({ ix, accounts, group, parent, pick: pin }).account,
      follows: accountName(accounts, draftAccount({ ix, accounts, group, parent, pick: null }).account),
    };
  }
  const row = findRow(ix, id);
  const pin = row?.accountPin ?? null;
  return { offered: !!accounts && !!row && offersPick(ix, accounts, !!pin), pin, overflow: pin ? row.accountOverflow ?? null : null, shown: runningApart(rowFor(ix, id), status) ?? rowFor(ix, id)?.account ?? null, follows: row ? rowFollows(accounts, row) : '' };
}

// The Account item of a menu, or nothing when there is no choice to make or the accounts are not known yet. `follows` is for the first item's value.
export const accountMenu = ({ ix, accounts, pin, overflow = null, follows = '', pick, pickOverflow, icon }) => (accounts && offersPick(ix, accounts, !!pin)
  ? [{ id: 'account', label: 'Account', ...(icon && { icon }), value: pin ? accountName(accounts, pin) || 'Removed' : null, items: accountItems({ accounts, pin, overflow, follows, pick, pickOverflow }) }]
  : []);

// A session row's Account item, which follows nobody when the row holds its own pin.
export const rowAccountMenu = ({ ix, accounts, row, pick, pickOverflow, icon }) => accountMenu({ ix, accounts, pin: row.accountPin, overflow: row.accountOverflow ?? null, follows: accounts ? rowFollows(accounts, row) : '', pick, pickOverflow, icon });

// The notice a chat shows: the refusal of a send while the list has not been read again since, otherwise what the chat's row says, and the status for a chat with no row.
export const blockedNow = ({ row, status, refused, fresh }) => (refused && fresh ? refused : row ? row.blocked ?? null : status?.blocked ?? null);

// What a blocked notice offers. `blocked` is the server's `{ reason, account, pin, message }`: `pin` names the session, group or project that holds the pin, and
// that is where it is cleared or changed. A routine's pin is edited in the routine form.
export function blockedPlan(blocked) {
  if (!blocked) return null;
  const at = blocked.pin && blocked.pin.kind !== 'routine' ? blocked.pin : null;
  // The buttons say whose pin they act on when it is not this session's, so no one rewrites a pin they were not shown.
  const kind = blocked.pin?.kind;
  const of = !kind || blocked.from === 'session' ? '' : kind === 'session' ? "that session's" : `the ${kind}'s`;
  const pinWords = of ? `${of} pin` : 'the pin';
  return {
    message: blocked.message,
    changeLabel: `Change ${pinWords}`,
    clearLabel: `Clear ${pinWords}`,
    signIn: blocked.reason === 'signed-out' ? blocked.account?.id : null,
    change: blocked.reason === 'signed-out' ? at : null,
    clear: blocked.reason === 'removed' ? at : null,
    routine: blocked.pin?.kind === 'routine' ? blocked.pin.id : null,
  };
}

// The options of the routine form's account select: Active account first, then each account. A signed out one cannot be picked unless it is the current
// value, and a value no account holds is kept as Removed account. Each is [value, text, disabled].
export function accountChoices(accounts, current) {
  const label = a => (a.signedOut ? `${a.name} (signed out)` : chromeOnName(accounts, a) ? `${a.name} (no Chrome)` : a.name);
  const list = (accounts ?? []).map(a => [a.id, label(a), !!a.signedOut && a.id !== current]);
  return [['', 'Active account', false], ...list, ...(current && !accountName(accounts, current) ? [[current, 'Removed account', false]] : [])];
}

// The line that stands in for the switch-and-continue button when the session's own pin keeps it where it is, or an empty string when a switch would move it.
// `from` is where the row's account came from, and 'active' means nothing pins it.
export function pinnedStay(row, accounts, status) {
  if (!row?.accountFrom || row.accountFrom === 'active' || runningApart(row, status)) return '';
  return `This session stays on ${accountName(accounts, row.account) || 'its account'} because of a pin, so a switch won't move it. Change the pin to move it.`;
}

const COUNTS = [['sessions', 'session', 'sessions'], ['groups', 'group', 'groups'], ['projects', 'project', 'projects'], ['routines', 'routine', 'routines']];

// What an account has pinned to it, such as "Pinned: 2 sessions, 1 group", or an empty string when nothing is.
export function pinnedWords(pinned) {
  const parts = COUNTS.filter(([key]) => pinned?.[key] > 0).map(([key, one, many]) => `${pinned[key]} ${pinned[key] === 1 ? one : many}`);
  return parts.length ? `Pinned: ${parts.join(', ')}` : '';
}

// The line under "Pinned: ..." when the work pinned to this account cannot reach Chrome, or an empty string.
export function pinnedChromeWords(a, accounts) {
  const name = chromeOnName(accounts, a);
  return name && pinnedWords(a.pinned) ? `Chrome is on ${name}, so these can't reach it.` : '';
}

export const SWITCH_LEAVES_PINS = 'A switch leaves pinned work on its account.';

const placeWords = card => (card.from === 'session' ? `the session ${card.fromName ? `“${card.fromName}”` : 'it opens under'}` : `the ${card.from}${card.fromName ? ` ${card.fromName}` : ''}`);

// The account line on a chip card, or null when the card shows none: one account listed, a server that sends no words for the card, or a chip that is not open.
// `card` is the server's words for the place the chip opens in, `named` the account the chip names and `pick` the owner's own pick on the card, which is undefined
// for none and null for "follow the pins". The pick wins, then the chip's account, then the pins. `post` is what Start sends, and `ok` says Start may be pressed.
export function chipAccount({ card, accounts, named = null, pick }) {
  if (!card || (accounts?.length ?? 0) < 2) return null;
  const want = pick !== undefined ? pick : named;
  const by = want ? (pick !== undefined ? 'pick' : 'chip') : 'pins';
  const listed = id => accounts.find(a => a.id === id);
  const spent = want ? card.choices?.[want] : card;
  const id = want ? spent?.account ?? want : card.account;
  const spill = spent?.spill ? accountName(accounts, spent.spill) || 'an account that is no longer listed' : '';
  const account = listed(id);
  const how = by === 'pick' ? 'picked here' : by === 'chip' ? 'chosen by this chip' : card.from === 'active' ? 'the active account' : `pinned to ${placeWords(card)}`;
  const pinned = card.from !== 'active' && (card.spill ?? card.account);
  const replaces = want && pinned && pinned !== want
    ? `It does not follow the pin to ${accountName(accounts, pinned) || 'an account that is no longer listed'} on ${placeWords(card)}${card.overflow ? `, or its overflow to ${accountName(accounts, card.overflow) || 'an account that is no longer listed'}` : ''}. It has no overflow account.`
    : '';
  const base = { by, want, replaces, post: { account: want ?? null, confirmAccount: id } };
  if (!account) return { ...base, state: 'removed', ok: false, name: '', line: want ? 'The account this chip names is no longer listed. Pick another.' : card.blocked?.message || 'The pin it opens under is to an account that is no longer listed. Pick another.' };
  const line = spill ? `Starts on ${account.name}. ${spill}, ${how}, is out of usage, so it starts on ${account.name} until ${spill} resets.` : `Starts on ${account.name}, ${how}.`;
  if (account.signedOut) return { ...base, state: 'signedOut', ok: false, id, name: account.name, line: `${account.name}, ${how}, is signed out. Sign it in, or pick another account.` };
  return { ...base, state: 'ok', ok: true, id, name: account.name, line };
}

// The menu items of a chip card's Account control: follow the pins first, then each account, with the current choice checked.
export function chipAccountItems({ accounts, card, line, pick }) {
  return accountItems({ accounts, pin: line.want, follows: accountName(accounts, card.account), pick, none: 'Follow the pins', notes: false });
}
