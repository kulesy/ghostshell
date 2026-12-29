// Tells a session when the Swift batch labels its pull request swift-passed or swift-failed. The message carries links and pull request numbers,
// never what the comment says. The pieces here are pure; the comment watch in pr-comments.mjs runs makeLabelWake on its own poll.
// See Shipping in CLAUDE.md and https://github.com/kulesy/ghostshell/issues/452.
import { PULL_URL } from '../public/ui/pull-url.js';
import { linkOf } from './pr-comments.mjs';
import { sessionMessage } from './subs.mjs';

export const RESULTS = ['swift-passed', 'swift-failed'];
const BOT = 'github-actions';
// NOTE: [28 Dec 2026] EK - Matches the conflict comment startBatch in bin/swift-batch.mjs posts, so change them together.
const CONFLICT = /^❌ This PR conflicts with main(?: or with (#\d+(?:, #\d+)*), which went in the batch ahead of it)?, in /;

// The batch's result on a pull request, from newsOf in pulls.mjs, with its newest comment from the batch, or null when it has no result label.
export function resultOf(news) {
  const label = RESULTS.find(l => news.labels.includes(l));
  if (!label) return null;
  const comment = news.items.findLast(i => i.kind === 'comment' && i.bot === true && i.login === BOT);
  return { label, comment: comment ? { id: comment.id, url: comment.url, createdAt: comment.createdAt } : null };
}

// The pull requests ahead that the batch's conflict comment names, none for a conflict with main alone, or null for any other comment.
export function aheadOf(body) {
  const match = CONFLICT.exec(body ?? '');
  return match && (match[1]?.match(/\d+/g) ?? []);
}

// Whether a pull request ahead is out of the way. One that could not be read is not.
export const isClear = pull => !!pull && (pull.state !== 'OPEN' || !pull.labels.some(l => l === 'swift-ready' || l === 'swift-passed'));

const numbers = prs => prs.map(n => `#${n}`).join(', ');
const message = lines => sessionMessage('ghostshell', 'GhostShell', lines.filter(Boolean).join('\n'));

export function resultText(pull, { label, comment }, prs, clear, state) {
  return message([
    `The Swift batch labelled ${pull} ${label}: ${comment ? linkOf(comment, pull) : pull}`,
    prs?.length && (clear
      ? `It was left out for a conflict with ${numbers(prs)}, and those have all merged, closed or left the batch, so you can rebase on main now.`
      : `It was left out for a conflict with ${numbers(prs)}, which went in the batch ahead of it. GhostShell tells you once they have all merged, closed or left the batch, so push nothing to the branch until then.`),
    state === 'MERGED' && label === 'swift-passed'
      ? 'It has merged into main, so there is nothing to rebase. If the pull request is yours, carry on from Live in Shipping in CLAUDE.md (install, restart, Done comment).'
      : `If the pull request is yours, follow Shipping in CLAUDE.md from ${label}.`,
  ]);
}

export const clearText = (pull, prs) => message([
  `The pull requests ahead of ${pull} in the Swift batch (${numbers(prs)}) have all merged, closed or left the batch. If the pull request is yours, rebase it on main, fix the conflict and add swift-ready again, as Shipping in CLAUDE.md says.`,
]);

// `deliver(row, text)` sends to a live session and answers 'elsewhere' when another app runs it, and `pullStates`, `batchComment`, `labelledPulls`
// and `labelledBy` are those of makePulls.
// `store` keeps, for each session and address, { updatedAt, told, ahead, ready } across restarts: `told` is the label and comment last dealt with,
// `ahead` the pull requests a left out one still waits for, and `ready` whether it is still to hear from a batch.
export function makeLabelWake({ store, deliver, pullStates, batchComment, labelledPulls, labelledBy, log = console.error }) {
  const logged = new Set();
  const tell = text => {
    if (logged.has(text)) return;
    logged.add(text);
    log(text);
  };
  const keyOf = (row, url) => `${row.id} ${url}`;
  const urlsOf = (url, prs) => {
    const [, owner, name] = PULL_URL.exec(url);
    return prs.map(n => `https://github.com/${owner}/${name}/pull/${n}`);
  };
  const allClear = (states, urls) => urls.every(url => isClear(states.get(url)));

  // The caller records first, so a message that went and could not be recorded does not go again. `undo` goes back when it did not go.
  async function send(row, url, text, undo) {
    let sent;
    try {
      sent = await deliver(row, text);
    } catch (e) {
      sent = 'elsewhere';
      tell(`Could not tell ${row.id} about the Swift batch on ${url}: ${e.message}`);
    }
    if (sent === 'elsewhere') store.set(keyOf(row, url), undo);
  }

  // By session id, the pull requests to go on polling after the session has moved to another: those waiting for a batch or for pull requests ahead.
  function held() {
    const found = new Map();
    for (const [key, entry] of Object.entries(store.read())) {
      if (!entry.ready && !entry.ahead) continue;
      const [id, url] = key.split(' ');
      found.set(id, [...(found.get(id) ?? []), url]);
    }
    return found;
  }

  // Each labelled pull request of the watched ones' repositories with the row that added swift-ready, which may already poll it. Another session
  // naming it does not count, as that one may only have mentioned it. Only a row polling the same repository is looked at, as the label call
  // names the pull request by number alone. See https://github.com/kulesy/ghostshell/issues/461.
  async function claimed(watched, rows) {
    const repoOf = url => PULL_URL.exec(url).slice(1, 3).join('/').toLowerCase();
    const reposOf = new Map();
    for (const w of watched) reposOf.set(w.row.id, (reposOf.get(w.row.id) ?? new Set()).add(repoOf(w.url)));
    const repos = new Set(watched.map(w => repoOf(w.url)));
    const byId = new Map(rows.map(row => [row.id, row]));
    const found = [];
    for (const { url, readyAt } of await labelledPulls([...repos])) {
      const ids = [...byId.keys()].filter(id => reposOf.get(id)?.has(repoOf(url)));
      const row = byId.get(labelledBy(ids, url, readyAt));
      if (row) found.push({ row, url });
    }
    return found;
  }

  function needs(row, url, stamp) {
    const entry = store.read()[keyOf(row, url)];
    return !entry || entry.updatedAt !== stamp;
  }

  async function visit(row, url, stamp, news, claimed) {
    if (!news) return;
    const key = keyOf(row, url);
    const entry = store.read()[key];
    const result = resultOf(news);
    // A merged or closed pull request waits for nothing, so it stops being polled. The batch merges one a moment before it
    // labels it, though, so a merged one still marked swift-ready has its result to come.
    const open = news.state === 'OPEN';
    const unclosed = open || news.state === 'MERGED';
    if (!result) return store.set(key, { updatedAt: stamp, told: entry?.told ?? null, ahead: null, ready: unclosed && news.labels.includes('swift-ready') });
    const told = `${result.label} ${result.comment?.id ?? ''}`;
    if (entry?.told === told) return store.set(key, { ...entry, updatedAt: stamp, ahead: open ? entry.ahead : null, ready: false });
    const body = result.label === 'swift-failed' && result.comment ? await batchComment(url, result.comment.id) : null;
    // An unread body leaves the entry as it was, so the next tick tries again before telling the session anything.
    if (body === undefined) return;
    const prs = aheadOf(body);
    let clear = true;
    if (prs?.length) {
      const urls = urlsOf(url, prs);
      clear = allClear(await pullStates(urls), urls);
    }
    // On first sight, a session active since the comment has presumably seen it. Not one claimed for adding swift-ready, as it may have kept
    // working while the batch answered.
    const seen = !claimed && entry?.told === undefined && Date.parse(result.comment?.createdAt) <= row.lastActivityAt;
    store.set(key, { updatedAt: stamp, told, ahead: clear || !open ? null : { comment: result.comment.id, prs }, ready: false });
    // A null `told` and `updatedAt` try again at the next tick, and do not count as a first sight then. `ready` keeps it polled until then.
    if (!seen) await send(row, url, resultText(url, result, prs, clear, news.state), { ...entry, updatedAt: null, told: entry?.told ?? null, ready: unclosed });
  }

  // `watched` is the { row, url } this tick polled for live sessions. One call covers every pull request ahead that any of them waits for.
  async function waiting(watched) {
    const data = store.read();
    const held = watched.map(w => ({ ...w, entry: data[keyOf(w.row, w.url)] }))
      .filter(w => w.entry?.ahead)
      .map(w => ({ ...w, urls: urlsOf(w.url, w.entry.ahead.prs) }));
    if (!held.length) return;
    const states = await pullStates([...new Set(held.flatMap(w => w.urls))]);
    for (const { row, url, entry, urls } of held) {
      if (!allClear(states, urls)) continue;
      store.set(keyOf(row, url), { ...entry, ahead: null });
      await send(row, url, clearText(url, entry.ahead.prs), entry);
    }
  }

  return { held, claimed, needs, visit, waiting };
}
