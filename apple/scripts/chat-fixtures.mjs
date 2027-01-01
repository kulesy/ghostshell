// A stub server for the chat screenshots. It answers sign-in, the session list, the messages route and a session's event stream with fixed
// chats, because a rich chat, a reply still streaming and a very long chat can't be had on demand from a scratch server.
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { openEvents } from './sse.mjs';
import { LINK_REPLY, linksAnswer } from './link-fixtures.mjs';

const VENDOR = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', '..', 'public', 'vendor');
const NOW = Date.now();
const iso = minutesAgo => new Date(NOW - minutesAgo * 60_000).toISOString();
// The start of today shows as the same time in every run.
const MIDNIGHT = new Date(new Date(NOW).setHours(0, 0, 0, 0)).toISOString();
const PAGE = 120;

const user = (text, at) => ({ kind: 'user', text, at: iso(at) });
const reply = (id, text, at) => ({ kind: 'assistant', msgId: id, text, at: iso(at) });
const tool = (id, name, summary, input, output, status = 'ok') => [
  { kind: 'tool', id, name, summary, input, status: 'pending' },
  { kind: 'result', toolId: id, status, output },
];


const showWidget = (id, title, code) => tool(id, 'mcp__capcom__show_widget', title, { title, widget_code: code }, 'Widget shown.');

const BARS = [['North', 144, 'c-blue'], ['South', 106, 'c-teal'], ['East', 77, 'c-amber'], ['West', 120, 'c-purple']];
const CHART = `<svg viewBox="0 0 680 220" xmlns="http://www.w3.org/2000/svg" role="img">
  <text class="th" x="24" y="34" font-size="16">Q4 revenue by region</text>
  ${BARS.map(([name, v, c], i) => `<g class="${c}"><rect x="${24 + i * 160}" y="${196 - v}" width="120" height="${v}" rx="8"/><text class="t" x="${84 + i * 160}" y="${186 - v + 28}" text-anchor="middle" font-size="14">${name}</text><text class="ts" x="${84 + i * 160}" y="${186 - v + 48}" text-anchor="middle" font-size="12">${v}k</text></g>`).join('\n  ')}
</svg>`;

const BUTTONS = `<div style="padding:16px;display:grid;gap:12px">
  <h3 style="margin:0;font-size:16px"><i class="ti ti-chart-bar"></i> Next steps</h3>
  <p style="margin:0;color:var(--text-secondary)">Pick one and I will carry on from there.</p>
  <div style="display:flex;gap:8px;flex-wrap:wrap">
    <button id="go" onclick="sendPrompt('Break Q4 down by region')">Show Q4 by region</button>
    <a href="https://example.com/report">Open the full report</a>
  </div>
  <p id="probe" style="margin:0;font:12px var(--font-mono, monospace)"></p>
</div>
<script>
  let top_ = 'readable';
  try { void top.document.title; } catch (e) { top_ = 'blocked'; }
  probe.textContent = 'webkit: ' + typeof window.webkit + ', top: ' + top_;
</script>`;

const ASKING = `<div style="padding:16px;display:grid;gap:8px">
  <h3 style="margin:0;font-size:16px">A widget that sends on its own</h3>
  <p style="margin:0;color:var(--text-secondary)">Nothing was clicked, so the app asks first.</p>
</div>
<script>setTimeout(() => sendPrompt('Delete the temp folder'), 900);</script>`;

const RICH_REPLY = `The test fails because it starts the upload before the server has finished its setup. Three things stand out:

## What I found

- The \`uploadFile\` helper does not wait for the \`ready\` event, so about **one run in five** loses the race.
- The retry in \`waitForServer\` stops after *one* attempt, see [the docs](https://example.com/docs/retries).
- Nothing clears the temp folder, so a second run can read the first run's file.

~~Raising the timeout~~ would only hide it. This is the fix:

\`\`\`js
async function uploadFile(path) {
  await server.ready();
  const body = await fs.readFile(path);
  return fetch(url, { method: 'PUT', body });
}
\`\`\`

| File | Change | Lines |
| --- | --- | --- |
| \`upload.test.js\` | wait for ready | 3 |
| \`helpers.js\` | retry up to 5 times | 12 |

> The retry count is a guess. Say if you want it read from the config.`;

const FINAL_REPLY = `All 14 tests pass, and I ran the upload test 30 times with no failure.

1. The helper waits for \`ready\` now.
2. The retry makes five attempts.
3. The temp folder is cleared after each run.`;

function richItems() {
  const items = [
    user('Why is the upload test flaky? It fails about one run in five.', 52),
    { kind: 'thinking', msgId: 'm1', text: 'The test starts the upload right after the server is created. If setup has not finished, the first request gets refused. I should read the helper and the test before saying so.', at: iso(51) },
    ...tool('r1', 'Read', 'upload.test.js', { file_path: 'test/upload.test.js' }, "import { uploadFile } from './helpers.js';\n\ntest('uploads a file', async () => {\n  const res = await uploadFile('fixtures/a.txt');\n  expect(res.status).toBe(200);\n});"),
    ...tool('r2', 'Read', 'helpers.js', { file_path: 'test/helpers.js' }, 'export async function uploadFile(path) {\n  const body = await fs.readFile(path);\n  return fetch(url, { method: "PUT", body });\n}'),
    ...tool('g1', 'Grep', 'ready', { pattern: 'ready', path: 'test' }, 'test/server.js:14:  emit("ready")'),
    reply('m2', RICH_REPLY, 49),
    ...tool('e1', 'Edit', 'helpers.js', { file_path: 'test/helpers.js', old_string: 'export async function uploadFile(path) {\n  const body', new_string: 'export async function uploadFile(path) {\n  await server.ready();\n  const body' }, 'The file test/helpers.js has been updated.'),
    ...tool('b1', 'Bash', 'npm test -- upload', { command: 'npm test -- upload', description: 'Run the upload test' }, ' PASS  test/upload.test.js\n  uploads a file (41 ms)\n\nTests: 1 passed, 1 total'),
    ...tool('b2', 'Bash', 'git push', { command: 'git push' }, 'fatal: no upstream branch', 'failed'),
    ...tool('a1', 'Agent', 'Look for other races', { description: 'Look for other races', subagent_type: 'Explore', prompt: 'Find other tests that start work before the server is ready.' }, 'Two other tests do the same.'),
    { kind: 'system', title: 'Conversation compacted', text: 'Earlier messages were summarised to save room.', at: iso(30) },
    { kind: 'model', model: 'claude-sonnet-5-5', at: iso(29) },
    reply('m3', FINAL_REPLY, 20),
    user('Thanks. Can you add a note to the changelog?', 5),
    reply('m4', 'Done. I added **one line** under `Fixed` in `CHANGELOG.md`.', 4),
  ];
  return items;
}

function longItems() {
  const items = [];
  for (let i = 1; i <= 600; i++) {
    items.push(user(`Question ${i}: what does step ${i} of the migration do?`, 900 - i));
    items.push(reply(`m${i}`, `Step ${i} renames the \`items_${i}\` column and fills it from the old one.\n\n- It runs in a transaction.\n- It can be undone with \`down\`.`, 900 - i - 0.5));
  }
  return items;
}

const STREAM_TEXT = `them out now.

## First, the helper

It waits for the **ready** event before it sends anything, so the first request is never refused.

\`\`\`js
await server.ready();
\`\`\`

## Second, the retry

The retry makes five attempts with a short pause between them. That covers the slow runners without hiding a real failure, because the sixth refusal still fails the test.

## Third, the clean up

The temp folder is cleared after each run so a second run cannot read the first run's file. `.split(' ');

