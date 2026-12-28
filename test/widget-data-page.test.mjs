// Run with `npm test`. A widget's data_source in the real page against the real server and a fake gh: the page fetches the answer and
// the frame's onData gets it. The frame cannot be read from outside, so the widget shows what it got as a link it asks to open. It
// needs Playwright's Chromium headless shell, and skips with a reason that names where it looked when there is none.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { findChromium, launch, notFound } from './browser.mjs';
import { PASSWORD, signIn, start } from './harness.mjs';

const chromium = findChromium();
const skip = chromium ? false : notFound();
let app;
let browser;

const CODE = `<p>Reading GitHub</p><script>onData((pulls, { error }) => openLink('https://example.com/got/' + (error ? 'error' : pulls[0].number)))</script>`;
const PULL = { number: 4, title: 'Fix', url: 'https://github.com/octo/app/pull/4', draft: false, head: 'fix', labels: ['ready'], updated_at: '2026-01-01T00:00:00Z' };

before(async () => {
  if (skip) return;
  app = await start({ sessions: [{ id: 'live', title: 'live' }], claude: true, gh: true });
  fs.writeFileSync(path.join(app.home, 'gh-state.json'), JSON.stringify({ rest: { 'repos/octo/app/pulls': [PULL] } }));
  const file = path.join(app.home, '.claude', 'projects', '-test-folder', 'live.jsonl');
  const input = { title: 'live', widget_code: CODE, data_source: { query: 'github_pulls', repo: 'octo/app', labels: ['ready'] } };
  fs.appendFileSync(file, `${JSON.stringify({ type: 'assistant', message: { id: 'm-live', role: 'assistant', content: [{ type: 'tool_use', id: 'tool-live', name: 'mcp__capcom__show_widget', input }] } })}\n`);
  const old = (Date.now() - 600_000) / 1000;
  fs.utimesSync(file, old, old);
  await signIn(app);
  browser = await launch(chromium);
});

after(async () => {
  await browser?.close();
});

test('a widget with a data_source is handed the answer the server read', { skip, timeout: 40_000 }, async t => {
  const page = await browser.open(`${app.origin}/#/s/live`);
  t.after(() => page.close());
  await page.until(`!!document.querySelector('#password')`, 10_000);
  await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
  await page.click('.gate-actions button[type=submit]');
  await page.until(`!!document.querySelector('.list-foot')`, 10_000);
  await page.evaluate(`location.hash = '#/s/live'`);
  await page.until(`document.querySelector('.widget-ask-url')?.textContent === 'https://example.com/got/4'`, 10_000);
  assert.deepEqual(page.problems, []);
});
