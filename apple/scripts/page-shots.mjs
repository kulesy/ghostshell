#!/usr/bin/env node
// Screenshots the web page at phone width, and at the Mac window's default and minimum size, against the same stubs the iPhone run signs in to, so a screen shows the same data on both.
// Headless Chromium, or headless WebKit with --browser webkit. Set PLAYWRIGHT_CORE to the playwright-core folder of a checkout that has it. It never opens a browser the owner uses, port 4310 or ~/.config/capcom.
// WEBKIT_EXECUTABLE names the WebKit to run when playwright-core does not know the one installed, such as ~/Library/Caches/ms-playwright/webkit-2311/pw_run.sh.
//   node apple/scripts/page-shots.mjs [--out <folder>] [--size 375|402|960|640] [--scheme light|dark] [--set chat,groups,empty,organise,routines,files,banners,signin|all] [--only <screen prefix>] [--browser webkit|chromium]
//   node apple/scripts/page-shots.mjs --journeys [--journey <id>] [--out <folder>]
// Writes <out>/page/<width>/<scheme>/<screen>.png. Screen names follow the iPhone UI tests' shot names where one exists.
// --journeys plays apple/scripts/journeys.mjs at 960 wide in light with real clicks and keys, a shot after each step as j-<journey>-<n>-<step>.png, and writes <out>/journeys-web.json.
// A failed step, or a setup that fails, is recorded and its journey skipped from there. Only a crash of the run itself sets the exit code.
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { findChromium, notFound } from '../../test/browser.mjs';
import { meterRoutes, startChatStub, STALL } from './chat-fixtures.mjs';
import { makePng } from './png.mjs';
import { startFilesStub } from './files-fixtures.mjs';
import { startChipStub } from './chip-fixtures.mjs';
import { startGroupStub } from './group-fixtures.mjs';
import { JOURNEYS, shotName, verbOf } from './journeys.mjs';
import { routinesStub } from './routines-fixtures.mjs';
import { startSettingsStub } from './settings-fixtures.mjs';
import { startSidebarStub } from './sidebar-fixtures.mjs';
import { startLinkedStub } from './linked-fixtures.mjs';
import { BANNER_STATES, bannerState, bannersFixture } from './banner-fixtures.mjs';
import { mcpAnswer, sendMcp } from './mcp-fixtures.mjs';
import { CHROME_CLOSED, LIST_FAILED, RENAME_REFUSED, startAccountsStub } from './accounts-fixtures.mjs';
import { startScratch } from './test-server.mjs';

// NOTE: [12 Nov 2026] EK - playwright-core is not a dependency of this repo, so PLAYWRIGHT_CORE points at a checkout that has it.
const { chromium, webkit } = createRequire(import.meta.url)(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const PUBLIC = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', 'public');
const SIZES = { 375: 667, 402: 874, 960: 640, 640: 420 };
const PHONES = [375, 402];
const argv = process.argv.slice(2);
const option = name => (argv.includes(name) ? argv[argv.indexOf(name) + 1] ?? '' : undefined);
const OUT = path.resolve(option('--out') || '/private/tmp/claude-501/parity-survey');
const sizes = option('--size') ? [Number(option('--size'))] : PHONES;
const schemes = option('--scheme') ? [option('--scheme')] : ['light', 'dark'];
const sets = (option('--set') || 'chat,groups,empty').split(',');
const only = option('--only');
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

// MARK: Servers

const TYPES = { '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.png': 'image/png', '.woff2': 'font/woff2', '.webmanifest': 'application/manifest+json' };
const FEATURES = { groupSessions: true, sectionSessions: true, groupEdits: true, groupRename: true, routineEdits: true, routineFiles: true, scheduled: true, subStatus: true,
  pullStatus: true, linkStatus: true, groupUpdates: true, subagents: true, newParent: true, banners: true, accounts: true, accountPins: true, many: true, routineHeadings: true, sendReach: true };
// The shape the real server's list always has, which the page reads without checking. The chat and files stubs send only `ungrouped`.
const LIST = { station: 'stub', projects: [], pinned: [], routines: [], started: [], other: [], sections: [], groups: [] };
const json = (res, body, status = 200) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));

// What the iPhone run's proxy answers in front of the chat stub (apple/scripts/iphone.mjs startFixtures), so the Accounts and Passkeys screens match.
function accountsFixture() {
  const day = 86_400_000;
  const now = Date.now();
  const personal = { id: 'personal', name: 'Personal' };
  const work = { id: 'work', name: 'Work' };
  const limits = [
    { kind: 'session', percent: 62, resetsAt: new Date(now + 95 * 60_000).toISOString(), severity: 'normal' },
    { kind: 'weekly_all', percent: 84, resetsAt: new Date(now + 2 * day).toISOString(), severity: 'warning' },
  ];
  return {
    accounts: {
      autoSwitch: true, waiting: false, chrome: { state: 'elsewhere', to: personal, on: work, email: 'me@example.com' },
      accounts: [
        { id: 'work', name: 'Work', stage: 'idle', signedOut: false, endsAt: now + 20 * day, email: 'me@example.com', planType: 'Max', active: true,
          plan: { limits, at: now }, pinned: { sessions: 2 }, chats: [{ id: 'rich', title: 'Fix the flaky upload test', state: 'working' }] },
        { id: 'personal', name: 'Personal', stage: 'idle', signedOut: false, endsAt: now + 3 * day, email: 'me@home.example', planType: 'Pro', active: false,
          plan: { limits: [limits[0]], at: now }, pinned: {}, chats: [] },
      ],
    },
    passkeys: { available: true, passkeys: [
      { id: 'pk-1', device: 'MacBook Pro, Safari', rpId: 'example.ts.net', created: new Date(now - 40 * day).toISOString(), used: new Date(now - 2 * day).toISOString() },
    ] },
  };
}

// What the Mac's accounts flow answers for the chosen chat's context and the plan's usage, so the ring reads 84,000 of 200,000 tokens with the same parts and bars.
function meterAnswer(pathname, body) {
  const now = Date.now();
  const day = 86_400_000;
  if (pathname.endsWith('/context')) {
    const detail = JSON.parse(body.toString() || '{}').detail;
    return { source: 'process', total: 84_000, window: 200_000, autoCompactAt: 160_000, model: 'claude-opus-4-5',
      ...(detail === 'full' ? { categories: [{ id: 'sys', name: 'System prompt', tokens: 3200 }, { id: 'tools', name: 'Tools', tokens: 14_800 }, { id: 'msgs', name: 'Messages', tokens: 66_000 }],
        free: { name: 'Free space', tokens: 116_000 }, buffer: { name: 'Autocompact buffer', tokens: 40_000 } } : {}) };
  }
  if (pathname.endsWith('/plan')) {
    return { limits: [
      { kind: 'session', percent: 62, resetsAt: new Date(now + 95 * 60_000).toISOString(), severity: 'normal' },
      { kind: 'weekly_all', percent: 84, resetsAt: new Date(now + 2 * day).toISOString(), severity: 'warning' },
      { kind: 'weekly_scoped', group: 'opus', scope: 'Opus', percent: 97, resetsAt: new Date(now + 2 * day).toISOString(), severity: 'critical' },
    ] };
  }
  return undefined;
}

// Opens the context popover of a chat, where the MCP servers are listed.
async function openMcp(page, ctx, id) {
  await ctx.go(`#/s/${id}`);
  await page.getByRole('button', { name: /^Context:/ }).click();
  await page.getByText('MCP servers').waitFor({ timeout: 15_000 });
}

// What the page gets where a stub has no route, so a screen draws its empty state and not an error. The approve route is the exception: the chat stub leaves it out on purpose, so a decision fails.
const empty = pathname => (pathname === '/api/routines' ? { routines: [] } : pathname === '/api/scheduled' ? { scheduled: [] } : /\/chips$/.test(pathname) ? { chips: [] }
  : pathname === '/renew' ? { ok: true } : {});

// A file the stub does not have answers 404 with its error, and the file panel shows that, so these two routes are not turned into an empty answer.
const FILE_ROUTE = /^\/api\/sessions\/[^/]+\/(preview|file)$/;

// What the sign-in page is told when it asks for passkey options. Nothing, unless a shot sets it to show the passkey button or the reason there is none.
let passkeyReply = {};

// Serves public/ and the two page templates itself, so no sign-in is needed, and forwards every other request to the stub. `answer` may
// reply first. `patch` returns a function that changes the stub's JSON body for a path on its way back.
function startProxy(upstream, { answer = () => undefined, patch = () => undefined } = {}) {
  const target = new URL(upstream);
  const server = http.createServer((req, res) => {
    const { pathname } = new URL(req.url, 'http://page');
    if (req.method === 'GET' && (pathname === '/' || pathname === '/index.html')) {
      return void res.writeHead(200, { 'Content-Type': 'text/html' }).end(fs.readFileSync(path.join(PUBLIC, 'index.html'), 'utf8').replace(/\{\{home\}\}/g, '/Users/me').replace(/\{\{station\}\}/g, 'GhostShell'));
    }
    if (req.method === 'GET' && pathname === '/login') {
      return void res.writeHead(200, { 'Content-Type': 'text/html' }).end(fs.readFileSync(path.join(PUBLIC, 'login.html'), 'utf8').replace('{{message}}', ''));
    }
    const type = TYPES[path.extname(pathname)];
    const file = path.join(PUBLIC, pathname);
    if (req.method === 'GET' && type && file.startsWith(PUBLIC + path.sep) && fs.existsSync(file)) {
      return void res.writeHead(200, { 'Content-Type': type, 'Cache-Control': 'no-store' }).end(fs.readFileSync(file));
    }
    if (pathname === '/passkey-options') return req.resume(), json(res, passkeyReply);
    const chunks = [];
    req.on('data', chunk => chunks.push(chunk));
    req.on('end', () => {
      const body = Buffer.concat(chunks);
      const mine = answer(pathname, req, body);
      // A stalled request gets no reply, as a server that is slow to answer.
      if (mine === STALL) return;
      if (mine?.body && mine.status) return void sendMcp(res, mine);
      if (mine !== undefined) return json(res, mine);
      const change = patch(pathname, new URL(req.url, 'http://page').searchParams);
      const up = http.request({ host: target.hostname, port: target.port, path: req.url, method: req.method, headers: { ...req.headers, host: target.host } }, reply => {
        if (reply.statusCode === 404 && (pathname.startsWith('/api/') || pathname === '/renew') && !pathname.endsWith('/approve') && !FILE_ROUTE.test(pathname)) { reply.resume(); return void json(res, empty(pathname)); }
        if (!change || reply.statusCode >= 400) { res.writeHead(reply.statusCode, reply.headers); return void reply.pipe(res); }
        const parts = [];
        reply.on('data', chunk => parts.push(chunk));
        reply.on('end', () => {
          const out = Buffer.from(JSON.stringify(change(JSON.parse(Buffer.concat(parts).toString() || '{}'))));
          res.writeHead(reply.statusCode, { ...reply.headers, 'content-length': out.length }).end(out);
        });
      });
      up.on('error', () => res.destroy());
      res.on('close', () => up.destroy());
      up.end(body);
    });
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve({
    address: `http://localhost:${server.address().port}`,
    stop: () => { server.closeAllConnections(); server.close(); },
  })));
}

// The server's system notices carry a `details` list that the chat stub leaves out, and the page reads its length. The files and groups stubs
// ignore `after`, so the page's poll would append the whole chat again.
// A journey sends a message and waits for the reply, so it keeps the stub's `after` answers.
const forMessages = (query, live = false) => body => ({ ...body, items: query.has('after') && !live ? [] : body.items.map(i => (i.kind === 'system' && !i.details ? { ...i, details: [] } : i)),
  ...(query.has('after') && !live && { start: body.end }) });
const forList = (features, live) => (p, query) => (p === '/api/sessions' ? body => ({ ...LIST, ...body, ...(features && { features }) }) : /\/messages$/.test(p) ? forMessages(query, live) : undefined);

