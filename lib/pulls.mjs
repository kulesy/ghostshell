// The GitHub pull requests a session is working on, found in its transcript, and their live status from the `gh` CLI. GhostShell never reads
// or sends a GitHub token itself: `gh` holds the sign-in, and only fixed argument lists are run, never a shell.
import fs from 'node:fs';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { linesBack } from './outside.mjs';
import { completeEnd, readBefore } from './transcripts.mjs';
import { isIssueUrl, isPullUrl, ISSUE_URL, PULL_URL, pullUrlsIn } from '../public/ui/pull-url.js';

const FIRST_CHUNK = 64 * 1024;
const READ_LIMIT = 2 * 1024 * 1024;
const VIEWER_TTL_MS = 60 * 60_000;
const KEPT = 500;
const REASON_CHARS = 200;
const TITLE_CHARS = 300;
const HOST = 'github.com';
// How long before and after GitHub dates a label the command that added it may be, the second for clock skew.
const LABEL_BEFORE_MS = 10 * 60_000;
const LABEL_AFTER_MS = 2 * 60_000;
// A swift-ready older than this is not looked for, as a restart would read every transcript back to it.
const LABEL_MAX_AGE_MS = 24 * 60 * 60_000;
const LABEL_CHUNK = 256 * 1024;

const FIELDS = 'state,isDraft,reviewDecision,mergeable,mergeStateStatus,statusCheckRollup,latestReviews,reviewRequests,author,title';
const ISSUE_FIELDS = 'title,state,stateReason';
const ACTIVITY_CHUNK = 20;
const ACTIVITY_SKIP_MS = 60 * 60_000;
const STATE_SELECTION = 'state labels(first:30){nodes{name}}';
// No body, title or branch field is asked for: what people write on a pull request must not reach a session through GhostShell.
const ITEMS_QUERY = 'query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){'
  + STATE_SELECTION
  + 'comments(last:50){nodes{id url createdAt author{login __typename}}}'
  + 'reviews(last:30){nodes{id url author{login __typename} comments(first:1){nodes{url}}}}'
  + 'commits(last:20){nodes{commit{oid url author{user{login}} committer{user{login}}}}}}}}';
// The open pull requests of a repository with their labels and when each label went on.
const LABELLED_QUERY = 'query($owner:String!,$name:String!){repository(owner:$owner,name:$name){pullRequests(states:OPEN,first:100,orderBy:{field:UPDATED_AT,direction:DESC}){nodes{url labels(first:30){nodes{name}}'
  + ' timelineItems(last:50,itemTypes:[LABELED_EVENT]){nodes{... on LabeledEvent{createdAt label{name}}}}}}}}';
// The one body read, for the pull request numbers in the Swift batch's comment. None of it goes into a message.
const COMMENT_QUERY = 'query($id:ID!){node(id:$id){... on IssueComment{body author{login}}}}';
const THREADS_QUERY = 'query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){reviewThreads(first:100){nodes{isResolved}}}}}';

// The environment gh sees, without the variables that move it to another host or repository or make it print what it sends.
function environment() {
  const { GH_HOST, GH_REPO, GH_DEBUG, ...rest } = process.env;
  return rest;
}

export const defaultRun = (file, args) => new Promise((resolve, reject) => {
  execFile(file, args, {
    timeout: 20_000,
    maxBuffer: 4 * 1024 * 1024,
    env: { ...environment(), GH_PROMPT_DISABLED: '1', GH_NO_UPDATE_NOTIFIER: '1', NO_COLOR: '1', GH_PAGER: 'cat' },
  }, (err, stdout, stderr) => (err ? reject(Object.assign(err, { stderr })) : resolve(stdout)));
});

const clip = (text, max) => (text.length > max ? text.slice(0, max) : text);
const firstLine = text => String(text ?? '').split('\n').map(line => line.trim()).find(Boolean) ?? '';
const titleOf = raw => clip(String(raw ?? '').replace(/\s+/g, ' ').trim(), TITLE_CHARS);
const same = (a, b) => typeof a === 'string' && typeof b === 'string' && a.toLowerCase() === b.toLowerCase();
const upper = value => (typeof value === 'string' ? value.toUpperCase() : '');

