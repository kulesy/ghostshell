#!/usr/bin/env node
// Builds and drives the iPhone app in the Simulator. Nothing here opens the Simulator window or takes the keyboard: simulators are booted with
// `simctl boot` and the UI tests run through xcodebuild, so the run can go on while the Mac is in use.
//   node apple/scripts/iphone.mjs build [--release]
//   node apple/scripts/iphone.mjs shot [--out <folder>] [--device se|16pro] [--only light|dark] [--test <name>[,<name>...]]
// A Debug build is for the Simulator. A Release build is for a device with signing off, then searched for the Debug hooks like the Mac one.
// Tests run against a stub in front of the chat stub, never port 4310 and never ~/.config/capcom.
import { spawn, spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { acquire } from '../../lib/lock.mjs';
import { checkNoHooks } from './build.mjs';
import { bannersFixture } from './banner-fixtures.mjs';
import { startLinkedStub } from './linked-fixtures.mjs';
import { meterRoutes, startChatStub, STALL } from './chat-fixtures.mjs';
import { startFilesStub } from './files-fixtures.mjs';
import { startChipStub } from './chip-fixtures.mjs';
import { startGroupStub } from './group-fixtures.mjs';
import { startSidebarStub } from './sidebar-fixtures.mjs';
import { makePng } from './png.mjs';
import { routinesStub } from './routines-fixtures.mjs';
import { startScratch } from './test-server.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const apple = path.resolve(here, '..');
const PROJECT = path.join(apple, 'GhostShell.xcodeproj');
const DERIVED = path.join(apple, 'build', 'ios');
// iOS 27.2 is the runtime the Actions runner has. Set GS_IOS_RUNTIME to try another, such as ...SimRuntime.iOS-18-6.
const RUNTIME = process.env.GS_IOS_RUNTIME || 'com.apple.CoreSimulator.SimRuntime.iOS-27-2';
const DEVICES = {
  se: { name: 'iPhone SE (3rd generation)', type: 'com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation' },
  '16pro': { name: 'iPhone 16 Pro', type: 'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro' },
};

const argv = process.argv.slice(2);
const command = argv[0];
const option = name => (argv.includes(name) ? argv[argv.indexOf(name) + 1] ?? '' : undefined);
// One run boots Simulators at a time on the Mac, whichever worktree it is in.
const SIMULATOR_LOCK = '/tmp/ghostshell-simulator.lock';
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

function xcodebuild(args, label) {
  const r = spawnSync('xcodebuild', ['-project', PROJECT, '-scheme', 'GhostShelliPhone', '-derivedDataPath', DERIVED, ...args], { encoding: 'utf8', maxBuffer: 1 << 28 });
  if (r.status !== 0) {
    console.error(r.stdout.split('\n').filter(l => /error:|BUILD FAILED|TEST FAILED/.test(l)).join('\n') || r.stderr);
    throw new Error(`The ${label} failed.`);
  }
  return r.stdout;
}

// No -sdk here: it would override the watch app's SDK too, and the watch app is built into this one.
function build({ release }) {
  if (!release) {
    xcodebuild(['-configuration', 'Debug', '-destination', 'generic/platform=iOS Simulator', 'build'], 'Simulator Debug build');
    return path.join(DERIVED, 'Build', 'Products', 'Debug-iphonesimulator', 'GhostShelliPhone.app');
  }
  xcodebuild(['-configuration', 'Release', '-destination', 'generic/platform=iOS', 'CODE_SIGNING_ALLOWED=NO', 'build'], 'iOS Release build');
  const app = path.join(DERIVED, 'Build', 'Products', 'Release-iphoneos', 'GhostShelliPhone.app');
  // The bundle is flat, so its binaries are the executable and any dylib beside it.
  const files = [path.join(app, 'GhostShelliPhone'), ...fs.readdirSync(app).filter(n => n.endsWith('.dylib')).map(n => path.join(app, n))];
  checkPlist(app);
  checkNoHooks(app, files);
  return app;
}

// Taking a photo without the camera reason in the built Info.plist, or a video without the microphone one, crashes the app, and only on a device.
function checkPlist(app) {
  const r = spawnSync('plutil', ['-convert', 'json', '-o', '-', path.join(app, 'Info.plist')], { encoding: 'utf8' });
  const plist = JSON.parse(r.stdout || '{}');
  for (const key of ['NSCameraUsageDescription', 'NSMicrophoneUsageDescription']) if (!plist[key]) throw new Error(`The iPhone Info.plist has no ${key}.`);
  console.error('Plist check: camera and microphone reasons are in the iPhone Info.plist.');
}

// MARK: Simulators

const simctl = (...args) => spawnSync('xcrun', ['simctl', ...args], { encoding: 'utf8' });

// Each worktree gets its own simulators, named with a short hash of the repo path, so two runs never drive the same device.
const WORKTREE = crypto.createHash('sha1').update(path.resolve(apple, '..')).digest('hex').slice(0, 6);

function findOrCreate({ name: base, type }) {
  if (!JSON.parse(simctl('list', 'runtimes', '-j').stdout).runtimes.some(r => r.identifier === RUNTIME && r.isAvailable)) {
    throw new Error(`The ${RUNTIME} runtime is not installed. Install it with \`xcodebuild -downloadPlatform iOS\`, or set GS_IOS_RUNTIME to one that is.`);
  }
  const name = `${base} (${WORKTREE})`;
  const list = JSON.parse(simctl('list', 'devices', '-j', 'available').stdout).devices[RUNTIME] ?? [];
  const found = list.find(d => d.name === name);
  if (found) return found.udid;
  const made = simctl('create', name, type, RUNTIME);
  if (made.status !== 0) throw new Error(`Could not create the ${name} simulator: ${made.stderr}`);
  console.log(`Created the ${name} simulator.`);
  return made.stdout.trim();
}

// `boot` starts the device without a window, and `bootstatus -b` waits until it is usable. Simulator.app is never opened.
function boot(udid) {
  const state = JSON.parse(simctl('list', 'devices', '-j').stdout).devices[RUNTIME].find(d => d.udid === udid)?.state;
  if (state !== 'Booted') simctl('boot', udid);
  // A runner's first boot of a fresh device can take over four minutes.
  const r = spawnSync('xcrun', ['simctl', 'bootstatus', udid, '-b'], { encoding: 'utf8', timeout: 600_000 });
  if (r.status !== 0) throw new Error(`The simulator ${udid} did not boot.`);
  // The keyboard's sliding-to-type card would cover the first screen after each fresh simulator.
  simctl('spawn', udid, 'defaults', 'write', 'com.apple.keyboard.preferences', 'DidShowContinuousPathIntroduction', '-bool', 'true');
  // The composer's photo picker needs a picture to choose.
  const photo = path.join(DERIVED, 'test-photo.png');
  fs.mkdirSync(DERIVED, { recursive: true });
  if (!fs.existsSync(photo)) makePng(photo, 200);
  simctl('addmedia', udid, photo);
}

// MARK: Servers

// The chat stub does not know the accounts, passkeys or settings routes, and answers an approval with 404. This sits in front of it, answers those,
// forwards the rest, and keeps what the tests need to read: the widget sends, the approval decisions and the settings posts.
// `empty` serves no accounts and no passkeys, for the empty states. `banners` serves the page shots' banner stack in place of none.
// `blank` serves a session list with nothing in it, which `/__project` gives an empty project and `/__problem` a problem line.
// `group` is a blank list with a project that holds one group with no sessions, for starting a session in a group.
function startFixtures(stub, { empty = false, blank = false, group = false, banners = false } = {}) {
  // `/__problem` turns the blank list's problem line on, so a test shoots the list with and without it.
  let problem = false;
  let project = false;
  const day = 86_400_000;
  const now = Date.now();
  const work = { id: 'work', name: 'Work' };
  const personal = { id: 'personal', name: 'Personal' };
  const chrome = { state: 'elsewhere', to: personal, on: work, email: 'me@example.com' };
  const limits = [
    { kind: 'session', percent: 62, resetsAt: new Date(now + 95 * 60_000).toISOString(), severity: 'normal' },
    { kind: 'weekly_all', percent: 84, resetsAt: new Date(now + 2 * day).toISOString(), severity: 'warning' },
  ];
  const accounts = {
    autoSwitch: true, waiting: false, chrome,
    accounts: [
      { id: 'work', name: 'Work', stage: 'idle', signedOut: false, endsAt: now + 20 * day, email: 'me@example.com', planType: 'Max', active: true,
        plan: { limits, at: now }, pinned: { sessions: 2 }, chats: [{ id: 'rich', title: 'Fix the flaky upload test', state: 'working' }] },
      { id: 'personal', name: 'Personal', stage: 'idle', signedOut: false, endsAt: now + 3 * day, email: 'me@home.example', planType: 'Pro', active: false,
        plan: { limits: [limits[0]], at: now }, pinned: {}, chats: [] },
    ],
  };
  const passkeys = { available: true, passkeys: [
    { id: 'pk-1', device: 'MacBook Pro, Safari', rpId: 'example.ts.net', created: new Date(now - 40 * day).toISOString(), used: new Date(now - 2 * day).toISOString() },
  ] };
  // The server checks Chrome only with two accounts or more (lib/chrome-check.mjs), and the page's empty set serves the switch off.
  if (empty) { Object.assign(accounts, { accounts: [], chrome: undefined, autoSwitch: false }); passkeys.passkeys = []; }
  const decisions = [];
  // The settings choice decides which sessions can message each other with no card, so only this stub is ever written, and `settingsCalls` is what the test reads back.
  const settings = { sendReach: 'family' };
  const settingsCalls = [];
  // The passkey calls the app made, each `{ route, body }`. A native passkey is never really made, so adding one answers with the list plus a new row and keeps nothing.
  const passkeyCalls = [];
  const json = (res, body, status = 200) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  const base64url = text => Buffer.from(text).toString('base64url');
  const hostOf = req => (req.headers.host ?? '').replace(/:\d+$/, '');
  const server = http.createServer((req, res) => {
    const { pathname } = new URL(req.url, 'http://fixtures');
    if (blank && pathname === '/__problem') return req.resume(), (problem = true, json(res, {}));
    if (blank && pathname === '/__project') return req.resume(), (project = true, json(res, {}));
    if (blank && pathname === '/api/sessions') return req.resume(), json(res, { station: 'stub', projects: project ? [{ id: 'empty', name: 'Empty' }] : group ? [{ id: 'site', name: 'Site' }] : [], pinned: [], routines: [], started: [], other: [], sections: [], groups: group ? [{ id: 'g1', name: 'Release', project: 'site', sessions: [] }] : [], ungrouped: [], features: { sendReach: true }, ...(problem ? { problem: 'Could not read the Desktop list' } : {}) });
    if (pathname === '/__sends') return json(res, stub.sends);
    if (pathname === '/__calls') return json(res, stub.calls);
    if (pathname === '/__terminal') return json(res, stub.requests);
    if (pathname === '/__decisions') return json(res, decisions);
    if (pathname === '/__passkeys') return json(res, passkeyCalls);
    if (pathname === '/__settings') return json(res, settingsCalls);
    if (pathname === '/api/settings') {
      if (req.method === 'GET') return req.resume(), json(res, settings);
      let body = '';
      req.on('data', chunk => { body += chunk; });
      req.on('end', () => {
        try { settingsCalls.push(JSON.parse(body)); settings.sendReach = settingsCalls.at(-1).sendReach; } catch { settingsCalls.push({ bad: body }); }
        json(res, settings);
      });
      return;
    }
    if (pathname === '/api/accounts' || pathname === '/api/accounts/plan') return req.resume(), json(res, accounts);
    // Without `banners` the chat stub answers, so its out-of-usage banner still shows.
    if (banners && pathname === '/api/banners') return req.resume(), json(res, bannersFixture());
    if (pathname === '/api/passkeys' && req.method === 'GET') return req.resume(), json(res, passkeys);
    if (req.method === 'POST' && ['/passkey-options', '/passkey-login', '/api/passkeys/options', '/api/passkeys', '/api/passkeys/remove'].includes(pathname)) {
      let body = '';
      req.on('data', chunk => { body += chunk; });
      req.on('end', () => {
        let sent;
        try { sent = JSON.parse(body); } catch { sent = { bad: body }; }
        passkeyCalls.push({ route: pathname.slice(1), body: sent });
        // The app refuses an rpId other than the address host, so every answer names the host it was asked at.
        if (pathname === '/passkey-options') {
          return json(res, passkeys.passkeys.length
            ? { options: { challenge: base64url('stub-challenge'), rpId: hostOf(req), timeout: 60_000, userVerification: 'required' }, why: '' }
            : { options: null, why: 'No passkeys are added yet.' });
        }
        if (pathname === '/passkey-login') return res.writeHead(200, { 'Content-Type': 'application/json', 'Set-Cookie': 'capcom=stub; HttpOnly; Path=/' }).end('{"ok":true}');
        if (pathname === '/api/passkeys/options') {
          return json(res, { challenge: base64url('stub-new-challenge'), rp: { id: hostOf(req), name: 'GhostShell' }, user: { id: base64url('stub-user-id'), name: 'owner', displayName: 'owner' },
            pubKeyCredParams: [{ type: 'public-key', alg: -7 }], excludeCredentials: [] });
        }
        // Removing answers with the list less that row and keeps nothing, so a later test still finds it.
        if (pathname === '/api/passkeys/remove') return json(res, { passkeys: passkeys.passkeys.filter(p => p.id !== sent.id) });
        json(res, { passkeys: [...passkeys.passkeys, { id: 'pk-new', device: 'iPhone, GhostShell', rpId: hostOf(req), created: new Date().toISOString(), used: null }] });
      });
      return;
    }
    // One chat has a context ring, MCP servers and a command list that never loads (see chat-fixtures.mjs). The routes buffer their body to read which chat asks.
    if (req.method === 'POST' && (pathname === '/api/commands' || /^\/api\/sessions\/[^/]+\/(context|plan|mcp|mcp-reload)$/.test(pathname))) {
      const parts = [];
      req.on('data', chunk => parts.push(chunk));
      req.on('end', () => {
        const mine = meterRoutes(pathname, Buffer.concat(parts));
        if (mine === STALL) return;
        if (mine !== undefined) return json(res, mine);
        const url = new URL(stub.address);
        const upstream = http.request({ host: '127.0.0.1', port: url.port, path: req.url, method: req.method, headers: req.headers }, answer => {
          res.writeHead(answer.statusCode, answer.headers);
          answer.pipe(res);
        });
        upstream.on('error', () => res.destroy());
        res.on('close', () => upstream.destroy());
        upstream.end(Buffer.concat(parts));
      });
      return;
    }
    const approve = /^\/api\/sessions\/([^/]+)\/approve$/.exec(pathname);
    if (approve && req.method === 'POST') {
      let body = '';
      req.on('data', chunk => { body += chunk; });
      req.on('end', () => {
        try { decisions.push({ id: approve[1], ...JSON.parse(body) }); } catch { decisions.push({ id: approve[1], bad: body }); }
        json(res, { ok: true });
      });
      return;
    }
    const url = new URL(stub.address);
    const upstream = http.request({ host: '127.0.0.1', port: url.port, path: req.url, method: req.method, headers: req.headers }, answer => {
      res.writeHead(answer.statusCode, answer.headers);
      answer.pipe(res);
    });
    upstream.on('error', () => res.destroy());
    res.on('close', () => upstream.destroy());
    req.pipe(upstream);
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve({
    address: `http://localhost:${server.address().port}`,
    decisions,
    passkeyCalls,
    stop: () => { server.closeAllConnections(); server.close(); },
  })));
}

// MARK: Test runs

// The other stubs a test can sign in to, by the name it asks for: files, chip, the chips* stubs for the Chips page, groups, the linked* stubs for linked computers, routines, drag (the Mac's drag shots' sidebar), and organise (a scratch server with seeded sessions).
async function startStubs() {
  const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(`http://localhost:${server.address().port}`)));
  const files = await startFilesStub();
  const chip = await startChipStub();
  // The Chips page's stubs. The tests that start, dismiss or empty a list have one each, so what they change never reaches the shots of the full list.
  const chips = {
    chipslist: await startChipStub({ list: true }), chipsact: await startChipStub({ list: true }),
    chipsempty: await startChipStub({ list: true, mode: 'empty' }), chipserror: await startChipStub({ list: true, mode: 'error' }),
  };
  const groups = await startGroupStub();
  const drag = await startSidebarStub({ variant: 'drag', anyIndex: true });
  const linked = { linked: await startLinkedStub(), linkednone: await startLinkedStub('none'), linkedfail: await startLinkedStub('fail') };
  const routines = routinesStub({ accept: true });
  const routinesEmpty = routinesStub({ accept: true, empty: true });
  const scratch = await startScratch();
  // The plus menu and the select bar are shot on scratch servers of their own, so what the other tests rename, move and archive never reaches those shots. They share the first one's password.
  const menus = await startScratch({ password: fs.readFileSync(scratch.passwordFile, 'utf8').trim() });
  const select = await startScratch({ password: fs.readFileSync(scratch.passwordFile, 'utf8').trim() });
  // A new parent stays for good once its Undo note has gone, so that test has a scratch server of its own too.
  const family = await startScratch({ password: fs.readFileSync(scratch.passwordFile, 'utf8').trim() });
  // Starting a pinned session adds one for good, so that test has a scratch server of its own, with a CLI that starts sessions.
  const pinned = await startScratch({ fake: true, password: fs.readFileSync(scratch.passwordFile, 'utf8').trim() });
  return {
    addresses: { files: files.address, chip: chip.address, groups: groups.address, drag: drag.address, routines: await listen(routines.server), routinesempty: await listen(routinesEmpty.server), organise: scratch.address, organisemenus: menus.address, organiseselect: select.address, organisefamily: family.address, organisepin: pinned.address, ...Object.fromEntries(Object.entries(linked).map(([name, stub]) => [name, stub.address])), ...Object.fromEntries(Object.entries(chips).map(([name, stub]) => [name, stub.address])) },
    password: fs.readFileSync(scratch.passwordFile, 'utf8').trim(),
    stop: async () => {
      files.stop();
      chip.stop();
      for (const stub of Object.values(chips)) stub.stop();
      groups.stop();
      drag.stop();
      for (const stub of Object.values(linked)) stub.stop();
      for (const { server } of [routines, routinesEmpty]) { server.closeAllConnections(); server.close(); }
      await Promise.all([scratch.stop(), menus.stop(), select.stop(), family.stop(), pinned.stop()]);
    },
  };
}

