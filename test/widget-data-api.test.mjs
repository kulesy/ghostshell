// Run with `npm test`. The route that answers a widget's data_source, over HTTP against the real server and a fake gh that never leaves
// the machine: who may ask, what is refused before gh runs, and the shape of an answer.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { as, request, signIn, start } from './harness.mjs';
import { jsonLines } from './json-lines.mjs';

const source = { query: 'github_pulls', repo: 'octo/app', labels: ['ready'] };
const state = (s, value) => fs.writeFileSync(path.join(s.home, 'gh-state.json'), JSON.stringify(value));
const ghCalls = s => (fs.existsSync(s.ghLog) ? jsonLines(s.ghLog) : []);
const post = (s, headers, json = { source }) => request(s, 'POST', '/api/widget-data', { headers: { connection: 'close', ...headers }, json });

async function ready() {
  const s = await start({ sessions: [{ id: 'top', title: 'Top', ago: 5 }], gh: true });
  const { token } = await signIn(s);
  return { s, owner: { ...as(token), origin: s.origin } };
}

test('only a signed-in page of this host is answered, and nothing is run for anyone else', async () => {
  const { s, owner } = await ready();
  assert.equal((await post(s, { origin: s.origin })).status, 401);
  assert.equal((await post(s, { ...owner, origin: 'https://evil.example' })).status, 403);
  const { origin, ...unnamed } = owner;
  assert.equal((await post(s, unnamed)).status, 403, 'no Origin');
  assert.equal((await post(s, { ...owner, 'sec-fetch-site': 'cross-site' })).status, 403);
  assert.equal((await request(s, 'GET', '/api/widget-data', { headers: owner })).status, 404);
  assert.deepEqual(ghCalls(s), []);
});

test('a source outside the allowed shapes is a 400 that says why, and gh is not run', async () => {
  const { s, owner } = await ready();
  for (const json of [{}, { source: 'x' }, { source: { query: 'github_api', path: 'user' } }, { source: { ...source, repo: 'octo/app/../../user' } }]) {
    const res = await post(s, owner, json);
    assert.equal(res.status, 400, JSON.stringify(json));
    assert.ok(res.body().error);
  }
  assert.deepEqual(ghCalls(s), []);
});

test('a good source answers its data and when it was read, and a repeat ask runs gh no more', async () => {
  const { s, owner } = await ready();
  const pull = { number: 4, title: 'Fix', url: 'https://github.com/octo/app/pull/4', draft: false, head: 'fix', labels: ['ready'], updated_at: '2026-01-01T00:00:00Z' };
  state(s, { rest: { 'repos/octo/app/pulls': [pull] } });
  const res = await post(s, owner);
  assert.equal(res.status, 200);
  assert.deepEqual(res.body().data, [pull]);
  assert.equal(typeof res.body().at, 'number');
  assert.deepEqual((await post(s, owner)).body(), res.body());
  assert.equal(ghCalls(s).length, 1);
});

test('a gh that fails is a 200 with a plain error and nothing gh printed', async () => {
  const { s, owner } = await ready();
  state(s, { fail: true });
  const res = await post(s, owner);
  assert.deepEqual([res.status, res.body()], [200, { error: 'GitHub could not be read.' }]);
});