// Why a `gh` call failed, in a line that carries no command line, output or environment.
export function reasonOf(err) {
  const said = firstLine(err?.stderr)
    || (err?.code === 'ENOENT' ? 'gh was not found' : err?.killed ? 'gh timed out' : /^Command failed/.test(err?.message ?? '') ? `gh exited with ${err.code}` : firstLine(err?.message));
  return clip(said || 'unknown error', REASON_CHARS);
}

const REVIEWS = { APPROVED: 'approved', CHANGES_REQUESTED: 'changes', REVIEW_REQUIRED: 'required' };
const STATES = { OPEN: 'open', MERGED: 'merged', CLOSED: 'closed' };
const BROKEN = new Set(['FAILURE', 'TIMED_OUT', 'ERROR', 'STARTUP_FAILURE', 'ACTION_REQUIRED']);

function reviewOf(raw) {
  const decided = REVIEWS[upper(raw.reviewDecision)];
  if (decided) return decided;
  const states = (Array.isArray(raw.latestReviews) ? raw.latestReviews : []).map(r => upper(r?.state));
  return states.includes('CHANGES_REQUESTED') ? 'changes' : states.includes('APPROVED') ? 'approved' : 'none';
}

// A check run has `status` and `conclusion`, a status context has `state`. Failing wins over running, and a check that was skipped,
// cancelled, neutral or stale says nothing either way.
function checksOf(rollup) {
  let running = false;
  let passed = 0;
  for (const c of Array.isArray(rollup) ? rollup : []) {
    const context = c?.__typename === 'StatusContext' || (c?.status === undefined && c?.state !== undefined);
    const outcome = context ? upper(c.state) : upper(c?.conclusion);
    if (BROKEN.has(outcome)) return 'failing';
    if (context ? outcome === 'PENDING' || outcome === 'EXPECTED' : upper(c?.status) !== 'COMPLETED') running = true;
    else if (outcome === 'SUCCESS') passed++;
  }
  return running ? 'running' : passed ? 'passing' : 'none';
}

// A pull request as the page shows it, from `gh pr view --json` and the review threads (null when they could not be read).
// `mine` and `asked` are null when the viewer's login is unknown, so nothing is read as "not yours".
export function summarise(raw, threadNodes, viewer) {
  const [, owner, name, number] = PULL_URL.exec(raw.url ?? '') ?? [];
  const requests = Array.isArray(raw.reviewRequests) ? raw.reviewRequests : [];
  const known = typeof viewer === 'string' && viewer !== '';
  const mine = known ? same(raw.author?.login, viewer) : null;
  const state = STATES[upper(raw.state)] ?? 'closed';
  return {
    kind: 'pull',
    url: raw.url,
    title: titleOf(raw.title),
    repo: `${owner}/${name}`,
    number: Number(number),
    state: state === 'open' && raw.isDraft ? 'draft' : state,
    mine,
    asked: known ? !mine && requests.some(r => same(r?.login, viewer)) : null,
    requested: requests.length,
    review: reviewOf(raw),
    checks: checksOf(raw.statusCheckRollup),
    conflicts: raw.mergeable === 'CONFLICTING',
    clean: raw.mergeStateStatus === 'CLEAN',
    threads: Array.isArray(threadNodes) ? threadNodes.filter(n => n?.isResolved === false).length : null,
  };
}

const REASONS = { COMPLETED: 'completed', NOT_PLANNED: 'not_planned', DUPLICATE: 'duplicate' };

// An issue as the page shows it, from `gh issue view --json`, or null when gh did not say open or closed. gh answers MERGED for a pull request
// opened through an issues address, and that is not an issue. A closed issue with no reason, as the oldest are, counts as completed.
export function summariseIssue(raw) {
  const [, owner, name, number] = ISSUE_URL.exec(raw.url ?? '') ?? [];
  const state = upper(raw.state);
  if (state !== 'OPEN' && state !== 'CLOSED') return null;
  return {
    kind: 'issue',
    url: raw.url,
    title: titleOf(raw.title),
    repo: `${owner}/${name}`,
    number: Number(number),
    state: state === 'OPEN' ? 'open' : 'closed',
    reason: state === 'OPEN' ? null : REASONS[upper(raw.stateReason)] ?? 'completed',
  };
}