// The xcodebuild run in flight, and whether a signal has asked the run to stop. The loops in `shoot` check the flag between steps.
let testing = null;
let interrupted = false;

function runTests({ udid, device, appearance, out, address, only, stubs }) {
  // The stubs listen on 127.0.0.1 only, and on iOS 27 the Simulator's requests to localhost at times fail as unreachable.
  const ipv4 = a => a.replace('//localhost:', '//127.0.0.1:');
  const env = {
    ...process.env,
    TEST_RUNNER_GS_ADDRESS: ipv4(address), TEST_RUNNER_GS_PASSWORD_ORGANISE: stubs.password, TEST_RUNNER_GS_SHOTDIR: out, TEST_RUNNER_GS_DEVICE: device, TEST_RUNNER_GS_APPEARANCE: appearance,
    ...Object.fromEntries(Object.entries(stubs.addresses).map(([name, a]) => [`TEST_RUNNER_GS_ADDRESS_${name.toUpperCase()}`, ipv4(a)])),
  };
  const result = path.join(DERIVED, 'results', `${device}-${appearance}.xcresult`);
  fs.rmSync(result, { recursive: true, force: true });
  const args = ['-project', PROJECT, '-scheme', 'GhostShelliPhone', '-derivedDataPath', DERIVED, '-destination', `platform=iOS Simulator,id=${udid}`,
    '-resultBundlePath', result, '-parallel-testing-enabled', 'NO', 'test-without-building'];
  for (const name of only ? only.split(',') : []) args.push(`-only-testing:GhostShelliPhoneUITests/GhostShelliPhoneUITests/${name}`);
  return new Promise(resolve => {
    const child = spawn('xcodebuild', args, { env });
    testing = child;
    let output = '';
    let test = '';
    let partial = '';
    const sampled = new Set();
    child.stdout.on('data', chunk => {
      output += chunk;
      const lines = (partial + chunk).split('\n');
      partial = lines.pop();
      for (const line of lines) {
        test = line.match(/Test Case '-\[\S+ (\w+)\]' started/)?.[1] ?? test;
        if (line.includes('(retry 1)') && !sampled.has(test)) { sampled.add(test); sampleHang(udid, `${device}-${appearance}-hang-${test}`); }
      }
    });
    child.stderr.on('data', chunk => { output += chunk; });
    child.on('close', status => {
      fs.writeFileSync(path.join(DERIVED, `last-${device}-${appearance}.log`), output);
      const lines = output.split('\n');
      const failed = lines.filter(l => /error:|Test Case .* failed|XCTAssert/.test(l));
      const summary = lines.filter(l => /Executed \d+ tests?/.test(l)).pop() ?? '(no summary line)';
      resolve({ ok: status === 0 && !/Executed 0 tests/.test(summary), summary: summary.trim(), failed });
    });
  });
}