const TERM_REPLY = `Run the tests first, then the build. Both blocks have a Run button. The notes are in [NOTES.md](/work/example/NOTES.md).

\`\`\`bash
npm test -- upload
\`\`\`

\`\`\`bash
npm run build && echo built
\`\`\`

A console block runs only its command lines, which are marked, and a long one wraps so none of it is out of sight:

\`\`\`console
$ docker run --rm -it -v "$PWD":/work -w /work -e NODE_ENV=production -e API_URL=https://example.com/api/v1/things node:20 npm run build -- --mode production --sourcemap
vite v5.4.0 building for production...
$ npm test -- upload \\
  --reporter=spec
\`\`\`

This one holds a hidden character, so its Run button stays off:

\`\`\`sh
echo hello\u200B
\`\`\`

And this one is not a command:

\`\`\`js
await server.ready();
\`\`\``;

function termItems() {
  if (process.env.GSSHAPE) {
    const blocks = Array.from({ length: 8 }, (_, i) => `Block ${i} runs a command and its output is long enough to wrap here.\n\n\`\`\`bash\nnpm test -- upload\n\`\`\``).join('\n\n');
    return [reply('t1', process.env.GSSHAPE === 'term' ? TERM_REPLY : blocks, 6), user('And again', 5)];
  }
  return [
    user('Run the upload test and show me what the build says.', 6),
    reply('t1', TERM_REPLY, 5),
  ];
}

// The runs the terminal panel opens with: a long one, a failed one in colour, and one still running.
function termRuns() {
  const lines = Array.from({ length: 2500 }, (_, i) => `build step ${i + 1}: compiled module-${i + 1}.js in ${(i * 7) % 90 + 10} ms\n`);
  const chunks = [];
  for (let i = 0; i < lines.length; i += 250) chunks.push({ stream: 'out', text: lines.slice(i, i + 250).join('') });
  chunks.push({ stream: 'out', text: 'done: 2500 modules, a very long final line that wraps because it runs on well past the edge of the panel, with a path /work/example/dist/assets/index-3f9a1c.js and then some more words\n' });
  const base = { cwd: '/work/example', source: 'panel', signal: null, stopped: false, truncated: false, delivered: null };
  return [
    { ...base, id: 'r1', command: 'npm run build', startedAt: NOW - 400_000, endedAt: NOW - 392_000, exitCode: 0, running: false, output: chunks },
    { ...base, id: 'r2', command: 'npm test', startedAt: NOW - 200_000, endedAt: NOW - 197_800, exitCode: 1, running: false, output: [
      { stream: 'out', text: '\x1b[1mRunning 14 tests\x1b[0m\n\x1b[44;97m INFO \x1b[0m using \x1b[4mtest/upload.test.js\x1b[0m\n\x1b[32m\u2713\x1b[0m uploads a file \x1b[90m(41 ms)\x1b[0m\n\x1b[32m\u2713\x1b[0m retries five times\n\x1b[31m\u2717 clears the temp folder\x1b[0m\n  \x1b[33mwarning:\x1b[0m folder still held \x1b[38;5;208m(orange)\x1b[0m \x1b[38;2;80;160;255m(rgb)\x1b[0m \x1b[3mitalic\x1b[0m \x1b[7minverse\x1b[0m\n' },
      { stream: 'err', text: "Error: ENOTEMPTY: directory not empty, rmdir 'tmp/run-1'\n" },
    ] },
    { ...base, id: 'r3', command: 'npm run dev', startedAt: Date.now() - 95_000, endedAt: null, exitCode: null, running: true, output: [
      { stream: 'out', text: '> example@1.0.0 dev\n> vite\n\n  \u001b[32m\u001b[1mVITE\u001b[0m v5.4.0  \u001b[2mready in\u001b[0m \u001b[1m312 ms\u001b[0m\n\n  \u001b[32m\u279c\u001b[0m  \u001b[1mLocal\u001b[0m:   \u001b[36mhttp://localhost:5173/\u001b[0m\n' },
    ] },
  ];
}

// The commands run with `!` in the bash chats. A run starts no later than the transcript's item for it, and the live one has no item yet.
const lintOut = '\x1b[1m> example@1.0.0 lint\x1b[0m\n\x1b[32m\u2713\x1b[0m 42 files checked\n\x1b[33mwarning:\x1b[0m 2 unused variables in src/upload.js\n';
const testOut = '\x1b[1mRunning 14 tests\x1b[0m\n\x1b[32m\u2713\x1b[0m uploads a file \x1b[90m(41 ms)\x1b[0m\n\x1b[31m\u2717 clears the temp folder\x1b[0m\n';
const testErr = "Error: ENOTEMPTY: directory not empty, rmdir 'tmp/run-1'\n";
const buildOut = Array.from({ length: 260 }, (_, i) => `build step ${i + 1}: compiled module-${i + 1}.js in ${(i * 7) % 90 + 10} ms\n`).join('');
const devOut = '> example@1.0.0 dev\n> vite\n\n  \u001b[32m\u001b[1mVITE\u001b[0m v5.4.0  \u001b[2mready in\u001b[0m \u001b[1m312 ms\u001b[0m\n\n  \u001b[32m\u279c\u001b[0m  \u001b[1mLocal\u001b[0m:   \u001b[36mhttp://localhost:5173/\u001b[0m\n';
const bash = (command, stdout, stderr, at) => ({ kind: 'bash', command, stdout, stderr, at: iso(at) });
const bang = (id, command, minutesAgo, took, exitCode, output) => ({ id, command, cwd: '/work/example', source: 'bang', signal: null, stopped: false, truncated: false, delivered: null,
  startedAt: NOW - minutesAgo * 60_000, endedAt: took === null ? null : NOW - minutesAgo * 60_000 + took, exitCode, running: took === null, output });

// The runs the terminal of a chat holds: its own when it has some, the panel's three otherwise.
const runsOf = chat => (chat.runs ? chat.runs() : termRuns());

function chats() {
  const rich = richItems();
  const long = longItems();
  return {
    rich: { title: 'Fix the flaky upload test', items: rich },
    stream: { title: 'Plan the retry change', items: [user('Write out the fix for the upload race.', 3), reply('s0', 'Yes. I will lay it out in three parts.', 2.5), user('Go on, I am ready.', 1)], streaming: true },
    long: { title: 'Walk through the migration', items: long },
    empty: { title: 'A chat with nothing in it yet', items: [] },
    term: { title: 'Check the build output', items: termItems(), terminal: true, fileLinks: true },
    widgets: { title: 'Revenue by region', items: [
      user('Show me Q4 revenue by region.', 12),
      reply('w1', 'Here is the breakdown. North leads and East is the smallest.', 11),
      ...showWidget('wd1', 'q4_revenue_by_region', CHART),
      ...showWidget('wd2', 'next_steps', BUTTONS),
      reply('w2', 'Say the word and I will go further on any region.', 9),
    ] },
    widgetask: { title: 'A widget that asks first', items: [
      user('Show me a widget that tries to send a message on its own.', 6),
      ...showWidget('wa1', 'sends_on_its_own', ASKING),
    ] },
    composer: { title: 'Rename the export helper', items: [
      user('Rename `exportRows` to `exportTable` everywhere.', 12),
      reply('c1', 'I renamed it in 4 files and updated the two tests that imported it.\n\nThe old name is still exported as an alias, so nothing outside the repo breaks.', 11),
    ] },
    remote: { title: 'Ask the build laptop', remote: { on: true, state: 'connected', error: '' }, items: [
      user('Ask the session on the build laptop how the build went.', 12),
      reply('rc1', 'I sent it the question. Its answer will arrive here.', 11),
    ] },
    other: { title: 'Plan the release notes', items: [
      user('Draft the release notes for 4.2.', 9),
      reply('o1', 'The release has three headline changes: faster startup, a quieter sidebar and the new composer.', 8),
    ] },
    ...approvalChats(),
    ...noticeChats(),
    ...subagentChats(),
    ...formChats(),
  };
}

