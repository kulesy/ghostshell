// Shared by the tests that start the real server on a free port, each with its own home and state folders, and talk to it over HTTP.
import { after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { serviceFor } from '../lib/accounts.mjs';
import { writePassword } from '../lib/auth.mjs';
import { batch, logOf, set } from './leveldb-fixture.mjs';
import { jsonLines } from './json-lines.mjs';

export const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
export const PASSWORD = 'a long password for the tests';
export const CHROME = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36';
const base = fs.mkdtempSync(path.join(os.tmpdir(), 'capcom-server-test-'));
// What the fake CLI answers to an initialize request, as the real one does: `clear` and `__remote-workflow` are for the server to leave out.
export const CLI_COMMANDS = [
  { name: 'review-pr', description: 'Review a pull request  (user)', argumentHint: '[number]' },
  { name: 'clear', description: 'Clear the conversation', builtin: true },
  { name: 'code-review', description: 'Review the diff', argumentHint: '[level]', builtin: true, aliases: ['review'] },
  { name: '__remote-workflow', builtin: true },
];
// And its models: the aliases come first, then the full ids, as the real one lists them. Only some Opus models take fast mode.
export const CLI_MODELS = [
  { value: 'default', resolvedModel: 'claude-opus-5-5', displayName: 'Default (recommended)', supportsFastMode: true },
  { value: 'opus', resolvedModel: 'claude-opus-5-5', displayName: 'Opus', supportsFastMode: true },
  { value: 'fable', resolvedModel: 'claude-fable-5-2', displayName: 'Fable' },
  { value: 'sonnet', resolvedModel: 'claude-sonnet-5-5', displayName: 'Sonnet' },
  { value: 'haiku', resolvedModel: 'claude-haiku-5-5', displayName: 'Haiku' },
  { value: 'claude-haiku-4-5-20251001', resolvedModel: 'claude-haiku-4-5-20251001', displayName: 'Haiku 4.5' },
  { value: 'claude-sonnet-5', resolvedModel: 'claude-sonnet-5', displayName: 'Sonnet 5' },
  { value: 'claude-opus-5', resolvedModel: 'claude-opus-5', displayName: 'Opus 5', supportsFastMode: true },
  { value: 'claude-fable-5', resolvedModel: 'claude-fable-5', displayName: 'Fable 5' },
  { value: 'claude-opus-4-8', resolvedModel: 'claude-opus-4-8', displayName: 'Opus 4.8', supportsFastMode: true },
];
// What the fake CLI does for `claude auth ...`, written to the home as claude-auth.cjs. It is the CLI itself when a session asks for no fake CLI, and
// the fake CLI hands its auth calls to it. Each CLAUDE_CONFIG_DIR has a sign-in of its own, kept in auth-state.json in that folder, or in the home without one.
// A folder with no such file yet reads auth-state-next.json in the home for its `hold`, `loginExit` and `signInAs`, since a test cannot know the folder of an account it adds.
// `auth status --json` prints loggedIn from it (signed in without a file for the home, signed out without one for a folder, as the real CLI is), and when signed in
// the email, orgId and subscriptionType in it (made up from the folder's name without them). `auth login --claudeai` signs in at once, or once a file named
// auth-release appears in the home when the state says `hold`, and ends with its `loginExit` when that is not 0. A sign-in leaves the state as `signInAs` says
// ({ email, orgId, subscriptionType }), so a test can make the browser approve the account an earlier one already has. Each call is logged to auth.log in the
// home with its CLAUDE_CONFIG_DIR and any CLAUDE_CODE_ or ANTHROPIC_ variable it was given. A sign-in writes a fresh end date for the stub keychain tool, to the
// file for that folder's entry. It prints nothing a token could be in.
// Given `--claude-in-chrome-mcp` it is the stdio server instead: it answers list_connected_browsers from chrome-state.json in the folder (the home without one) with
// its `browsers` (none without a file), or with its `text` as plain words, and logs the folder of each call to chrome.log in the home.
const AUTH_CLI = `#!/usr/bin/env node
const fs = require('node:fs');
const path = require('node:path');
const home = process.env.HOME;
const dir = process.env.CLAUDE_CONFIG_DIR || '';
if (process.argv[2] === '--claude-in-chrome-mcp') {
  const file = path.join(dir || home, 'chrome-state.json');
  const chrome = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : {};
  const say = message => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...message }) + '\\n');
  require('node:readline').createInterface({ input: process.stdin }).on('line', line => {
    const m = JSON.parse(line);
    if (m.method === 'initialize') say({ id: m.id, result: { protocolVersion: '2025-06-18', capabilities: {}, serverInfo: { name: 'fake', version: '0' } } });
    if (m.method === 'tools/call') {
      fs.appendFileSync(path.join(home, 'chrome.log'), JSON.stringify({ dir: dir || null }) + '\\n');
      say({ id: m.id, result: { content: [{ type: 'text', text: chrome.text ?? JSON.stringify(chrome.browsers ?? []) }] } });
    }
  }).on('close', () => process.exit(0));
  return;
}
const own = path.join(dir || home, 'auth-state.json');
const stateFile = dir && !fs.existsSync(own) ? path.join(home, 'auth-state-next.json') : own;
const state = fs.existsSync(stateFile) ? JSON.parse(fs.readFileSync(stateFile, 'utf8')) : {};
fs.appendFileSync(path.join(home, 'auth.log'), JSON.stringify({ args: process.argv.slice(3), dir: dir || null, leaked: Object.keys(process.env).filter(k => /^(CLAUDE_CODE|ANTHROPIC)/.test(k)) }) + '\\n');
const signedIn = dir ? state.loggedIn === true : state.loggedIn !== false;
const who = dir ? path.basename(dir) : 'main';
if (process.argv[3] === 'status') {
  process.stdout.write(JSON.stringify(signedIn
    ? { loggedIn: true, authMethod: 'claude.ai', email: state.email || who + '@example.com', orgId: state.orgId || 'org-' + who, orgName: 'Example', subscriptionType: state.subscriptionType || 'max' }
    : { loggedIn: false }) + '\\n');
  process.exit(signedIn ? 0 : 1);
}
const service = dir ? 'Claude Code-credentials-' + require('node:crypto').createHash('sha256').update(dir.normalize('NFC')).digest('hex').slice(0, 8) : 'Claude Code-credentials';
const finish = () => {
  if (!state.loginExit) {
    fs.mkdirSync(dir || home, { recursive: true });
    fs.writeFileSync(own, JSON.stringify({ loggedIn: true, ...state.signInAs }));
    fs.writeFileSync(path.join(home, dir ? 'keychain-expiry-' + service : 'keychain-expiry'), String(Date.now() + 28 * 86_400_000));
  }
  process.exit(state.loginExit || 0);
};
if (state.hold) setInterval(() => { if (fs.existsSync(path.join(home, 'auth-release'))) finish(); }, 50);
else finish();
`;

// The macOS `security` tool the server reads the sign-in's end date through. It takes the entry's service with -s and prints an entry with made-up secrets in
// it, and the end date in the file keychain-expiry in the home for the plain service, or keychain-expiry-<service> for an account's own (twenty days away
// without a file for the plain one, and no entry without one for the other), or fails as a missing entry does, with exit 44, when the file says `missing`.
const FAKE_SECURITY = `#!/usr/bin/env node
const fs = require('node:fs');
const path = require('node:path');
const args = process.argv.slice(2);
const service = args[args.indexOf('-s') + 1];
const plain = service === 'Claude Code-credentials';
const file = path.join(process.env.HOME, plain ? 'keychain-expiry' : 'keychain-expiry-' + service);
const value = fs.existsSync(file) ? fs.readFileSync(file, 'utf8').trim() : plain ? '' : 'missing';
if (value === 'missing') {
  process.stderr.write('security: The specified item could not be found in the keychain.\\n');
  process.exit(44);
}
console.log(JSON.stringify({ claudeAiOauth: {
  accessToken: 'fake-access-secret', refreshToken: 'fake-refresh-secret', refreshTokenExpiresAt: value ? Number(value) : Date.now() + 20 * 86_400_000, scopes: ['user:inference'],
} }));
`;

// The macOS `open` tool, so no test can start the real Chrome. It logs its arguments to open.log in the home, and fails when a file named open-fails is there.
const FAKE_OPEN = `#!/usr/bin/env node
const fs = require('node:fs');
const path = require('node:path');
fs.appendFileSync(path.join(process.env.HOME, 'open.log'), JSON.stringify(process.argv.slice(2)) + '\\n');
if (fs.existsSync(path.join(process.env.HOME, 'open-fails'))) process.exit(1);
`;

const running = [];
const launches = new WeakMap();

export const freePort = () => new Promise(resolve => {
  const probe = net.createServer().listen(0, '127.0.0.1', () => {
    const { port } = probe.address();
    probe.close(() => resolve(port));
  });
});

// Desktop's records and the CLI's transcripts for `sessions`, Capcom's layout over them, and a CLI that logs how it was started, what it was sent
// and when its input closed. It answers an initialize request with CLI_COMMANDS and CLI_MODELS, and a change of model, permission mode or setting with success, logging the settings.
// It refuses a switch to the model `refused-by-the-fake`, and a request for fast mode when it was started on the model `no-fast-by-the-fake`.
// Started on `late-no-fast-by-the-fake` it refuses that request too, but holds the refusal until it is sent anything after 'begin a session'.
// Sent 'finish the turn with fast mode off' it ends the turn as 'finish the turn' does, with a result that reports fast mode off.
// Sent 'begin a session', or a message that opens with a file mention (as text, or as the text block beside pictures or documents) or with a <scheduled-task> tag, it names its session, sent 'ask for approval' it asks to run a command, sent 'finish the turn' it ends the turn and stays open, and
// sent 'fail the turn' it ends the turn with an error, sent 'hit the usage limit' it says it is out of usage as the real CLI does (an assistant message with error rate_limit, then an error result), 'hit the usage limit with a job running' does the same with a background job left running, 'start a job' and 'end the job' report one background job and an empty list, sent 'schedule a wakeup' it calls ScheduleWakeup for 20 minutes' time and ends the turn, and sent
// 'hit a busy limit' it says rate_limit with the words of a transient 429. Its start log has the CLAUDE_CONFIG_DIR it was given as `configDir`, and a get_usage request is answered from
// plan-usage.json in that folder when it has one. It never answers an interrupt, but copies layout.json as it is then to layout-at-interrupt.json in
// the home, and it exits when its input closes. A `remote_control` request is answered with success and a link, then a bridge_state of connected, or of failed with the detail in remote-control-fails in the home when it is there. A request for the context usage is answered from the `summary` or `full` entry of context-usage.json in the home, or with an error if there is none. A `get_usage` request is answered with the rate_limits.limits in plan-usage.json in the home, or with an error if there is none, and logged as `control` with its `skip`. The answer waits as many milliseconds as plan-usage-wait in the home holds, when it is there.
// An `mcp_status` request is answered with the rows of mcp-servers.json in the home (each { name, status, scope, config: { type } }, an empty list if there is none), and an `mcp_toggle` with success after it sets that
// row's status to disabled or connected, (and saves the file), or with an error when mcp-toggle-fails in the home holds `off` or `on` for that way round. Each answer waits as many milliseconds as mcp-toggle-wait holds, and a toggle is logged as `control` with its `serverName` and `enabled`.
// Started with --session-id it names that session, writes its transcript on the first message, and exits at once if there already is one, as the real
// CLI does. Sent 'call <tool> <json>' it calls that tool of Capcom's own server (or 'call as <id> <tool> <json>', which sends <id> as the call's tool use id, as request call-<id>), sent 'list the tools' it lists them, and sent 'ask to start a session',
// 'ask to list the group', 'ask to list the subs', 'ask to send to a sub' (kid) or 'ask to send to <id>' it asks to use the tool of that name, and sent 'ask to use <tool> <json>' it asks to use that tool of Capcom's own server with that input as request perm-<tool> ('ask to use as <id> <tool> <json>' also gives the request the tool use id <id> and names it perm-<id>), and a message that opens with a <session-message> tag ends its turn. The log has the folder it started in, and the reply to each such request as `mcp`.
// `autoTitle` turns on naming sessions from their first turn, which is off in the tests unless they ask, since the fake CLI would be asked as well.
// `env` is added to the server's environment.
// A session is { id, title, folder, archived, archivedAgo, routine, group, pinned, ago, source, remoteMcpServersConfig, parent, spawnedFrom, lineageDetached, fileAgo,
// edgeAgo, createdAgo, forkedFrom, verdict, errorAgo, fields, said }, with `ago`, `archivedAgo` (when Desktop archived it) and the other `Ago` times in minutes.
// `folder` is a folder under home that the Desktop record works in, made if it is not there. `ago` is the record's lastActivityAt and, unless `fileAgo` says otherwise, when the transcript was written. `edgeAgo` and `createdAgo` write the record's
// lastTurnEdgeAt and createdAt, `forkedFrom` its forkedFromSessionId, `verdict` the status_category of its postTurnSummary, and `errorAgo` an error and when it
// happened. `fields` is merged over the record last, so a key set to undefined is left out of it. `said` is what the assistant says after the first line, one text each.
// A source of 'desktop' (the default) has a Desktop record, 'capcom' is listed in started.json instead, with its `routine`, and 'cli' has a transcript only, as a terminal
// session does. `groups` and `layout` are written as they are, and so is a session's `remoteMcpServersConfig`, a null included. A record has no such key without it.
// `parent` is the id of the session Desktop links this one to, as a side chat: the record's `spawnedFrom` names it with `sideSession` true. `spawnedFrom` and
// `lineageDetached` are written as they are, for the records Desktop does not count as a link.
// `sections` is how Desktop sorts its lists: an array for the scope that holds the groups, or an object of scope keys to arrays. `localStorage` is Desktop's
// Local Storage, with the ids of the sessions it marks `unread` and the minutes ago it `acked` each id, and writes a key only for what it is given. `marks` is
// Capcom's marks.json, with the minutes ago for each id under `edges`, `seen`, `unread` and `errors`. `chips` are the chips in chips.json, each
// { sessionId, startedId, status } with the other fields as they are, a `toolUseId` made up when it has none, and `status` open unless it is given.
// `forms` are the forms in forms.json, the same way, each { toolUseId, sessionId, title, questions } with `status` open unless it is given.
function furnish(home, state, { sessions = [], groups = [], layout = {}, claude = false, sections, localStorage, marks, chips, forms }) {
  const desktop = path.join(home, 'Library', 'Application Support', 'Claude');
  const records = path.join(desktop, 'claude-code-sessions', 'account', 'org');
  const transcripts = path.join(home, '.claude', 'projects', '-test-folder');
  fs.mkdirSync(records, { recursive: true });
  fs.mkdirSync(transcripts, { recursive: true });
  const now = Date.now();
  const back = minutes => now - minutes * 60_000;
  const sectionScopes = Array.isArray(sections) ? { scope: sections } : sections;
  fs.writeFileSync(path.join(desktop, 'claude_desktop_config.json'), JSON.stringify({
    preferences: { epitaxyPrefs: {
      'dframe-group-scopes': { scope: { groups: [] } },
      ...(sectionScopes && { 'dframe-code-sections': Object.fromEntries(Object.entries(sectionScopes).map(([key, list]) => [key, { sections: list }])) }),
    } },
  }));
  if (localStorage) {
    const store = path.join(desktop, 'Local Storage', 'leveldb');
    fs.mkdirSync(store, { recursive: true });
    const { unread, acked } = localStorage;
    const kept = (key, value) => set(key, JSON.stringify({ state: value, version: 0 }), 'https://claude.ai');
    fs.writeFileSync(path.join(store, '000003.log'), logOf([batch(1,
      ...(unread ? [kept('epitaxy-unread-v1', { unreadIds: unread.map(id => `local_${id}`), explicitUnreadIds: [] })] : []),
      ...(acked ? [kept('epitaxy-awaiting-ack-v1', { ackedAt: Object.fromEntries(Object.entries(acked).map(([id, minutes]) => [`local_${id}`, back(minutes)])) })] : []),
    )]));
  }
  if (marks) {
    const times = list => Object.fromEntries(Object.entries(list ?? {}).map(([id, minutes]) => [id, back(minutes)]));
    fs.writeFileSync(path.join(state, 'marks.json'), JSON.stringify({ edges: times(marks.edges), seen: times(marks.seen), unread: times(marks.unread), errors: times(marks.errors) }));
  }
  if (chips) {
    const made = chips.map((c, i) => ({ toolUseId: `toolu_${i}`, status: 'open', ...c }));
    fs.writeFileSync(path.join(state, 'chips.json'), JSON.stringify(Object.fromEntries(made.map(c => [c.toolUseId, c]))));
  }
  if (forms) {
    const made = forms.map(f => ({ status: 'open', at: Date.now(), ...f }));
    fs.writeFileSync(path.join(state, 'forms.json'), JSON.stringify(Object.fromEntries(made.map(f => [f.toolUseId, f]))));
  }
  const started = [];
  sessions.forEach(({ id, title = '', folder, archived = false, archivedAgo, routine, ago = 10, source = 'desktop', remoteMcpServersConfig, parent, spawnedFrom = parent && { sessionId: `local_${parent}`, sideSession: true }, lineageDetached, fileAgo = ago, edgeAgo, createdAgo, forkedFrom, verdict, errorAgo, fields, said = [] }) => {
    const at = back(ago);
    const cwd = folder ? path.join(home, folder) : home;
    if (folder) fs.mkdirSync(cwd, { recursive: true });
    if (source === 'desktop') {
      const record = path.join(records, `local_${id}.json`);
      fs.writeFileSync(record, JSON.stringify({
        sessionId: `local_${id}`, cliSessionId: id, title, cwd, isArchived: archived, lastActivityAt: at,
        ...(routine && { scheduledTaskId: routine }), ...(remoteMcpServersConfig !== undefined && { remoteMcpServersConfig }), ...(spawnedFrom && { spawnedFrom }), ...(lineageDetached !== undefined && { lineageDetached }),
        ...(edgeAgo !== undefined && { lastTurnEdgeAt: back(edgeAgo) }), ...(createdAgo !== undefined && { createdAt: back(createdAgo) }), ...(forkedFrom && { forkedFromSessionId: `local_${forkedFrom}` }),
        ...(verdict && { postTurnSummary: { status_category: verdict } }), ...(errorAgo !== undefined && { error: 'The turn failed.', errorAt: back(errorAgo) }),
        ...fields,
      }));
      if (archivedAgo !== undefined) {
        const changed = back(archivedAgo) / 1000;
        fs.utimesSync(record, changed, changed);
      }
    }
    if (source === 'capcom') started.push({ id, cwd: home, at, title, ...(routine && { routine }) });
    const transcript = path.join(transcripts, `${id}.jsonl`);
    const spoken = said.map((text, n) => ({ type: 'assistant', message: { id: `m${n}`, role: 'assistant', content: [{ type: 'text', text }] } }));
    fs.writeFileSync(transcript, [{ type: 'user', cwd: home, message: { role: 'user', content: title || 'hello' } }, ...spoken].map(e => `${JSON.stringify(e)}\n`).join(''));
    fs.utimesSync(transcript, back(fileAgo) / 1000, back(fileAgo) / 1000);
  });
  if (started.length) fs.writeFileSync(path.join(state, 'started.json'), JSON.stringify(started));
  fs.writeFileSync(path.join(state, 'layout.json'), JSON.stringify({
    seededAt: '2026-10-16T00:00:00.000Z',
    groups,
    pinned: sessions.filter(s => s.pinned).map(s => s.id),
    assignments: Object.fromEntries(sessions.filter(s => s.group && !s.pinned).map(s => [s.id, s.group])),
    ...layout,
  }, null, 2));
  if (!claude) return {};
  const log = path.join(home, 'claude.log');
  const cli = path.join(home, 'claude');
  const usageFile = path.join(home, 'context-usage.json');
  fs.writeFileSync(cli, [
    '#!/usr/bin/env node',
    "import fs from 'node:fs';",
    "import path from 'node:path';",
    "import readline from 'node:readline';",
    `const note = entry => fs.appendFileSync(${JSON.stringify(log)}, JSON.stringify(entry) + '\\n');`,
    "const say = message => process.stdout.write(JSON.stringify(message) + '\\n');",
    `if (['auth', '--claude-in-chrome-mcp'].includes(process.argv[2])) { await import(${JSON.stringify(path.join(home, 'claude-auth.cjs'))}); await new Promise(() => {}); }`,
    "note({ started: process.argv.slice(2), cwd: process.cwd(), configDir: process.env.CLAUDE_CONFIG_DIR ?? null });",
    "const startedOn = process.argv[process.argv.indexOf('--model') + 1];",
    "const namedId = process.argv.includes('--session-id') ? process.argv[process.argv.indexOf('--session-id') + 1] : null;",
    "const projects = path.join(process.env.HOME, '.claude', 'projects');",
    "const transcriptOf = id => (fs.existsSync(projects) ? fs.readdirSync(projects).map(d => path.join(projects, d, `${id}.jsonl`)).find(f => fs.existsSync(f)) : undefined);",
    // The real CLI exits at once when --session-id names a session that already has a transcript (checked on CLI 2.1.309).
    "if (namedId && transcriptOf(namedId)) { process.stderr.write(`Error: Session ID ${namedId} is already in use.\\n`); process.exit(1); }",
    // `-p --cloud <id>` sends its stdin to a session on claude.ai. It is logged as `sent`, and ends with the code in send-exit in the home when it is there.
    "if (process.argv.includes('--cloud')) {",
    "  let text = '';",
    "  for await (const chunk of process.stdin.setEncoding('utf8')) text += chunk;",
    "  note({ sent: process.argv[process.argv.indexOf('--cloud') + 1], text });",
    "  const code = path.join(process.env.HOME, 'send-exit');",
    "  process.exit(fs.existsSync(code) ? Number(fs.readFileSync(code, 'utf8')) : 0);",
    "}",
    // The card mailbox is told apart by its settings file. It answers remote_control with an address that stays for its session id, keeps a transcript
    // as a real session does, and writes to stdout the files a test puts in mailbox-say/<account> in the home, one at a time. See mailboxWrites.
    // It never connects while a file named mailbox-silent is in the home.
    "if (process.argv.some(a => a.endsWith('ghostshell-mailbox.json'))) {",
    "  const id = process.argv[process.argv.indexOf(process.argv.includes('--resume') ? '--resume' : '--session-id') + 1];",
    "  const box = path.join(process.env.HOME, 'mailbox-say', process.env.CLAUDE_CONFIG_DIR ? path.basename(process.env.CLAUDE_CONFIG_DIR) : 'main');",
    "  note({ mailbox: process.pid, id, box: path.basename(box), settings: JSON.parse(fs.readFileSync(process.argv[process.argv.indexOf('--settings') + 1], 'utf8')) });",
    "  fs.mkdirSync(box, { recursive: true });",
    "  const folder = path.join(process.env.HOME, '.claude', 'projects', process.cwd().replace(/[^A-Za-z0-9]/g, '-'));",
    "  fs.mkdirSync(folder, { recursive: true });",
    "  fs.writeFileSync(path.join(folder, `${id}.jsonl`), JSON.stringify({ type: 'user', cwd: process.cwd(), message: { role: 'user', content: 'Mailbox of cards, see https://github.com/example/app/pull/7' } }) + '\\n');",
    "  readline.createInterface({ input: process.stdin }).on('line', line => {",
    "    const m = JSON.parse(line);",
    `    if (m.request?.subtype !== 'remote_control' || fs.existsSync(path.join(process.env.HOME, 'mailbox-silent'))) return;`,
    "    note({ control: 'remote_control', name: m.request.name });",
    "    say({ type: 'control_response', response: { subtype: 'success', request_id: m.request_id, response: { session_url: `https://claude.ai/code/session_box${id.replaceAll('-', '')}` } } });",
    "    setInterval(() => {",
    "      const next = fs.readdirSync(box).filter(name => !name.endsWith('.tmp')).sort()[0];",
    "      if (!next) return;",
    "      process.stdout.write(fs.readFileSync(path.join(box, next)));",
    "      fs.rmSync(path.join(box, next));",
    "    }, 30);",
    "  }).on('close', () => { note({ closed: true, mailboxClosed: process.pid }); process.exit(0); });",
    "  await new Promise(() => {});",
    "}",
    // `/remote-env` and `--cloud` answer from cloud.json in the account's config folder, or else in the home. See setCloud.
    "const cloudFlag = process.argv.find(a => a.startsWith('--cloud='));",
    "if (process.argv.includes('/remote-env') || cloudFlag) {",
    `  const file = [process.env.CLAUDE_CONFIG_DIR && path.join(process.env.CLAUDE_CONFIG_DIR, 'cloud.json'), ${JSON.stringify(path.join(home, 'cloud.json'))}].find(f => f && fs.existsSync(f));`,
    "  const cloud = file ? JSON.parse(fs.readFileSync(file, 'utf8')) : {};",
    "  note({ pid: process.pid });",
    "  if (!cloudFlag) {",
    // The real menu moves the cursor where a space would be, and stays up until it is killed.
    "    const rows = [{ id: 'env_01AnthropicCloud', label: 'Default' }, ...(cloud.computers ?? [])];",
    "    const menu = rows.map((r, i) => `\\x1b[3G${i ? ' ' : '❯'}\\x1b[1C${r.label.replaceAll(' ', '\\x1b[1C')}\\x1b[3C\\x1b[2m${r.id}\\x1b[22m`).join('\\r\\n');",
    "    if (cloud.menu === 'trust') process.stdout.write('Do you trust this folder?\\r\\n');",
    "    else if (cloud.menu !== 'hang') process.stdout.write(`\\x1b[2J\\x1b[HSelect\\x1b[1Cremote\\x1b[1Cenvironment\\r\\n${menu}\\r\\n`);",
    "    setInterval(() => {}, 1000);",
    "  } else {",
    "    const asked = JSON.parse(process.argv[process.argv.indexOf('--settings') + 1]).remote.defaultEnvironmentId;",
    "    await new Promise(resolve => setTimeout(resolve, cloud.wait ?? 0));",
    "    if (cloud.start === 'hang') setInterval(() => {}, 1000);",
    "    else if (cloud.start === 'fail') { process.stderr.write('The fake refused to open it.\\n'); process.exit(1); }",
    "    else {",
    "      const kind = cloud.start === 'cloud' ? 'anthropic_cloud' : 'bridge';",
    "      const where = cloud.start === 'cloud' || cloud.start === 'other' ? 'env_01SomewhereElse' : asked;",
    "      if (cloud.start !== 'nolog') fs.writeFileSync(process.argv[process.argv.indexOf('--debug-file') + 1], `[debug] created session: environment_kind=${kind} environment_id=${where}\\n`);",
    "      process.stdout.write(`Created a remote session.\\r\\nView:\\x1b[1Chttps://claude.ai/code/session_fake${process.pid}?from=cli&m=0\\r\\n`, () => process.exit(0));",
    "    }",
    "  }",
    "  await new Promise(() => {});",
    "}",
    "const held = [];",
    "let begun = false;",
    // A title ask is a one-shot process with plain text on stdin and a JSON answer. It answers 'Fake - generated title' and logs what it was sent as `titled`.
    "const titling = process.argv[process.argv.indexOf('--output-format') + 1] === 'json';",
    "if (titling) {",
    "  let asked = '';",
    "  process.stdin.on('data', d => { asked += d; }).on('end', () => { note({ titled: asked }); say({ type: 'result', result: 'Fake - generated title', is_error: false }); process.exit(0); });",
    "}",
    "if (!titling) readline.createInterface({ input: process.stdin }).on('line', line => {",
    "  try {",
    "    const m = JSON.parse(line);",
    "    if (begun) held.splice(0).forEach(say);",
    "    if (m.type === 'control_request') note({ control: m.request.subtype, ...(m.request.subtype === 'get_context_usage' && { detail: m.request.detail }), ...(m.request.subtype === 'get_usage' && { skip: m.request.skip_behaviors }), ...(m.request.subtype === 'mcp_toggle' && { serverName: m.request.serverName, enabled: m.request.enabled }), ...(m.request.subtype === 'remote_control' && { enabled: m.request.enabled, name: m.request.name }), ...(m.request.subtype === 'decide_held_peer_message' && { hold: m.request.hold_id, decision: m.request.decision, sessionClass: m.request.session_class }) });",
    `    if (m.type === 'control_request' && m.request.subtype === 'interrupt') fs.copyFileSync(${JSON.stringify(path.join(state, 'layout.json'))}, ${JSON.stringify(path.join(home, 'layout-at-interrupt.json'))});`,
    `    if (m.type === 'control_request' && m.request.subtype === 'initialize') say({ type: 'control_response', response: { subtype: 'success', request_id: m.request_id, response: { commands: ${JSON.stringify(CLI_COMMANDS)}, models: ${JSON.stringify(CLI_MODELS)} } } });`,
    "    if (m.type === 'control_request' && m.request.subtype === 'get_usage') {",
    `      const planFile = [process.env.CLAUDE_CONFIG_DIR && path.join(process.env.CLAUDE_CONFIG_DIR, 'plan-usage.json'), ${JSON.stringify(path.join(home, 'plan-usage.json'))}].find(f => f && fs.existsSync(f));`,
    "      const limits = planFile ? JSON.parse(fs.readFileSync(planFile, 'utf8')) : null;",
    `      const wait = fs.existsSync(${JSON.stringify(path.join(home, 'plan-usage-wait'))}) ? Number(fs.readFileSync(${JSON.stringify(path.join(home, 'plan-usage-wait'))}, 'utf8')) : 0;`,
    "      setTimeout(() => say({ type: 'control_response', response: limits ? { subtype: 'success', request_id: m.request_id, response: { rate_limits: { five_hour: null, limits } } } : { subtype: 'error', request_id: m.request_id, error: 'No usage to report.' } }), wait);",
    "    }",
    "    if (m.type === 'control_request' && ['mcp_status', 'mcp_toggle'].includes(m.request.subtype)) {",
    `      const mcpFile = ${JSON.stringify(path.join(home, 'mcp-servers.json'))};`,
    "      const mcpRows = fs.existsSync(mcpFile) ? JSON.parse(fs.readFileSync(mcpFile, 'utf8')) : [];",
    `      const flag = name => { const f = path.join(${JSON.stringify(home)}, name); return fs.existsSync(f) ? fs.readFileSync(f, 'utf8').trim() : ''; };`,
    "      const toggled = m.request.subtype === 'mcp_toggle';",
    "      const fails = toggled && flag('mcp-toggle-fails') === (m.request.enabled ? 'on' : 'off');",
    "      if (toggled && !fails) {",
    "        mcpRows.filter(r => r.name === m.request.serverName).forEach(r => { r.status = m.request.enabled ? 'connected' : 'disabled'; });",
    "        fs.writeFileSync(mcpFile, JSON.stringify(mcpRows));",
    "      }",
    "      const response = fails ? { subtype: 'error', request_id: m.request_id, error: 'The fake refused to start it.' } : { subtype: 'success', request_id: m.request_id, response: toggled ? {} : { mcpServers: mcpRows } };",
    "      setTimeout(() => say({ type: 'control_response', response }), Number(flag('mcp-toggle-wait')) || 0);",
    "    }",
    "    if (m.type === 'control_request' && m.request.subtype === 'get_context_usage') {",
    `      const usage = fs.existsSync(${JSON.stringify(usageFile)}) ? JSON.parse(fs.readFileSync(${JSON.stringify(usageFile)}, 'utf8'))[m.request.detail] : null;`,
    "      say({ type: 'control_response', response: usage ? { subtype: 'success', request_id: m.request_id, response: usage } : { subtype: 'error', request_id: m.request_id, error: 'No usage to report.' } });",
    "    }",
    // Remote Control connects at once, or fails with the reason in remote-control-fails in the home, and its reply carries a link no page may be given. A held message is delivered or dropped as asked.
    "    if (m.type === 'control_request' && m.request.subtype === 'remote_control') {",
    "      say({ type: 'control_response', response: { subtype: 'success', request_id: m.request_id, response: { session_url: 'https://claude.ai/code/link-from-the-fake' } } });",
    `      const failFile = ${JSON.stringify(path.join(home, 'remote-control-fails'))};`,
    "      if (m.request.enabled) say({ type: 'system', subtype: 'bridge_state', ...(fs.existsSync(failFile) ? { state: 'failed', detail: fs.readFileSync(failFile, 'utf8') } : { state: 'connected' }) });",
    "    }",
    "    if (m.type === 'control_request' && m.request.subtype === 'decide_held_peer_message') say({ type: 'control_response', response: { subtype: 'success', request_id: m.request_id, response: { outcome: m.request.decision === 'deliver' ? 'delivered' : 'denied' } } });",
    "    if (m.type === 'control_response') note({ response: m.response.response?.behavior || m.response.subtype, requestId: m.response.request_id, ...(m.response.response?.mcp_response && { mcp: m.response.response.mcp_response }), ...(m.response.response?.updatedPermissions && { rules: m.response.response.updatedPermissions }) });",
    "    if (m.type === 'control_request' && m.request.settings) note({ settings: m.request.settings });",
    "    if (m.type === 'control_request' && ['set_model', 'set_permission_mode', 'apply_flag_settings'].includes(m.request.subtype)) {",
    "      const noFast = m.request.settings?.fastMode === true && ['no-fast-by-the-fake', 'late-no-fast-by-the-fake'].includes(startedOn);",
    "      const error = m.request.model === 'refused-by-the-fake' ? 'The fake refused that model.' : noFast ? 'The fake refused fast mode.' : '';",
    "      const reply = { type: 'control_response', response: error ? { subtype: 'error', request_id: m.request_id, error } : { subtype: 'success', request_id: m.request_id } };",
    "      if (noFast && startedOn === 'late-no-fast-by-the-fake') held.push(reply);",
    "      else say(reply);",
    "    }",
    "    if (m.type !== 'user') return;",
    "    note({ user: m.message.content });",
    "    const said = Array.isArray(m.message.content) ? m.message.content.filter(b => b.type === 'text').map(b => b.text).join('\\n') : String(m.message.content);",
    // The real one says init as it begins a turn on each message. A session it has yet to name says it only for the messages below that begin one.
    "    const known = namedId || (process.argv.includes('--resume') ? process.argv[process.argv.indexOf('--resume') + 1] : null);",
    "    if (known) say({ type: 'system', subtype: 'init', session_id: known, model: 'stub' });",
    // A session named by --session-id writes its transcript when it takes its first message, as the real one does.
    "    if (namedId && !transcriptOf(namedId)) {",
    "      fs.mkdirSync(path.join(projects, '-group-folder'), { recursive: true });",
    "      fs.writeFileSync(path.join(projects, '-group-folder', `${namedId}.jsonl`), JSON.stringify({ type: 'user', cwd: process.cwd(), message: { role: 'user', content: m.message.content } }) + '\\n');",
    "    }",
    "    if (said.startsWith('call ')) {",
    "      const [, first, ...rest] = said.split(' ');",
    "      const [useId, tool, ...json] = first === 'as' ? rest : [null, first, ...rest];",
    "      const meta = useId ? { _meta: { 'claudecode/toolUseId': useId } } : {};",
    "      say({ type: 'control_request', request_id: `call-${useId || tool}`, request: { subtype: 'mcp_message', server_name: 'capcom', message: { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: tool, arguments: JSON.parse(json.join(' ') || '{}'), ...meta } } } });",
    "    }",
    "    if (m.message.content === 'list the tools') say({ type: 'control_request', request_id: 'list-tools', request: { subtype: 'mcp_message', server_name: 'capcom', message: { jsonrpc: '2.0', id: 2, method: 'tools/list' } } });",
    "    if (m.message.content === 'ask to start a session') say({ type: 'control_request', request_id: 'perm-start', request: { subtype: 'can_use_tool', tool_name: 'mcp__capcom__start_group_session', input: { cwd: '/tmp', prompt: 'x' }, permission_suggestions: [{ type: 'addRules', rules: [{ toolName: 'mcp__capcom__start_group_session' }], behavior: 'allow', destination: 'localSettings' }] } });",
    "    if (m.message.content === 'ask to list the group') say({ type: 'control_request', request_id: 'perm-list', request: { subtype: 'can_use_tool', tool_name: 'mcp__capcom__list_group_sessions', input: {} } });",
    "    if (m.message.content === 'ask to list the subs') say({ type: 'control_request', request_id: 'perm-subs', request: { subtype: 'can_use_tool', tool_name: 'mcp__capcom__list_sub_sessions', input: {} } });",
    "    if (said.startsWith('ask to send to ')) say({ type: 'control_request', request_id: 'perm-send', request: { subtype: 'can_use_tool', tool_name: 'mcp__capcom__send_session', input: { session_id: said === 'ask to send to a sub' ? 'kid' : said.slice(15), message: 'Please rebase' }, permission_suggestions: [{ type: 'addRules', rules: [{ toolName: 'mcp__capcom__send_session' }], behavior: 'allow', destination: 'localSettings' }] } });",
    "    if (said.startsWith('ask to use ')) {",
    "      const [, , , first, ...rest] = said.split(' ');",
    "      const [useId, tool, ...json] = first === 'as' ? rest : [null, first, ...rest];",
    "      say({ type: 'control_request', request_id: `perm-${useId || tool}`, request: { subtype: 'can_use_tool', tool_name: `mcp__capcom__${tool}`, ...(useId && { tool_use_id: useId }), input: JSON.parse(json.join(' ') || '{}'), permission_suggestions: [{ type: 'addRules', rules: [{ toolName: `mcp__capcom__${tool}` }], behavior: 'allow', destination: 'localSettings' }] } });",
    "    }",
    "    if (said.startsWith('<session-message')) say({ type: 'result', subtype: 'success', is_error: false, total_cost_usd: 0 });",
    "    if (m.message.content === 'hold a message') say({ type: 'system', subtype: 'peer_message_hold', state: 'held', message_uuid: 'held-1', from_name: 'Worker', cause: 'mode-mismatch', hold_id: 'hold-1', can_deliver: true, session_class: 'bypass', preview: { text: 'Please rebase', is_whole: true } });",
    "    if (m.message.content === 'ask for approval') say({ type: 'control_request', request_id: 'perm-1', request: { subtype: 'can_use_tool', tool_name: 'Bash', input: { command: 'ls' } } });",
    "    if (m.message.content === 'ask to run a write') say({ type: 'control_request', request_id: 'perm-1', request: { subtype: 'can_use_tool', tool_name: 'Bash', input: { command: 'touch x' } } });",
    "    if (m.message.content === 'ask a question') say({ type: 'control_request', request_id: 'perm-ask', request: { subtype: 'can_use_tool', tool_name: 'AskUserQuestion', input: { questions: [{ question: 'Which branch should it use?', header: 'Branch', multiSelect: false, options: [{ label: 'main', description: 'The default' }, { label: 'dev', description: 'The next one' }] }] } } });",
    "    if (m.message.content === 'finish the turn') say({ type: 'result', subtype: 'success', is_error: false, total_cost_usd: 0 });",
    "    if (m.message.content === 'finish the turn with fast mode off') say({ type: 'result', subtype: 'success', is_error: false, total_cost_usd: 0, fast_mode_state: 'off' });",
    "    if (m.message.content === 'hit the usage limit') { say({ type: 'assistant', error: 'rate_limit', message: { role: 'assistant', content: [{ type: 'text', text: \"You've hit your limit, resets at 3pm\" }] } }); say({ type: 'result', subtype: 'success', is_error: true, result: \"You've hit your limit, resets at 3pm\" }); }",
    "    if (m.message.content === 'hit the usage limit with a job running') { say({ type: 'system', subtype: 'background_tasks_changed', tasks: [{ id: 'job', task_id: 'job', task_type: 'local_bash', description: 'Watch the deploy' }] }); say({ type: 'assistant', error: 'rate_limit', message: { role: 'assistant', content: [{ type: 'text', text: \"You've hit your limit, resets at 3pm\" }] } }); say({ type: 'result', subtype: 'success', is_error: true, result: \"You've hit your limit, resets at 3pm\" }); }",
    "    if (m.message.content === 'start a job') say({ type: 'system', subtype: 'background_tasks_changed', tasks: [{ id: 'job', task_id: 'job', task_type: 'local_bash', description: 'Watch the deploy' }] });",
    "    if (m.message.content === 'end the job') say({ type: 'system', subtype: 'background_tasks_changed', tasks: [] });",
    "    if (m.message.content === 'schedule a wakeup') { say({ type: 'assistant', message: { role: 'assistant', content: [{ type: 'tool_use', id: 'wake-1', name: 'ScheduleWakeup', input: { delaySeconds: 1200, prompt: 'check CI', reason: 'x' } }] } }); say({ type: 'result', subtype: 'success', is_error: false, total_cost_usd: 0 }); }",
    "    if (m.message.content === 'hit a busy limit') { say({ type: 'assistant', error: 'rate_limit', message: { role: 'assistant', content: [{ type: 'text', text: 'API Error: Request rejected (429)' }] } }); say({ type: 'result', subtype: 'success', is_error: true, result: 'API Error: Request rejected (429)' }); }",
    "    if (m.message.content === 'fail the turn') say({ type: 'result', subtype: 'success', is_error: true, result: 'The fake turn failed.' });",
    "    if (said === 'begin a session' || said.startsWith('@\\\"') || said.startsWith('<scheduled-task')) {",
    "      say({ type: 'system', subtype: 'init', session_id: namedId || 'begun-by-the-fake', model: 'stub' });",
    "      begun = true;",
    "    }",
    "  } catch {}",
    "}).on('close', () => { note({ closed: true }); process.exit(0); });",
    '',
  ].join('\n'), { mode: 0o755 });
  return { cli, log };
}

// A GitHub CLI that never leaves the machine. It logs its arguments to gh.log in the home, and answers from gh-state.json there: `pulls` is the
// output of pr view for each address, `issues` the output of issue view for each, `threads` the unresolved flags of a pull request's review threads,
// `updated` when each pull request last changed, `activity` its comments, reviews and commits as GraphQL nodes, `rest` the answer of a REST GET for each path, already cut as --jq would, and `fail` makes every call fail. The login is octocat.
const FAKE_GH = `#!/usr/bin/env node
const fs = require('node:fs');
const path = require('node:path');
const home = process.env.HOME;
const args = process.argv.slice(2);
fs.appendFileSync(path.join(home, 'gh.log'), JSON.stringify(args) + '\\n');
const file = path.join(home, 'gh-state.json');
const state = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : {};
const fail = message => { process.stderr.write(message + '\\n'); process.exit(1); };
if (state.fail) fail('The fake gh is broken.');
const named = key => (args.find(a => a.startsWith(key + '=')) || '').slice(key.length + 1);
if (args[0] === 'api' && args[1] === 'user') console.log('octocat');
else if (args[0] === 'api' && args[1] === '-X' && args[2] === 'GET') {
  const answer = (state.rest || {})[args[3]];
  if (answer === undefined) fail('gh: Not Found (HTTP 404)');
  console.log(JSON.stringify(answer));
}
else if (args[0] === 'pr' && args[1] === 'view') {
  const pull = (state.pulls || {})[args[2]];
  if (!pull) fail('Could not resolve to a PullRequest.');
  console.log(JSON.stringify(pull));
} else if (args[0] === 'issue' && args[1] === 'view') {
  const issue = (state.issues || {})[args[2]];
  if (!issue) fail('Could not resolve to an Issue.');
  console.log(JSON.stringify(issue));
} else if (args[0] === 'api' && args[1] === 'graphql' && named('query').includes('updatedAt')) {
  const data = {};
  for (let i = 0; named('o' + i); i++) {
    const url = 'https://github.com/' + named('o' + i) + '/' + named('n' + i) + '/pull/' + named('k' + i);
    data['p' + i] = { pullRequest: { updatedAt: ((state.updated || {})[url]) || '2026-01-01T00:00:00Z' } };
  }
  console.log(JSON.stringify({ data }));
} else if (args[0] === 'api' && args[1] === 'graphql' && named('query').includes('commits(last:20)')) {
  const url = 'https://github.com/' + named('owner') + '/' + named('name') + '/pull/' + named('number');
  const got = (state.activity || {})[url] || {};
  console.log(JSON.stringify({ data: { repository: { pullRequest: { state: got.state || 'OPEN', labels: { nodes: (got.labels || []).map(name => ({ name })) }, comments: { nodes: got.comments || [] }, reviews: { nodes: got.reviews || [] }, commits: { nodes: got.commits || [] } } } } }));
} else if (args[0] === 'api' && args[1] === 'graphql') {
  const url = 'https://github.com/' + named('owner') + '/' + named('name') + '/pull/' + named('number');
  const nodes = ((state.threads || {})[url] || []).map(isResolved => ({ isResolved }));
  console.log(JSON.stringify({ data: { repository: { pullRequest: { reviewThreads: { nodes } } } } }));
} else process.exit(2);
`;

// `gh` in the session options is true for the fake GitHub CLI, or 'missing' for a path with no CLI at it.
function furnishGh(home, gh) {
  const file = path.join(home, gh === 'missing' ? 'no-such-gh' : 'gh');
  if (gh !== 'missing') fs.writeFileSync(file, FAKE_GH, { mode: 0o755 });
  return { gh: file, ghLog: path.join(home, 'gh.log') };
}

export async function start(mac) {
  const home = fs.mkdtempSync(path.join(base, 'home-'));
  const state = path.join(home, 'state');
  fs.mkdirSync(state);
  writePassword(state, PASSWORD);
  const made = mac ? { ...furnish(home, state, mac), ...(mac.gh && furnishGh(home, mac.gh)), autoTitle: !!mac.autoTitle, env: mac.env, nextPort: mac.nextPort } : {};
  return launch(home, state, made);
}

// Every server gets a stub keychain tool, a CLI that answers `auth`, no terminal wrapper, and a scratch folder for the checkout it would update,
// so no test reads the real keychain, runs the real claude or fetches the real repository. A session that asks for a fake CLI has that one answer `auth` too.
function furnishBanners(home) {
  const auth = path.join(home, 'claude-auth.cjs');
  const security = path.join(home, 'security');
  const open = path.join(home, 'open');
  const updateRoot = path.join(home, 'update-root');
  fs.writeFileSync(auth, AUTH_CLI, { mode: 0o755 });
  fs.writeFileSync(security, FAKE_SECURITY, { mode: 0o755 });
  fs.writeFileSync(open, FAKE_OPEN, { mode: 0o755 });
  fs.mkdirSync(updateRoot, { recursive: true });
  return { auth, security, open, updateRoot };
}

// Another process can take a port between `freePort` letting it go and the server listening, so a server that finds its port taken starts again
// on the next one. With `keep` it waits for that port instead. `nextPort` stands in for `freePort` in a test.
async function launch(home, state, made, keep = null) {
  for (let tries = 1; ; tries++) {
    try {
      return await launchOn(keep ?? await (made.nextPort ?? freePort)(), home, state, made);
    } catch (e) {
      if (tries === 10 || !e.message.includes('EADDRINUSE')) throw e;
      if (keep) await new Promise(resolve => setTimeout(resolve, 200));
    }
  }
}

async function launchOn(port, home, state, made) {
  const banners = furnishBanners(home);
  const env = {
    ...process.env, HOME: home, PORT: String(port), CAPCOM_STATE: state, CAPCOM_AUTO_TITLE: made.autoTitle ? '1' : '0', CAPCOM_CLAUDE: made.cli ?? banners.auth,
    CAPCOM_SECURITY: banners.security, CAPCOM_OPEN: banners.open, CAPCOM_UPDATE_ROOT: banners.updateRoot, CAPCOM_RETIRE_QUIET_MS: '300', CAPCOM_SURVEY_DELAY_MS: '2000000000', CAPCOM_SCRIPT: '', ...(made.gh && { CAPCOM_GH: made.gh }), ...made.env,
  };
  // The first account is the CLI's own sign-in, so a folder from the machine running the tests would point it away from the home.
  if (!made.env?.CLAUDE_CONFIG_DIR) delete env.CLAUDE_CONFIG_DIR;
  const child = spawn(process.execPath, ['server.mjs'], { cwd: ROOT, env, stdio: ['ignore', 'pipe', 'pipe'] });
  let errors = '';
  child.stderr.on('data', chunk => { errors += chunk; });
  running.push(child);
  await new Promise((resolve, reject) => {
    let out = '';
    const timer = setTimeout(() => reject(new Error(`The server did not start. ${errors}`)), 15_000);
    child.stdout.on('data', chunk => { out += chunk; if (out.includes('Capcom on')) { clearTimeout(timer); resolve(); } });
    child.once('exit', code => { clearTimeout(timer); reject(new Error(`The server exited with ${code}. ${errors}`)); });
  });
  const server = { port, home, state, origin: `http://localhost:${port}`, tokens: path.join(state, 'tokens.json'), layout: path.join(state, 'layout.json'), cliLog: made.log, ghLog: made.ghLog, errors: () => errors };
  launches.set(server, { child, made });
  return server;
}

// Stops the server behind `s`, as launchd does, and starts another on its home and state folder, to test what a restart keeps. `samePort` keeps
// the port too, for a page that stays open across it.
export async function restart(s, { samePort = false } = {}) {
  const { child, made } = launches.get(s);
  // A server that has already exited sends no exit event, and node --test has no timeout to end the wait.
  if (child.exitCode === null && child.signalCode === null) await new Promise(resolve => { child.once('exit', resolve); child.kill(); });
  return launch(s.home, s.state, made, samePort ? s.port : null);
}

// Ends the server behind `s` with no chance to tidy up, as a crash does. `restart` then starts another.
export async function crash(s) {
  const { child } = launches.get(s);
  if (child.exitCode === null && child.signalCode === null) await new Promise(resolve => { child.once('exit', resolve); child.kill('SIGKILL'); });
}

after(() => { for (const child of running) child.kill(); });

// Restarts `first` with a second account, Second, signed in beside Main, which stays the active one. Resolves with the server and Second's config folder.
export async function withSecondAccount(first) {
  const dir = path.join(first.state, 'accounts', 'second');
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(first.state, 'accounts.json'), JSON.stringify({ active: 'main', autoSwitch: false, accounts: [{ id: 'main', name: 'Main' }, { id: 'second', name: 'Second', dir }] }));
  fs.writeFileSync(path.join(dir, 'auth-state.json'), JSON.stringify({ loggedIn: true, email: 'second@example.com', orgId: 'org-hidden-2', subscriptionType: 'pro' }));
  fs.writeFileSync(path.join(first.home, `keychain-expiry-${serviceFor(dir)}`), String(Date.now() + 20 * 86_400_000));
  const s = await restart(first);
  const { token } = await signIn(s);
  const listed = async () => (await request(s, 'GET', '/api/accounts', { headers: as(token) })).body().accounts;
  await until(async () => (await listed()).every(a => a.signedOut || a.email));
  return { s, token, dir };
}

