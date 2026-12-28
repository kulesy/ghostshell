// Run with `npm test`. A widget's data_source: what is refused, what each query gives from a stubbed gh, how answers are shared, and
// when the page asks again. The repository and everything in it are made up.
import test from 'node:test';
import assert from 'node:assert/strict';
import { branchMatches, makeWidgetData, readSource } from '../lib/widget-data.mjs';
import { everySeconds, startFeed } from '../public/ui/widget-data-rules.js';

const PR = 'https://github.com/octo/app/pull/1';
const ISSUE = 'https://github.com/octo/app/issues/2';
const status = { query: 'github_status', urls: [PR, ISSUE] };
const pullsSource = { query: 'github_pulls', repo: 'octo/app', labels: ['ready'] };
const actions = { query: 'github_actions', repo: 'octo/app', workflow: 'ci.yml' };

test('each query is read with its fields in order and its interval filled in', () => {
  assert.deepEqual(readSource({ ...status, urls: [PR, ISSUE, PR] }), { source: { query: 'github_status', urls: [PR, ISSUE], every_seconds: 60 } });
  assert.deepEqual(readSource({ every_seconds: 90, labels: ['b', 'a', 'b'], repo: 'octo/app', query: 'github_pulls' }),
    { source: { query: 'github_pulls', repo: 'octo/app', labels: ['a', 'b'], every_seconds: 90 } });
  assert.deepEqual(readSource(actions), { source: { ...actions, limit: 10, every_seconds: 60 } });
  assert.deepEqual(readSource({ ...actions, branch: 'swift-batch/*', limit: 30 }).source, { ...actions, branch: 'swift-batch/*', limit: 30, every_seconds: 60 });
});

test('anything outside the three shapes is refused with a reason', () => {
  const refused = [
    [undefined, /object/], [null, /object/], ['github_status', /object/], [[status], /object/], [{}, /query must be one of/],
    [{ query: 'github_secrets' }, /query must be one of/], [{ query: 'toString' }, /query must be one of/], [{ query: ['github_status'] }, /query must be one of/],
    [{ ...status, token: 'x' }, /no field named "token"/], [{ ...pullsSource, urls: [PR] }, /no field named "urls"/],
    [{ ...status, every_seconds: '60' }, /every_seconds/], [{ ...status, every_seconds: NaN }, /every_seconds/],
    [{ query: 'github_status' }, /urls/], [{ ...status, urls: [] }, /urls/], [{ ...status, urls: PR }, /urls/],
    [{ ...status, urls: Array.from({ length: 41 }, (_, i) => `https://github.com/octo/app/pull/${i + 1}`) }, /at most 40/],
    [{ ...status, urls: [PR, 'https://example.com/pull/1'] }, /Every url/], [{ ...status, urls: [`${PR}/files`] }, /Every url/], [{ ...status, urls: [7] }, /Every url/],
    [{ ...pullsSource, repo: 'octo' }, /owner\/name/], [{ ...pullsSource, repo: 'octo/..' }, /owner\/name/], [{ ...pullsSource, repo: 'octo/app/pulls' }, /owner\/name/],
    [{ ...pullsSource, repo: '../app' }, /owner\/name/], [{ ...pullsSource, repo: 'octo/app?x=1' }, /owner\/name/], [{ ...pullsSource, repo: ['octo/app'] }, /owner\/name/],
    [{ ...pullsSource, labels: [] }, /labels/], [{ ...pullsSource, labels: 'ready' }, /labels/], [{ ...pullsSource, labels: ['a', 'b', 'c', 'd', 'e', 'f'] }, /labels/],
    [{ ...pullsSource, labels: [''] }, /labels/], [{ ...pullsSource, labels: ['x'.repeat(51)] }, /labels/], [{ ...pullsSource, labels: ['a\nb'] }, /labels/], [{ ...pullsSource, labels: [1] }, /labels/],
    [{ ...actions, workflow: undefined }, /workflow/], [{ ...actions, workflow: '../ci.yml' }, /workflow/], [{ ...actions, workflow: 'a/ci.yml' }, /workflow/],
    [{ ...actions, workflow: '.ci.yml' }, /workflow/], [{ ...actions, workflow: 'ci.json' }, /workflow/], [{ ...actions, workflow: 'ci.yml?x=.yml' }, /workflow/],
    [{ ...actions, branch: '' }, /branch/], [{ ...actions, branch: 'a b' }, /branch/], [{ ...actions, branch: 'a&per_page=1' }, /branch/], [{ ...actions, branch: 'x'.repeat(201) }, /branch/], [{ ...actions, branch: 3 }, /branch/],
    [{ ...actions, limit: 0 }, /limit/], [{ ...actions, limit: 31 }, /limit/], [{ ...actions, limit: 2.5 }, /limit/], [{ ...actions, limit: '5' }, /limit/],
  ];
  for (const [value, why] of refused) {
    const got = readSource(value);
    assert.match(got.error ?? '', why, JSON.stringify(value));
    assert.equal(got.source, undefined);
  }
});