// A query the app never answers stalls every later one, so a sample taken then shows where the app is stuck.
// The files match the job's test log upload. See https://github.com/kulesy/ghostshell/issues/164.
function sampleHang(udid, name) {
  // The app is launched with arguments, so its path ends at a space as often as at the line's end.
  const pid = (spawnSync('pgrep', ['-f', `${udid}/.*/GhostShelliPhone\\.app/GhostShelliPhone( |$)`], { encoding: 'utf8' }).stdout ?? '').split('\n')[0];
  if (!pid) return;
  spawn('sample', [pid, '5', '-file', path.join(DERIVED, `last-${name}-sample.log`)], { stdio: 'ignore' }).on('error', () => {});
  const log = fs.openSync(path.join(DERIVED, `last-${name}-app.log`), 'w');
  spawn('xcrun', ['simctl', 'spawn', udid, 'log', 'show', '--last', '2m', '--style', 'compact', '--predicate', 'process == "GhostShelliPhone"'], { stdio: ['ignore', log, log] }).on('error', () => {});
  fs.closeSync(log);
}

// The Simulator keeps its own log, so a clip the app plays never reaches the Mac's log that test/speakers.mjs reads.
// See https://github.com/kulesy/ghostshell/issues/127.
function soundsSince(udid, since) {
  const r = simctl('spawn', udid, 'log', 'show', '--start', since, '--style', 'compact', '--predicate',
    'process == "GhostShelliPhone" AND eventMessage CONTAINS "client starting: <AudioQueueObject"');
  if (r.status !== 0) throw new Error(`Could not read the simulator's log: ${r.stderr}`);
  return r.stdout.split('\n').filter(line => line.includes('client starting'));
}