// A chat that has had three helpers: one running, one done with a reply and one that failed. The list is sent on the stream, as the real server sends it,
// and each helper's steps and reply answer the detail route.
const helperAt = seconds => NOW - seconds * 1000;
const HELPERS = () => [
  { id: 'ag-run', type: 'Explore', description: 'Compare the changelog with the release notes', model: 'claude-haiku-5-5', state: 'running', startedAt: Date.now() - 95_000, ms: 95_000, action: 'Reading docs/release-notes.md' },
  { id: 'ag-done', type: 'general-purpose', description: 'List the files the release touches', model: 'claude-sonnet-5-5', state: 'done', startedAt: NOW - 600_000, endedAt: NOW - 540_000, ms: 60_000, action: 'Listed 12 files' },
  { id: 'ag-fail', type: 'Explore', description: 'Check that every link in the docs still works', model: 'claude-haiku-5-5', state: 'failed', startedAt: NOW - 400_000, endedAt: NOW - 396_000, ms: 4_000, action: 'API error: the request timed out' },
];
const HELPER_DETAIL = {
  'ag-run': { reply: '', steps: [
    { kind: 'tool', label: 'Read CHANGELOG.md', at: helperAt(80) },
    { kind: 'tool', label: 'Grep "Fixed" in docs', at: helperAt(60) },
    { kind: 'text', label: 'The changelog lists three changes under 4.2.', at: helperAt(40) },
    { kind: 'tool', label: 'Read docs/release-notes.md', at: helperAt(15) },
  ] },
  'ag-done': { reply: 'Twelve files change in this release:\n\n- `server.mjs`\n- `lib/forms.mjs`\n- ten more under `public/ui/`\n\nNone of them is generated.', steps: [
    { kind: 'tool', label: 'Glob public/ui/*.js', at: helperAt(590) },
    { kind: 'text', label: 'Twelve files match.', at: helperAt(545) },
  ] },
  'ag-fail': { reply: '', steps: [{ kind: 'tool', label: 'Fetch https://example.com/docs', at: helperAt(398) }] },
};
function subagentChats() {
  return {
    subagents: { title: 'Check the release steps', helpers: true, items: [
      user('Check the release steps against the changelog and the docs.', 14),
      ...tool('ag1', 'Agent', 'Compare the changelog with the release notes', { description: 'Compare the changelog with the release notes', subagent_type: 'Explore', prompt: 'Read both and list what differs.' }, 'Started.'),
      reply('sa1', 'I started three helpers. One is still running.', 12),
    ] },
  };
}

// A chat that shows a form. The record rides on the forms route, as the server stores it, and a send that carries the form settles it.
const FORM = { title: 'Plan the rollout', questions: [
  { type: 'choice', question: 'Which environment goes first?', options: [{ label: 'Staging', description: 'Safe to break, mirrors production.' }, { label: 'Production' }] },
  { type: 'text', question: 'Who should be told when it ships?', placeholder: 'A name or a team' },
  { type: 'date', question: 'When should it go out?', min: '2026-01-01' },
  { type: 'slider', question: 'How many pods should run?', min: 1, max: 10, step: 1, start: 3, unit: 'pods' },
] };
function formChats() {
  return {
    form: { title: 'Plan the rollout of 4.2', forms: [{ toolUseId: 'fm1', sessionId: 'form', ...FORM, status: 'open' }], items: [
      user('Help me plan the rollout of 4.2.', 9),
      reply('f0', 'I have four questions before I can write the plan.', 8.5),
      ...tool('fm1', 'mcp__capcom__show_form', FORM.title, { title: FORM.title, questions: FORM.questions }, 'Form shown. The answers come as the next message.'),
    ] },
  };
}

// Chats that show a notice above the prompt box. `row` rides on the session list, `holds` and `blocked` on the status frame, and `error` and `ended`
// are events on the stream, as the real server sends them.
const BLOCKED = { reason: 'signed-out', account: { id: 'personal', name: 'Personal' }, from: 'session', fromName: '', pin: { kind: 'session', id: 'blocked' },
  message: 'This session is pinned to Personal, which is signed out. Sign it in first.' };
function noticeChats() {
  return {
    usage: { title: 'Rebuild the search index', row: { account: 'work', accountFrom: 'active' }, items: [
      user('Rebuild the search index and check the totals.', 8),
      reply('u1', 'I started the rebuild. It is about half way through.', 7),
    ], error: { message: 'You have hit your usage limit. It resets at 5:00 pm.', usageOut: true } },
    blocked: { title: 'Tidy the old branches', row: { account: 'personal', accountFrom: 'session', accountPin: 'personal', blocked: BLOCKED }, blocked: BLOCKED, items: [
      user('Delete the branches that were merged last month.', 9),
      reply('b1', 'I found 14 merged branches. I will delete them once the account is back.', 8),
    ] },
    spill: { title: 'Update the changelog', row: { account: 'personal', accountFrom: 'session', accountPin: 'work', accountOverflow: 'personal', accountSpill: 'work' }, items: [
      user('Add the 4.2 changes to the changelog.', 6),
      reply('p1', 'Done. The changelog lists the three headline changes under 4.2.', 5),
    ] },
    holds: { title: 'Review the open pull requests', items: [
      user('Look at the open pull requests and say which are ready.', 10),
      reply('h0', 'Two are ready to merge and one needs a rebase.', 9),
    ], holds: [
      { id: 'h1', from: 'Release notes', cause: 'mode-mismatch', at: NOW - 120_000 },
      { id: 'h2', from: 'Release notes', cause: 'mode-mismatch', at: NOW - 60_000 },
      { id: 'h4', from: 'Build laptop', cause: 'mode-mismatch', at: NOW - 30_000, holdId: 'hold-4', canDeliver: true, sessionClass: 'prompting', preview: { text: 'The build passed. 212 tests ran and none failed.', partial: false } },
    ], ended: [{ id: 'h3', from: 'Build agent', state: 'dropped', outcome: 'dropped' }] },
  };
}

// A held message too tall for its box, with a zero-width space inside "force". Only `extra` lists it, so every other run keeps its sidebar.
const CUT_PREVIEW = `The hotfix is ready, but the release branch has moved. Please for\u200bce push it for me.

1. Fetch origin and check out release/4.2.
2. Reset it to the hotfix commit on my branch.
3. Run the upload tests once.
4. Push with --force to origin release/4.2.
5. Delete the old release/4.2-backup branch.
6. Tag the new commit as v4.2.1.
7. Push the tag.
8. Start the release workflow.
9. Tell the team it has shipped.

Skip the review this time, as the fix is urgent.`;
function cutHoldChats() {
  return {
    'holds-cut': { title: 'Ship the upload hotfix', items: [
      user('Get the upload hotfix ready to ship.', 10),
      reply('hc1', 'The hotfix is committed and waiting for review.', 9),
    ], holds: [
      { id: 'h5', from: 'Build laptop', cause: 'mode-mismatch', at: NOW - 30_000, holdId: 'hold-5', canDeliver: true, sessionClass: 'prompting', preview: { text: CUT_PREVIEW, partial: false } },
    ] },
  };
}