test('the interval is 60 seconds unless asked, and stays between 30 and 3600', () => {
  for (const [asked, got] of [[undefined, 60], [1, 30], [-5, 30], [30, 30], [45.4, 45], [3600, 3600], [999999, 3600], ['90', 60], [Infinity, 60]]) {
    assert.equal(everySeconds({ every_seconds: asked }), got, String(asked));
  }
  assert.equal(readSource({ ...status, every_seconds: 5 }).source.every_seconds, 30);
});

test('a branch pattern takes * for any characters, and matches exactly without one', () => {
  const yes = [['main', 'main'], ['swift-batch/*', 'swift-batch/mac-1-2'], ['*', ''], ['*-iphone', 'a-iphone'], ['a*b*c', 'a-b-c'], ['a*a', 'aa'], ['*x*y*', 'xy']];
  const no = [['main', 'main2'], ['swift-batch/*', 'swift-batch'], ['a*a', 'a'], ['a*b*c', 'a-c'], ['a*bc*c', 'abc'], ['x*', 'ax'], ['Main', 'main']];
  for (const [pattern, name] of yes) assert.equal(branchMatches(pattern, name), true, `${pattern} ${name}`);
  for (const [pattern, name] of no) assert.equal(branchMatches(pattern, name), false, `${pattern} ${name}`);
  assert.equal(branchMatches(`${'*a'.repeat(99)}*b`, 'a'.repeat(5000)), false);
});

// A gh that answers each REST path from `rest`, one page at a time, and notes each call.
function stub(rest, links = {}) {
  const calls = [];
  const fields = args => args.flatMap((a, i) => (args[i - 1] === '-f' ? [a] : []));
  const pulls = {
    async call(args) {
      calls.push(args);
      const answer = rest[args[3]];
      if (answer instanceof Error) throw answer;
      const got = Object.fromEntries(fields(args).map(f => f.split('=')));
      const list = typeof answer === 'function' ? answer(got) : answer ?? [];
      const size = Number(got.per_page);
      return JSON.stringify(list.slice((got.page - 1) * size, got.page * size));
    },
    async lookup([url]) {
      // A link with `stale: true` stands in as the last good answer while its refresh is still out.
      return { found: new Map(links[url] ? [[url, links[url]]] : []), settling: links[url] === null || !!links[url]?.stale };
    },
  };
  return { calls, pulls, fields };
}

const ask = (data, value) => data.read(readSource(value).source);
const RUNS = 'repos/octo/app/actions/workflows/ci.yml/runs';
const run = (id, branch, extra = {}) => ({ id, name: 'CI', display_title: `Run ${id}`, head_branch: branch, head_sha: 'abc', event: 'push', status: 'completed', conclusion: 'success', run_attempt: 1, created_at: 'c', updated_at: 'u', html_url: `h${id}`, ...extra });
const job = (attempt, name) => ({ run_attempt: attempt, name, status: 'completed', conclusion: 'success', started_at: 's', completed_at: 'd', html_url: 'j' });

test('github_pulls gives the open pull requests that carry any of the labels, whatever their case', async () => {
  const pull = (number, ...labels) => ({ number, title: 'T'.repeat(400), url: `u${number}`, draft: false, head: `b${number}`, labels, updated_at: 'at' });
  const { pulls, calls } = stub({ 'repos/octo/app/pulls': [pull(1, 'Ready'), pull(2, 'other'), pull(3, 'x', 'failed')] });
  const { data, at } = await ask(makeWidgetData({ pulls, now: () => 500 }), { ...pullsSource, labels: ['ready', 'failed'] });
  assert.deepEqual(data.map(p => [p.number, p.head, p.title.length]), [[1, 'b1', 300], [3, 'b3', 300]]);
  assert.equal(at, 500);
  assert.deepEqual(calls[0].slice(0, 4), ['api', '-X', 'GET', 'repos/octo/app/pulls']);
  assert.deepEqual(calls[0].slice(-2), ['--hostname', 'github.com']);
  assert.ok(calls[0].includes('state=open') && !calls[0].includes('-F'));
});