// The recent activity of a pull request from the ITEMS_QUERY answer, as { id, kind, login, url, bot, committer } in each list's order. A review is one item
// however many inline comments it has. `login` is null for a deleted account, `createdAt` is set on a comment only and `committer` on a commit only.
export function itemsOf(pullRequest) {
  const nodes = list => (Array.isArray(pullRequest?.[list]?.nodes) ? pullRequest[list].nodes.filter(Boolean) : []);
  const who = a => ({ login: typeof a?.login === 'string' ? a.login : null, bot: a?.__typename === 'Bot' });
  return [
    ...nodes('comments').map(n => ({ id: n.id, kind: 'comment', ...who(n.author), url: n.url, createdAt: typeof n.createdAt === 'string' ? n.createdAt : null })),
    ...nodes('reviews').map(n => ({ id: n.id, kind: 'review', ...who(n.author), url: n.url || n.comments?.nodes?.[0]?.url })),
    ...nodes('commits').filter(n => n.commit).map(({ commit: c }) => ({ id: c.oid, kind: 'commit', login: c.author?.user?.login ?? null, bot: false, url: c.url, committer: c.committer?.user?.login ?? null })),
  ].filter(i => typeof i.id === 'string' && i.id);
}

const labelsOf = pullRequest => (Array.isArray(pullRequest?.labels?.nodes) ? pullRequest.labels.nodes : []).map(l => l?.name).filter(name => typeof name === 'string');

// What the watch reads of a changed pull request from the ITEMS_QUERY answer: its state, its recent activity and the names of its labels.
export const newsOf = pullRequest => ({ state: typeof pullRequest?.state === 'string' ? pullRequest.state : null, items: itemsOf(pullRequest), labels: labelsOf(pullRequest) });

// Pull request addresses in the transcript item, in the order they appear. A tool result counts only when its last line is one bare address,
// as `gh pr create` prints, so a listing of pull requests does not make the session claim them all.
export function urlsOfItem(item) {
  if (item.kind === 'assistant' || item.kind === 'user') return pullUrlsIn(item.text);
  if (item.kind !== 'result' || typeof item.output !== 'string') return [];
  const last = item.output.split('\n').map(line => line.trim()).findLast(Boolean);
  return isPullUrl(last) && pullUrlsIn(item.output).length === 1 ? [last] : [];
}

const unique = urls => {
  const seen = new Set();
  return urls.filter(url => !seen.has(url.toLowerCase()) && seen.add(url.toLowerCase()));
};

// The addresses in the newest item that names any, leaving out an item that names more than `most`.
// The file is read backwards from its last whole line in chunks that double, to the read limit, and no further once an item decides.
function scan(t, cwd, most = Infinity) {
  const end = completeEnd(t, READ_LIMIT);
  const floor = Math.max(0, end - READ_LIMIT);
  let start = end;
  for (let chunk = FIRST_CHUNK; start > floor; chunk *= 2) {
    const got = readBefore(t, start, chunk, cwd, Infinity, undefined, floor);
    for (const item of got.items.reverse()) {
      const urls = unique(urlsOfItem(item));
      if (urls.length && urls.length <= most) return urls;
    }
    start = got.start;
  }
  return [];
}

// A session's transcript and those of its subagents, which the CLI keeps in a folder beside it.
function filesOf({ file }) {
  const dir = path.join(file.slice(0, -'.jsonl'.length), 'subagents');
  let names = [];
  try { names = fs.readdirSync(dir); } catch {}
  return [file, ...names.filter(name => name.endsWith('.jsonl')).map(name => path.join(dir, name))];
}