// Each set starts its stubs fresh, so what one screen changes never reaches the next run.
const SETS = {
  // `journey` is for the journeys run: the stub takes approvals and the page's polls reach it.
  async chat({ journey = false, archive = false, extra = [] } = {}) {
    const stub = await startChatStub({ decisions: journey, archive, extra });
    const fixtures = accountsFixture();
    const proxy = await startProxy(stub.address, {
      answer: (p, req, body) => (p === '/api/accounts' || p === '/api/accounts/plan' ? fixtures.accounts : p === '/api/passkeys' ? fixtures.passkeys : p === '/api/passkeys/remove' ? { passkeys: [] } : p === '/api/settings' ? { sendReach: 'family' } : meterRoutes(p, body)),
      patch: forList(FEATURES, journey),
    });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // The chat set with the cut held message, apart so the other chat shots keep their sidebar.
  holdscut: () => SETS.chat({ extra: ['holds-cut'] }),
  // The chat stub with a chat that has two sessions under it, for the Sub sessions button and panel.
  async subs() {
    const stub = await startChatStub({ nested: true });
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // The chat set with the chats only the page draws: sent quotes, thread dividers and a thread that fails to load.
  async chatmore() {
    const stub = await startChatStub({ more: true });
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // The chat whose messages are held while a restart waits, with the draining banner.
  async restartheld() {
    const stub = await startChatStub({ held: true });
    const proxy = await startProxy(stub.address, { patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // The prompt box in one of the chat stub's `composer` variants, with the chats only the page draws (a long reply to quote, terminals with no runs).
  async composer(variant = '') {
    const stub = await startChatStub({ more: true, composer: variant });
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  termstates: () => SETS.composer(),
  composermax: () => SETS.composer('maxeffort'),
  composernostatus: () => SETS.composer('nostatus'),
  composermodelsloading: () => SETS.composer('modelsloading'),
  composermodelsfail: () => SETS.composer('modelsfail'),
  composercommandsloading: () => SETS.composer('commandsloading'),
  composercommandsfail: () => SETS.composer('commandsfail'),
  composerlimits: () => SETS.composer('limits'),
  composerupload: () => SETS.composer('uploadheld'),
  composernewheld: () => SETS.composer('newheld'),
  composersending: () => SETS.composer('sendheld'),
  // A reply that links pull requests and issues in each state, from the fixture the Mac's shots read too.
  async linkreplies() {
    const stub = await startChatStub({ extra: ['linkreply'] });
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  async banners() {
    const stub = await startChatStub();
    const fixtures = accountsFixture();
    // The Mac's Work account is pinned to two sessions and a group, where the iPhone's has two sessions.
    fixtures.accounts.accounts[0].pinned = { sessions: 2, groups: 1 };
    const proxy = await startProxy(stub.address, {
      answer: (p, req, body) => (p === '/api/accounts' || p === '/api/accounts/plan' ? fixtures.accounts : p === '/api/banners' ? bannersFixture() : p === '/api/passkeys' ? fixtures.passkeys : mcpAnswer(p, body, ['long']) ?? meterAnswer(p, body)),
      // The Mac's chosen chat runs on the Work account, which is what its row says.
      patch: (p, query) => (p === '/api/sessions' ? body => ({ ...LIST, ...body, features: FEATURES, ungrouped: body.ungrouped.map(row => (row.id === 'rich' ? { ...row, account: 'work' } : row)) }) : forList(FEATURES)(p, query)),
    });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // One banner on its own, from the banner fixtures the Mac flow reads too.
  async bannerstate(name) {
    const stub = await startChatStub();
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? bannerState(name) : undefined), patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  bannersignedout: () => SETS.bannerstate('signedout'),
  bannerwaiting: () => SETS.bannerstate('waiting'),
  bannerfailed: () => SETS.bannerstate('failed'),
  bannerblocked: () => SETS.bannerstate('blocked'),
  bannerupdating: () => SETS.bannerstate('updating'),
  // The Accounts and Passkeys screens in the variants the Mac flow stages too.
  async accountstate(variant) {
    const stub = await startAccountsStub(variant);
    const proxy = await startProxy(stub.address, { patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  accountrows: () => SETS.accountstate('rows'),
  accountchrome: () => SETS.accountstate('chrome'),
  accountrename: () => SETS.accountstate('rename'),
  accountloading: () => SETS.accountstate('loading'),
  accountloadfail: () => SETS.accountstate('loadfail'),
  accountpasskeys: () => SETS.accountstate('passkeys'),
  listloading: () => SETS.accountstate('listloading'),
  listfail: () => SETS.accountstate('listfail'),
  async files() {
    const stub = await startFilesStub();
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList() });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // The Mac marks flow's index: every mark, a family, a routine with earlier runs, groups, a project and an index problem. An archive is accepted and recorded.
  async marks(options, features = FEATURES) {
    const stub = await startSidebarStub(options);
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList(features) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  marksempty: () => SETS.marks({ pinned: false }),
  // The projects rail's own data, with a project add, rename and remove that stick. The Mac rail flow draws the same.
  rail: () => SETS.marks({ variant: 'rail' }),
  // The Mac find flow's data: the row menu's Move to and Nest under lists with their search box.
  find: () => SETS.marks({ variant: 'rail' }),
  // The Mac drag flow's data: a second Home group, and a server that takes group edits, several sessions and a project order.
  drag: () => SETS.marks({ variant: 'drag' }, { ...FEATURES, projectOrder: true }),
  // The marks index with one change each, for the organise menus and their refusals.
  markorg: () => SETS.marks({}),
  markorgfail: () => SETS.marks({ variant: 'layoutfail' }),
  markorgroutine: () => SETS.marks({ variant: 'projectroutine' }),
  markorgmenu: () => SETS.marks({ variant: 'routinemenu' }),
  markorgnoedits: () => SETS.marks({}, { ...FEATURES, groupEdits: false, groupRename: false }),
  // The Settings pane against the Mac accounts flow's /api/settings, in the modes its fixture has.
  async settings(mode, sendReach) {
    const stub = await startSettingsStub(mode, sendReach);
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // The Mac holds the save of "Its own family" after an earlier save to project, so the page starts on project.
  settingssaving: () => SETS.settings('hold', 'project'),
  settingsrefused: () => SETS.settings('refuse'),
  settingsloadfailed: () => SETS.settings('loadfail'),
  async chips() {
    const stub = await startChipStub();
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList(FEATURES) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // The Chips page against the chip stub's list: with its chips, with none and with a failure. The stub's chip count and `chips` feature pass through the list patch.
  async chipspage(mode) {
    const stub = await startChipStub({ list: true, mode });
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList({ ...FEATURES, chips: true }) });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  chipslist: () => SETS.chipspage('list'),
  chipsempty: () => SETS.chipspage('empty'),
  chipserror: () => SETS.chipspage('error'),
  // Sessions on a linked computer, named after the Mac linked flow's shots. The variants change what the Runs on menu lists.
  async linked(variant = '') {
    const stub = await startLinkedStub(variant);
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList() });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  linkednone: () => SETS.linked('none'),
  linkedfail: () => SETS.linked('fail'),
  async groups(variant = '') {
    const stub = await startGroupStub(variant);
    const proxy = await startProxy(stub.address, { answer: p => (p === '/api/banners' ? {} : undefined), patch: forList() });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
  // The groups stub with one change each, so the default group shots keep their data.
  groupempty: () => SETS.groups('empty'),
  groupnosub: () => SETS.groups('nosub'),
  groupunloaded: () => SETS.groups('unloaded'),
  groupnogroups: () => SETS.groups('nogroups'),
  groupopening: () => SETS.groups('opening'),
  groupopenfail: () => SETS.groups('openfail'),
  groupworking: () => SETS.groups('working'),
  groupsumfail: () => SETS.groups('summariesfail'),
  groupedits: () => SETS.groups('edits'),
  groupworkedits: () => SETS.groups('workingedits'),
  groupreplies: () => SETS.groups('replystates'),
  groupsendok: () => SETS.groups('sendok'),
  grouparchivefail: () => SETS.groups('archivefail'),
  async routines(extra = {}) {
    const stub = routinesStub({ accept: extra.accept, variant: extra.variant });
    await new Promise(resolve => stub.server.listen(0, '127.0.0.1', resolve));
    const proxy = await startProxy(`http://localhost:${stub.server.address().port}`, {
      answer: p => (p === '/api/banners' ? {} : extra.answer?.(p)),
      patch: forList(extra.features ?? FEATURES),
    });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.server.closeAllConnections(); stub.server.close(); } };
  },
  // The routines stub with one extra state each, so the default routines shots keep their data.
  routinenotes: () => SETS.routines({ variant: 'notes' }),
  routinelong: () => SETS.routines({ variant: 'long' }),
  routineproblem: () => SETS.routines({ variant: 'problem' }),
  routinefailing: () => SETS.routines({ variant: 'failing' }),
  routineloading: () => SETS.routines({ variant: 'loading' }),
  routinerefused: () => SETS.routines(),
  routinenotice: () => SETS.routines({ variant: 'notice' }),
  routinescheduledform: () => SETS.routines(),
  routinereadonly: () => SETS.routines({ variant: 'readonly', features: { ...FEATURES, routineEdits: false } }),
  // The scratch server serves the real page, so the browser signs in to it with its password.
  async organise() {
    const scratch = await startScratch();
    return { address: scratch.address, password: fs.readFileSync(scratch.passwordFile, 'utf8').trim(), stop: () => scratch.stop() };
  },
  // The scratch server renders the real sign-in page and its errors. The screens sign in themselves.
  async signin() {
    const scratch = await startScratch();
    return { address: scratch.address, stop: () => scratch.stop() };
  },
  // Empty states: a list with no sessions, no routines, no scheduled sessions, no accounts and no passkeys.
  async empty() {
    const stub = await startChatStub();
    // `/__project` adds an empty project to the list, `/__group` a project with one group and no sessions, and `/__problem` turns on its problem line, as the iPhone run's blank lists do.
    let problem = false;
    let project = false;
    let group = false;
    const proxy = await startProxy(stub.address, {
      answer: p => (p === '/__problem' ? (problem = true, {}) : p === '/__project' ? (project = true, group = false, {}) : p === '/__group' ? (group = true, project = false, {}) : p === '/api/sessions' ? { ...LIST, projects: project ? [{ id: 'empty', name: 'Empty' }] : group ? [{ id: 'site', name: 'Site' }] : [], groups: group ? [{ id: 'g1', name: 'Release', project: 'site', sessions: [] }] : [], ...(problem ? { problem: 'Could not read the Desktop list' } : {}), features: FEATURES, ungrouped: [] }
        : p === '/api/routines' ? { routines: [] } : p === '/api/scheduled' ? { scheduled: [] } : p === '/api/banners' ? {}
        : p === '/api/accounts' || p === '/api/accounts/plan' ? { autoSwitch: false, waiting: false, accounts: [] } : p === '/api/passkeys' ? { available: true, passkeys: [] } : undefined),
    });
    return { address: proxy.address, stop: () => { proxy.stop(); stub.stop(); } };
  },
};

// MARK: Screens

// Each screen is [name, run(page, ctx)], and a third entry of 'phone' keeps it to the phone widths so the Mac run is unchanged, 'desktop' keeps it to the Mac's two, 'wide' to 960 with the viewport widened for a panel beside the chat, and 'docked' to 960 as it is, where the rail docks. `ctx.go(hash)` opens a route and waits for the page to draw, and `ctx.shot()` saves the current look under the screen's name.
// The page's own scroll box in a chat, scrolled from its end by `back` pixels.
const scrollThread = (page, back) => page.evaluate(b => { const t = document.querySelector('.transcript'); t.scrollTop = Math.max(0, t.scrollHeight - t.clientHeight - b); }, back);
// The sign-in page after the server answered the passkey question with `reply`. A headless browser has no autofill passkeys, so the autofill request that
// would follow the options is switched off, or it would end with a notice of its own.
const signInWithPasskeyReply = reply => async (page, ctx) => {
  passkeyReply = reply;
  try {
    await page.addInitScript(() => { if (window.PublicKeyCredential) window.PublicKeyCredential.isConditionalMediationAvailable = async () => false; });
    await page.goto(`${ctx.address}/login`);
    await sleep(800);
  } finally {
    passkeyReply = {};
  }
};

const archiveEmpty = async (page, ctx) => {
  await ctx.go('#/s/empty');
  await page.getByRole('button', { name: 'Archive', exact: true }).first().click();
  await page.getByText('Archived “A chat with nothing in it yet”.').first().waitFor({ timeout: 15_000 });
  await page.getByText('Show me a widget that tries to send a message on its own.').first().waitFor({ timeout: 15_000 });
};

const chatScreen = (id, text, after = async () => {}) => async (page, ctx) => {
  await ctx.go(`#/s/${id}`);
  await page.getByText(text).first().waitFor({ timeout: 15_000 });
  await after(page, ctx);
};

// The reply of the `linkreply` chat once its seven badges are drawn: the merged one twice, and none after the link the server cannot read.
const linkReply = (after = async () => {}) => chatScreen('linkreply', 'so look at it before the others.', async (page, ctx) => {
  await page.waitForFunction(() => document.querySelectorAll('.link-badge').length === 7, null, { timeout: 15_000 });
  await sleep(500);
  await after(page, ctx);
});

// The prompt box's states. `openModels` opens the model button's menu.
const COMPOSER_WAIT = 'I renamed it in 4 files';
const openModels = async page => { await page.locator('#model').click(); await page.getByText('More models').waitFor({ timeout: 15_000 }); };
// Selects the long reply from its first paragraph to its fourth, as a drag does.
const selectParagraphs = page => page.evaluate(() => {
  const paragraphs = [...document.querySelectorAll('.transcript p')].filter(p => /^(First|Fourth),/.test(p.textContent));
  const range = document.createRange();
  range.setStart(paragraphs[0].firstChild, 0);
  range.setEnd(paragraphs[1].lastChild, paragraphs[1].lastChild.length);
  document.getSelection().removeAllRanges();
  document.getSelection().addRange(range);
});
// A file of `bytes` bytes in a folder of its own, for the upload limits.
const fileOf = (name, bytes) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-page-composer-'));
  fs.writeFileSync(path.join(dir, name), 'x'.repeat(bytes));
  return path.join(dir, name);
};
// Opens the terminal tab of a terminal chat, unless an earlier screen left it open, and waits for `shown` in it.
const terminalScreen = (chat, shown, after = async () => {}) => chatScreen(chat, chat === 'term' ? 'Both blocks have a Run button' : 'It is open and waiting for a command.', async (page, ctx) => {
  if (!await page.locator('#term-input').isVisible()) await page.getByRole('button', { name: 'Terminal', exact: true }).click();
  await page.getByText(shown).first().waitFor({ timeout: 15_000 });
  await after(page, ctx);
});

// A chat whose widget asks the owner before it sends or opens anything.
const widgetAsk = (id, text, after = async () => {}) => chatScreen(id, 'Show me a widget', async (page, ctx) => {
  await page.getByText(text).first().waitFor({ timeout: 15_000 });
  await after(page, ctx);
});

// Opens a link in the files chat and waits for `shown` in the panel, or `wait` ms when the file has no text to wait for.
const fileScreen = (link, shown, wait = 600, chat = 'files', last = 'All five match the notes.') => async (page, ctx) => {
  await ctx.go(`#/s/${chat}`);
  await page.getByText(last).first().waitFor({ timeout: 15_000 });
  await page.getByText(link, { exact: true }).first().click();
  if (shown) await page.getByText(shown).first().waitFor({ timeout: 15_000 });
  await sleep(wait);
};

// Opens the terminal panel on the `term` chat. The stub's command stays stopped once a screen stops it, so the running screens come first.
const openTerminal = async page => {
  await page.getByRole('button', { name: 'Terminal', exact: true }).or(page.locator('#term-input')).first().waitFor({ timeout: 15_000 });
  if (!await page.locator('#term-input').count()) await page.getByRole('button', { name: 'Terminal', exact: true }).click();
  await page.locator('#term-input').waitFor({ timeout: 15_000 });
};
// The Mac's wide shots have the chat pane 704pt or more across, with the sidebar at 270pt: a 722pt pane on the runner's screen. The page's sidebar is 383px, so the viewport is 1105px for the same pane.
// A screen marked 'wide' runs at 960 only, and the run puts the viewport back after its shot.
const WIDE = 1105;
const wide = run => async (page, ctx) => {
  await page.setViewportSize({ width: WIDE, height: SIZES[960] });
  await ctx.go('#/');
  await page.evaluate(() => localStorage.clear());
  await run(page, ctx);
};
// The Subagents tab on the `subagents` chat as the Mac shots stage it: the running card open, and with `finished` the fold and the done card open as well.
const agentsScreen = finished => async (page, ctx) => {
  await ctx.go('#/s/subagents');
  await page.evaluate(() => localStorage.clear());
  await ctx.go('#/s/subagents');
  await page.getByText('I started three helpers').first().waitFor({ timeout: 15_000 });
  await page.getByRole('button', { name: /^Subagents:/ }).click();
  await page.locator('[data-agent="ag-run"] .agent-card').click();
  await page.locator('[data-agent="ag-run"] .agent-step').first().waitFor({ timeout: 15_000 });
  if (finished) {
    await page.locator('.status-fold').click();
    await page.locator('[data-agent="ag-done"] .agent-card').click();
    await page.locator('[data-agent="ag-done"] .agent-reply').waitFor({ timeout: 15_000 });
  }
  // The Mac shots press without a pointer, so no card shows its hover there.
  await page.mouse.move(0, 0);
  await sleep(800);
};
const stopTerminal = async page => {
  await openTerminal(page);
  const stop = page.getByRole('button', { name: 'Stop command' });
  if (await stop.count()) await stop.click();
  await page.getByText('Command in ').first().waitFor({ state: 'attached', timeout: 15_000 });
};

// The group stub's first group chat, opened on its Sub sessions tab.
const openGroupChat = async (page, ctx) => {
  await ctx.go('#/');
  const panel = page.locator('#panel[aria-label="Sub sessions"]');
  await page.locator('a.group-head').first().click();
  await sleep(1500);
  if (!await panel.count()) await page.getByRole('button', { name: /^Sub sessions/ }).first().click();
  await panel.waitFor();
};
const selectMode = async (page, ctx) => {
  await ctx.go('#/');
  await page.locator('button.more[aria-label^="Actions for"]').first().click();
  await page.getByRole('menuitem', { name: /^Select/ }).first().click();
  await sleep(600);
};

// Edit mode with one named row chosen, as the iPhone's long press on it and Select does.
const selectRow = async (page, ctx, title) => {
  await ctx.go('#/');
  await page.locator(`button.more[aria-label="Actions for ${title}"]`).click();
  await page.getByRole('menuitem', { name: /^Select/ }).first().click();
  await sleep(600);
};

// NOTES.md in the files chat, open in the editor, then `after`.
const editScreen = (after = async () => {}) => async (page, ctx) => {
  await ctx.go('#/s/files');
  await page.evaluate(() => localStorage.clear());
  await fileScreen('NOTES.md:14', 'Upload notes', 0)(page, ctx);
  await page.getByRole('button', { name: 'Edit file' }).click();
  await page.getByRole('textbox', { name: 'Edit NOTES.md' }).waitFor();
  await after(page);
};

// The routines and scheduled forms, which scroll inside the page's own box.
const newRoutine = async (page, ctx) => { await ctx.go('#/routines'); await page.getByRole('link', { name: 'New routine' }).locator('visible=true').first().click(); await page.getByLabel('Title', { exact: true }).waitFor(); };
const editRoutine = async (page, ctx) => {
  await ctx.go('#/routines');
  await page.getByRole('button', { name: 'Actions for Nightly check' }).locator('visible=true').first().click();
  await page.getByRole('menuitem', { name: 'Edit' }).click();
  await page.getByLabel('Title', { exact: true }).waitFor();
};
const newScheduled = async (page, ctx) => { await ctx.go('#/scheduled'); await page.getByRole('link', { name: 'Schedule a session' }).locator('visible=true').first().click(); await page.getByLabel('Title', { exact: true }).waitFor(); };
const scrollToEnd = page => page.evaluate(() => { for (const el of document.querySelectorAll('*')) if (el.scrollHeight > el.clientHeight + 50 && getComputedStyle(el).overflowY !== 'visible') el.scrollTop = el.scrollHeight; });

// The files chat's first tool picture opened in the viewer, then moved on `next` times with the Next button.
const toolViewer = next => async (page, ctx) => {
  await ctx.go('#/s/files');
  await page.getByText('All five match the notes.').first().waitFor({ timeout: 15_000 });
  await sleep(1200);
  await page.locator('.tool-images img, .result-images img, .thumb').first().click();
  for (let i = 0; i < next; i++) await page.getByRole('button', { name: 'Next image' }).click();
  await sleep(800);
};
// Answers /api/banners with the update banner alone, as the Mac's stub does after its other banners are taken off. A later call replaces an earlier one.
const answerUpdateBanner = (page, over) => page.route(/\/api\/banners(\?|$)/, route => route.fulfill({ json: { update: { ...bannersFixture().update, ...over } } }));
// The page draws the banner's own text, which is the one thing the fixture's state adds to the list.
const bannerShot = async (page, ctx, name) => { await ctx.go('#/'); await page.getByText(BANNER_STATES[name].text).first().waitFor({ timeout: 15_000 }); };

// A group's chat with its Sub sessions panel open, which the page holds back at this width until the header button is pressed.
// The sidebar's rows stay in the page but hidden at 640 wide, so a name they share with the panel is waited for in its visible match.
const groupPanel = (text, after = async () => {}) => async (page, ctx) => {
  await ctx.go('#/g/g1');
  const button = page.getByRole('button', { name: /^Sub sessions/ });
  await button.waitFor({ timeout: 15_000 });
  if (!await page.locator('.subs').count()) await button.click();
  await visible(page, text).first().waitFor({ timeout: 15_000 });
  await after(page, ctx);
};
// A group's stub pane, which draws no chat: what it says is the check.
// The rail stays open between screens in a set, so it is opened only when Website is not in it yet.
const openProjects = async page => { if (!(await page.locator('button.more[aria-label="Actions for Website"]').count())) await page.locator('button.projects-toggle').click(); };
const openFind = async (page, ctx, item) => {
  await ctx.go('#/');
  await page.locator('button.more[aria-label="Actions for Still working"]').click();
  await page.getByRole('menuitem', { name: item }).click();
  await page.locator('.menu-search-input').waitFor({ timeout: 15_000 });
};
// Opens or shuts the rail by its toggle, whichever way it is now. The header's toggle comes first on the page, and the sheet's own head button is the one that shows while the sheet is open.
const setRail = async (page, open) => {
  const toggle = page.locator('button.projects-toggle').last();
  await toggle.waitFor({ timeout: 15_000 });
  if ((await toggle.getAttribute('aria-expanded')) !== String(open)) await toggle.click();
  await page.waitForSelector(`button.projects-toggle[aria-expanded="${open}"]`);
  await sleep(300);
};
// A real pointer drag, left held for the shot: press on `grip`, move past the slop and on to `target` (`at` is how far down it and `across` how far along, from 0 to 1). `letGo` ends it
// with Escape, as a person cancels one, before the next screen.
// The page scrolls its list while the pointer is within 56px of an edge, so each end is first centred in its scroller. The target is centred again after the lift, because at 640 the two don't fit in one view.
const centre = el => el.evaluate(node => {
  let box = node.parentElement;
  while (box && !(/auto|scroll/.test(getComputedStyle(box).overflowY) && box.scrollHeight > box.clientHeight)) box = box.parentElement;
  if (!box) return;
  const at = node.getBoundingClientRect();
  const view = box.getBoundingClientRect();
  box.scrollTop += at.top + at.height / 2 - (view.top + view.height / 2);
});
// `aside` presses the grip near its left end and aims at the target's right end, so the lifted copy sits off to the right and the target's own lit state stays in view.
const holdDrag = async (page, grip, target, at = 0.5, aside = false) => {
  await grip.scrollIntoViewIfNeeded();
  await centre(grip);
  const from = await grip.boundingBox();
  const pressX = from.x + from.width * (aside ? 0.1 : 0.5);
  await page.mouse.move(pressX, from.y + from.height / 2);
  await page.mouse.down();
  await page.mouse.move(pressX + 12, from.y + from.height / 2 + 12, { steps: 4 });
  await centre(target);
  const to = await target.boundingBox();
  await page.mouse.move(to.x + to.width * (aside ? 0.9 : 0.5), to.y + to.height * at, { steps: 12 });
  await sleep(400);
};
const letGo = async page => { await page.keyboard.press('Escape'); await page.mouse.up().catch(() => {}); await sleep(200); };
const groupStub = (hash, text) => async (page, ctx) => { await ctx.go(hash); await page.getByText(text).first().waitFor({ timeout: 15_000 }); };

const chipsShot = text => async (page, ctx) => { await ctx.go('#/chips'); await page.getByText(text).first().waitFor({ timeout: 15_000 }); };

// A session on a linked computer, waiting for `text`, which the sidebar may also hold out of sight.
const linkedScreen = (hash, text, after = async () => {}) => async (page, ctx) => {
  await ctx.go(hash);
  await visible(page, text).first().waitFor({ timeout: 15_000 });
  await after(page, ctx);
};
// A new session in a group whose project runs on an offline computer, sent so the page asks about it.
const offlineStart = (group, computer) => linkedScreen(`#/new/${group}`, `Starts on ${computer} in`, async page => {
  await page.locator('#text').fill('Add a footer to the page');
  await page.getByRole('button', { name: 'Send', exact: true }).click();
  await page.getByText(`${computer} is offline`).first().waitFor({ timeout: 15_000 });
});
const closeSubs = async page => {
  const close = page.getByRole('button', { name: 'Close panel', exact: true }).locator('visible=true');
  if (await close.count()) await close.click();
  await visible(page, 'Started on Work laptop').first().waitFor({ timeout: 15_000 });
};
// The Website project's Runs on menu, open on its list of computers.
const runsOnMenu = text => async (page, ctx) => {
  await ctx.go('#/');
  await openProjects(page);
  await page.locator('button.more[aria-label="Actions for Website"]').click();
  await page.getByRole('menuitem', { name: /^Runs on/ }).click();
  await page.getByText(text).first().waitFor({ timeout: 15_000 });
};

const SCREENS = {
  restartheld: [
    ['chat-held', chatScreen('held', 'Tag the release once the checks pass.', async page => {
      await page.getByText('Sends once GhostShell has restarted.').first().waitFor({ timeout: 15_000 });
      // Below the desktop width the banner is in the list behind the chat, so it only has to be in the page.
      await page.getByText('New messages wait until then.').first().waitFor({ state: 'attached', timeout: 15_000 });
      await sleep(500);
    })],
  ],
  linked: [
    ['17-linked-rows', linkedScreen('#/', 'Choose a logo colour')],
    ['17-linked-card', linkedScreen('#/s/r-wait', 'npm test')],
    ['17-linked-away', linkedScreen('#/s/r-wait', 'npm test', async page => {
      await page.getByRole('button', { name: 'Allow', exact: true }).click();
      await visible(page, 'Open on claude.ai').first().waitFor({ timeout: 15_000 });
    })],
    // The stub's card was allowed by the screen before, so only what the computer says about its prompts changes here.
    ['17-linked-cardsoff', async (page, ctx) => {
      await fetch(`${ctx.address}/__mode?to=cardsoff`);
      await linkedScreen('#/s/r-wait', 'answer its prompts on claude.ai')(page, ctx);
    }],
    ['17-linked-cut', linkedScreen('#/s/r-cut', 'This is too long to show in full.')],
    ['17-linked-answering', linkedScreen('#/s/r-answering', 'Your answer is on its way to Work laptop.')],
    ['17-linked-unreachable', linkedScreen('#/s/r-unreachable', 'GhostShell could not reach the session on Work laptop.')],
    ['17-linked-question', linkedScreen('#/s/r-question', 'Which colour should the logo use?')],
    ['17-linked-subs', groupPanel('On another computer')],
    // At phone width the Sub sessions panel covers the chat until it is closed.
    ['17-linked-chip', linkedScreen('#/g/g1', 'Two tasks are left.', closeSubs)],
    ['17-linked-chip-starting', linkedScreen('#/g/g1', 'Started on Work laptop', async page => {
      await page.getByRole('button', { name: 'Start session', exact: true }).first().click();
      await page.getByRole('button', { name: 'Starting' }).waitFor({ timeout: 15_000 });
    })],
    ['17-linked-chips-page', chipsShot('Cover the retry with a test')],
    ['17-linked-chips-starting', async (page, ctx) => {
      await chipsShot('Cover the retry with a test')(page, ctx);
      await page.getByRole('button', { name: 'Start session', exact: true }).last().click();
      await page.getByRole('button', { name: 'Starting' }).waitFor({ timeout: 15_000 });
    }],
    ['17-linked-draft', linkedScreen('#/new/g2', 'Starts on Home desktop in')],
    ['17-linked-offline', offlineStart('g2', 'Home desktop')],
    ['17-linked-cannot', offlineStart('g3', 'Office PC')],
    ['17-linked-runs-on', runsOnMenu('Offline')],
  ],
  linkednone: [
    ['17-linked-runs-on-none', runsOnMenu('No computer is online.')],
  ],
  linkedfail: [
    ['17-linked-runs-on-fail', runsOnMenu('claude.ai could not be reached.')],
  ],
  chipslist: [
    ['chips-tab', async (page, ctx) => { await ctx.go('#/'); await page.locator('a.chips-tab').waitFor({ timeout: 15_000 }); }],
    ['chips-page', chipsShot('Add a retry to the upload step')],
    // The chats the Mac no longer has come last, under the fold of the window, so this one is scrolled to the end as the Mac's is.
    ['chips-gone', async (page, ctx) => {
      await chipsShot('Remove the old upload script')(page, ctx);
      await page.locator('.chips-body').evaluate(el => { el.scrollTop = el.scrollHeight; });
    }],
  ],
  chipserror: [
    ['chips-error', chipsShot('Could not load chips: The stub is down.')],
  ],
  chipsempty: [
    ['chips-empty', chipsShot('No chips waiting.')],
  ],
  chips: [
    ['chip-named', chatScreen('chip-named', 'on Opus 5.5 at High effort')],
    ['chip-out', chatScreen('chip-out', 'on Sonnet 5.5')],
    ['chip-pins', chatScreen('chip-pins', 'Starts in ~/Projects/site')],
    ['chip-desktop', chatScreen('chip-desktop', 'Suggested task from Desktop')],
    ['chip-account-2-menu', chatScreen('chip-named', 'on Opus 5.5 at High effort', async page => {
      await page.getByRole('button', { name: 'Change account' }).click();
      await page.locator('[role=menu]').waitFor();
    }), 'phone'],
    ['chip-account-3-picked', chatScreen('chip-named', 'on Opus 5.5 at High effort', async page => {
      await page.getByRole('button', { name: 'Change account' }).click();
      await page.locator('[role=menu]').getByText('Main', { exact: true }).last().click();
      await page.getByText('Starts on Main, picked here.').first().waitFor();
    }), 'phone'],
  ],
  chat: [
    ['01-sign-in', async (page, ctx) => { await page.goto(`${ctx.address}/login`); await sleep(800); }],
    ['17b-signin-passkey', signInWithPasskeyReply({ options: { challenge: 'AAAA', rpId: 'example.ts.net' } })],
    ['17c-signin-server-has-none', signInWithPasskeyReply({ options: null, why: 'No passkeys are added yet.' })],
    ['02-sidebar', (page, ctx) => ctx.go('#/')],
    ['03-chat-rich', chatScreen('rich', 'Done. I added')],
    ['04-chat-scrolled', chatScreen('rich', 'Done. I added', (page) => scrollThread(page, 1200))],
    ['05-chat-widgets', chatScreen('widgets', 'Say the word and I will go further', () => sleep(2500))],
    // Archives the open chat from its header, as the Mac flow does, and the page opens the next chat.
    ['archived-toast', archiveEmpty],
    ['06-approval-question', chatScreen('ask-question', 'Which test runner')],
    ['07-approval-plan', chatScreen('ask-plan', 'Make the upload wait')],
    ['07b-approval-plan-buttons', chatScreen('ask-plan', 'Make the upload wait', page => scrollThread(page, 0))],
    ['08-approval-bash', chatScreen('ask-bash', 'git push')],
    ['09-accounts', async (page, ctx) => { await ctx.go('#/accounts'); await page.locator('.accounts-body').waitFor(); }],
    ['09b-accounts-scrolled', async (page, ctx) => {
      await ctx.go('#/accounts');
      await page.locator('.accounts-body').evaluate(el => { el.scrollTop = el.scrollHeight; });
    }],
    ['10-passkeys', async (page, ctx) => { await ctx.go('#/passkeys'); await page.getByText('MacBook Pro, Safari').first().waitFor(); }],
    ['10e-passkeys-removed', async (page, ctx) => {
      await ctx.go('#/passkeys');
      await page.getByRole('button', { name: /^Remove the passkey/ }).click();
      await page.getByRole('group', { name: 'Remove this passkey?' }).getByRole('button', { name: 'Remove' }).click();
      await page.getByText('Passkey removed.').waitFor();
    }],
    ['10b-settings', async (page, ctx) => { await ctx.go('#/settings'); await page.locator('input[name=send-reach]:checked').waitFor(); }],
    ['11-account-menu', async (page, ctx) => { await ctx.go('#/'); await page.locator('.foot-account').click(); await page.locator('[role=menu]').waitFor(); }],
    ['chat-empty', async (page, ctx) => { await ctx.go('#/s/empty'); await sleep(800); }],
    // The Mac chats flow's long chat, scrolled to its top, where the older messages load.
    ['6-chat-long-scrolled-up', chatScreen('long', 'Question 600: what does step 600 of the migration do?', async page => { await scrollThread(page, 1e9); await sleep(2500); })],
    ['chat-streaming', chatScreen('stream', 'Go on, I am ready', () => sleep(4000))],
    ['approval-edit', chatScreen('ask-edit', 'I need your go-ahead')],
    ['approval-nest', chatScreen('ask-nest', 'Claude wants to nest a session under another')],
    // The Mac approvals flow's failed decision, which the stub answers with a 404, and its stack of three cards.
    ['7-approval-bash-error', chatScreen('ask-bash', 'git push', async page => {
      await page.getByRole('button', { name: 'Deny' }).click();
      await page.locator('#notice:not([hidden])').waitFor({ timeout: 15_000 });
    })],
    ['7-approval-stacked', chatScreen('ask-two', 'Bash wants to run a command')],
    // The Mac approvals flow's picks: the runner, then two checks.
    ['7-approval-question-picked', chatScreen('ask-question', 'Which test runner', async page => {
      const pick = (question, ...options) => options.reduce((done, o) => done.then(() => page.locator('fieldset.ask').filter({ hasText: question }).locator(`button.option[data-o="${o}"]`).click()), Promise.resolve());
      await pick('Which test runner should the new tests use?', 0);
      await pick('Which checks should run before each commit?', 0, 1);
    })],
    // The Mac composer flow's last state: a picture and a file attached, then a two-line draft.
    ['composer-draft', chatScreen('composer', 'I renamed it in 4 files', async page => {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-page-composer-'));
      makePng(path.join(dir, 'screenshot.png'));
      fs.writeFileSync(path.join(dir, 'release-notes.txt'), 'Release notes for 4.2\n');
      await page.locator('input[type=file]').setInputFiles([path.join(dir, 'screenshot.png'), path.join(dir, 'release-notes.txt')]);
      await page.getByRole('button', { name: 'Remove screenshot.png' }).waitFor();
      await page.getByRole('button', { name: 'Remove release-notes.txt' }).waitFor();
      await page.locator('#text').fill('Rename it in the docs too\nand keep the alias for one release');
    })],
    ['term-chat', chatScreen('term', 'Both blocks have a Run button')],
    ['term-panel', chatScreen('term', 'Both blocks have a Run button', async page => {
      await openTerminal(page);
      await page.getByText('localhost:5173').first().waitFor({ timeout: 15_000 });
      await sleep(1200);
    })],
    // The panel beside the chat, and the file as its other tab. The Mac's flow has typed a line, stopped the command and run a block by then.
    ['term-wide', wide(chatScreen('term', 'Both blocks have a Run button', async page => {
      await openTerminal(page);
      await page.locator('#term-input').fill('echo hi');
      await page.getByRole('button', { name: 'Send line' }).click();
      await stopTerminal(page);
      await page.getByRole('button', { name: 'Run in terminal', exact: true }).first().click();
      await page.getByText('ran npm test -- upload').first().waitFor({ timeout: 15_000 });
      await sleep(1200);
    })), 'wide'],
    ['term-wide-file', wide(chatScreen('term', 'Both blocks have a Run button', async page => {
      await openTerminal(page);
      await page.getByText('NOTES.md', { exact: true }).first().click();
      await page.getByText('Run the upload test, then the build.').first().waitFor({ timeout: 15_000 });
      await sleep(1200);
    })), 'wide'],
    ['new-session-1', async (page, ctx) => { await ctx.go('#/new'); await page.locator('#text').waitFor(); }],
    // The screens below are the iPhone's, which the Mac run has no shot of.
    ['new-session-2-keyboard', async (page, ctx) => { await ctx.go('#/new'); await page.locator('#text').fill('Start from the phone'); }, 'phone'],
    ['composer-1-chat', chatScreen('composer', 'I renamed it in 4 files'), 'phone'],
    ['composer-3-quote', chatScreen('composer', 'I renamed it in 4 files', async page => {
      await page.getByText('I renamed it in 4 files').first().selectText();
      await page.getByRole('button', { name: 'Quote' }).click();
      await page.getByRole('list', { name: 'Quotes' }).waitFor();
    }), 'phone'],
    // The quote button the page shows over a selection, which the iPhone reaches with Select text in the long-press menu.
    ['composer-4-quote-button', chatScreen('composer', 'I renamed it in 4 files', async page => {
      await page.getByText('I renamed it in 4 files').first().selectText();
      await page.getByRole('button', { name: 'Quote' }).waitFor();
    }), 'phone'],
    // A chat with a terminal: a leading ! turns the box into a command line, with its hint under the box.
    ['composer-5-bang', chatScreen('term', 'Both blocks have a Run button', async page => {
      // The page keeps term-panel's terminal open, and at phone width it covers the box.
      const close = page.getByRole('button', { name: 'Close panel' });
      if (await close.count()) await close.click();
      await page.locator('#text').fill('!ls');
      await page.locator('#bang-hint').waitFor();
    }), 'phone'],
    // The / list while the commands have not arrived. The stub never answers for this chat.
    ['composer-6-slash-loading', chatScreen('other', 'The release has three headline', async page => {
      await page.locator('#text').fill('/');
      await page.getByText('Loading commands').waitFor();
    }), 'phone'],
    // The context ring's popover with the chat's MCP servers, one of them failed.
    ['composer-7-context-mcp', chatScreen('other', 'The release has three headline', async page => {
      await page.getByRole('button', { name: /^Context:/ }).click();
      await page.getByText('MCP servers').first().waitFor({ timeout: 15_000 });
      await page.getByText('Could not reach the server.').waitFor({ timeout: 15_000 });
    }), 'phone'],
    ['terminal-1b-stopped', chatScreen('term', 'Both blocks have a Run button', async page => {
      await stopTerminal(page);
    }), 'phone'],
    ['terminal-2-keyboard', chatScreen('term', 'Both blocks have a Run button', async page => {
      await stopTerminal(page);
      await page.locator('#term-input').fill('echo hi');
    }), 'phone'],
    ['14-question-picked', chatScreen('ask-question', 'Which test runner', async page => { await page.getByRole('button', { name: 'node:test' }).first().click(); }), 'phone'],
    ['16-approval-all-input', chatScreen('ask-edit', 'I need your go-ahead', async page => { await page.getByText('All input', { exact: true }).click(); }), 'phone'],
    ['10d-settings-saved', async (page, ctx) => {
      await ctx.go('#/settings');
      await page.getByText(/^Its own project/).first().click();
      await page.getByText('Saved.').first().waitFor({ timeout: 15_000 });
    }, 'phone'],
    // The notices above the prompt box, named after the iPhone and Mac runs' shots.
    ['chat-notice-usage', chatScreen('usage', 'You have hit your usage limit', async page => {
      await page.getByRole('button', { name: 'Switch to Personal and continue' }).waitFor({ timeout: 15_000 });
      await sleep(500);
    })],
    ['chat-notice-blocked', chatScreen('blocked', 'which is signed out', async page => {
      await page.getByRole('button', { name: 'Sign in to Personal' }).waitFor({ timeout: 15_000 });
      await sleep(500);
    })],
    ['chat-notice-spill', chatScreen('spill', 'Work is out of usage, so this session runs on Personal', () => sleep(500))],
    ['chat-notice-holds', chatScreen('holds', 'are held', async page => {
      await page.getByText('was not delivered').first().waitFor({ timeout: 15_000 });
      await sleep(500);
    })],
    // With the undelivered card gone, the whole card with Allow and Deny fits.
    ['chat-notice-holds-answer', chatScreen('holds', 'are held', async page => {
      const ended = page.getByText('was not delivered').first();
      await ended.waitFor({ timeout: 15_000 });
      await page.getByRole('button', { name: 'Dismiss' }).first().click();
      await ended.waitFor({ state: 'hidden', timeout: 15_000 });
      await sleep(500);
    }), 'phone'],
    // The subagent cards: the running one open, then the finished fold with the done one open. The page puts them in the status panel behind the Subagents button.
    ['chat-subagents', chatScreen('subagents', 'I started three helpers', async page => {
      await page.getByRole('button', { name: /^Subagents:/ }).click();
      await page.locator('[data-agent="ag-run"] .agent-card').click();
      await page.locator('[data-agent="ag-run"] .agent-step').first().waitFor({ timeout: 15_000 });
      await sleep(500);
    }), 'phone'],
    ['chat-subagents-finished', chatScreen('subagents', 'I started three helpers', async page => {
      // The page remembers the open panel from the shot before, and a second press would close it.
      if (!await page.locator('.status-fold').isVisible()) await page.getByRole('button', { name: /^Subagents:/ }).click();
      await page.locator('.status-fold').click();
      await page.locator('[data-agent="ag-done"] .agent-card').click();
      await page.locator('[data-agent="ag-done"] .agent-reply').waitFor({ timeout: 15_000 });
      await sleep(500);
    }), 'phone'],
    // The form card as asked, then after Send answers. The text question and the choice are filled, the date takes its input and the slider keeps its start.
    ['chat-form', chatScreen('form', 'Which environment goes first?', () => sleep(500)), 'phone'],
    ['chat-form-answered', chatScreen('form', 'Which environment goes first?', async page => {
      const card = page.locator('[data-form="fm1"]');
      await card.getByRole('button', { name: 'Staging' }).click();
      await card.getByLabel('Who should be told when it ships?').fill('The platform team');
      await card.locator('input[type=date]').fill('2026-12-15');
      await card.locator('[data-form-send="answers"]').click();
      await page.getByText('Answered', { exact: true }).waitFor({ timeout: 15_000 });
      await sleep(500);
    }), 'phone'],
  ],
  composer: [
    ['4-model-menu', chatScreen('composer', COMPOSER_WAIT, async page => { await openModels(page); await page.getByText('Enable fast mode').first().waitFor({ timeout: 15_000 }).catch(() => {}); })],
    ['4-model-menu-remote', chatScreen('remote', 'I sent it the question', async page => { await openModels(page); await page.getByText('Connected. Also listed').waitFor({ timeout: 15_000 }); })],
    ['4-slash-menu', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.keyboard.press('Escape');
      await page.locator('#text').fill('/');
      await page.locator('[data-slot="command-item"]').first().waitFor({ timeout: 15_000 });
    })],
    ['4-composer-error', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.locator('#text').fill('Please reject this one');
      await page.locator('#text').press('Enter');
      await page.locator('#notice:not([hidden])').waitFor({ timeout: 15_000 });
    })],
    ['4-quote-button', chatScreen('longreply', 'Fourth, publish the notes.', async page => {
      await selectParagraphs(page);
      await page.locator('button[data-tip="Add to your message"]').waitFor({ timeout: 15_000 });
    })],
    ['4-quote-chip', chatScreen('longreply', 'Fourth, publish the notes.', async page => {
      await selectParagraphs(page);
      await page.locator('button[data-tip="Add to your message"]').click({ timeout: 15_000 });
      await page.locator('ul.quotes li.quote').waitFor({ timeout: 15_000 });
    })],
    ['4-bang-mode', chatScreen('term', 'Both blocks have a Run button', async page => {
      await page.locator('#text').fill('!ls');
      await page.locator('form.composer[data-bang]').waitFor({ timeout: 15_000 });
    })],
  ],
  composermax: [
    ['4-effort-max', chatScreen('composer', COMPOSER_WAIT, async page => { await page.locator('#model').getByText('max').waitFor({ timeout: 15_000 }); })],
    // The Effort sub-menu open at Max, which shows the warning on its row and on the Effort item. The Mac cannot draw a native menu open, so it has no pair.
    ['4-effort-menu', chatScreen('composer', COMPOSER_WAIT, async page => {
      await openModels(page);
      await page.getByText('Effort', { exact: true }).click();
      await page.locator('.menu-warning').nth(1).waitFor({ timeout: 15_000 });
    })],
  ],
  composernostatus: [
    ['4-status-loading', chatScreen('composer', COMPOSER_WAIT, async page => { await page.locator('#model:disabled').waitFor({ timeout: 15_000 }); await sleep(800); })],
  ],
  composermodelsloading: [
    ['4-models-loading', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.locator('#model').click();
      await page.getByText('More models').click();
      await page.getByText('Loading models').waitFor({ timeout: 15_000 });
    })],
  ],
  composermodelsfail: [
    ['4-models-failed', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.locator('#model').click();
      await page.getByText('More models').click();
      await page.getByText('The model list could not be read.').waitFor({ timeout: 15_000 });
    })],
  ],
  composercommandsloading: [
    ['4-slash-loading', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.locator('#text').fill('/');
      await page.getByText('Loading commands').waitFor({ timeout: 15_000 });
    })],
  ],
  composercommandsfail: [
    ['4-slash-failed', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.locator('#text').fill('/');
      await page.getByText('Could not load the commands.').waitFor({ timeout: 15_000 });
    })],
  ],
  composerlimits: [
    ['4-upload-too-big', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.locator('input[type=file]').setInputFiles([fileOf('server.log', 1_300_000)]);
      await page.getByText('server.log is over the 1 MB limit.').waitFor({ timeout: 15_000 });
    })],
    ['4-upload-too-many', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.locator('input[type=file]').setInputFiles([fileOf('one.txt', 40), fileOf('two.txt', 40), fileOf('three.txt', 40)]);
      await page.getByText('A message can hold up to 2 files.').waitFor({ timeout: 15_000 });
      await page.getByRole('button', { name: 'Remove two.txt' }).waitFor({ timeout: 15_000 });
    })],
  ],
  composerupload: [
    ['4-upload-held', chatScreen('composer', COMPOSER_WAIT, async page => {
      await page.locator('input[type=file]').setInputFiles([fileOf('release-notes.txt', 22)]);
      await page.getByRole('button', { name: 'Remove release-notes.txt' }).waitFor({ timeout: 15_000 });
      await sleep(600);
    })],
  ],
  composernewheld: [
    ['4-starting', async (page, ctx) => {
      await ctx.go('#/new');
      await page.locator('#text').fill('Add a dark mode toggle');
      await page.locator('#send').click();
      await page.locator('#send[data-act=starting]').waitFor({ timeout: 15_000 });
      await sleep(600);
    }],
  ],
  // The message the person just sent, with a picture and a file, while the server has not answered.
  composersending: [
    ['4-composer-sending', chatScreen('composer', COMPOSER_WAIT, async page => {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-page-composer-'));
      makePng(path.join(dir, 'screenshot.png'));
      fs.writeFileSync(path.join(dir, 'release-notes.txt'), 'Release notes for 4.2\n');
      await page.locator('input[type=file]').setInputFiles([path.join(dir, 'screenshot.png'), path.join(dir, 'release-notes.txt')]);
      await page.getByRole('button', { name: 'Remove release-notes.txt' }).waitFor({ timeout: 15_000 });
      await page.locator('#text').fill('Rename it in the docs too');
      await page.locator('#send').click();
      await page.locator('.msg.user.sending').waitFor({ timeout: 15_000 });
      await sleep(800);
    })],
  ],
  termstates: [
    // First, because the panel one of them opens stays open for the screens after it.
    ['8-bash-cut', chatScreen('bashlong', 'earlier lines are not shown', async () => { await sleep(800); })],
    ['8-bash-live', chatScreen('bashlive', 'I have asked for it to start.', async page => {
      await page.getByRole('button', { name: 'Stop command' }).waitFor({ timeout: 15_000 });
      await sleep(800);
    })],
    ['8-bash-cards', chatScreen('bash', 'I ran both. The lint passed and one test failed.', async page => {
      await page.getByRole('button', { name: 'Open in terminal' }).first().waitFor({ timeout: 15_000 });
      await sleep(800);
    })],
    ['8-bash-terminal', async page => {
      await page.getByRole('button', { name: 'Open in terminal' }).first().click();
      await page.locator('#term-input').waitFor({ timeout: 15_000 });
      await sleep(1200);
    }],
    ['8-terminal-empty', terminalScreen('termempty', 'Commands start in')],
    ['8-terminal-connecting', terminalScreen('termconnecting', 'Connecting to the terminal')],
    ['8-terminal-error', terminalScreen('termempty', 'Commands start in', async page => {
      await page.locator('#term-input').fill('refuse this command');
      await page.locator('#term-input').press('Enter');
      await page.locator('.term-error').waitFor({ timeout: 15_000 });
    })],
    ['8-terminal-copy-failed', terminalScreen('term', 'npm run build', async page => {
      // A browser that refuses the clipboard, as one does without permission.
      await page.evaluate(() => { navigator.clipboard.writeText = () => Promise.reject(new Error('denied')); document.execCommand = () => false; });
      await page.getByRole('group', { name: 'Command npm test' }).getByRole('button', { name: 'Copy output' }).click();
      await page.getByText('Could not copy the output').waitFor({ timeout: 15_000 });
    })],
    // Last in its set, because it widens the window until the terminal sits beside the chat, and nothing after it restores the size.
    ['8-terminal-esc-beside', async (page, ctx) => {
      await page.setViewportSize({ width: 1400, height: 800 });
      await ctx.go('#/s/term');
      await page.getByText('Both blocks have a Run button').first().waitFor({ timeout: 15_000 });
      if (!await page.locator('#term-input').isVisible()) await page.getByRole('button', { name: 'Terminal', exact: true }).click();
      await page.getByText('npm run build').first().waitFor({ timeout: 15_000 });
      await page.locator('#text').waitFor({ state: 'visible', timeout: 15_000 });
      await page.locator('#term-input').focus();
      await page.locator('#term-input').press('Escape');
      await page.waitForFunction(() => document.activeElement?.id === 'text', null, { timeout: 15_000 });
    }],
  ],
  groupempty: [
    ['11-group-empty', groupPanel('No sessions in this group yet')],
  ],
  groupnosub: [
    ['11-group-old-server', async (page, ctx) => { await ctx.go('#/g/g1'); await visible(page, 'Release').first().waitFor({ timeout: 15_000 }); await sleep(1500); }],
  ],
  groupunloaded: [
    ['11-group-unloaded', groupStub('#/g/g1', 'Sessions did not load')],
  ],
  groupnogroups: [
    ['11-group-restart', groupStub('#/g/g1', 'Restart GhostShell to talk to a group')],
  ],
  groupopening: [
    ['11-group-opening', groupStub('#/g/g1', 'Opening the session')],
  ],
  groupopenfail: [
    ['11-group-open-failed', groupStub('#/g/g1', 'Could not open the session')],
  ],
  groupworking: [
    ['11-group-working', async (page, ctx) => { await ctx.go('#/g/g1'); await visible(page, 'Release').first().waitFor({ timeout: 15_000 }); await sleep(1500); }],
  ],
  // The Mac organise flow's Delete group question, which names the group's sessions and its chat.
  groupedits: [
    ['8-delete-group-confirm', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Release"]').click();
      await page.getByRole('menuitem', { name: /^Delete group/ }).click();
      await page.getByText(/Its chat is hidden/).first().waitFor({ timeout: 15_000 });
    }],
    // The Mac sidebar flow's states, on the same stub, with the pointer off the list. The hovered ones have no Mac shot, since the Mac is driven with no pointer.
    ['14-sidebar-heading', async (page, ctx) => { await ctx.go('#/'); await page.mouse.move(700, 400); }],
    // The key ring on the child the keyboard opened, which the Mac flow reaches with Right, Right and Enter.
    ['14-sidebar-ring', async (page, ctx) => {
      await ctx.go('#/');
      // It runs before the family is folded, so Right moves the ring from the family to its child and later shots still find the family folded.
      const family = page.locator('a.row[data-id="s-fam"]');
      await family.click();
      await family.focus();
      await page.locator('a.row[data-id="s-kid"]').waitFor({ timeout: 15_000 });
      await page.keyboard.press('ArrowRight');
      await page.keyboard.press('Enter');
      await sleep(1500);
      await page.mouse.move(1200, 900);
    }, 'desktop'],
    ['14-sidebar-family-folded', async (page, ctx) => {
      await ctx.go('#/');
      await page.getByRole('button', { name: '1 nested session', exact: true }).click();
      await page.getByRole('button', { name: '1 nested session, 1 working' }).waitFor({ timeout: 15_000 });
      await page.mouse.move(700, 400);
    }],
    ['14-sidebar-pick-bar', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Add the audit log"]').click();
      await page.getByRole('menuitem', { name: /^Select/ }).first().click();
      await page.locator('a.row').nth(2).click({ modifiers: ['Shift'] });
      await page.mouse.move(1200, 900);
      await sleep(600);
    }],
    ['14-delete-group-confirm', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Release"]').click();
      await page.getByRole('menuitem', { name: /^Delete group/ }).click();
      await page.getByText(/Its chat is hidden/).first().waitFor({ timeout: 15_000 });
      await page.mouse.move(700, 600);
    }],
    ['14-sidebar-heading-hover', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('div.bar:has(a.group-head)').first().hover();
      await sleep(400);
    }],
    ['14-sidebar-row-hover', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('a.row').nth(1).hover();
      await sleep(400);
    }],
    ['14-new-session-group', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('div.bar:has(a.group-head)').first().hover();
      await page.locator('button[aria-label="New session in Release"]').click();
      await page.locator('.start-group').waitFor({ timeout: 15_000 });
      await sleep(400);
    }],
    ['14-new-session-under', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('li:has(> button[aria-label="New session under Ship the release"])').first().hover();
      await page.locator('button[aria-label="New session under Ship the release"]').click();
      await page.locator('.start-group').waitFor({ timeout: 15_000 });
      await sleep(400);
    }],
    ['14-group-menu', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Release"]').click();
      await page.locator('[role=menu]').waitFor({ timeout: 15_000 });
      await page.mouse.move(700, 600);
    }],
  ],
  groupworkedits: [
    ['8-delete-group-working', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Release"]').click();
      await page.getByRole('menuitem', { name: /^Delete group/ }).click();
      await page.getByText(/so it stops/).first().waitFor({ timeout: 15_000 });
    }],
  ],
  groupsumfail: [
    ['11-summaries-failed', groupPanel('Could not read what these sessions last said.', async page => {
      await page.getByText('Could not read what these sessions last said.').scrollIntoViewIfNeeded();
      await sleep(600);
    })],
  ],
  groupreplies: [
    ['11-reply-states', groupPanel('Draft the release notes', async page => {
      for (const name of ['Draft the release notes', 'Add the audit log', 'Ship the release']) await page.getByRole('button', { name: `Details of ${name}` }).click();
      await page.getByText('No reply yet.').first().waitFor({ timeout: 15_000 });
      await page.getByText(/Could not load the reply/).first().waitFor({ timeout: 15_000 });
    })],
  ],
  groupsendok: [
    ['11-reply-sent', groupPanel('Add the audit log', async page => {
      await page.getByRole('button', { name: 'Reply to Add the audit log' }).click();
      await page.getByRole('textbox', { name: 'Message to Add the audit log' }).fill('Looks good, merge it.');
      await page.locator('.sub-send button[type=submit]').click();
      await page.getByText('Sent to Add the audit log').first().waitFor({ timeout: 15_000 });
    })],
  ],
  grouparchivefail: [
    ['11-archive-failed', groupPanel('Fix the flaky build', async page => {
      await page.getByRole('button', { name: 'Archive Fix the flaky build' }).click();
      await page.getByText('That session could not be archived.').first().waitFor({ timeout: 15_000 });
    })],
  ],
  groups: [
    ['groups-1-sidebar', (page, ctx) => ctx.go('#/')],
    ['groups-2-group-chat', async (page, ctx) => { await ctx.go('#/'); await page.locator('a.group-head').first().click(); await sleep(1500); }],
    ['organise-row-menu', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.more[aria-label^="Actions for"]').first().click(); await page.locator('[role=menu]').waitFor(); }],
    ['organise-sheet-rename-session', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label^="Actions for"]').first().click();
      await page.getByRole('menuitem', { name: /^Rename/ }).first().click();
      await page.locator('form input:focus').waitFor();
    }],
    ['organise-move', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label^="Actions for"]').first().click();
      await page.getByRole('menuitem', { name: /^Move/ }).first().click();
      await sleep(600);
    }],
    ['organise-select', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label^="Actions for"]').first().click();
      await page.getByRole('menuitem', { name: /^Select/ }).first().click();
      await sleep(600);
    }],
    ['organise-new-menu', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.add').click(); await page.locator('[role=menu]').waitFor(); }],
    // The Mac organise flow's New group, typed as "Release work", and its three selected rows.
    ['8-new-group-sheet', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.add').click();
      await page.getByRole('menuitem', { name: /^New group/ }).click();
      await page.locator('form input:focus').fill('Release work');
    }],
    ['8-multi-selection', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label^="Actions for"]').first().click();
      await page.getByRole('menuitem', { name: /^Select/ }).first().click();
      await page.locator('a.row').nth(2).click({ modifiers: ['Shift'] });
      await sleep(600);
    }],
    ['organise-find', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.find').click(); await sleep(600); }],
    ['organise-find-results', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.find').click(); await page.keyboard.type('release'); await sleep(600); }],
    ['organise-find-empty', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.find').click(); await page.keyboard.type('zzzz-no-match'); await sleep(600); }, 'phone'],
    ['organise-swipe-archive', async (page, ctx) => {
      await ctx.go('#/');
      // A finger held partway across a row, which the page draws as the row sliding off its archive backdrop.
      await page.evaluate(() => {
        const row = document.querySelector('a.row[data-id]');
        const { left, top, width, height } = row.getBoundingClientRect();
        const at = (type, x) => new PointerEvent(type, { bubbles: true, cancelable: true, pointerId: 7, pointerType: 'touch', isPrimary: true, clientX: x, clientY: top + height / 2 });
        const start = left + width * 0.7;
        row.dispatchEvent(at('pointerdown', start));
        for (let i = 1; i <= 8; i++) document.dispatchEvent(at('pointermove', start - i * 12));
      });
      await sleep(600);
    }, 'phone'],
    ['groups-4-sub-sessions', async (page, ctx) => { await openGroupChat(page, ctx); await page.getByRole('button', { name: 'Reply to Draft the release notes' }).waitFor({ timeout: 15_000 }); }, 'phone'],
    ['groups-5-reply-box', async (page, ctx) => {
      await openGroupChat(page, ctx);
      await page.getByRole('button', { name: 'Reply to Draft the release notes' }).click();
      await page.getByRole('textbox', { name: 'Message to Draft the release notes' }).fill('Hello from the phone');
    }, 'phone'],
    ['organise-projects-menu', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.projects-toggle').click(); await sleep(600); }],
    ['organise-toast-undo', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label^="Actions for"]').first().click();
      await page.getByRole('menuitem', { name: /^Archive/ }).first().click();
      await page.locator('[data-sonner-toast]').first().waitFor();
      await sleep(500);
    }, 'phone'],
    // The Mac groups flow's cards, last in the set because the panel stays open in the browser once a screen opens it.
    ['11-chip-error', async (page, ctx) => {
      await ctx.go('#/g/g1');
      await page.getByRole('button', { name: 'Start session' }).first().click();
      await page.getByText('This chip has no prompt or folder to start from.').first().waitFor({ timeout: 15_000 });
    }],
    ['11-details', groupPanel('Fix the flaky build', async page => {
      await page.getByRole('button', { name: 'Details of Fix the flaky build' }).click();
      await page.getByText('npm run build && npm test').first().waitFor({ timeout: 15_000 });
      await page.locator('#pane-subs').evaluate(el => { el.scrollTop = el.scrollHeight; });
    })],
    ['11-reply-error', groupPanel('Draft the release notes', async page => {
      await page.getByRole('button', { name: 'Reply to Draft the release notes' }).click();
      await page.getByRole('textbox', { name: 'Message to Draft the release notes' }).fill('Go ahead with the tests.');
      await page.locator('.sub-send button[type=submit]').click();
      await page.getByText('Not sent: That session is busy with another reply.').first().waitFor({ timeout: 15_000 });
    })],
    ['11-nested-opened', groupPanel('Ship the release', async page => {
      await page.getByRole('button', { name: 'Details of Ship the release' }).click();
      await page.getByRole('button', { name: 'Details of Check the build' }).click();
      await page.getByText('Still checking.').first().waitFor({ timeout: 15_000 });
    })],
    ['11-archive-stop', groupPanel('Write the changelog', async page => {
      await page.getByRole('button', { name: 'Stop and archive Write the changelog' }).click();
      await page.getByText(/Archiving stops Claude's turn/).first().waitFor({ timeout: 15_000 });
    })],
    ['11-archived-note', groupPanel('Fix the flaky build', async page => {
      await page.getByRole('button', { name: 'Archive Fix the flaky build' }).click();
      await page.getByText(/Archived .Fix the flaky build/).first().waitFor({ timeout: 15_000 });
    })],
    ['11-group-missing', groupStub('#/g/nowhere', 'Group not found')],
  ],
  // Named after the Mac marks flow's shots, which read the same index, so each pairs by name.
  marks: [
    ['5-list-marks', async (page, ctx) => { await ctx.go('#/'); await page.getByText('Could not read the Desktop list').first().waitFor({ timeout: 15_000 }); }],
    ['5-archive-ask', async (page, ctx) => {
      await ctx.go('#/');
      await page.getByText('Ship the release').first().waitFor({ timeout: 15_000 });
      await page.locator('button.more[aria-label="Actions for Ship the release"]').click();
      await page.getByRole('menuitem', { name: /^Stop and archive/ }).first().click();
      await page.getByRole('button', { name: 'Stop and archive' }).first().waitFor({ timeout: 15_000 });
    }],
    ['5-archived-toast', async (page, ctx) => {
      await ctx.go('#/');
      await page.getByText('Nothing to look at').first().waitFor({ timeout: 15_000 });
      await page.locator('li', { has: page.locator('a.row', { hasText: 'Nothing to look at' }) }).locator('button.more').first().click();
      await page.getByRole('menuitem', { name: /^Archive/ }).first().click();
      await page.getByText('Archived “Nothing to look at”.').first().waitFor({ timeout: 15_000 });
    }],
    // The Mac search flow's four states, on the list it reads.
    ['14-find-empty', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.find').click(); await page.getByText('Recents').waitFor({ timeout: 15_000 }); await sleep(600); }],
    ['14-find-results', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.find').click(); await page.keyboard.type('release'); await sleep(600); }],
    ['14-find-none', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.find').click(); await page.keyboard.type('zzzz'); await page.getByText('Nothing matches.').waitFor({ timeout: 15_000 }); }],
    ['14-find-archived', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.find').click();
      await page.getByRole('tab', { name: 'Archived' }).click();
      await page.keyboard.type('release');
      await page.getByText('Old release rehearsal').waitFor({ timeout: 15_000 });
      await sleep(600);
    }],
    // The fold and the view are kept between screens, so these three go last.
    ['5-fold-kept', async (page, ctx) => {
      await ctx.go('#/');
      await page.getByText('Write the changelog').first().waitFor({ timeout: 15_000 });
      await page.locator('button[aria-label="Sessions in Release"]').click();
      await page.getByText('Write the changelog').first().waitFor({ state: 'hidden' });
    }],
    ['5-project-view', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.projects-toggle').click();
      await page.locator('button.scope', { hasText: 'Website' }).click();
      // Release is in no project, so its fold leaves the list once the view is Website.
      await page.locator('button[aria-label="Sessions in Release"]').waitFor({ state: 'detached' });
      await page.getByText('Redo the landing page').first().waitFor();
    }],
    ['14-empty-project-pinned', async (page, ctx) => {
      await ctx.go('#/');
      await openProjects(page);
      await page.locator('button.scope', { hasText: 'Empty' }).click();
      await page.getByText('No groups yet').first().waitFor({ timeout: 15_000 });
    }],
  ],
  // Named after the Mac rail flow's shots (tag 14). The rail's open state is stored, so each screen sets it: docked at 960 and a sheet, which starts shut, at 640.
  rail: [
    ['14-rail-closed', async (page, ctx) => {
      await ctx.go('#/');
      await setRail(page, false);
      await page.locator('button.projects-toggle .dot').waitFor({ timeout: 15_000 });
    }],
    ['14-rail-open', async (page, ctx) => {
      await ctx.go('#/');
      await setRail(page, true);
      await page.locator('button.scope', { hasText: 'Website' }).click();
      await page.getByText('Redo the landing page').first().waitFor();
      await setRail(page, true);
    }],
    ['14-rail-new-project', async (page, ctx) => {
      await ctx.go('#/');
      await setRail(page, true);
      await page.locator('button.new-project').click();
      await page.locator('form input:focus').waitFor({ timeout: 15_000 });
    }],
    ['14-rail-rename', async (page, ctx) => {
      await ctx.go('#/');
      await setRail(page, true);
      await page.locator('button.more[aria-label="Actions for Website"]').click();
      await page.getByRole('menuitem', { name: /^Rename/ }).click();
      await page.locator('form input:focus').waitFor({ timeout: 15_000 });
    }],
    ['14-rail-delete-ask', async (page, ctx) => {
      await ctx.go('#/');
      await setRail(page, true);
      await page.locator('button.more[aria-label="Actions for Empty"]').click();
      await page.getByRole('menuitem', { name: /^Delete project/ }).click();
      await page.getByText('It has no groups.').first().waitFor({ timeout: 15_000 });
    }],
  ],
  // Named after the Mac drag flow's shots (tag 16). Each holds a pointer drag: a group over the slot after Support with the Move strip over the header, a group over the
  // Docs row of the rail (the rail covers the list at 640, so only the wide size), a project over the slot before Website, a row under Nest here, a selection under Can't nest,
  // a family over the edge of Support with the ring round the whole section, and a row over the empty Started here with its Drop here line.
  drag: [
    ['16-drag-group-slot', async (page, ctx) => {
      await letGo(page);
      await ctx.go('#/');
      await setRail(page, false);
      await holdDrag(page, page.locator('.bar[data-handle="g1"]'), page.locator('a.row[data-id="sup-1"]'));
      await page.locator('.move-strip').waitFor({ timeout: 15_000 });
    }],
    ['16-drag-group-rail', async (page, ctx) => {
      await letGo(page);
      await ctx.go('#/');
      await setRail(page, true);
      await holdDrag(page, page.locator('.bar[data-handle="g1"]'), page.locator('button.scope', { hasText: 'Docs' }));
      await page.locator('.scope[data-over]').waitFor({ timeout: 15_000 });
    }, 'docked'],
    ['16-drag-project-slot', async (page, ctx) => {
      await letGo(page);
      await ctx.go('#/');
      await setRail(page, true);
      await holdDrag(page, page.locator('.scope[data-project="p3"]'), page.locator('.scope[data-project="p1"]'), 0.1);
      await page.locator('.scopes > li[data-line]').waitFor({ timeout: 15_000 });
    }],
    ['16-drag-nest', async (page, ctx) => {
      await letGo(page);
      await ctx.go('#/');
      await setRail(page, false);
      await holdDrag(page, page.locator('a.row[data-id="rel-2"]'), page.locator('a.row[data-id="pin-1"]'), 0.5, true);
      await page.locator('a.row[data-over]').waitFor({ timeout: 15_000 });
    }],
    ['16-drag-cant-nest', async (page, ctx) => {
      await letGo(page);
      await ctx.go('#/');
      await setRail(page, false);
      // Cmd or Ctrl click picks a row. A second row's menu would end the first pick.
      for (const id of ['pin-1', 'rel-2']) await page.locator(`a.row[data-id="${id}"]`).click({ modifiers: ['ControlOrMeta'] });
      await holdDrag(page, page.locator('a.row[data-id="pin-1"]'), page.locator('a.row[data-id="rel-2"]'), 0.5, true);
      await page.locator('a.row[data-refused][data-over]').waitFor({ timeout: 15_000 });
    }],
    ['16-drag-section-ring', async (page, ctx) => {
      await letGo(page);
      await ctx.go('#/');
      await setRail(page, false);
      await holdDrag(page, page.locator('a.row[data-id="fam"]'), page.locator('a.row[data-id="sup-1"]'), 0.08);
      await page.locator('section[data-section="g5"][data-over]').waitFor({ timeout: 15_000 });
    }],
    ['16-drag-drop-here', async (page, ctx) => {
      await letGo(page);
      await ctx.go('#/');
      await setRail(page, false);
      // The empty list's line exists only once the drag has lifted, so the pointer goes to it after.
      const grip = page.locator('a.row[data-id="rel-2"]');
      await grip.scrollIntoViewIfNeeded();
      await centre(grip);
      const from = await grip.boundingBox();
      await page.mouse.move(from.x + from.width * 0.1, from.y + from.height / 2);
      await page.mouse.down();
      await page.mouse.move(from.x + from.width * 0.1 + 12, from.y + from.height / 2 + 12, { steps: 4 });
      const hint = page.locator('section[data-section="started"] .drop-hint');
      await hint.waitFor({ timeout: 15_000 });
      await centre(hint);
      const to = await hint.boundingBox();
      await page.mouse.move(to.x + to.width * 0.9, to.y + to.height / 2, { steps: 12 });
      await sleep(400);
      await page.locator('section[data-section="started"][data-over]').waitFor({ timeout: 15_000 });
    }],
    // The iPhone run's New group in a project. It goes last, because the view is kept between screens.
    ['organise-project-new-group', async (page, ctx) => {
      await letGo(page);
      await ctx.go('#/');
      await page.locator('button.projects-toggle').click();
      await page.locator('button.scope', { hasText: 'Website' }).click();
      await page.getByText('Redo the landing page').first().waitFor({ timeout: 15_000 });
      await page.locator('button.add').click();
      await page.getByRole('menuitem', { name: /^New group/ }).click();
      await page.locator('form input:focus').waitFor({ timeout: 15_000 });
      await sleep(600);
    }, 'phone'],
  ],
  // Named after the Mac find flow's shots (tag 15): a row's Move to and Nest under lists, open, with a query that finds something, with one that finds nothing, and for sessions.
  find: [
    ['15-find-places', (page, ctx) => openFind(page, ctx, /^Move to/)],
    ['15-find-places-query', async (page, ctx) => { await openFind(page, ctx, /^Move to/); await page.locator('.menu-search-input').fill('doc'); await sleep(400); }],
    ['15-find-places-none', async (page, ctx) => { await openFind(page, ctx, /^Move to/); await page.locator('.menu-search-input').fill('zzzz'); await page.getByText('Nothing matches.').first().waitFor({ timeout: 15_000 }); }],
    ['15-find-sessions', (page, ctx) => openFind(page, ctx, /^Nest under/)],
  ],
  // Named after the Mac organise flow's shots (tag 8), which can't run on CI, so each is page only.
  markorg: [
    ['8-row-menu-nested', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Draft the notes"]').click();
      await page.getByRole('menuitem', { name: /^Move out of/ }).waitFor({ timeout: 15_000 });
    }],
    ['8-row-menu-pinned', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Pinned checklist"]').click();
      await page.locator('[role=menu]').waitFor({ timeout: 15_000 });
    }],
    ['8-project-menu', async (page, ctx) => {
      await ctx.go('#/');
      await openProjects(page);
      await page.locator('button.more[aria-label="Actions for Website"]').click();
      await page.getByRole('menuitem', { name: /^Delete project/ }).waitFor({ timeout: 15_000 });
    }],
    ['8-project-rename', async (page, ctx) => {
      await ctx.go('#/');
      await openProjects(page);
      await page.locator('button.more[aria-label="Actions for Website"]').click();
      await page.getByRole('menuitem', { name: /^Rename/ }).click();
      await page.locator('form input:focus').waitFor({ timeout: 15_000 });
    }],
    ['8-project-delete-ask', async (page, ctx) => {
      await ctx.go('#/');
      await openProjects(page);
      await page.locator('button.more[aria-label="Actions for Website"]').click();
      await page.getByRole('menuitem', { name: /^Delete project/ }).click();
      await page.getByText('No group, routine or session is deleted.').first().waitFor({ timeout: 15_000 });
    }],
  ],
  markorgmenu: [
    ['8-row-menu-routine', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Nightly check"]').first().click();
      await page.getByRole('menuitem', { name: /^Run now/ }).waitFor({ timeout: 15_000 });
    }],
  ],
  markorgroutine: [
    ['8-project-delete-routine', async (page, ctx) => {
      await ctx.go('#/');
      await openProjects(page);
      await page.locator('button.more[aria-label="Actions for Website"]').click();
      await page.getByRole('menuitem', { name: /^Delete project/ }).click();
      await page.getByText(/routine move to Home/).first().waitFor({ timeout: 15_000 });
    }],
  ],
  markorgfail: [
    ['8-organise-failed', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Actions for Nothing to look at"]').click();
      const moveTo = page.getByRole('menuitem', { name: /^Move to/ });
      const from = await moveTo.boundingBox();
      await moveTo.click();
      // A straight move to Release would cross the rows under Move to and close the submenu, so go in beside it first.
      const release = page.getByRole('option', { name: 'Release', exact: true });
      const to = await release.boundingBox();
      await page.mouse.move(to.x + 20, from.y + from.height / 2);
      await release.click();
      await page.getByText('That change could not be saved.').first().waitFor({ timeout: 15_000 });
    }],
  ],
  markorgnoedits: [
    ['8-group-menu-no-edits', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.more[aria-label="Move Release"]').click();
      await page.locator('[role=menu]').waitFor({ timeout: 15_000 });
    }],
  ],
  // The Mac drops the pinned row before it opens the Empty project, since pinned rows show in every view.
  marksempty: [
    ['5-empty-project', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.projects-toggle').click();
      await page.locator('button.scope', { hasText: 'Empty' }).click();
      await page.getByText('No groups yet').first().waitFor({ timeout: 15_000 });
    }],
  ],
  // Named after the Mac accounts flow's settings shots, which read the same fixture.
  settings: [
    ['6-settings-saved', async (page, ctx) => { await ctx.go('#/settings'); await page.getByText('Its own project').click(); await page.getByText('Saved.').waitFor({ timeout: 15_000 }); }],
  ],
  settingssaving: [
    ['6-settings-saving', async (page, ctx) => { await ctx.go('#/settings'); await page.getByRole('radio', { name: /^Its own family/ }).click(); await page.getByText('Saving', { exact: true }).waitFor({ timeout: 15_000 }); }],
  ],
  settingsrefused: [
    ['6-settings-refused', async (page, ctx) => { await ctx.go('#/settings'); await page.getByText('Any session', { exact: true }).click(); await page.getByText('That choice is not allowed.').waitFor({ timeout: 15_000 }); }],
  ],
  settingsloadfailed: [
    ['6-settings-load-failed', async (page, ctx) => { await ctx.go('#/settings'); await page.getByText('Could not load the settings: HTTP 500').waitFor({ timeout: 15_000 }); }],
  ],
  holdscut: [
    ['chat-notice-holds-cut', chatScreen('holds-cut', 'This message has hidden characters', () => sleep(500))],
  ],
  // A chat with two sessions under it: the header button, the panel over the chat (the page's narrow modal), and the panel that opens by itself beside it.
  subs: [
    ['subs-button', chatScreen('nested', 'Two sessions are running under this chat.', async page => {
      await page.locator('#subsButton').waitFor({ timeout: 15_000 });
    }), 'desktop'],
    ['subs-over', async (page, ctx) => {
      await ctx.go('#/s/nested');
      await page.evaluate(() => localStorage.clear());
      await ctx.go('#/s/nested');
      await page.getByText('Two sessions are running under this chat.').first().waitFor({ timeout: 15_000 });
      await page.locator('#subsButton').click();
      await page.locator('#panel').getByText('Draft the release notes').first().waitFor({ timeout: 15_000 });
      await sleep(800);
    }, 'desktop'],
    ['subs-beside', wide(chatScreen('nested', 'Two sessions are running under this chat.', async page => {
      await page.locator('#panel').getByText('Draft the release notes').first().waitFor({ timeout: 15_000 });
      await sleep(800);
    })), 'wide'],
    // The Subagents tab at the Mac's sizes: over the chat with the running card open, with the finished fold open as well, and beside the chat.
    ['agents-running', agentsScreen(false), 'desktop'],
    ['agents-finished', agentsScreen(true), 'desktop'],
    ['agents-beside', wide(agentsScreen(true)), 'wide'],
  ],
  chatmore: [
    ['6-chat-quotes', chatScreen('quotes', 'The second read is left over from the old retry loop', async page => { await page.getByText('What does the rest of this log say?').scrollIntoViewIfNeeded(); })],
    ['6-chat-dividers', chatScreen('dividers', 'Starting on the release notes now.')],
    ['6-chat-rename-pencil', chatScreen('dividers', 'Starting on the release notes now.', async page => { await page.locator('.chat-name').hover(); await sleep(400); })],
    ['6-chat-rename-field', chatScreen('dividers', 'Starting on the release notes now.', async page => { await page.locator('button.chat-rename').click(); await page.locator('.chat-name input').waitFor({ timeout: 15_000 }); await sleep(400); })],
    ['6-chat-failed', async (page, ctx) => { await ctx.go('#/s/broken'); await page.getByText('Could not open this chat.').waitFor({ timeout: 15_000 }); }],
    ['7-approval-capcom', chatScreen('ask-capcom', 'Claude wants to start a session in this group')],
    ['7-approval-tools', chatScreen('ask-tools', 'Read wants to open')],
    ['7-widget-ask-long', widgetAsk('widget-long', 'A widget wants to send this to Claude')],
    ['7-widget-ask-link', widgetAsk('widget-link', 'A widget wants to open a link')],
    ['7-widget-send-failed', widgetAsk('widget-fail', 'A widget wants to send this to Claude', async page => {
      await sleep(800);
      await page.locator('button[data-ask=confirm]').click();
      await page.locator('.widget-ask-error').waitFor({ timeout: 15_000 });
    })],
    ['7-widget-closed', chatScreen('widget-closed', 'This widget tried to open another page, so GhostShell closed it.')],
    ['7-widget-blank', chatScreen('widget-blank', 'This widget tried to open another page, so GhostShell closed it.')],
    ['7-approval-order', chatScreen('ask-order', 'Chrome wants to use')],
    ['7-widget-icon', chatScreen('widget-icon', 'Show me a widget that shows an icon.', () => sleep(2000))],
    // A widget call that has started and not ended, which the page holds a place for.
    ['7-widget-drawing', chatScreen('widget-drawing', 'Draw me a chart of Q4 revenue.', async page => { await page.locator('.widget-wait').waitFor({ timeout: 15_000 }); })],
  ],
  empty: [
    ['list-empty', (page, ctx) => ctx.go('#/')],
    ['list-empty-project', async (page, ctx) => {
      await fetch(`${ctx.address}/__project`);
      await ctx.go('#/');
      await page.locator('button.projects-toggle').click();
      await page.locator('button.scope', { hasText: 'Empty' }).click();
      await page.getByText('No groups yet').first().waitFor({ timeout: 15_000 });
      await sleep(600);
    }, 'phone'],
    // The project Site holds one group, Release, so a new session there starts in it.
    ['new-session-3-group', async (page, ctx) => {
      await fetch(`${ctx.address}/__group`);
      await ctx.go('#/');
      if (!await page.locator('button.scope').first().isVisible()) await page.locator('button.projects-toggle').click();
      await page.locator('button.scope', { hasText: 'Site' }).click();
      await page.locator('button.add').click();
      await page.getByRole('menuitem', { name: /^New session/ }).first().click();
      await page.locator('#text').waitFor();
      await page.locator('.start-group').waitFor();
    }, 'phone'],
    ['list-problem', async (page, ctx) => {
      await fetch(`${ctx.address}/__project`);
      await ctx.go('#/');
      await fetch(`${ctx.address}/__problem`);
      await page.locator('#problem:not([hidden])').waitFor({ timeout: 30_000 });
      await sleep(600);
    }, 'phone'],
    ['routines-empty', (page, ctx) => ctx.go('#/routines')],
    ['scheduled-empty', (page, ctx) => ctx.go('#/scheduled')],
    ['accounts-empty', (page, ctx) => ctx.go('#/accounts')],
    ['passkeys-empty', (page, ctx) => ctx.go('#/passkeys')],
  ],
  linkreplies: [
    ['6-chat-links', linkReply(async () => {})],
    // The pointer is moved off the badge afterwards, so the card shows as the Mac's does, opened by a press with nothing under the pointer.
    ['6-link-card', linkReply(async page => {
      await page.locator('.link-badge').first().click();
      await page.mouse.move(2, 2);
      await page.locator('.link-card').waitFor({ timeout: 15_000 });
    })],
  ],
  bannersignedout: [
    ['6-banner-signed-out', (page, ctx) => bannerShot(page, ctx, 'signedout')],
  ],
  bannerwaiting: [
    ['6-banner-sign-in-waiting', (page, ctx) => bannerShot(page, ctx, 'waiting')],
  ],
  bannerfailed: [
    ['6-banner-sign-in-failed', (page, ctx) => bannerShot(page, ctx, 'failed')],
  ],
  bannerblocked: [
    ['6-banner-update-blocked', (page, ctx) => bannerShot(page, ctx, 'blocked')],
  ],
  bannerupdating: [
    ['6-banner-updating', (page, ctx) => bannerShot(page, ctx, 'updating')],
  ],
  accountrows: [
    ['6-accounts-states', async (page, ctx) => { await ctx.go('#/accounts'); await page.getByText('Out of usage: Resets at 3:00 pm').waitFor({ timeout: 15_000 }); }],
  ],
  accountchrome: [
    ['6-banner-chrome-closed', async (page, ctx) => { await ctx.go('#/'); await page.getByText(CHROME_CLOSED).first().waitFor({ timeout: 15_000 }); }],
  ],
  accountrename: [
    ['6-accounts-rename', async (page, ctx) => {
      await ctx.go('#/accounts');
      await page.getByRole('button', { name: 'Rename Work' }).click();
      await page.getByRole('textbox', { name: 'Rename Work' }).waitFor({ timeout: 15_000 });
    }],
    ['6-accounts-rename-refused', async (page, ctx) => {
      await ctx.go('#/accounts');
      await page.getByRole('button', { name: 'Rename Work' }).click();
      await page.getByRole('textbox', { name: 'Rename Work' }).fill('Personal');
      await page.keyboard.press('Enter');
      await page.getByText(RENAME_REFUSED).first().waitFor({ timeout: 15_000 });
    }],
  ],
  accountloading: [
    ['6-accounts-loading', async (page, ctx) => { await ctx.go('#/accounts'); await page.getByText('Loading accounts').waitFor({ timeout: 15_000 }); }],
  ],
  accountloadfail: [
    ['6-accounts-load-failed', async (page, ctx) => { await ctx.go('#/accounts'); await page.getByText('Could not load the accounts').first().waitFor({ timeout: 15_000 }); }],
  ],
  accountpasskeys: [
    ['6-passkey-remove-question', async (page, ctx) => {
      await ctx.go('#/passkeys');
      await page.getByRole('button', { name: /^Remove the passkey for iPhone/ }).click();
      await page.getByText('Remove this passkey?').waitFor({ timeout: 15_000 });
    }],
    ['6-passkey-removed', async (page, ctx) => {
      await ctx.go('#/passkeys');
      await page.getByRole('button', { name: /^Remove the passkey for iPhone/ }).click();
      await page.getByRole('group', { name: 'Remove this passkey?' }).getByRole('button', { name: 'Remove' }).click();
      await page.getByText('Passkey removed.').waitFor({ timeout: 15_000 });
    }],
  ],
  listloading: [
    ['1-loading', async (page, ctx) => { await ctx.go('#/'); await page.getByText('Loading sessions').waitFor({ timeout: 15_000 }); }],
  ],
  listfail: [
    ['6-list-load-failed', async (page, ctx) => { await ctx.go('#/'); await page.getByText(`Could not load sessions: ${LIST_FAILED}`).waitFor({ timeout: 15_000 }); }],
  ],
  // Named after the Mac accounts flow's shots. From the Force restart question on, the Mac's stub has only the update banner, and then the restarting one once the restart is confirmed.
  banners: [
    ['6-banners', async (page, ctx) => { await ctx.go('#/'); await page.getByText('7 merged changes are waiting').first().waitFor({ timeout: 15_000 }); }],
    ['6-force-question', async (page, ctx) => {
      await answerUpdateBanner(page, {});
      await ctx.go('#/');
      await page.getByRole('button', { name: /Force restart/ }).first().click();
      await page.getByText('2 running chats will be cut.').first().waitFor();
    }],
    ['6-meter', async (page, ctx) => {
      await answerUpdateBanner(page, { stage: 'restarting', busy: 3, jobs: ['Write the release notes'] });
      await ctx.go('#/s/rich');
      await page.getByText('Done. I added').first().waitFor({ timeout: 15_000 });
      await page.getByRole('button', { name: /^Context:/ }).waitFor({ timeout: 15_000 });
    }],
    ['6-meter-popover', async (page, ctx) => {
      await ctx.go('#/s/rich');
      await page.getByText('Done. I added').first().waitFor({ timeout: 15_000 });
      await page.getByRole('button', { name: /^Context:/ }).click();
      await page.getByText('Plan usage').first().waitFor({ timeout: 15_000 });
      await page.getByText('Autocompact buffer').waitFor({ timeout: 15_000 });
      await page.getByText('MCP servers').waitFor({ timeout: 15_000 });
    }],
    ['6-mcp-failed', async (page, ctx) => {
      await openMcp(page, ctx, 'rich');
      await page.getByRole('button', { name: 'Reload calendar' }).click();
      await page.getByText('Could not reload calendar.').waitFor({ timeout: 15_000 });
    }],
    ['6-mcp-reloading', async (page, ctx) => {
      await openMcp(page, ctx, 'rich');
      await page.getByRole('button', { name: 'Reload notes' }).click();
      await page.getByText('Reloading').waitFor({ timeout: 15_000 });
    }],
    ['6-mcp-not-running', async (page, ctx) => { await openMcp(page, ctx, 'long'); await page.getByText('This chat is not running.').waitFor({ timeout: 15_000 }); }],
    ['6-accounts', async (page, ctx) => { await ctx.go('#/accounts'); await page.locator('.accounts-body').waitFor(); }],
    ['6-passkeys', async (page, ctx) => { await ctx.go('#/passkeys'); await page.getByText('MacBook Pro, Safari').first().waitFor(); }],
  ],
  // Named after the Mac files flow's shots, which open the same chat's links in turn.
  files: [
    ['10-tool-tiles', async (page, ctx) => { await ctx.go('#/s/files'); await page.getByText('All five match the notes.').first().waitFor({ timeout: 15_000 }); await sleep(1200); }],
    ['10-viewer-tool', async (page, ctx) => {
      await ctx.go('#/s/files');
      await page.getByText('All five match the notes.').first().waitFor({ timeout: 15_000 });
      await sleep(1200);
      await page.locator('.shots .thumb:visible').first().click();
      await page.getByText('3 of 7').first().waitFor();
    }],
    ['10-viewer-zoomed', async (page, ctx) => {
      await ctx.go('#/s/files');
      await page.getByText('All five match the notes.').first().waitFor({ timeout: 15_000 });
      await sleep(1200);
      await page.locator('.shots .thumb:visible').first().click();
      await page.getByText('3 of 7').first().waitFor();
      await sleep(600);
      await page.getByRole('button', { name: 'Actual size' }).click();
      await sleep(400);
      await page.keyboard.press('End');
      await page.keyboard.press('ArrowRight');
      await sleep(600);
    }],
    ['10-viewer-next', async (page, ctx) => {
      await ctx.go('#/s/files');
      await page.getByText('All five match the notes.').first().waitFor({ timeout: 15_000 });
      await sleep(1200);
      await page.locator('.shots .thumb:visible').first().click();
      await page.getByText('3 of 7').first().waitFor();
      await page.getByRole('button', { name: 'Next image' }).click();
      await page.getByText('4 of 7').first().waitFor();
      await sleep(600);
    }],
    // The message the person sent, with two pictures and a file.
    ['10-attachments', async (page, ctx) => {
      await ctx.go('#/s/files');
      await page.getByText('All five match the notes.').first().waitFor({ timeout: 15_000 });
      await scrollThread(page, 1e9);
      await sleep(1000);
    }],
    ['10-inline-pictures', async (page, ctx) => { await ctx.go('#/s/pictures'); await page.getByText('That is the whole flow.').first().waitFor({ timeout: 15_000 }); await sleep(1500); }],
    ['10-file-markdown', fileScreen('NOTES.md:14', 'Upload notes')],
    ['10-file-markdown-rendered', async (page, ctx) => {
      await fileScreen('NOTES.md:14', 'Upload notes')(page, ctx);
      await page.getByRole('button', { name: 'Show rendered' }).click();
      await sleep(800);
    }],
    ['10-file-text-line', fileScreen('server.js:42', 'const RETRIES = 5;')],
    ['10-file-pdf', fileScreen('report.pdf', null, 2500)],
    ['10-file-audio', fileScreen('intro.wav', null, 1000)],
    ['10-file-binary', fileScreen('archive.zip', 'ZIP file')],
    ['10-file-missing', fileScreen('gone.txt', null)],
    ['10-viewer-picture', fileScreen('diagram.png', null, 1500)],
    ['files-8a-editor-unchanged', editScreen(), 'phone'],
    ['files-8-editor', editScreen(async page => { await page.getByRole('textbox', { name: 'Edit NOTES.md' }).pressSequentially('Typed on the phone. '); }), 'phone'],
    ['files-9-saved', editScreen(async page => {
      await page.getByRole('textbox', { name: 'Edit NOTES.md' }).pressSequentially('Typed on the phone. ');
      await page.getByRole('button', { name: 'Save', exact: true }).click();
      await page.getByText('Saved NOTES.md').first().waitFor({ timeout: 15_000 });
    }), 'phone'],
    ['files-10-viewer', toolViewer(0), 'phone'],
    ['files-11-viewer-next', toolViewer(1), 'phone'],
    ['files-12-viewer-swiped', toolViewer(2), 'phone'],
    ['files-14-inline-picture-viewer', async (page, ctx) => {
      await ctx.go('#/s/pictures');
      await page.getByText('That is the whole flow.').first().waitFor({ timeout: 15_000 });
      await sleep(1500);
      await page.locator('.transcript img').first().click();
      await page.getByRole('button', { name: 'Close' }).first().waitFor();
      await sleep(800);
    }, 'phone'],
    ['10-file-empty', fileScreen('empty.txt', 'This file is empty.', 600, 'notes', 'That is everything it left.')],
    ['10-file-truncated', async (page, ctx) => {
      await fileScreen('build.log', 'Showing the first 240 lines', 600, 'notes', 'That is everything it left.')(page, ctx);
      await page.locator('.file-end').scrollIntoViewIfNeeded();
      await sleep(400);
    }],
    ['10-file-too-large', fileScreen('dump.bin', 'This file is too large to open here.', 600, 'notes', 'That is everything it left.')],
    ['10-file-editing', editScreen()],
    // A save the server refuses, then a draft that comes back when the file is opened again, then a save after the file changed on disk.
    ['10-file-save-failed', async (page, ctx) => {
      await editScreen()(page, ctx);
      const box = page.locator('textarea.file-editor');
      await box.fill(`${await box.inputValue()}x`);
      await fetch(`${ctx.address}/fail`);
      await page.getByRole('button', { name: 'Save', exact: true }).click();
      await page.getByText('The disk is full, so nothing was saved.').first().waitFor({ timeout: 15_000 });
      await sleep(600);
    }],
    ['10-file-restored', async (page, ctx) => {
      await editScreen()(page, ctx);
      const box = page.locator('textarea.file-editor');
      await box.fill(`${await box.inputValue()}x`);
      // By hash, because the sidebar is hidden at 640 and a reload would not be a person switching chats.
      await page.evaluate(() => { location.hash = '#/s/pictures'; });
      await page.getByText('That is the whole flow.').first().waitFor({ timeout: 15_000 });
      await page.evaluate(() => { location.hash = '#/s/files'; });
      await page.getByText('All five match the notes.').first().waitFor({ timeout: 15_000 });
      await page.getByText('NOTES.md:14', { exact: true }).first().click();
      await page.getByText('These are your unsaved edits from earlier.').first().waitFor({ timeout: 15_000 });
      await sleep(600);
    }],
    ['10-file-conflict', async (page, ctx) => {
      await editScreen()(page, ctx);
      const box = page.locator('textarea.file-editor');
      await box.fill(`${await box.inputValue()}x`);
      await fetch(`${ctx.address}/touch`);
      await page.getByRole('button', { name: 'Save', exact: true }).click();
      await page.getByText('This file changed on disk after you opened it, so nothing was saved.').first().waitFor({ timeout: 15_000 });
      await sleep(600);
    }],
  ],
  // Named after the Mac's sign-in shots.
  signin: [
    ['1-signin-idle', async (page, ctx) => { await page.goto(`${ctx.address}/login`); await sleep(800); }],
    ['1-wrong-password', async (page, ctx) => {
      await page.goto(`${ctx.address}/login`);
      await page.fill('#password', 'wrong');
      await page.click('button[type=submit]');
      await sleep(1000);
    }],
    ['2-locked', async (page, ctx) => {
      for (let i = 0; i < 10; i++) await fetch(`${ctx.address}/login`, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: 'password=wrong' });
      await page.goto(`${ctx.address}/login`);
      await page.fill('#password', 'wrong');
      await page.click('button[type=submit]');
      await page.getByText('Too many tries').first().waitFor();
    }],
  ],
  // Named after the Mac run's shots (`main` and `organise`), which sign in to the same seeded scratch server.
  organise: [
    ['list-rows', (page, ctx) => ctx.go('#/')],
    ['session-chosen', async (page, ctx) => { await ctx.go('#/'); await page.locator('a.row').first().click(); await sleep(1000); }],
    ['new-group-menu', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.add').click(); await page.locator('[role=menu]').waitFor(); }],
    // The iPhone run's menu and select shots, which sign in to this same seeded server, so each pair shows the same rows, group and problem line.
    ['organise-plus-menu', async (page, ctx) => { await ctx.go('#/'); await page.locator('button.add').click(); await page.locator('[role=menu]').waitFor(); }, 'phone'],
    ['organise-select-1-edit-mode', (page, ctx) => selectRow(page, ctx, 'Write the migration guide'), 'phone'],
    ['organise-select-2-two-chosen', async (page, ctx) => {
      await selectRow(page, ctx, 'Write the migration guide');
      await page.locator('a.row', { hasText: 'Check the nightly build' }).first().click({ modifiers: ['ControlOrMeta'] });
    }, 'phone'],
    ['organise-select-3-actions', async (page, ctx) => {
      await selectRow(page, ctx, 'Write the migration guide');
      await page.locator('a.row', { hasText: 'Check the nightly build' }).first().click({ modifiers: ['ControlOrMeta'] });
      await page.locator('.pick-bar .pick-new').click();
      await page.locator('[role=menu]').waitFor();
    }, 'phone'],
    ['organise-parent-form', async (page, ctx) => {
      await selectMode(page, ctx);
      await page.locator('a.row:not([data-picked])').first().click({ modifiers: ['ControlOrMeta'] });
      await page.locator('button.pick-new').click();
      await page.getByRole('menuitem', { name: 'New parent session' }).click();
      await sleep(500);
    }, 'phone'],
    ['organise-group-menu', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.add').click();
      await page.getByRole('menuitem', { name: 'New group' }).click();
      await page.keyboard.type('Heading three\n');
      await page.getByRole('button', { name: 'Actions for Heading three' }).click();
      await page.locator('[role=menu]').waitFor();
    }, 'phone'],
  ],
  routines: [
    ['sidebar-routines', (page, ctx) => ctx.go('#/')],
    ['routines-list', (page, ctx) => ctx.go('#/routines')],
    // By address, because at 640 the page's narrow list doesn't open the form from the title.
    ['routine-form', async (page, ctx) => { await ctx.go('#/routines/weekly'); await page.getByLabel('Title', { exact: true }).waitFor(); await sleep(1000); }],
    ['scheduled-list', (page, ctx) => ctx.go('#/scheduled')],
    ['organise-project-menu', async (page, ctx) => {
      await ctx.go('#/');
      await page.locator('button.projects-toggle').click();
      await page.getByRole('button', { name: 'Actions for Website' }).click();
      await page.locator('[role=menu]').waitFor();
    }, 'phone'],
    ['routines-3-form-top', async (page, ctx) => {
      await newRoutine(page, ctx);
      await page.getByLabel('Title', { exact: true }).fill('Phone check');
      // The schedule the iPhone's shot types, so the pair shows the words and the next times on both sides.
      const cron = page.getByLabel('Schedule', { exact: true });
      await cron.fill('0 8 * * 1-5');
      await page.locator('.routine-fires').waitFor();
      await cron.blur();
    }, 'phone'],
    ['routines-4-form-bottom', async (page, ctx) => { await newRoutine(page, ctx); await scrollToEnd(page); }, 'phone'],
    ['routines-7b-form-with-note', async (page, ctx) => {
      await editRoutine(page, ctx);
      await page.evaluate(() => import('/ui/toast.js').then(m => m.say('Started “Nightly check”.', { action: { label: 'Open', onClick: () => {} } })));
      await page.waitForFunction(() => getComputedStyle(document.querySelector('#routine-form')).paddingBottom !== '0px');
    }, 'phone'],
    ['routines-8-form-delete', async (page, ctx) => { await editRoutine(page, ctx); await scrollToEnd(page); }, 'phone'],
    ['routines-9-delete-question', async (page, ctx) => {
      await editRoutine(page, ctx);
      await page.getByRole('button', { name: 'Delete', exact: true }).click();
      await page.getByRole('button', { name: 'Delete routine' }).waitFor();
    }, 'phone'],
    ['scheduled-2-form-top', async (page, ctx) => { await newScheduled(page, ctx); await page.getByLabel('Title', { exact: true }).fill('Phone session'); }, 'phone'],
    ['scheduled-3-form-bottom', async (page, ctx) => { await newScheduled(page, ctx); await scrollToEnd(page); }, 'phone'],
    ['scheduled-3b-form-with-note', async (page, ctx) => {
      await ctx.go('#/scheduled');
      await page.getByRole('button', { name: 'Actions for Quarterly review' }).locator('visible=true').first().click();
      await page.getByRole('menuitem', { name: 'Edit' }).click();
      await page.getByLabel('Title', { exact: true }).waitFor();
      await page.evaluate(() => import('/ui/toast.js').then(m => m.say('Started “Quarterly review”.', { action: { label: 'Open', onClick: () => {} } })));
      await page.waitForFunction(() => getComputedStyle(document.querySelector('#scheduled-form')).paddingBottom !== '0px');
      await scrollToEnd(page);
    }, 'phone'],
    ['scheduled-5-delete-question', async (page, ctx) => {
      await ctx.go('#/scheduled');
      await page.getByRole('button', { name: 'Actions for Quarterly review' }).locator('visible=true').first().click();
      await page.getByRole('menuitem', { name: 'Delete' }).click();
      await page.getByRole('button', { name: 'Delete scheduled session' }).waitFor();
    }, 'phone'],
    ['scheduled-6-form-delete', async (page, ctx) => {
      await ctx.go('#/scheduled');
      await page.getByRole('button', { name: 'Actions for Quarterly review' }).locator('visible=true').first().click();
      await page.getByRole('menuitem', { name: 'Edit' }).click();
      await page.getByLabel('Title', { exact: true }).waitFor();
      await scrollToEnd(page);
    }, 'phone'],
  ],
  // Named after the Mac routines flow's extra shots, which read the same stub variants.
  routinenotes: [
    ['9-routines-notes', (page, ctx) => ctx.go('#/routines')],
    ['9-scheduled-notes', (page, ctx) => ctx.go('#/scheduled')],
    ['9-sidebar-routine-notes', (page, ctx) => ctx.go('#/')],
  ],
  routinelong: [
    ['9-routines-long-title', (page, ctx) => ctx.go('#/routines')],
  ],
  routineproblem: [
    ['9-routines-problem', (page, ctx) => ctx.go('#/routines')],
    ['9-scheduled-problem', (page, ctx) => ctx.go('#/scheduled')],
  ],
  routinefailing: [
    ['9-routines-failed', async (page, ctx) => { await ctx.go('#/routines'); await page.getByText('Could not load routines: boom').first().waitFor(); }],
    ['9-scheduled-failed', async (page, ctx) => { await ctx.go('#/scheduled'); await page.getByText('Could not load scheduled sessions: boom').first().waitFor(); }],
  ],
  routineloading: [
    ['9-routines-loading', async (page, ctx) => { await ctx.go('#/routines'); await page.getByText('Loading routines').first().waitFor(); }],
    ['9-scheduled-loading', async (page, ctx) => { await ctx.go('#/scheduled'); await page.getByText('Loading scheduled sessions').first().waitFor(); }],
  ],
  // The stub refuses every save with field problems, as the Mac's 9-routine-refused does after a title change.
  // These open the form by its address, because at 640 the page's narrow list doesn't open it from the title.
  routinerefused: [
    ['9-routine-refused', async (page, ctx) => {
      await ctx.go('#/routines/weekly');
      await page.getByLabel('Title', { exact: true }).fill('Weekly report, Mondays');
      await page.getByRole('button', { name: 'Save', exact: true }).click();
      await page.getByText('Use five fields, such as 30 7 * * 1-5.').first().waitFor();
    }],
  ],
  routinenotice: [
    ['9-routine-notice', async (page, ctx) => {
      await ctx.go('#/routines/weekly');
      await page.getByLabel('Title', { exact: true }).fill('Weekly report, Mondays');
      await page.getByRole('button', { name: 'Save', exact: true }).click();
      await page.getByText('The server could not save that right now.').first().waitFor();
      await scrollToEnd(page);
    }],
  ],
  routinescheduledform: [
    ['9-scheduled-form', async (page, ctx) => {
      await ctx.go('#/scheduled/review');
      await page.getByLabel('Title', { exact: true }).waitFor();
      await sleep(1000);
    }],
  ],
  routinereadonly: [
    ['9-routines-readonly', async (page, ctx) => { await ctx.go('#/routines'); await page.getByText('Routines are listed here once they are in routines.json').first().waitFor(); }],
  ],
};