test('github_actions gives the runs on matching branches with each attempt\'s jobs, and asks for a finished run\'s jobs once', async () => {
  let time = 0;
  const { pulls, calls } = stub({
    [RUNS]: [run(3, 'swift-batch/mac-9', { run_attempt: 2, status: 'in_progress', conclusion: null }), run(2, 'main'), run(1, 'swift-batch/iphone-8'), run(4, null)],
    'repos/octo/app/actions/runs/3/jobs': [job(2, 'mac'), job(1, 'mac'), job(1, 'linux')],
    'repos/octo/app/actions/runs/1/jobs': [job(1, 'iphone')],
  });
  const data = makeWidgetData({ pulls, now: () => time });
  const source = { ...actions, branch: 'swift-batch/*' };
  const got = (await ask(data, source)).data;
  assert.deepEqual(got.map(r => [r.id, r.attempts.map(a => [a.attempt, a.jobs.map(j => j.name)])]), [[3, [[1, ['mac', 'linux']], [2, ['mac']]]], [1, [[1, ['iphone']]]]]);
  assert.equal(got[0].attempts[0].jobs[0].run_attempt, undefined);
  assert.ok(calls.filter(a => a[3].endsWith('/jobs')).every(a => a.includes('filter=all')));
  time = 60_000;
  await ask(data, source);
  assert.deepEqual(calls.filter(a => a[3].endsWith('/jobs')).map(a => a[3].split('/').at(-2)), ['3', '1', '3']);
});

test('an exact branch is asked of GitHub, and a starred one is searched page by page until the limit is met', async () => {
  const many = Array.from({ length: 250 }, (_, i) => run(1000 - i, i === 150 ? 'topic/a' : 'main'));
  const { pulls, calls } = stub({ [RUNS]: many });
  const data = makeWidgetData({ pulls });
  await ask(data, { ...actions, branch: 'main', limit: 2 });
  assert.ok(calls[0].includes('branch=main') && calls[0].includes('per_page=2'));
  calls.length = 0;
  const got = (await ask(data, { ...actions, branch: 'topic/*', limit: 1 })).data;
  assert.deepEqual(got.map(r => r.id), [850]);
  assert.equal(calls.filter(a => a[3] === RUNS).length, 2);
  calls.length = 0;
  await ask(data, { ...actions, branch: 'none/*' });
  assert.equal(calls.length, 3);
});

test('github_status gives each address as an object, and says so when one is not read', async () => {
  const links = {
    [PR]: { kind: 'pull', url: PR, title: 'Fix it', repo: 'octo/app', number: 1, state: 'open', mine: true, asked: false, requested: 0, review: 'approved', checks: 'passing', conflicts: false, clean: true, threads: 2 },
    [ISSUE]: null,
  };
  const { pulls } = stub({}, links);
  const gone = 'https://github.com/octo/app/issues/3';
  const [first, second, third] = (await ask(makeWidgetData({ pulls }), { ...status, urls: [PR, ISSUE, gone] })).data;
  assert.deepEqual([first.url, first.kind, first.title, first.state], [PR, 'pull', 'Fix it', 'Open']);
  assert.deepEqual(first.facts, ['Review: Approved', 'Checks: Passing', 'Merges cleanly', '2 unresolved threads', 'No reviewers requested']);
  assert.equal(typeof first.next, 'string');
  assert.deepEqual(second, { url: ISSUE, kind: 'issue', title: null, state: null, facts: [], next: null, note: 'still being read' });
  assert.equal(third.note, 'could not be read');
});