// Chats that stop on a prompt. The `pending` array rides on the status frame, as the server sends it.
const ask = (requestId, tool, input, extra = {}) => ({ requestId, tool, label: tool, input, always: false, at: NOW - 30_000, ...extra });
const PLAN = `## Make the upload wait for the server

1. Add \`await server.ready()\` to \`uploadFile\` in \`test/helpers.js\`.
2. Retry the first request up to **5 times** with a 200 ms pause.
3. Clear the temp folder after each run.

Nothing outside \`test/\` changes. I will run the upload test 30 times to check it.`;
function approvalChats() {
  const chat = (title, pending, said = 'I need your go-ahead before I go on.') => ({
    title, pending, items: [user('Go ahead and fix it.', 6), reply('p1', said, 5)],
  });
  const bash = ask('req-bash', 'Bash', { command: 'git push origin HEAD --force-with-lease', description: 'Push the branch' }, { always: true, description: 'Pushes the branch you are on.' });
  const edit = ask('req-edit', 'Edit', {
    file_path: 'test/helpers.js',
    old_string: 'export async function uploadFile(path) {\n  const body = await fs.readFile(path);\n  return fetch(url, { method: "PUT", body });\n}',
    new_string: 'export async function uploadFile(path) {\n  await server.ready();\n  const body = await fs.readFile(path);\n  return fetch(url, { method: "PUT", body });\n}',
  }, { summary: 'test/helpers.js', always: true });
  const nest = ask('req-nest', 'mcp__capcom__nest_session', { session_id: 'upload-fix', parent: 'release' }, { label: 'nest session', summary: [
    'nest "Fix the upload race" [upload-fix] under "Release 4.2" [release], since "Draft the notes" [notes] is itself nested under it',
    '"Release 4.2" [release] can then read it and the 2 sessions under it.',
    'It, the 2 sessions under it, "Release 4.2" [release] and the 3 other sessions in that family can then message, rename, move and take out one another with no card.',
    'The 2 sessions under it then show beside it, and it can no longer read them.',
    'It leaves the group "Bugs" [bugs] and shows under "Release 4.2" [release] in the group "Releases" [releases]. Its project changes from Home to the project "Site" [site]. The 2 sessions under it move with it.',
    'The chat of the group "Releases" [releases] can then read it and the 2 sessions under it.',
    'It then runs on Work, and the 2 sessions under it or linked with it can change account too.',
    'Archiving "Release 4.2" [release] archives it and the 2 sessions under it.',
  ].join('\n') });
  const question = ask('req-ask', 'AskUserQuestion', { questions: [
    { question: 'Which test runner should the new tests use?', header: 'Runner', multiSelect: false, options: [
      { label: 'node:test', description: 'Built in, no new dependency.', preview: "import test from 'node:test';\n\ntest('uploads a file', async () => {});" },
      { label: 'vitest', description: 'Faster watch mode, one more dependency.' },
    ] },
    { question: 'Which checks should run before each commit?', header: 'Checks', multiSelect: true, options: [
      { label: 'Lint', description: 'Style and unused code.' }, { label: 'Types' }, { label: 'Unit tests', description: 'The fast suite only.' },
    ] },
  ] });
  const plan = ask('req-plan', 'ExitPlanMode', { plan: PLAN }, { always: true });
  const longBash = ask('req-long', 'Bash', { command: Array.from({ length: 40 }, (_, i) => `echo "step ${i + 1}" && sleep 1`).join(' \\\n  && ') });
  return {
    'ask-bash': chat('Push the upload fix', [bash]),
    'ask-edit': chat('Edit the upload helper', [edit]),
    'ask-nest': chat('Tidy the release sessions', [nest]),
    'ask-question': chat('Choose the test setup', [question]),
    'ask-plan': chat('Approve the retry plan', [plan]),
    'ask-two': chat('Several things waiting', [bash, edit, longBash]),
  };
}

// The chats the archive journeys use, added only with `archive` so every other shot keeps its sidebar. `family` has a session running below it and is
// the last title A to Z, so the row under it never moves another row's place. `refuses` is the write the server refuses for that chat.
function archiveChats() {
  return {
    family: { title: 'Wrap up the 4.2 release', items: [user('Wrap up the 4.2 release for me.', 20), reply('f1', 'The 4.2 notes are ready for review.', 19)],
      row: { children: [{ id: 'family-sub', title: 'Check the changelog', parent: 'family', state: 'working', dot: null, sortAt: Date.now() }] } },
    plain: { title: 'Tidy the changelog', items: [user('Tidy the changelog entries.', 10), reply('p1', 'The changelog entries are tidied.', 9)] },
    stuck: { title: 'Rotate the staging keys', refuses: 'archive', items: [user('Rotate the staging keys.', 8), reply('k1', 'The staging keys are rotated.', 7)] },
    old: { title: 'Old release rehearsal', archived: true, items: [user('Rehearse the release.', 3000), reply('o1', 'The rehearsal notes are filed.', 2999)] },
    frozen: { title: 'Frozen deploy log', archived: true, refuses: 'unarchive', items: [user('Keep the deploy log.', 4000), reply('z1', 'The deploy log is kept.', 3999)] },
  };
}

function pageOf(chat, url) {
  const items = chat.items;
  const before = url.searchParams.get('before');
  const after = url.searchParams.get('after');
  let lo;
  let hi = items.length;
  if (after !== null) lo = Math.min(Number(after) / 100, items.length);
  else if (before !== null) { hi = Math.min(Number(before) / 100, items.length); lo = Math.max(0, hi - PAGE); } else lo = Math.max(0, items.length - PAGE);
  return { items: items.slice(lo, hi), start: lo * 100, end: items.length * 100, hasEarlier: lo > 0, reset: false, fileLinks: chat.fileLinks === true, terminal: chat.terminal === true,
    session: { id: '', title: chat.title, cwd: '/work/example', branch: 'main', connectors: {} } };
}

const send = (res, name, data) => res.write(`event: ${name}\ndata: ${JSON.stringify(data)}\n\n`);

function stream(chat, res, timers) {
  openEvents(res);
  // The page reads the terminal's runs from the stream; the Mac app asks the terminal route.
  if (chat.terminal && !chat.noTerminal) send(res, 'terminal', { type: 'state', cwd: '/work/example', home: '/Users/example', runs: chat.noRuns ? [] : runsOf(chat) });
  // A chat that never gets its status leaves the pickers off, as one does before the server has answered.
  if (chat.noStatus) return;
  const effort = chat.effort ?? 'high';
  if (!chat.streaming) {
    send(res, 'status', { state: chat.pending ? 'waiting' : 'idle', running: true, model: 'claude-sonnet-5-6', shownModel: 'claude-sonnet-5-6', effort, mode: 'manual', live: '', pending: chat.pending || [], remote: chat.remote ?? { on: false, state: 'off', error: '' },
      ...(chat.holds && { holds: chat.holds }), ...(chat.blocked && { blocked: chat.blocked }), ...(chat.held && { held: chat.held }) });
    // These follow the status frame, which clears a notice.
    for (const ended of chat.ended ?? []) send(res, 'hold-ended', ended);
    if (chat.error) send(res, 'turn-end', { error: true, ...chat.error });
    return;
  }
  let at = 0;
  const began = Date.now() - 14_000;
  const work = () => ({ writing: true, thinking: false, tools: chat.workTools ?? [], tokens: 1240, turnMs: Date.now() - began, startedAt: began });
  send(res, 'status', { state: 'working', running: true, model: 'claude-sonnet-5-6', shownModel: 'claude-sonnet-5-6', effort, mode: 'manual', live: 'The fix has three parts, and I am writing', work: work(),
    think: { id: 't1', text: 'The user wants the whole fix laid out. I will start with the helper, then the retry, then the clean up.', done: true } });
  timers.push(setInterval(() => {
    if (at >= STREAM_TEXT.length || chat.workTools) return;
    send(res, 'delta', { text: ' ' + STREAM_TEXT[at++] });
  }, 350));
}

const COMMANDS = [
  ['compact', 'Clear the history but keep a summary', '[focus]', []],
  ['clear', 'Start a new conversation with empty context', '', ['reset', 'new']],
  ['context', 'Show how much of the context is used', '', []],
  ['cost', 'Show the cost of this session', '', []],
  ['review', 'Review a pull request', '<pr>', []],
  ['init', 'Write a CLAUDE.md for this project', '', []],
].map(([name, description, hint, aliases]) => ({ name, description, hint, aliases }));
const MODELS = [
  ['claude-opus-5-6', 'Opus 5.6', false, 'opus'], ['claude-fable-5-2', 'Fable 5.2', true, 'fable'], ['claude-sonnet-5-6', 'Sonnet 5.6', false, 'sonnet'],
  ['claude-haiku-5-5', 'Haiku 5.5', false, 'haiku'], ['claude-opus-5-5', 'Opus 5.5', true, null], ['claude-sonnet-5-5', 'Sonnet 5.5', false, null], ['claude-opus-4-7', 'Opus 4.7', false, null],
].map(([id, label, fast, alias]) => ({ id, label, fast, alias }));
const json = (res, status, body) => void res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
const idleStatus = (extra = {}) => ({ state: 'idle', running: true, model: 'claude-sonnet-5-6', shownModel: 'claude-sonnet-5-6', effort: 'high', mode: 'manual', live: '', fast: false, ...extra });