// MARK: Run

async function runSet(browser, name, width, scheme) {
  const height = SIZES[width];
  if (!SCREENS[name]) {
    console.error(`  skipping ${name}: no SCREENS entry`);
    return [];
  }
  const server = await SETS[name]();
  const dir = path.join(OUT, 'page', String(width), scheme);
  fs.mkdirSync(dir, { recursive: true });
  const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2, isMobile: PHONES.includes(width), hasTouch: PHONES.includes(width), colorScheme: scheme });
  const failed = [];
  try {
    const page = await context.newPage();
    page.on('pageerror', e => console.error(`  page error: ${e.message}`));
    if (server.password) {
      await page.goto(`${server.address}/login`);
      await page.fill('#password', server.password);
      await Promise.all([page.waitForURL(/signed-in/), page.click('button[type=submit]')]);
    }
    for (const [screen, run, where] of SCREENS[name]) {
      if (only && !screen.startsWith(only)) continue;
      if (where === 'phone' && !PHONES.includes(width)) continue;
      if (where === 'desktop' && PHONES.includes(width)) continue;
      if (where === 'wide' && width !== 960) continue;
      if (where === 'docked' && width !== 960) continue;
      const ctx = {
        address: server.address,
        go: async hash => {
          await page.goto(`${server.address}/`, { waitUntil: 'domcontentloaded' });
          await page.evaluate(h => { location.hash = h; }, hash);
          await page.waitForSelector('#root > *', { timeout: 15_000 });
          await sleep(800);
        },
        shot: async (label = screen) => { await sleep(500); await page.screenshot({ path: path.join(dir, `${label}.png`) }); },
      };
      try {
        await run(page, ctx);
        await ctx.shot();
        if (where === 'wide') await page.setViewportSize({ width, height });
      } catch (e) {
        failed.push(`${name}/${screen}: ${e.message.split('\n')[0]}`);
        await page.screenshot({ path: path.join(dir, `${screen}.FAILED.png`) }).catch(() => {});
        if (where === 'wide') await page.setViewportSize({ width, height }).catch(() => {});
      }
    }
  } finally {
    await context.close();
    await server.stop();
  }
  return failed;
}