export function request(s, method, url, { headers = {}, json, form } = {}) {
  const body = json !== undefined ? JSON.stringify(json) : form !== undefined ? new URLSearchParams(form).toString() : undefined;
  const type = json !== undefined ? 'application/json' : form !== undefined ? 'application/x-www-form-urlencoded' : undefined;
  return new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port: s.port, method, path: url, headers: { host: `localhost:${s.port}`, ...(type && { 'content-type': type }), ...headers } }, res => {
      let text = '';
      res.setEncoding('utf8');
      res.on('data', chunk => { text += chunk; });
      res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, text, body: () => JSON.parse(text) }));
    });
    req.on('error', reject);
    req.end(body);
  });
}

export const as = token => ({ cookie: `capcom=${token}`, 'user-agent': CHROME });
export const tokenIn = cookie => /^capcom=([0-9a-f]{64});/.exec(cookie)[1];

export async function signIn(s, headers) {
  const res = await request(s, 'POST', '/login', { form: { password: PASSWORD }, headers: { 'user-agent': CHROME, ...headers } });
  assert.equal(res.status, 303);
  const cookie = res.headers['set-cookie'][0];
  return { res, cookie, token: tokenIn(cookie) };
}

// Linux refuses to open a script for writing while the server is running it (ETXTBSY), so a stub is swapped by renaming a new file over it.
export function swapFile(file, content, mode) {
  const next = `${file}.next.tmp`;
  fs.writeFileSync(next, content, { mode });
  fs.renameSync(next, file);
}