async function shoot() {
  const out = path.resolve(option('--out') || path.join(apple, 'screenshots', 'iphone'));
  const devices = option('--device') ? [option('--device')] : Object.keys(DEVICES);
  const appearances = option('--only') ? [option('--only')] : ['light', 'dark'];
  if (!devices.every(d => DEVICES[d]) || !appearances.every(a => a === 'light' || a === 'dark')) throw new Error('--device is se or 16pro, --only is light or dark.');
  fs.mkdirSync(out, { recursive: true });

  console.log('== build for testing');
  xcodebuild(['-configuration', 'Debug', '-destination', 'generic/platform=iOS Simulator', 'build-for-testing'], 'build for testing');

  const stub = await startChatStub();
  const fixtures = await startFixtures(stub);
  const emptyFixtures = await startFixtures(stub, { empty: true });
  const bannerFixtures = await startFixtures(stub, { banners: true });
  // Only this stub lists the long chats with rows of uneven height, so no other test or shot sees them.
  const tall = await startChatStub({ extra: ['group-tall', 'tall-end', 'mixed'], only: true });
  const tallFixtures = await startFixtures(tall);
  // A server that takes pictures alone, which changes the attach menu.
  const imagesOnly = await startChatStub({ composer: 'imagesonly' });
  const imagesOnlyFixtures = await startFixtures(imagesOnly);
  const booted = [];
  let ok = true;
  const release = await acquire(SIMULATOR_LOCK, { what: 'the Simulators', checkout: path.resolve(apple, '..') });
  // Installed once the lock is held, so the `finally` below still shuts down what this run booted and gives the lock back.
  for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => { interrupted = true; testing?.kill(); });
  try {
    for (const device of devices) {
      if (interrupted) break;
      const udid = findOrCreate(DEVICES[device]);
      const wasBooted = JSON.parse(simctl('list', 'devices', '-j').stdout).devices[RUNTIME].find(d => d.udid === udid)?.state === 'Booted';
      // Recorded before the boot, so a boot that fails or is interrupted midway is still shut down.
      if (!wasBooted) booted.push(udid);
      boot(udid);
      for (const appearance of appearances) {
        if (interrupted) break;
        console.log(`\n== ${DEVICES[device].name}, ${appearance}`);
        // Fresh stubs for each run, because a chip started or a file saved in one run would change what the next one sees.
        const stubs = await startStubs();
        stubs.addresses.accountsempty = emptyFixtures.address;
        stubs.addresses.banners = bannerFixtures.address;
        stubs.addresses.tall = tallFixtures.address;
        stubs.addresses.imagesonly = imagesOnlyFixtures.address;
        // Fresh for each run too, because the project and the problem line a test turns on stay on.
        const blankFixtures = await startFixtures(stub, { blank: true });
        stubs.addresses.listempty = blankFixtures.address;
        const groupFixtures = await startFixtures(stub, { blank: true, group: true });
        stubs.addresses.listgroup = groupFixtures.address;
        // Allow, Deny and Remote Control off all stick, so the tests that press them get a chat stub no other run has touched.
        const answered = await startChatStub({ extra: ['holds-cut'] });
        const answerFixtures = await startFixtures(answered);
        stubs.addresses.answers = answerFixtures.address;
        const restarting = await startChatStub({ held: true });
        const heldFixtures = await startFixtures(restarting);
        stubs.addresses.held = heldFixtures.address;
        const since = new Date().toLocaleString('sv-SE');
        const r = await runTests({ udid, device, appearance, out, address: fixtures.address, only: option('--test'), stubs }).finally(() => { stubs.stop(); blankFixtures.stop(); groupFixtures.stop(); answerFixtures.stop(); answered.stop(); heldFixtures.stop(); restarting.stop(); });
        console.log(r.ok ? `PASS: ${r.summary}` : `FAIL: ${r.summary}\n${r.failed.join('\n')}`);
        const sounds = soundsSince(udid, since);
        if (sounds.length) console.log(`FAIL: the app put a sound out\n${sounds.join('\n')}`);
        ok = ok && r.ok && !sounds.length;
      }
    }
    console.log(`\nWidget sends the stub recorded: ${stub.sends.length}. Approval decisions: ${fixtures.decisions.length}.`);
  } finally {
    for (const udid of booted) simctl('shutdown', udid);
    fixtures.stop();
    emptyFixtures.stop();
    bannerFixtures.stop();
    tallFixtures.stop();
    tall.stop();
    imagesOnlyFixtures.stop();
    imagesOnly.stop();
    stub.stop();
    release();
  }
  console.log(`Screenshots are in ${out}`);
  return ok;
}

if (command === 'build') {
  console.log(build({ release: argv.includes('--release') }));
} else if (command === 'shot') {
  const ok = await shoot();
  process.exit(interrupted ? 130 : ok ? 0 : 1);
} else {
  console.error('Usage: iphone.mjs build [--release] | shot [--out <folder>] [--device se|16pro] [--only light|dark] [--test <name>[,<name>...]]');
  process.exit(2);
}