// MARK: Journeys

const STEP_TIMEOUT = 8_000;
const JOURNEY_STUBS = { chat: () => SETS.chat({ journey: true }), archive: () => SETS.chat({ journey: true, archive: true }), files: () => SETS.files(), routines: () => SETS.routines({ accept: true }), chip: () => SETS.chips() };
const visible = (page, text) => page.getByText(text).locator('visible=true');

// Each verb of apple/scripts/journeys.mjs as the page's real input: a click or a key a person would press.
const VERBS = {
  open: (page, id) => page.locator(`a.row[href="#/s/${id}"]`).click({ timeout: STEP_TIMEOUT }),
  type: async (page, text) => {
    if (!(await page.evaluate(() => document.activeElement?.matches('input, textarea')))) await page.locator('#text').click({ timeout: STEP_TIMEOUT });
    await page.keyboard.type(text);
  },
  key: (page, key) => page.keyboard.press(key),
  press: async (page, name, { card, nth = 0 } = {}) => {
    // A question is open over the page, and its button shares the name of the one that asked it.
    const asking = page.locator('[role=alertdialog]').locator('visible=true');
    const scope = card ? page.locator('article.approval').filter({ hasText: card }) : await asking.count() ? asking : page;
    const buttons = scope.getByRole('button', { name, exact: true });
    return (card ? buttons.nth(nth) : buttons.or(page.getByRole('link', { name, exact: true })).locator('visible=true').first()).click({ timeout: STEP_TIMEOUT });
  },
  pick: async (page, [question, ...options]) => {
    for (const o of options) await page.locator('fieldset.ask').filter({ hasText: question }).locator(`button.option[data-o="${o}"]`).click({ timeout: STEP_TIMEOUT });
  },
  link: (page, text) => page.getByText(text, { exact: true }).first().click({ timeout: STEP_TIMEOUT }),
  search: async (page, text) => { await page.locator('button.find').click({ timeout: STEP_TIMEOUT }); await page.keyboard.type(text); },
  choose: (page, n) => page.locator('[role=option]').nth(n).click({ timeout: STEP_TIMEOUT }),
  route: (page, name) => page.locator(`a[href="#/${name}"]`).locator('visible=true').first().click({ timeout: STEP_TIMEOUT }),
  menu: (page, name) => page.getByRole('button', { name, exact: true }).locator('visible=true').first().click({ timeout: STEP_TIMEOUT }),
  item: (page, name) => page.locator('[role^=menuitem]').filter({ has: page.locator('.menu-text', { hasText: new RegExp(`^${name}$`) }) }).first().click({ timeout: STEP_TIMEOUT }),
  fill: async (page, { field, text }) => {
    const box = page.getByLabel(field, { exact: true });
    await box.click({ timeout: STEP_TIMEOUT });
    await page.keyboard.press('ControlOrMeta+A');
    await page.keyboard.type(text);
  },
};