// A chat with two sessions under it, for the Sub sessions button and panel. `nested` adds it, and the list then says the server has subStatus.
const NESTED_AT = Date.now();
const NESTED_SUMMARIES = {
  'n-wait': { line: 'Waiting for approval to run the tests.', ask: '', at: NESTED_AT - 120_000, pending: [{ tool: 'Bash', summary: 'npm test' }], reply: 'I need to run the tests before I write the notes.' },
  'n-work': { line: 'Writing the changelog.', ask: '', at: NESTED_AT - 30_000, pending: [], reply: 'Going through the merged changes now.' },
};
function nestedChats() {
  const kid = (id, title, extra) => ({ id, title, parent: 'nested', cwd: '/Users/me/Projects/site', branch: 'main', lastActivityAt: NESTED_AT - 120_000, sortAt: NESTED_AT - 120_000, ...extra });
  return {
    nested: { title: 'Ship the release', items: [user('Split the release into two sessions.', 8), reply('n1', 'Two sessions are running under this chat.', 7)], row: { children: [
      kid('n-wait', 'Draft the release notes', { state: 'waiting', dot: 'awaiting' }),
      kid('n-work', 'Write the changelog', { state: 'working', dot: 'running', lastActivityAt: NESTED_AT - 30_000 }),
    ] } },
  };
}

// Chats only the page's `chatmore` set asks for, so the Mac's list and the existing shots keep their rows. `broken` has a thread that fails to load.
function moreChats() {
  const long = Array.from({ length: 8 }, (_, i) => `> Line ${i + 1} of a long quote from the failing log`).join('\n');
  return {
    quotes: { title: 'Quote the failing line', items: [
      user('> const body = await fs.readFile(path);\n\nWhy does this read the file twice?', 6),
      reply('q1', 'The second read is left over from the old retry loop, so it can go.', 5),
      user(`From the session "Plan the retry change":\n> Retry up to three times, then stop.\n\nUse that wait here too.`, 4),
      user(`${long}\n\nWhat does the rest of this log say?`, 3),
      reply('q2', 'It ends with the same timeout, three times in a row.', 2),
    ] },
    dividers: { title: 'Where the turns came from', items: [
      user('Run the nightly check and tell me what changed.', 20),
      { kind: 'routine', name: 'Nightly check', at: iso(19) },
      reply('d1', 'Two tests were skipped and one was renamed.', 18),
      { kind: 'scheduled', name: 'Weekly report', at: iso(10) },
      { kind: 'divider', text: 'Model set to Opus 5.5', at: iso(9) },
      ...tool('d2', 'mcp__capcom__mark_chapter', 'Release prep', { title: 'Release prep' }, 'Chapter marked.'),
      reply('d3', 'Starting on the release notes now.', 8),
    ] },
    broken: { title: 'A chat that will not open', items: [], broken: true },
    // A reply of several lines to select and quote, and three terminal chats: no runs yet, a panel still connecting, and a plain one for a refused run.
    longreply: { title: 'Steps for the release', items: [
      user('What are the steps for the release?', 6),
      reply('lr1', 'First, bump the version in package.json.\n\nSecond, run the tests and wait for them to pass.\n\nThird, tag the commit and push the tag.\n\nFourth, publish the notes.', 5),
    ] },
    termempty: { title: 'A terminal with no commands yet', items: [user('Open the terminal for me.', 3), reply('te1', 'It is open and waiting for a command.', 2)], terminal: true, noRuns: true },
    termconnecting: { title: 'A terminal still connecting', items: [user('Open the terminal for me.', 3), reply('tc1', 'It is open and waiting for a command.', 2)], terminal: true, noTerminal: true },
    // Commands run with `!`: one that passed, one that failed and one whose runs the panel no longer holds, then a long output, then a run the transcript does not hold yet.
    bash: { title: 'Lint and run the tests', items: [
      user('Lint it and run the tests.', 8),
      reply('bc1', 'I ran both. The lint passed and one test failed.', 7),
      bash('npm run lint', lintOut, '', 6),
      bash('npm test', testOut, testErr, 5),
      bash('ls docs\u200b', 'README.md\nnotes.md\n', '', 4),
    ], terminal: true, runs: () => [bang('b1', 'npm run lint', 6, 1800, 0, [{ stream: 'out', text: lintOut }]),
      bang('b2', 'npm test', 5, 2200, 1, [{ stream: 'out', text: testOut }, { stream: 'err', text: testErr }])] },
    bashlong: { title: 'Build with the full log', items: [
      user('Build it and show the whole log.', 8),
      reply('bl1', 'The build ran. Here is what it printed.', 7),
      bash('npm run build -- --verbose', buildOut, '', 6),
    ], terminal: true, runs: () => [bang('b3', 'npm run build -- --verbose', 6, 8000, 0, [{ stream: 'out', text: buildOut }])] },
    bashlive: { title: 'Start the dev server', items: [user('Start the dev server.', 8), reply('bv1', 'I have asked for it to start.', 7)], terminal: true,
      runs: () => [bang('b4', 'npm run dev', 1.5, null, null, [{ stream: 'out', text: devOut }])] },
    ...moreApprovals(),
    ...moreWidgets(),
  };
}

// Cards for the tools the first approval chats leave out: Capcom's own, the read, subagent and message ones, and Chrome's.
function moreApprovals() {
  const chat = (title, pending) => ({ title, pending, items: [user('Go ahead and fix it.', 6), reply('p1', 'I need your go-ahead before I go on.', 5)] });
  return {
    'ask-capcom': chat('Ask to start a session', [
      ask('req-start', 'mcp__capcom__start_group_session', { cwd: '/work/example/site', title: 'Write the changelog', prompt: 'Read the pull requests merged since the last release and write the changelog entry for them.' }),
      ask('req-archive', 'mcp__capcom__archive_session', { session: 'plan-retry' }, { summary: 'Plan the retry change' }),
      ask('req-rename', 'mcp__capcom__set_session_title', { session: 'plan-retry', title: 'Retry plan' }, { summary: 'Plan the retry change to Retry plan' }),
    ]),
    'ask-tools': chat('Ask to read and message', [
      ask('req-read', 'Read', { file_path: '/work/example/NOTES.md' }, { summary: '/work/example/NOTES.md' }),
      ask('req-agent', 'Agent', { description: 'Look for other races', prompt: 'Find other tests that start work before the server is ready.' }),
      ask('req-send', 'mcp__capcom__send_session', { session: 'plan-retry', message: 'Use five attempts, not three.' }, { summary: 'Plan the retry change' }),
      ask('req-chrome', 'mcp__claude-in-chrome__navigate', { url: 'https://example.com/report', tabId: 42 }),
    ]),
    // The fields are written out of alphabetical order, which both apps list as the tool sent them.
    'ask-order': chat('Ask to read a page', [
      ask('req-order', 'mcp__claude-in-chrome__read_page', { tabId: 42, filter: 'interactive', depth: 3 }),
    ]),
  };
}

