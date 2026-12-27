// A widget's data_source: the few read-only GitHub queries a widget may be fed, run here with `gh`. The widget's frame never calls
// the server or sees a token. The page asks for the answer and hands it to the frame.
import { cardOf, isLinkUrl, MOST_LINKS } from '../public/ui/link-rules.js';
import { isPullUrl } from '../public/ui/pull-url.js';
import { everySeconds, RETRY_SECONDS } from '../public/ui/widget-data-rules.js';
import { linkFacts } from './groups.mjs';
import { reasonOf } from './pulls.mjs';

const MOST_LABELS = 5;
const MOST_PULLS = 100;
const MOST_RUNS = 30;
const PULL_PAGES = 5;
// A branch with * is matched here, so only this many pages of the newest hundred runs are searched.
const RUN_PAGES = 3;
const JOB_PAGES = 3;
const TITLE_CHARS = 300;
const EARLY_MS = 5000;
const IDLE_MS = 60 * 60_000;
const KEPT_ANSWERS = 50;
const KEPT_RUNS = 200;

const REPO = /^[A-Za-z0-9][A-Za-z0-9-]{0,38}\/(?!\.{1,2}$)[A-Za-z0-9._-]{1,100}$/;
// A workflow's file name. It goes into the API path, so it holds no slash and cannot start with a dot.
const WORKFLOW = /^[A-Za-z0-9_][A-Za-z0-9._-]{0,99}\.ya?ml$/;
const BRANCH = /^[\w./*@#+=,-]{1,200}$/;
const LABEL = /^[^\x00-\x1f\x7f]{1,50}$/;

const PULLS_JQ = '[.[] | {number, title, url: .html_url, draft, head: .head.ref, labels: [.labels[].name], updated_at}]';
const RUNS_JQ = '[.workflow_runs[] | {id, name, display_title, head_branch, head_sha, event, status, conclusion, run_attempt, created_at, updated_at, html_url}]';
const JOBS_JQ = '[.jobs[] | {run_attempt, name, status, conclusion, started_at, completed_at, html_url}]';

const refuse = error => ({ error });
const fits = (value, shape) => typeof value === 'string' && shape.test(value);
const clip = title => String(title ?? '').slice(0, TITLE_CHARS);
const BAD_REPO = 'repo must be a repository as owner/name.';

// What each query takes, and how its fields are checked.
const QUERIES = {
  github_status: {
    fields: ['urls'],
    read({ urls }) {
      if (!Array.isArray(urls) || !urls.length) return refuse('github_status takes urls, a list of GitHub pull request or issue addresses.');
      if (urls.length > MOST_LINKS) return refuse(`github_status takes at most ${MOST_LINKS} urls.`);
      if (!urls.every(isLinkUrl)) return refuse('Every url must be like https://github.com/owner/repo/pull/N or https://github.com/owner/repo/issues/N.');
      return { urls: [...new Set(urls)] };
    },
  },
  github_pulls: {
    fields: ['repo', 'labels'],
    read({ repo, labels }) {
      if (!fits(repo, REPO)) return refuse(BAD_REPO);
      if (!Array.isArray(labels) || !labels.length || labels.length > MOST_LABELS || !labels.every(l => fits(l, LABEL))) {
        return refuse(`labels must be a list of 1 to ${MOST_LABELS} label names, each at most 50 characters.`);
      }
      return { repo, labels: [...new Set(labels)].sort() };
    },
  },
  github_actions: {
    fields: ['repo', 'workflow', 'branch', 'limit'],
    read({ repo, workflow, branch, limit = 10 }) {
      if (!fits(repo, REPO)) return refuse(BAD_REPO);
      if (!fits(workflow, WORKFLOW)) return refuse('workflow must be a workflow file name, such as ci.yml.');
      if (branch !== undefined && !fits(branch, BRANCH)) return refuse('branch must be a branch name, where * stands for any characters.');
      if (!Number.isInteger(limit) || limit < 1 || limit > MOST_RUNS) return refuse(`limit must be a whole number from 1 to ${MOST_RUNS}.`);
      return { repo, workflow, ...(branch !== undefined && { branch }), limit };
    },
  },
};

// A data_source as { source }, with its fields in a fixed order and the interval in range, or { error } saying why it is refused.
export function readSource(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return refuse('data_source must be an object with a query.');
  const { query, every_seconds: every } = value;
  if (typeof query !== 'string' || !Object.hasOwn(QUERIES, query)) return refuse(`data_source.query must be one of ${Object.keys(QUERIES).join(', ')}.`);
  const unknown = Object.keys(value).find(k => k !== 'query' && k !== 'every_seconds' && !QUERIES[query].fields.includes(k));
  if (unknown !== undefined) return refuse(`${query} takes no field named "${unknown.slice(0, 40)}".`);
  if (every !== undefined && !Number.isFinite(every)) return refuse('every_seconds must be a number.');
  const asked = QUERIES[query].read(value);
  return asked.error ? asked : { source: { query, ...asked, every_seconds: everySeconds(value) } };
}

// Whether a branch name fits a pattern where * stands for any characters. No regex, so a pattern with many stars costs nothing extra.
export function branchMatches(pattern, name) {
  if (!pattern.includes('*')) return name === pattern;
  const middle = pattern.split('*');
  const first = middle.shift();
  const last = middle.pop();
  const end = name.length - last.length;
  if (end < first.length || !name.startsWith(first) || !name.endsWith(last)) return false;
  let at = first.length;
  for (const part of middle) {
    const found = name.indexOf(part, at);
    if (found < 0 || found + part.length > end) return false;
    at = found + part.length;
  }
  return true;
}

// Why GitHub could not be read, in words that carry nothing gh printed.
function plainError(err) {
  const said = String(err?.stderr ?? '');
  if (err?.code === 'ENOENT') return 'gh was not found on this Mac.';
  if (err?.killed) return 'GitHub took too long to answer.';
  if (/HTTP 404/.test(said)) return 'GitHub found nothing there. Check the repository and workflow names.';
  if (/HTTP 401|gh auth login/.test(said)) return 'gh is not signed in to GitHub.';
  if (/HTTP (403|429)|rate limit/i.test(said)) return 'GitHub refused the request, perhaps because of a rate limit.';
  return 'GitHub could not be read.';
}

function attemptsOf(jobs) {
  const by = new Map();
  for (const { run_attempt: attempt, ...job } of jobs) {
    if (!by.has(attempt)) by.set(attempt, []);
    by.get(attempt).push(job);
  }
  return [...by].sort(([a], [b]) => a - b).map(([attempt, list]) => ({ attempt, jobs: list }));
}

// `pulls` is what makePulls gives. Its `call` runs gh under the same limit as the pages' own lookups.
export function makeWidgetData({ pulls, now = Date.now, log = console.error }) {
  // A list from GitHub's REST API, cut by `jq` to the fields a widget gets so it stays well under gh's output limit. Pages are read
  // until one comes back short, `enough` says so, or `most` have been read. -f keeps each value a plain string.
  async function list(path, jq, { params = [], size = 100, most = 1, enough = () => false }) {
    const all = [];
    for (let page = 1; page <= most; page++) {
      const fields = [...params, `per_page=${size}`, `page=${page}`].flatMap(field => ['-f', field]);
      const got = JSON.parse(await pulls.call(['api', '-X', 'GET', path, ...fields, '--jq', jq, '--hostname', 'github.com']));
      all.push(...got);
      if (got.length < size || enough(all)) break;
    }
    return all;
  }

  // A finished run's jobs stay as they are until it is run again, so they are kept and not asked for again.
  const finished = new Map();
  async function jobsOf(repo, run) {
    const key = `${repo}/${run.id}`;
    const stamp = `${run.run_attempt} ${run.updated_at}`;
    const known = finished.get(key);
    if (known?.stamp === stamp) return known.jobs;
    const jobs = await list(`repos/${repo}/actions/runs/${Number(run.id)}/jobs`, JOBS_JQ, { params: ['filter=all'], most: JOB_PAGES });
    if (run.status === 'completed') {
      finished.set(key, { stamp, jobs });
      while (finished.size > KEPT_RUNS) finished.delete(finished.keys().next().value);
    }
    return jobs;
  }

  const answers = {
    async github_status({ urls }) {
      let settling = false;
      const data = await Promise.all(urls.map(async url => {
        // Each address is looked up alone, since lookup() says settling for a whole batch.
        const got = await pulls.lookup([url]);
        // Settling also covers a last good answer standing in for one still being read.
        if (got.settling) settling = true;
        const link = got.found.get(url);
        const card = link && cardOf(link);
        const kind = isPullUrl(url) ? 'pull' : 'issue';
        if (!card) return { url, kind, title: null, state: null, facts: [], next: null, note: got.settling ? 'still being read' : 'could not be read' };
        return { url, kind, title: card.title, state: card.state.word, facts: linkFacts(link, card), next: card.next?.text ?? null };
      }));
      return { data, settling };
    },

    async github_pulls({ repo, labels }) {
      const wanted = new Set(labels.map(label => label.toLowerCase()));
      const open = await list(`repos/${repo}/pulls`, PULLS_JQ, { params: ['state=open'], most: PULL_PAGES });
      return open.filter(p => p.labels.some(label => wanted.has(label.toLowerCase()))).slice(0, MOST_PULLS).map(p => ({ ...p, title: clip(p.title) }));
    },

    async github_actions({ repo, workflow, branch, limit }) {
      const starred = !!branch?.includes('*');
      const matching = runs => runs.filter(run => !branch || branchMatches(branch, run.head_branch ?? ''));
      const runs = await list(`repos/${repo}/actions/workflows/${workflow}/runs`, RUNS_JQ, starred
        ? { most: RUN_PAGES, enough: all => matching(all).length >= limit }
        : { params: branch ? [`branch=${branch}`] : [], size: limit });
      const picked = matching(runs).slice(0, limit);
      const out = [];
      // Two runs at a time, so a long list leaves gh slots for the pages' own lookups.
      for (let i = 0; i < picked.length; i += 2) {
        out.push(...await Promise.all(picked.slice(i, i + 2).map(async run => ({ ...run, display_title: clip(run.display_title), attempts: attemptsOf(await jobsOf(repo, run)) }))));
      }
      return out;
    },
  };

  const told = new Set();
  async function answer(source, at) {
    try {
      const got = await answers[source.query](source);
      // github_status says when an address is still being read, so the answer is asked again soon. One that could not be read waits the interval.
      const { data, settling } = source.query === 'github_status' ? got : { data: got };
      return { data, at, ...(settling && { settling: true }) };
    } catch (err) {
      const why = `Could not read widget data (${source.query}): ${reasonOf(err)}`;
      if (!told.has(why) && told.size < KEPT_RUNS) {
        told.add(why);
        log(why);
      }
      return { error: plainError(err) };
    }
  }

  // Each source's last run, oldest asked for first. `done` is false while it is out.
  const kept = new Map();
  // Answers a source that readSource passed, with { data, at, settling? } or { error }. Callers within one interval, or while a run is out, share it.
  function read({ every_seconds: every, ...source }) {
    const key = JSON.stringify(source);
    const time = now();
    let entry = kept.get(key);
    // A little under the interval, so a page that asks on the interval gets a fresh run. An error or a settling answer is kept only until the retry.
    if (!entry || (entry.done && time - entry.at >= (entry.retry ? RETRY_SECONDS * 1000 : every * 1000 - EARLY_MS))) {
      const made = { at: time, done: false };
      made.answer = answer(source, time).then(got => {
        made.done = true;
        made.retry = !!(got.error || got.settling);
        return got;
      });
      entry = made;
    }
    entry.used = time;
    kept.delete(key);
    kept.set(key, entry);
    for (const [other, e] of kept) {
      if (other !== key && e.done && (time - e.used > IDLE_MS || kept.size > KEPT_ANSWERS)) kept.delete(other);
    }
    return entry.answer;
  }

  return { read };
}