// What the fake CLI has logged so far: how it was started, each message and control message it was sent, and when its input closed.
export const cliCalls = s => (fs.existsSync(s.cliLog) ? jsonLines(s.cliLog) : []);
// The card mailbox of a linked account and the sends to it are neither a start on a computer nor a chat.
export const forCards = args => args.includes('--cloud') || args.some(a => a.endsWith('ghostshell-mailbox.json'));

// What the fake CLI says about computers: `computers` as { id, label } online now, `menu` 'hang' or 'trust', `start` 'cloud', 'other', 'nolog',
// 'hang' or 'fail' for a start that goes wrong, and `wait` in ms before a start answers. `dir` is an account's config folder, or the home.
export const setCloud = (s, cloud, dir = s.home) => fs.writeFileSync(path.join(dir, 'cloud.json'), JSON.stringify(cloud));

// Has the fake card mailbox of `account` write `chunks` to its stdout, each on its own.
let written = 0;
export function mailboxWrites(s, chunks, account = 'main') {
  const box = path.join(s.home, 'mailbox-say', account);
  fs.mkdirSync(box, { recursive: true });
  for (const chunk of chunks) swapFile(path.join(box, String(++written).padStart(6, '0')), chunk, 0o600);
}
// The row the CLI writes for a prompt its hook blocked.
export const blockedRow = prompt => `${JSON.stringify({ type: 'system', subtype: 'informational', content: `UserPromptSubmit operation blocked by hook:\nCard taken by GhostShell.\n\nOriginal prompt: ${prompt}` })}\n`;