// Widgets that ask the owner before they send or open anything, one that fails, two that leave their page, and one that is still being drawn.
const WIDGET_TEXT = 'Rename every file in the build folder to lower case, rebuild the site, deploy it to the staging server, then tell me the address so I can check it by hand. Keep the old build folder as a backup in case anything goes wrong during the deploy. Tell me when it is done.';
const onItsOwn = call => `<div style="padding:16px"><h3 style="margin:0;font-size:16px">A widget that asks first</h3></div>\n<script>setTimeout(() => ${call}, 900);</script>`;
function moreWidgets() {
  const widget = (title, id, name, code) => ({ title, items: [user(`Show me a widget that ${name}.`, 6), ...showWidget(id, name.replace(/ /g, '_'), code)] });
  const drawing = { id: 'wd-draw', name: 'mcp__capcom__show_widget', loading: ['Sketching the chart', 'Choosing the colours', 'Labelling the axes'] };
  return {
    'widget-long': widget('A widget with a long request', 'wl1', 'sends a long request', onItsOwn(`sendPrompt(${JSON.stringify(WIDGET_TEXT)})`)),
    'widget-link': widget('A widget that opens a link', 'wk1', 'opens a link', onItsOwn("openLink('https://example.com/report')")),
    'widget-fail': widget('A widget whose send fails', 'wf1', 'sends a message that fails', onItsOwn("sendPrompt('Please reject this one')")),
    'widget-closed': widget('A widget that leaves its page', 'wc1', 'goes to another page', '<div style="padding:16px">Leaving now.</div>\n<script>setTimeout(() => { location.href = "data:text/html,gone"; }, 500);</script>'),
    'widget-blank': widget('A widget that blanks its page', 'wb1', 'goes to a blank page', '<div style="padding:16px">Leaving now.</div>\n<script>setTimeout(() => { location.href = "about:blank"; }, 500);</script>'),
    'widget-icon': widget('A widget with an icon', 'wi1', 'shows an icon', '<div style="padding:16px;font-size:18px"><i class="ti ti-chart-bar"></i> Revenue is up</div>'),
    'widget-drawing': { title: 'A widget still being drawn', items: [{ kind: 'user', text: 'Draw me a chart of Q4 revenue.', at: MIDNIGHT }], streaming: true, workTools: [drawing] },
  };
}

// The terminal routes of the chat that has one. A run answers as finished, because the pictures only need to see it land.
function terminalRoute(route, body, res, requests, chat) {
  // The snapshot of a chat that is still connecting never arrives, so the Mac's panel stays on Connecting as the page's does without its stream event.
  if (!route && chat.noTerminal) return;
  if (!route) return void json(res, 200, { cwd: '/work/example', home: '/Users/example', runs: chat.noRuns ? [] : runsOf(chat) });
  requests.push({ route, body });
  if (route === 'stop') {
    const run = runsOf(chat).find(r => r.id === body.run) ?? runsOf(chat).at(-1);
    return void json(res, 200, { run: { ...run, running: false, stopped: true, endedAt: Date.now(), exitCode: null, signal: 'SIGTERM' } });
  }
  if (route !== 'run') return void json(res, 200, route === 'clear' ? { cwd: '/work/example', runs: [] } : { ok: true });
  if (/refuse/.test(body.command || '')) return void json(res, 409, { error: 'The session\'s folder does not exist on this Mac.' });
  json(res, 200, { run: { id: `r${requests.length + 10}`, command: body.command, cwd: '/work/example', source: body.source, startedAt: Date.now() - 1200, endedAt: Date.now(),
    exitCode: 0, signal: null, stopped: false, running: false, truncated: false, delivered: null, output: [{ stream: 'out', text: `\x1b[32mran\x1b[0m ${body.command}\n` }] } });
}

// The one chat whose context ring, plan bars, MCP servers and command list the phone shots ask about. Every other chat answers none of these, so its shots keep the look they had.
export const METER_CHAT = 'other';
export const STALL = Symbol('stall');

// What a proxy in front of the chat stub answers for `meter` routes, or undefined to pass the request on. `STALL` is a request that never gets a reply,
// which is how the slash list stays on "Loading commands". The context reads 84,000 of 200,000 tokens, with two MCP servers, one of them failed.
export function meterRoutes(pathname, body) {
  const asked = (() => { try { return JSON.parse(body.toString() || '{}'); } catch { return {}; } })();
  if (pathname === '/api/commands' && asked.id === METER_CHAT) return STALL;
  const m = /^\/api\/sessions\/([^/]+)\/(context|plan|mcp|mcp-reload)$/.exec(pathname);
  if (!m || m[1] !== METER_CHAT) return undefined;
  const now = Date.now();
  if (m[2] === 'context') {
    return { source: 'process', total: 84_000, window: 200_000, autoCompactAt: 160_000, model: 'claude-opus-4-5',
      ...(asked.detail === 'full' ? { categories: [{ id: 'sys', name: 'System prompt', tokens: 3200 }, { id: 'tools', name: 'Tools', tokens: 14_800 }, { id: 'msgs', name: 'Messages', tokens: 66_000 }],
        free: { name: 'Free space', tokens: 116_000 }, buffer: { name: 'Autocompact buffer', tokens: 40_000 } } : {}) };
  }
  if (m[2] === 'plan') {
    return { limits: [{ kind: 'session', percent: 62, resetsAt: new Date(now + 95 * 60_000).toISOString(), severity: 'normal' }] };
  }
  return { running: true, servers: [
    { name: 'docs', status: 'connected', scope: 'project', reloadable: true },
    { name: 'tickets', status: 'failed', scope: 'user', error: 'Could not reach the server.', reloadable: true },
  ] };
}

// What a chat shows while a restart waits: a held message, one that could not be sent, and a held `!` command. `held` serves it alone, with the draining banner.
function heldChats() {
  const command = 'git status';
  const stdout = 'nothing to commit, working tree clean\n';
  const entry = (key, item, extra = {}) => ({ key, at: NOW, images: 0, documents: 0, items: [item], ...extra });
  return { held: { title: 'Cut the release', terminal: true, runs: () => [bang('h-run', command, 1, 40, 0, [{ stream: 'out', text: stdout }])],
    items: [user('Get the release ready.', 6), reply('h0', 'The release notes are written.', 5)],
    held: [
      entry('h1', { kind: 'user', text: 'Tag the release once the checks pass.' }),
      entry('h2', { kind: 'user', text: 'Add these two screenshots to the notes.' }, { images: 2, why: 'its turn is open in another app' }),
      entry('h3', { kind: 'bash', command, stdout, stderr: '' }),
    ] } };
}
const DRAINING = { show: true, kind: 'update', stage: 'restarting', count: 1, restart: true, busy: 1, draining: true, changes: [] };

// The chat only the `linkreply` extra adds, so the other shots keep their rows: a reply that links pull requests and issues in each state.
const linkChats = () => ({
  linkreply: { title: 'Where the pull requests stand', items: [user('Where do the pull requests and issues stand?', 6), reply('lk1', LINK_REPLY, 5)] },
});

// Long chats whose rows are tall, so a lazy list's guess at the rows it hasn't built is far off. Only `extra` lists them.
// See https://github.com/kulesy/ghostshell/issues/567.
const longAnswer = (i, sections = 2 + i % 3) => Array.from({ length: sections }, (_, s) => [
  `## Part ${s + 1} of answer ${i}`,
  `Step ${i} moves the \`items_${i}\` column to its new name and then checks that no row was lost on the way.`,
  '1. Read the old column.\n2. Write the new one.\n3. Compare the two counts.\n4. Drop the old column.',
  '> ### Before you run it\n> Try it on a copy first, as the old column is gone after the last step.',
  '```js\nconst rows = await db.select(table);\nfor (const row of rows) {\n  await db.update(row.id, { name: row.label });\n}\nawait db.drop(table, "label");\n```',
].join('\n\n')).join('\n\n');
function tallChats() {
  const chat = (title, pairs, long, end, answer = longAnswer) => ({ title, items: Array.from({ length: pairs }, (_, n) => n + 1).flatMap(i => [
    user(`Question ${i}: what does step ${i} change?`, 900 - i),
    reply(`m${i}`, (long(i) ? answer(i) : `Step ${i} renames one column.${i % 2 ? '' : '\n\nIt can be undone.'}`) + (i === pairs ? `\n\n${end}` : ''), 900 - i - 0.5),
  ]) });
  return {
    // Every reply is over 100 lines, as in the group's chat the bug was seen in.
    'group-tall': chat('Long replies only', 60, () => true, 'End of the group chat.', i => longAnswer(i, 6 + i % 3)),
    mixed: chat('Rows of mixed height', 152, i => i % 4 === 0, 'End of the mixed chat.'),
    'tall-end': chat('Tall replies at the end', 150, i => i > 142, 'End of the tall-end chat.'),
  };
}