// When the file's `gh` call that added swift-ready to `url` ran, the one nearest before `at`, or null. It reads back only as far as the window.
function labelCall(file, url, at) {
  const number = new RegExp(`\\b${PULL_URL.exec(url)[3]}\\b`);
  const adds = command => /\bgh\s+(pr|issue)\s+edit\b/.test(command) && command.includes('--add-label') && command.includes('swift-ready')
    && number.test(command);
  if (fs.statSync(file).mtimeMs < at - LABEL_BEFORE_MS) return null;
  let after = null;
  for (const line of linesBack(file, completeEnd({ file }), 0, LABEL_CHUNK)) {
    let e;
    try { e = JSON.parse(line.toString('utf8')); } catch { continue; }
    const time = Date.parse(e?.timestamp);
    // Only a message ends the read, as an attachment can be written with a much older time.
    if (time < at - LABEL_BEFORE_MS && (e.type === 'user' || e.type === 'assistant')) break;
    if (!(time >= at - LABEL_BEFORE_MS && time <= at + LABEL_AFTER_MS) || e.type !== 'assistant' || !Array.isArray(e.message?.content)) continue;
    const added = e.message.content.some(b => b?.type === 'tool_use' && b.name === 'Bash' && typeof b.input?.command === 'string' && adds(b.input.command));
    if (!added) continue;
    if (time <= at) return time;
    after = time;
  }
  return after;
}