// What the page shows once the step is done, or throws when it does not within the timeout.
async function expectShown(page, expect) {
  if (!expect) return;
  if ('results' in expect) return void await page.waitForFunction(n => document.querySelectorAll('[role=option]').length === n, expect.results, { timeout: STEP_TIMEOUT });
  if ('gone' in expect) return void await page.getByText(expect.gone).locator('visible=true').first().waitFor({ state: 'hidden', timeout: STEP_TIMEOUT });
  for (const text of [].concat(expect.text)) await visible(page, text).first().waitFor({ timeout: STEP_TIMEOUT });
}

// Plays one journey on a fresh stub and returns a record per step. A failed step still gets its shot and the rest are skipped.
// A setup that fails (the stub, the page load) fails the journey's first step with its reason, so the next journey still runs.
async function playJourney(browser, journey, dir) {
  const records = [];
  let server;
  let context;
  try {
    let page;
    let setupError = null;
    try {
      server = await JOURNEY_STUBS[journey.stub]();
      context = await browser.newContext({ viewport: { width: 960, height: SIZES[960] }, deviceScaleFactor: 2, colorScheme: 'light' });
      page = await context.newPage();
      page.on('pageerror', e => console.error(`  page error: ${e.message}`));
      await page.goto(`${server.address}/`, { waitUntil: 'domcontentloaded' });
      await page.waitForSelector('#root > *', { timeout: 15_000 });
      await sleep(1500);
    } catch (e) {
      setupError = e;
    }
    let failedAt = null;
    for (const [i, step] of journey.steps.entries()) {
      const record = { journey: journey.id, step: step.id, n: i + 1, status: 'ok', reason: '' };
      records.push(record);
      if (failedAt) { Object.assign(record, { status: 'skipped', reason: `after ${failedAt}` }); continue; }
      try {
        if (setupError) throw setupError;
        const verb = verbOf(step);
        await VERBS[verb](page, step.do[verb], step.do);
        await expectShown(page, step.expect);
      } catch (e) {
        failedAt = step.id;
        Object.assign(record, { status: 'failed', reason: e.message.split('\n')[0] });
        console.log(`JOURNEY web ${journey.id}/${step.id}: ${record.reason}`);
      }
      if (!setupError) {
        await sleep(500);
        await page.screenshot({ path: path.join(dir, `${shotName(journey.id, i + 1, step.id)}.png`) });
      }
    }
  } finally {
    await context?.close();
    await server?.stop();
  }
  return records;
}