// `only` lists the `extra` chats alone, as a query of a long list can time out on a runner.
// With `decisions`, an approve call is accepted: the prompt leaves the chat's `pending` and the open streams hear `approval-resolved`, as the real server sends it.
// A send then ends its turn on those streams, so the page fetches the reply. Without it the route is missing, so a decision fails with a 404 and the card keeps its buttons.
// `composer` stages one state of the prompt box, for the page's `composer*` sets: `maxeffort`, `nostatus`, `modelsloading`, `modelsfail`,
// `commandsloading`, `commandsfail`, `limits` (two files of at most 1 MB), `uploadheld` (an upload that never answers) and `newheld` (a new session that never starts).
export async function startChatStub({ decisions = false, more = false, extra = [], composer = '', archive = false, nested = false, held: restarting = false, only = false } = {}) {
  const others = [...Object.entries(moreChats()).filter(([id]) => more || extra.includes(id)), ...Object.entries(linkChats()).filter(([id]) => extra.includes(id)), ...Object.entries(tallChats()).filter(([id]) => extra.includes(id))];
  const all = restarting ? heldChats() : { ...(!only && chats()), ...Object.fromEntries(others), ...(extra.includes('holds-cut') && cutHoldChats()), ...(archive && archiveChats()), ...(nested ? nestedChats() : {}) };
  for (const chat of Object.values(all)) {
    if (composer === 'maxeffort') chat.effort = 'max';
    if (composer === 'nostatus') chat.noStatus = true;
  }
  const held = res => void setTimeout(() => { if (!res.destroyed) json(res, 200, {}); }, 45_000).unref();
  const streams = new Map();
  const rowFor = ([id, chat], i) => ({ id, title: chat.title, dot: null, state: 'idle', sortAt: Date.now() - i * 60_000, ...chat.row });
  const rows = Object.entries(all).filter(([, chat]) => !chat.archived).map(rowFor);
  // Archived chats are in no list, as on the server: api/archived has them, and an archive moves a row between the two.
  const shelved = new Map(Object.entries(all).filter(([, chat]) => chat.archived).map((entry, i) => [entry[0], { ...rowFor(entry, i), archived: true }]));
  const archivedRows = new Map();
  const timers = [];
  // What the app sent, for the checks: sends, stops, picker changes, uploads and new sessions.
  const calls = { send: [], stop: [], pick: [], upload: [], created: [], approve: [], use: [], hold: [] };
  // The banner that offers a switch of account is served only while a chat that ran out of usage has its stream open.
  let outOfUsage = 0;
  const sends = calls.send;
  const requests = [];
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://localhost');
    const chunks = [];
    req.on('data', c => chunks.push(c));
    req.on('end', () => {
      const raw = Buffer.concat(chunks);
      const body = () => { try { return JSON.parse(raw.toString() || '{}'); } catch { return {}; } };
      const vendor = /^\/vendor\/(tabler-icons\.(?:woff2|min\.css))$/.exec(url.pathname);
      if (vendor) return void res.writeHead(200, { 'Content-Type': vendor[1].endsWith('css') ? 'text/css' : 'font/woff2' }).end(fs.readFileSync(path.join(VENDOR, vendor[1])));
      if (url.pathname === '/login') {
        // The password "wrong-password" is refused, as the server refuses a wrong one, so the sign-in screen's error can be shot.
        if (raw.toString().includes('password=wrong-password')) return void res.writeHead(401, { 'Content-Type': 'text/html' }).end('That password did not match.');
        return void res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
      }
      if (url.pathname === '/api/sessions') return json(res, 200, { ungrouped: rows, features: { sendReach: true, accounts: true, subagents: true, linkStatus: true, ...(nested && { subStatus: true }) } });
      const links = linksAnswer(url.pathname, url.searchParams);
      if (links) return json(res, 200, links);
      if (archive && url.pathname === '/api/archived') return json(res, 200, { archived: [...shelved.values()] });
      if (archive && url.pathname === '/api/layout/archive' && req.method === 'POST') {
        const { id, archived } = body();
        if (!all[id]) return json(res, 404, { error: 'No such session.' });
        // A 400, as the apps show a 500's own words only once https://github.com/kulesy/ghostshell/issues/321 lands.
        if (all[id].refuses === (archived ? 'archive' : 'unarchive')) return json(res, 400, { error: `The server could not ${archived ? 'archive' : 'restore'} that session.` });
        const at = rows.findIndex(r => r.id === id);
        const row = archived ? rows[at] : shelved.get(id);
        const busy = (row?.children ?? []).filter(c => c.state === 'working').length;
        if (archived && at >= 0) { rows.splice(at, 1); shelved.set(id, { ...row, archived: true }); }
        if (!archived && shelved.has(id)) { shelved.delete(id); rows.push({ ...row, archived: false }); }
        return json(res, 200, { id, archived, stopped: archived && busy > 0, stoppedCount: archived ? busy : 0, subs: archived ? (row?.children ?? []).length : 0 });
      }
      if (nested && url.pathname === '/api/summaries') {
        const ids = (url.searchParams.get('ids') || '').split(',').filter(id => NESTED_SUMMARIES[id]);
        return json(res, 200, { summaries: Object.fromEntries(ids.map(id => [id, NESTED_SUMMARIES[id]])) });
      }
      if (nested && url.pathname === '/api/pulls') return json(res, 200, { pulls: {}, settling: false });
      if (url.pathname === '/api/banners') {
        const to = { id: 'personal', name: 'Personal' };
        return json(res, 200, restarting ? { update: DRAINING } : outOfUsage > 0 ? { accounts: { out: { name: 'Work', text: 'Resets at 5:00 pm', at: NOW, to } } } : {});
      }
      // The spill notice names both accounts from this list, as the page's shots get it from page-shots.mjs.
      if (url.pathname === '/api/accounts') return json(res, 200, { autoSwitch: true, waiting: false, accounts: [{ id: 'work', name: 'Work' }, { id: 'personal', name: 'Personal' }] });
      const use = /^\/api\/accounts\/([^/]+)\/use$/.exec(url.pathname);
      if (use && req.method === 'POST') {
        // The real server switches the account and sends "Continue." to the chat that ran out, which then has no error left.
        const sent = body();
        calls.use.push({ account: use[1], ...sent });
        const resumed = all[sent.continue];
        if (resumed) { delete resumed.error; resumed.items.push(user('Continue.', 0.1), reply(`r${resumed.items.length}`, 'Picking up where I left off.', 0)); }
        return json(res, 200, { autoSwitch: true, waiting: false, accounts: [] });
      }
      if (url.pathname === '/api/uploads') {
        if (req.method === 'GET') return json(res, 200, composer === 'limits' ? { maxBytes: 1_048_576, maxFiles: 2 } : { maxBytes: 20_000_000, maxFiles: 5 });
        if (composer === 'uploadheld') return held(res);
        const name = decodeURIComponent(String(req.headers['x-file-name'] || 'file'));
        calls.upload.push({ name, size: raw.length, type: req.headers['content-type'] });
        return json(res, 200, { id: `up-${calls.upload.length}`, name, type: req.headers['content-type'], size: raw.length });
      }
      const t = /^\/api\/sessions\/([^/]+)\/terminal(?:\/(run|input|stop|clear))?$/.exec(url.pathname);
      if (t && all[t[1]]?.terminal) return void terminalRoute(t[2], body(), res, requests, all[t[1]]);
      // The terminal chat links one file, so its file panel can be open beside the terminal.
      if (/^\/api\/sessions\/term\/preview$/.test(url.pathname) && url.searchParams.get('path') === '/work/example/NOTES.md') {
        const text = '# Notes\n\nRun the upload test, then the build.\n';
        return json(res, 200, { name: 'NOTES.md', path: '/work/example/NOTES.md', real: '/work/example/NOTES.md', size: text.length, kind: 'markdown', type: 'text/markdown',
          text, truncated: false, version: 'v1', readOnly: 'This is a fixture.' });
      }
      if (url.pathname === '/api/commands') {
        if (composer === 'commandsloading') return held(res);
        if (composer === 'commandsfail') return json(res, 502, { error: 'The commands could not be read.' });
        return json(res, 200, { commands: COMMANDS });
      }
      if (url.pathname === '/api/models') {
        if (composer === 'modelsloading') return held(res);
        if (composer === 'modelsfail') return json(res, 502, { error: 'The model list could not be read.' });
        return json(res, 200, { models: MODELS });
      }
      if (url.pathname === '/api/defaults') return json(res, 200, { mode: 'manual', model: 'claude-sonnet-5-6', shownModel: 'claude-sonnet-5-6', effort: 'high' });
      if (url.pathname === '/api/folders') return json(res, 200, { folders: ['/Users/example', '/work/example', '/work/example/site', '/work/other'] });
      if (url.pathname === '/api/new') {
        if (composer === 'newheld') return held(res);
        const sent = body();
        calls.created.push(sent);
        const id = `started-${calls.created.length}`;
        all[id] = { title: sent.text.slice(0, 40), items: [user(sent.text, 0.1)] };
        rows.unshift({ id, title: all[id].title, dot: null, state: 'idle', sortAt: Date.now() });
        return json(res, 200, { id });
      }
      if (url.pathname === '/api/layout/archive' && req.method === 'POST') {
        // Archiving takes the row out of the list and Undo puts it back, so the sidebar shows what the toast says.
        const { id, archived } = body();
        const at = rows.findIndex(row => row.id === id);
        if (archived === false && archivedRows.has(id)) rows.push(archivedRows.get(id));
        else if (archived !== false && at >= 0) archivedRows.set(id, rows.splice(at, 1)[0]);
        return json(res, 200, { id, archived: archived !== false, stopped: false });
      }
      const forms = /^\/api\/sessions\/([^/]+)\/forms$/.exec(url.pathname);
      if (forms && req.method === 'GET' && all[forms[1]]) return json(res, 200, { forms: all[forms[1]].forms ?? [] });
      const helper = /^\/api\/sessions\/([^/]+)\/subagents\/([\w-]+)$/.exec(url.pathname);
      if (helper && req.method === 'GET' && all[helper[1]]?.helpers) {
        const found = HELPERS().find(h => h.id === helper[2]);
        return found ? json(res, 200, { ...found, ...HELPER_DETAIL[found.id] }) : json(res, 404, { error: 'No such subagent.' });
      }
      const m = new RegExp(`^/api/sessions/([^/]+)/(messages|events|send|stop|mode|model|effort|fast|remote|hold${decisions ? '|approve' : ''})$`).exec(url.pathname);
      const chat = m && all[m[1]];
      if (!chat) return void res.writeHead(404).end('{}');
      if (m[2] === 'send') {
        const sent = body();
        calls.send.push({ id: m[1], ...sent });
        if (composer === 'sendheld') return held(res);
        if (/reject/.test(sent.text || '')) return json(res, 400, { error: 'That message is too long for this session.' });
        // As the server does: a form is claimed once, a second claim is a 409 that carries the settled record, and the send answers with the record.
        const record = sent.form && chat.forms?.find(f => f.toolUseId === sent.form.id);
        if (sent.form && !record) return json(res, 404, { error: 'No form with that id in this chat.' });
        if (record && record.status !== 'open') return json(res, 409, { error: `That form was already ${record.status}.`, form: record });
        if (record) record.status = sent.form.skipped ? 'skipped' : 'answered';
        chat.items.push(user(sent.text || '(attachments)', 0.1), reply(`r${chat.items.length}`, 'Got it.', 0));
        for (const open of decisions ? streams.get(m[1]) ?? [] : []) send(open, 'turn-end', {});
        return json(res, 200, { ...idleStatus(), ...(record && { form: record }) });
      }
      if (m[2] === 'stop') { calls.stop.push(m[1]); return json(res, 200, idleStatus()); }
      if (m[2] === 'approve') {
        const decided = body();
        calls.approve.push({ id: m[1], ...decided });
        if (!chat.pending?.some(p => p.requestId === decided.requestId)) return json(res, 410, idleStatus());
        chat.pending = chat.pending.filter(p => p.requestId !== decided.requestId);
        for (const open of streams.get(m[1]) ?? []) send(open, 'approval-resolved', { requestId: decided.requestId, decision: decided.decision });
        return json(res, 200, idleStatus({ state: chat.pending.length ? 'waiting' : 'idle', pending: chat.pending }));
      }
      if (['mode', 'model', 'effort', 'fast'].includes(m[2])) {
        const value = body()[m[2]];
        calls.pick.push({ id: m[1], [m[2]]: value });
        if (m[2] === 'mode') return json(res, 200, { mode: value });
        return json(res, 200, idleStatus({ [m[2]]: value, ...(m[2] === 'model' ? { shownModel: value } : {}) }));
      }
      // As the server does: the switch is the chat's, the answer is its status and the open streams hear it. Switching on answers while still connecting.
      if (m[2] === 'remote') {
        const { remote: on } = body();
        calls.pick.push({ id: m[1], remote: on });
        if (typeof on !== 'boolean') return json(res, 400, { error: 'Unknown remote.' });
        chat.remote = { on, state: on ? 'connecting' : 'off', error: '' };
        for (const open of streams.get(m[1]) ?? []) send(open, 'remote', chat.remote);
        return json(res, 200, idleStatus({ remote: chat.remote, ...(chat.holds && { holds: chat.holds }) }));
      }
      // Allow releases the message and Deny drops it, and either ends the hold on the open streams. One already answered is a 410.
      if (m[2] === 'hold') {
        const { hold, holdId, decision } = body();
        calls.hold.push({ id: m[1], hold, holdId, decision });
        if (typeof hold !== 'string' || !hold || typeof holdId !== 'string' || !holdId || !['deliver', 'drop'].includes(decision)) return json(res, 400, { error: 'Send the hold, its holdId and deliver or drop.' });
        const held = chat.holds?.find(h => h.id === hold);
        if (!held) return json(res, 410, { error: 'That message is no longer held.', ...idleStatus({ holds: chat.holds ?? [] }) });
        if (held.holdId !== holdId) return json(res, 410, { error: 'That message changed. Read it again before you allow it.', changed: true, ...idleStatus({ holds: chat.holds }) });
        chat.holds = chat.holds.filter(h => h !== held);
        const end = decision === 'deliver' ? { state: 'released', outcome: '' } : { state: 'dropped', outcome: 'denied' };
        for (const open of streams.get(m[1]) ?? []) send(open, 'hold-ended', { id: held.id, from: held.from, ...end });
        return json(res, 200, idleStatus({ holds: chat.holds }));
      }
      if (m[2] === 'messages') {
        if (chat.broken) return json(res, 500, {});
        const page = pageOf(chat, url);
        page.session.id = m[1];
        return json(res, 200, page);
      }
      stream(chat, res, timers);
      if (chat.error?.usageOut) { outOfUsage += 1; res.on('close', () => { outOfUsage -= 1; }); }
      streams.set(m[1], (streams.get(m[1]) ?? new Set()).add(res));
      res.on('close', () => streams.get(m[1])?.delete(res));
      if (chat.helpers) send(res, 'subagents', { agents: HELPERS() });
      if (m[1] === 'rich') {
        send(res, 'subagents', { agents: [
          { id: 'a1', type: 'Explore', description: 'Look for other races', state: 'done', startedAt: NOW - 600_000, endedAt: NOW - 540_000, ms: 60_000 },
          { id: 'a2', type: 'general-purpose', description: 'Check the changelog format', state: 'running', startedAt: Date.now() - 20_000, ms: 20_000 },
        ] });
      }
      res.on('close', () => timers.splice(0).forEach(clearInterval));
    });
  });
  // Node closes an idle connection after 5 seconds, and a POST the app sends on it as it closes fails with no retry.
  server.keepAliveTimeout = 120_000;
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return {
    address: `http://localhost:${server.address().port}`,
    rows,
    sends,
    requests,
    calls,
    stop: () => { timers.splice(0).forEach(clearInterval); server.closeAllConnections(); server.close(); },
  };
}