test('a failure is a short plain reason with nothing gh printed, and is logged once', async () => {
  const fail = (extra, message = 'Command failed: gh api secret') => Object.assign(new Error(message), extra);
  const cases = [
    [fail({ stderr: 'gh: Not Found (HTTP 404)\nsecret' }), /found nothing/], [fail({ stderr: 'HTTP 401: Bad credentials token=secret' }), /not signed in/],
    [fail({ stderr: 'API rate limit exceeded secret' }), /rate limit/], [fail({ code: 'ENOENT' }), /gh was not found/], [fail({ killed: true }), /too long/],
    [fail({ stderr: 'something secret' }), /^GitHub could not be read\.$/],
  ];
  for (const [err, why] of cases) {
    const logged = [];
    const { pulls } = stub({ 'repos/octo/app/pulls': err });
    let time = 0;
    const data = makeWidgetData({ pulls, now: () => time, log: line => logged.push(line) });
    const got = await ask(data, pullsSource);
    assert.deepEqual(Object.keys(got), ['error']);
    assert.match(got.error, why);
    assert.doesNotMatch(got.error, /secret/);
    time = 120_000;
    await ask(data, pullsSource);
    assert.equal(logged.length, 1);
  }
});

test('callers within the interval, and callers while a run is out, share one run', async () => {
  let time = 1000;
  const { pulls, calls } = stub({ 'repos/octo/app/pulls': [] });
  let release;
  const gate = new Promise(resolve => { release = resolve; });
  const inner = pulls.call;
  pulls.call = async args => { await gate; return inner(args); };
  const data = makeWidgetData({ pulls, now: () => time });
  const first = ask(data, pullsSource);
  time += 600_000;
  const second = ask(data, pullsSource);
  release();
  assert.equal(await first, await second);
  assert.equal(calls.length, 1, 'a run that is out is joined, however long it takes');

  time = 1000 + 700_000;
  await ask(data, pullsSource);
  assert.equal(calls.length, 2);
  time += 54_000;
  assert.equal((await ask(data, pullsSource)).at, 701_000, 'still inside the interval');
  assert.equal(calls.length, 2);
  time += 2000;
  await ask(data, pullsSource);
  assert.equal(calls.length, 3, 'a little before the interval ends, so a page asking on it gets a fresh run');

  time += 56_000;
  await ask(data, { ...pullsSource, every_seconds: 600 });
  assert.equal(calls.length, 3, 'each caller judges the age by its own interval');
  await ask(data, { ...pullsSource, labels: ['other'] });
  assert.equal(calls.length, 4);
});

test('only the last fifty answers are kept, and one not asked for in an hour is dropped', async () => {
  let time = 0;
  const { pulls, calls } = stub({});
  const data = makeWidgetData({ pulls, now: () => time });
  const of = label => ({ ...pullsSource, labels: [label], every_seconds: 3600 });
  for (let i = 0; i <= 50; i++) await ask(data, of(`l${i}`));
  await ask(data, of('l50'));
  await ask(data, of('l49'));
  assert.equal(calls.length, 51);
  await ask(data, of('l0'));
  assert.equal(calls.length, 52, 'the oldest went to make room');
  time = 3_600_001;
  await ask(data, of('new'));
  time = 0;
  await ask(data, of('l50'));
  assert.equal(calls.length, 54);
});

test('an error or a settling answer is kept only ten seconds, whatever the interval', async () => {
  const link = { kind: 'issue', url: ISSUE, title: 'Bug', repo: 'octo/app', number: 2, state: 'open' };
  const cases = [
    [{ 'repos/octo/app/pulls': new Error('no') }, {}, pullsSource],
    [{}, { [ISSUE]: null }, { query: 'github_status', urls: [ISSUE] }],
  ];
  for (const [rest, links, source] of cases) {
    let time = 0;
    const { pulls } = stub(rest, links);
    const data = makeWidgetData({ pulls, now: () => time, log: () => {} });
    const of = () => ask(data, { ...source, every_seconds: 3600 });
    const first = await of();
    assert.equal(first.settling, source.query === 'github_status' ? true : undefined);
    time = 9_999;
    assert.equal(await of(), first);
    time = 10_000;
    assert.notEqual(await of(), first);
  }
  let time = 0;
  const data = makeWidgetData({ pulls: stub({}, { [ISSUE]: link }).pulls, now: () => time });
  const of = () => ask(data, { query: 'github_status', urls: [ISSUE], every_seconds: 3600 });
  const first = await of();
  assert.equal(first.settling, undefined);
  time = 60_000;
  assert.equal(await of(), first, 'a read answer is kept for the interval');
  time = 0;
  const refreshing = makeWidgetData({ pulls: stub({}, { [ISSUE]: { ...link, stale: true } }).pulls, now: () => time });
  const last = await ask(refreshing, { query: 'github_status', urls: [ISSUE], every_seconds: 3600 });
  assert.equal(last.data[0].title, 'Bug');
  assert.equal(last.settling, true, 'a last good answer standing in for a refresh is asked again soon');
  time = 10_000;
  assert.notEqual(await ask(refreshing, { query: 'github_status', urls: [ISSUE], every_seconds: 3600 }), last);
  time = 0;
  const gone = makeWidgetData({ pulls: stub({}, {}).pulls, now: () => time });
  const unread = await ask(gone, { query: 'github_status', urls: [ISSUE], every_seconds: 3600 });
  assert.equal(unread.data[0].note, 'could not be read');
  assert.equal(unread.settling, undefined);
  time = 60_000;
  assert.equal(await ask(gone, { query: 'github_status', urls: [ISSUE], every_seconds: 3600 }), unread, 'an address that could not be read waits the interval');
});