// `transcriptFor(id)` gives a session's transcript. `run(file, args)` gives the output of one `gh` call, and is replaced in tests.
// At most `slots` calls run at once. A lookup that would be beyond `slots` running and `queueMax` waiting is skipped, and left to the next ask.
export function makePulls({ transcriptFor, gh = 'gh', run = defaultRun, now = Date.now, ttlMs = 120_000, failTtlMs = 60_000, slots = 4, queueMax = 40, waitMs = 8000, log = console.error }) {
  const told = new Set();
  const tell = message => {
    if (told.has(message)) return;
    told.add(message);
    log(message);
  };

  const kept = new Map();
  // What `pick(record, transcript)` gives for a session, where `record.named` holds the addresses in its newest item that names any.
  function fromTranscript(id, cwd, pick) {
    try {
      const t = transcriptFor(id);
      if (!t) return [];
      const { size, mtimeMs } = fs.statSync(t.file);
      const known = kept.get(id);
      if (known?.file === t.file && known.size === size && known.mtimeMs === mtimeMs) return [...pick(known, t)];
      const record = { file: t.file, size, mtimeMs, named: scan(t, cwd) };
      kept.delete(id);
      kept.set(id, record);
      while (kept.size > KEPT) kept.delete(kept.keys().next().value);
      return [...pick(record, t)];
    } catch (err) {
      if (err.code !== 'ENOENT') tell(`Could not look for pull requests in ${id}: ${reasonOf(err)}`);
      return [];
    }
  }

  // The session's main pull request, for its card. A newest item that names several is a sweep, so there is none.
  const urlsFor = (id, cwd = '') => fromTranscript(id, cwd, ({ named }) => (named.length === 1 ? named : []));

  // The pull request to watch for comments. A sweep does not end the watch, so the newest item that names one alone decides.
  const watchedFor = (id, cwd = '') => fromTranscript(id, cwd, (record, t) => (record.named.length > 1 ? record.alone ??= scan(t, cwd, 1) : record.named));

  let running = 0;
  const waiting = [];
  async function call(args) {
    if (running >= slots) await new Promise(resolve => waiting.push(resolve));
    else running++;
    try {
      return await run(gh, args);
    } finally {
      const next = waiting.shift();
      if (next) next();
      else running--;
    }
  }

  let viewer = null;
  let viewerFailed = false;
  function viewerLogin() {
    if (viewer?.promise) return viewer.promise;
    if (viewer && now() < viewer.until) return Promise.resolve(viewer.login);
    const record = { login: null, until: 0, promise: null };
    viewer = record;
    // NOTE: [26 Oct 2026] EK - Ask for the login only. `gh auth token` and `gh auth status` can print the token, which must never be read or logged here.
    record.promise = call(['api', 'user', '--jq', '.login', '--hostname', HOST]).then(out => {
      const login = firstLine(out);
      if (!/^[A-Za-z0-9][A-Za-z0-9-]*$/.test(login)) throw new Error('gh gave no login');
      record.login = login;
      record.until = now() + VIEWER_TTL_MS;
      viewerFailed = false;
    }).catch(err => {
      record.until = now() + failTtlMs;
      if (!viewerFailed) log(`Could not find the GitHub login: ${reasonOf(err)}`);
      viewerFailed = true;
    }).then(() => {
      record.promise = null;
      return record.login;
    });
    return record.promise;
  }

  const failed = new Set();
  const threadsFailed = new Set();
  async function readPull(url) {
    const [, owner, name, number] = PULL_URL.exec(url);
    try {
      // Settled, not all, so a refused view still waits for its sibling calls and none of them runs on after the lookup answers.
      const parts = await Promise.allSettled([
        call(['pr', 'view', url, '--json', FIELDS]).then(JSON.parse),
        // NOTE: [26 Oct 2026] EK - Send owner and name with -f, not -F: -F reads a value that starts with @ as a file.
        call(['api', 'graphql', '-f', `query=${THREADS_QUERY}`, '-f', `owner=${owner}`, '-f', `name=${name}`, '-F', `number=${number}`, '--hostname', HOST])
          .then(out => {
            const nodes = JSON.parse(out)?.data?.repository?.pullRequest?.reviewThreads?.nodes;
            if (!Array.isArray(nodes)) throw new Error('gh gave no review threads');
            threadsFailed.delete(url);
            return nodes;
          })
          .catch(err => {
            if (!threadsFailed.has(url)) log(`Could not read the review threads of ${url}: ${reasonOf(err)}`);
            threadsFailed.add(url);
            return null;
          }),
        viewerLogin(),
      ]);
      const refused = parts.find(p => p.status === 'rejected');
      if (refused) throw refused.reason;
      const [raw, nodes, who] = parts.map(p => p.value);
      const pull = summarise({ ...raw, url }, nodes, who);
      failed.delete(url);
      return pull;
    } catch (err) {
      if (!failed.has(url)) log(`Could not read ${url}: ${reasonOf(err)}`);
      failed.add(url);
      return null;
    }
  }

  async function readIssue(url) {
    try {
      const issue = summariseIssue({ ...JSON.parse(await call(['issue', 'view', url, '--json', ISSUE_FIELDS])), url });
      if (!issue) throw new Error('gh gave something that is not an open or closed issue');
      failed.delete(url);
      return issue;
    } catch (err) {
      if (!failed.has(url)) log(`Could not read ${url}: ${reasonOf(err)}`);
      failed.add(url);
      return null;
    }
  }

  // The `selection` of each pull request, for the addresses that have passed isPullUrl: one call for up to ACTIVITY_CHUNK of them, with the owner, name
  // and number sent as variables. An address GitHub gave no pull request for is not in the map.
  async function selectFrom(urls, selection) {
    const query = `query(${urls.map((_, i) => `$o${i}:String!,$n${i}:String!,$k${i}:Int!`).join(',')}){${urls.map((_, i) => `p${i}:repository(owner:$o${i},name:$n${i}){pullRequest(number:$k${i}){${selection}}}`).join(' ')}}`;
    const vars = urls.flatMap((url, i) => {
      const [, owner, name, number] = PULL_URL.exec(url);
      return ['-f', `o${i}=${owner}`, '-f', `n${i}=${name}`, '-F', `k${i}=${number}`];
    });
    const data = JSON.parse(await call(['api', 'graphql', '-f', `query=${query}`, ...vars, '--hostname', HOST]))?.data;
    return new Map(urls.map((url, i) => [url, data?.[`p${i}`]?.pullRequest]).filter(([, pull]) => pull));
  }

  // When each pull request was last updated. An address missing from the answer, or in a call that failed, is asked for alone, and skipped for an hour if that fails.
  const skipped = new Map();
  const stampsOf = async urls => new Map([...(await selectFrom(urls, 'updatedAt'))].map(([url, pull]) => [url, pull.updatedAt]).filter(([, at]) => typeof at === 'string'));

  async function activity(urls) {
    const wanted = unique((Array.isArray(urls) ? urls : []).filter(isPullUrl)).filter(url => now() >= (skipped.get(url) ?? 0));
    const found = new Map();
    for (let i = 0; i < wanted.length; i += ACTIVITY_CHUNK) {
      const chunk = wanted.slice(i, i + ACTIVITY_CHUNK);
      let got = new Map();
      let failure = null;
      try { got = await stampsOf(chunk); } catch (err) { failure = err; }
      for (const url of chunk) {
        if (!got.has(url)) {
          try {
            // An address that was asked alone already has its answer.
            if (failure && chunk.length === 1) throw failure;
            got = new Map([...got, ...(await stampsOf([url]))]);
          } catch (err) {
            skipped.set(url, now() + ACTIVITY_SKIP_MS);
            tell(`Could not read the activity of ${url}: ${reasonOf(err)}`);
          }
        }
        if (got.has(url)) found.set(url, got.get(url));
      }
    }
    return found;
  }

  // Each pull request's state (OPEN, MERGED or CLOSED) and labels. One gh could not give is not in the map.
  async function pullStates(urls) {
    const wanted = [...new Set((Array.isArray(urls) ? urls : []).filter(isPullUrl))];
    const found = new Map();
    for (let i = 0; i < wanted.length; i += ACTIVITY_CHUNK) {
      const chunk = wanted.slice(i, i + ACTIVITY_CHUNK);
      try {
        for (const [url, pull] of await selectFrom(chunk, STATE_SELECTION)) found.set(url, { state: pull.state, labels: labelsOf(pull) });
      } catch (err) {
        tell(`Could not read the state of ${chunk.join(', ')}: ${reasonOf(err)}`);
      }
    }
    return found;
  }

  // The body of a comment on `url` that GitHub Actions wrote, null for anyone else's, or undefined when gh could not say.
  async function batchComment(url, id) {
    try {
      const node = JSON.parse(await call(['api', 'graphql', '-f', `query=${COMMENT_QUERY}`, '-f', `id=${id}`, '--hostname', HOST]))?.data?.node;
      return node?.author?.login === 'github-actions' && typeof node.body === 'string' ? node.body : null;
    } catch (err) {
      tell(`Could not read the batch comment on ${url}: ${reasonOf(err)}`);
      return undefined;
    }
  }

  // The state, recent activity and labels of a pull request as newsOf gives them, or null when gh could not say.
  async function activityItems(url) {
    if (!isPullUrl(url)) return null;
    const [, owner, name, number] = PULL_URL.exec(url);
    try {
      const out = await call(['api', 'graphql', '-f', `query=${ITEMS_QUERY}`, '-f', `owner=${owner}`, '-f', `name=${name}`, '-F', `number=${number}`, '--hostname', HOST]);
      const pullRequest = JSON.parse(out)?.data?.repository?.pullRequest;
      if (!pullRequest) throw new Error('gh gave no pull request');
      return newsOf(pullRequest);
    } catch (err) {
      tell(`Could not read the comments of ${url}: ${reasonOf(err)}`);
      return null;
    }
  }

  // The open pull requests of `repos` (each `owner/name`) that carry a Swift batch label, as { url, readyAt }, where `readyAt` is when swift-ready last went on, within the last day.
  async function labelledPulls(repos) {
    const found = [];
    for (const repo of repos) {
      const [owner, name] = repo.split('/');
      try {
        const out = await call(['api', 'graphql', '-f', `query=${LABELLED_QUERY}`, '-f', `owner=${owner}`, '-f', `name=${name}`, '--hostname', HOST]);
        for (const pull of JSON.parse(out)?.data?.repository?.pullRequests?.nodes ?? []) {
          if (!labelsOf(pull).some(label => label.startsWith('swift-')) || !isPullUrl(pull.url)) continue;
          const readyAt = Date.parse(pull.timelineItems?.nodes?.findLast(n => n?.label?.name === 'swift-ready')?.createdAt);
          if (readyAt && now() - readyAt <= LABEL_MAX_AGE_MS) found.push({ url: pull.url, readyAt });
        }
      } catch (err) {
        tell(`Could not look for labelled pull requests in ${repo}: ${reasonOf(err)}`);
      }
    }
    return found;
  }

  // Which of the sessions `ids` added swift-ready to a pull request at `at`, itself or through a subagent, or null. Each file is read once for each.
  const calls = new Map();
  function labelledBy(ids, url, at) {
    const key = `${url} ${at}`;
    const read = calls.get(key) ?? new Map();
    calls.delete(key);
    calls.set(key, read);
    while (calls.size > KEPT) calls.delete(calls.keys().next().value);
    let best = null;
    for (const id of ids) {
      try {
        const t = transcriptFor(id);
        if (!t) continue;
        for (const file of filesOf(t)) {
          if (!read.has(file)) read.set(file, labelCall(file, url, at));
          const time = read.get(file);
          if (time === null) continue;
          // A call before the label beats any after it.
          const gap = time <= at ? at - time : LABEL_BEFORE_MS + time - at;
          if (!best || gap < best.gap) best = { id, gap };
        }
      } catch (err) {
        if (err.code !== 'ENOENT') tell(`Could not look for the label in ${id}: ${reasonOf(err)}`);
      }
    }
    return best?.id ?? null;
  }

  const read = url => (isIssueUrl(url) ? readIssue(url) : readPull(url));

  // Each address has one record: the lookup in flight if there is one, and the answer (null for a failure) until `until`.
  const records = new Map();
  let inflight = 0;
  function fetchOne(url) {
    const known = records.get(url);
    if (known?.promise) return known.promise;
    if (known && now() < known.until) return Promise.resolve(known.pull);
    if (inflight >= slots + queueMax) return null;
    inflight++;
    const record = { promise: null, pull: null, until: 0, prior: known?.pull ?? null };
    records.delete(url);
    records.set(url, record);
    record.promise = read(url).then(pull => {
      record.pull = pull;
      record.prior = null;
      record.until = now() + (pull ? ttlMs : failTtlMs);
      record.promise = null;
      inflight--;
      return pull;
    });
    for (const [key, r] of records) {
      if (records.size <= KEPT) break;
      if (!r.promise) records.delete(key);
    }
    return record.promise;
  }

  // The last good answer for an address whose refresh is out or was left for the queue limit, so a card does not blink out while it refreshes.
  const stale = url => {
    const record = records.get(url);
    return record?.pull ?? record?.prior ?? null;
  };

  // The pull requests and issues for some addresses that have passed isPullUrl or isIssueUrl, waiting no longer than `waitMs`. What is not ready yet, or was left
  // for the queue limit, sets `settling` and is in `found` only as its last good answer. Lookups that are still going fill the cache for the next ask.
  async function lookup(urls) {
    const given = (Array.isArray(urls) ? urls : []).filter(url => isPullUrl(url) || isIssueUrl(url));
    const wanted = unique(given);
    const asked = [];
    const found = new Map();
    let settling = false;
    for (const url of wanted) {
      const task = fetchOne(url);
      if (!task) {
        settling = true;
        const last = stale(url);
        if (last) found.set(url, last);
        continue;
      }
      const entry = { url, done: false, pull: null };
      entry.promise = task.then(pull => {
        entry.done = true;
        entry.pull = pull;
      });
      asked.push(entry);
    }
    let timer;
    try {
      await Promise.race([Promise.all(asked.map(e => e.promise)), new Promise(resolve => { timer = setTimeout(resolve, waitMs); })]);
    } finally {
      clearTimeout(timer);
    }
    for (const e of asked) {
      if (e.done) {
        if (e.pull) found.set(e.url, e.pull);
        continue;
      }
      settling = true;
      const last = stale(e.url);
      if (last) found.set(e.url, last);
    }
    // An address that differs only in case is the same pull request or issue, and GitHub answers to either.
    const lowered = new Map([...found].map(([url, pull]) => [url.toLowerCase(), pull]));
    for (const url of given) if (!found.has(url) && lowered.has(url.toLowerCase())) found.set(url, lowered.get(url.toLowerCase()));
    return { found, settling };
  }

  return { urlsFor, watchedFor, lookup, viewer: viewerLogin, activity, activityItems, pullStates, batchComment, labelledPulls, labelledBy, call };
}