// The `open` calls the stub tool has logged: the arguments of each.
export const openCalls = s => {
  const file = path.join(s.home, 'open.log');
  return fs.existsSync(file) ? jsonLines(file) : [];
};

// The `claude --claude-in-chrome-mcp` calls the stub CLI has logged: { dir } for each.
export const chromeCalls = s => {
  const file = path.join(s.home, 'chrome.log');
  return fs.existsSync(file) ? jsonLines(file) : [];
};

// The `claude auth` calls the stub CLI has logged: { args, leaked } for each, with the names of any CLAUDE_CODE_ or ANTHROPIC_ variables it was given.
export const authCalls = s => {
  const file = path.join(s.home, 'auth.log');
  return fs.existsSync(file) ? jsonLines(file) : [];
};

// A viewer of a chat's events, as the page is. `events` fills with { type, data } as they arrive, the first being the chat's status.
export function listen(s, token, id) {
  const events = [];
  const req = http.get({ host: '127.0.0.1', port: s.port, path: `/api/sessions/${id}/events`, headers: { host: `localhost:${s.port}`, ...as(token) } }, res => {
    let text = '';
    res.setEncoding('utf8');
    res.on('data', chunk => {
      text += chunk;
      for (let end = text.indexOf('\n\n'); end >= 0; end = text.indexOf('\n\n')) {
        const block = text.slice(0, end);
        text = text.slice(end + 2);
        const type = /^event: (.*)$/m.exec(block)?.[1];
        if (type) events.push({ type, data: JSON.parse(/^data: (.*)$/m.exec(block)?.[1] || '{}') });
      }
    });
  });
  req.on('error', () => {});
  return { events, close: () => req.destroy() };
}

export async function until(check, ms = 4000) {
  for (let waited = 0; !(await check()); waited += 20) {
    if (waited > ms) throw new Error('timed out waiting');
    await new Promise(resolve => setTimeout(resolve, 20));
  }
}