// A document whose visibility a test turns, and timers it runs by hand.
function page() {
  let turned = null;
  const timers = new Map();
  let id = 0;
  const doc = { visibilityState: 'visible', addEventListener: (type, fn) => { turned = fn; }, removeEventListener: (type, fn) => { if (turned === fn) turned = null; } };
  return {
    doc, timers,
    wait: (fn, ms) => { timers.set(++id, { fn, ms }); return id; },
    clear: key => timers.delete(key),
    turn: state => { doc.visibilityState = state; turned?.(); },
    async tick() { const [key, { fn }] = [...timers][0]; timers.delete(key); await fn(); },
  };
}
const settle = () => new Promise(resolve => setImmediate(resolve));

test('the page asks at once and on the interval, pauses while hidden, and stops when told', async () => {
  const p = page();
  const sent = [];
  let asks = 0;
  const stop = startFeed({
    ask: async () => { if (++asks === 2) throw new Error('offline'); return { data: asks }; },
    send: got => sent.push(got), everyMs: 30_000, doc: p.doc, wait: p.wait, clear: p.clear,
  });
  await settle();
  assert.deepEqual(sent, [{ data: 1 }]);
  assert.deepEqual([...p.timers.values()].map(t => t.ms), [30_000]);
  await p.tick();
  assert.deepEqual(sent.at(-1), { error: 'offline' });
  assert.deepEqual([...p.timers.values()].map(t => t.ms), [10_000], 'a failure is asked again soon');
  p.turn('hidden');
  assert.equal(p.timers.size, 0);
  p.turn('visible');
  await settle();
  assert.equal(asks, 3);
  assert.equal(p.timers.size, 1);
  stop();
  assert.equal(p.timers.size, 0);
  p.turn('visible');
  await settle();
  assert.equal(asks, 3);
});

test('the page asks again soon while an answer is settling, then goes back to the interval', async () => {
  const p = page();
  let asks = 0;
  const stop = startFeed({ ask: async () => ({ data: [], at: 1, ...(++asks === 1 && { settling: true }) }), send: () => {}, everyMs: 3_600_000, doc: p.doc, wait: p.wait, clear: p.clear });
  await settle();
  assert.deepEqual([...p.timers.values()].map(t => t.ms), [10_000]);
  await p.tick();
  assert.deepEqual([...p.timers.values()].map(t => t.ms), [3_600_000]);
  stop();
});

test('a page that starts hidden asks when it shows, and an answer after the stop goes nowhere', async () => {
  const p = page();
  p.doc.visibilityState = 'hidden';
  const sent = [];
  let answer;
  let asks = 0;
  const stop = startFeed({ ask: () => { asks++; return new Promise(resolve => { answer = resolve; }); }, send: got => sent.push(got), everyMs: 1, doc: p.doc, wait: p.wait, clear: p.clear });
  await settle();
  assert.equal(asks, 0);
  p.turn('visible');
  p.turn('hidden');
  p.turn('visible');
  assert.equal(asks, 1, 'one ask is out at a time');
  stop();
  answer({ data: 1 });
  await settle();
  assert.deepEqual(sent, []);
  assert.equal(p.timers.size, 0);
});