// The record is written after each journey, so a crash keeps what was played.
async function runJourneys(browser) {
  const dir = path.join(OUT, 'page', '960', 'light');
  fs.mkdirSync(dir, { recursive: true });
  const wanted = (option('--journey') || '').split(',').filter(Boolean);
  const records = [];
  for (const journey of JOURNEYS.filter(j => !wanted.length || wanted.includes(j.id))) {
    console.log(`== journey ${journey.id}`);
    records.push(...await playJourney(browser, journey, dir));
    fs.writeFileSync(path.join(OUT, 'journeys-web.json'), JSON.stringify(records, null, 2));
  }
  const bad = records.filter(r => r.status !== 'ok');
  console.log(`Journeys: ${records.length - bad.length} of ${records.length} steps ok.`);
}

// --serve <set> starts one set's servers, prints the address and waits, for looking at the page by hand in a test browser.
if (option('--serve')) {
  const server = await SETS[option('--serve')]();
  console.log(JSON.stringify({ address: server.address, password: server.password }));
  process.on('SIGTERM', async () => { await server.stop(); process.exit(0); });
  await new Promise(() => {});
}

const engine = option('--browser') || 'chromium';
if (!['chromium', 'webkit'].includes(engine)) { console.error('--browser is webkit or chromium.'); process.exit(1); }
const headless = engine === 'webkit' ? process.env.WEBKIT_EXECUTABLE : findChromium();
if (engine === 'chromium' && !headless) { console.error(notFound()); process.exit(1); }
const browser = await { chromium, webkit }[engine].launch({ executablePath: headless });
if (argv.includes('--journeys')) {
  try { await runJourneys(browser); } finally { await browser.close(); }
  process.exit(0);
}
const failures = [];
try {
  for (const width of sizes) for (const scheme of schemes) for (const name of sets.includes('all') ? Object.keys(SETS) : sets) {
    console.log(`== ${name} ${width} ${scheme}`);
    failures.push(...await runSet(browser, name, width, scheme));
  }
} finally {
  await browser.close();
}
console.log(failures.length ? `FAILED:\n${failures.join('\n')}` : 'All screens saved.');
console.log(`Screenshots are in ${path.join(OUT, 'page')}`);
process.exit(failures.length ? 1 : 0);
