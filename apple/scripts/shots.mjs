#!/usr/bin/env node
// Drives the Debug app through accessibility, in the background (XCUITest is not available here), and saves every state in light and dark.
// The app draws its own window into a PNG because screen capture permission is off. See apple/README.md.
//
//   node apple/scripts/shots.mjs [--out <folder>] [--only light|dark] [--no-chat] [--chats-only] [--widgets-only] [--approvals-only] [--flow main|marks|chats|widgets|accounts|approvals|organise|routines|files|groups|terminal|composer|chips|search|journeys, comma separated] [--files-only] [--no-files] [--journey <id, comma separated>]
// The journeys flow plays apple/scripts/journeys.mjs in light at the default size and runs only when named. It saves a shot after each step and writes journeys-mac.json beside them.
import { spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import net from 'node:net';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from './build.mjs';
import { startChatStub } from './chat-fixtures.mjs';
import { listen } from '../../test/speakers.mjs';
import { makePng } from './png.mjs';
import { writeWhole } from './request-file.mjs';
import { startFilesStub } from './files-fixtures.mjs';
import { startChipStub } from './chip-fixtures.mjs';
import { startGroupStub } from './group-fixtures.mjs';
import { JOURNEYS, shotName, verbOf } from './journeys.mjs';
import { BANNER_STATES, bannerState } from './banner-fixtures.mjs';
import { HOLD_MS, mcpAnswer, sendMcp } from './mcp-fixtures.mjs';
import { CHROME_CLOSED, LIST_FAILED, RENAME_REFUSED, startAccountsStub } from './accounts-fixtures.mjs';
import { routinesStub } from './routines-fixtures.mjs';
import { settingsFixture } from './settings-fixtures.mjs';
import { marksData, startSidebarStub } from './sidebar-fixtures.mjs';
import { startLinkedStub } from './linked-fixtures.mjs';
import { copyTranscript, startScratch, TEST_CWD } from './test-server.mjs';
import { openEvents } from './sse.mjs';

const argv = process.argv.slice(2);
const option = name => (argv.includes(name) ? argv[argv.indexOf(name) + 1] ?? '' : undefined);
const here = path.dirname(fileURLToPath(import.meta.url));
const OUT = path.resolve(option('--out') || path.join(here, '..', 'screenshots'));
const FLOW = option('--flow')?.split(',');
const FLOWS = ['main', 'marks', 'chats', 'widgets', 'accounts', 'approvals', 'organise', 'routines', 'files', 'groups', 'terminal', 'composer', 'chips', 'search', 'rail', 'find', 'drag', 'sidebar', 'linked', 'journeys'];
if (argv.includes('--flow') && (!FLOW[0] || FLOW.some(flow => !FLOWS.includes(flow)))) {
  console.error(`${FLOW[0] ? `Unknown --flow ${FLOW.join(',')}.` : '--flow needs a value.'} The flows are: ${FLOWS.join(', ')}.`);
  process.exit(2);
}
const APPEARANCES = option('--only') ? [option('--only')] : ['light', 'dark'];
const DEFAULT_SIZE = [960, 640];
const MIN_SIZE = [640, 420];
// The model button reads the model's name, as the page's does, and the stub chats run on Sonnet 5.6.
const MODEL_BUTTON = 'Sonnet 5.6';
const WIDE_SIZE = [1280, 800];

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const alive = pid => { try { process.kill(pid, 0); return true; } catch (error) { return error.code === 'EPERM'; } };

// Runs share nothing but apple/build, so building the app and compiling the helper wait for each other there. Everything else is per run.
const BUILD_DIR = path.join(here, '..', 'build');
const BUILD_LOCK = path.join(BUILD_DIR, 'shots-build.lock');
// The one step that takes the focus (activates the app and sends real keys) holds this, so two runs never type into each other.
const KEYS_LOCK = path.join(BUILD_DIR, 'shots-keys.lock');
async function withLock(lock, work) {
  fs.mkdirSync(BUILD_DIR, { recursive: true });
  const pidFile = path.join(lock, 'pid');
  const owner = () => { try { return Number(fs.readFileSync(pidFile, 'utf8').trim()); } catch { return NaN; } };
  const giveUp = Date.now() + 15 * 60_000;
  for (;;) {
    try {
      fs.mkdirSync(lock);
      fs.writeFileSync(pidFile, String(process.pid));
      break;
    } catch (error) {
      if (error.code !== 'EEXIST') throw error;
    }
    const first = owner();
    // NaN means the owner has made the folder and not yet written its pid, which is only stale once the folder is old.
    const young = Date.now() - (fs.statSync(lock, { throwIfNoEntry: false })?.mtimeMs ?? 0) < 5000;
    const dead = Number.isFinite(first) ? !alive(first) : !young;
    // Read the owner again just before clearing, so a lock another run has only now retaken is left alone.
    if (dead && Object.is(owner(), first)) {
      const stale = `${lock}.stale-${process.pid}`;
      try { fs.renameSync(lock, stale); fs.rmSync(stale, { recursive: true, force: true }); continue; } catch { /* another run got there first */ }
    }
    if (Date.now() > giveUp) throw new Error(`Gave up waiting for the lock ${lock}, held by pid ${first}.`);
    await sleep(500);
  }
  const release = () => { try { if (owner() === process.pid) fs.rmSync(lock, { recursive: true, force: true }); } catch { /* left for the stale check */ } };
  process.once('exit', release);
  try { return await work(); } finally { release(); process.removeListener('exit', release); }
}

// The accessibility helper: pid-exact, and its only input is the `keys`, `click` and `hover` commands behind App.keys(), App.click() and App.hover(). Compiled to a temp name and renamed, so no run sees half a binary.
const AX_SOURCE = path.join(here, 'ax.swift');
const AX = path.join(BUILD_DIR, 'ax');
function compileHelper() {
  if (fs.existsSync(AX) && fs.statSync(AX).mtimeMs >= fs.statSync(AX_SOURCE).mtimeMs) return;
  const temp = `${AX}.${process.pid}`;
  const r = spawnSync('swiftc', ['-O', AX_SOURCE, '-o', temp], { encoding: 'utf8', timeout: 120_000 });
  if (r.status !== 0) throw new Error(`The accessibility helper did not compile:\n${r.stderr}`);
  fs.renameSync(temp, AX);
}

const failures = [];
const check = (ok, what) => {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}`);
  if (!ok) failures.push(what);
  return ok;
};
async function until(what, test, seconds = 15) {
  const end = Date.now() + seconds * 1000;
  while (Date.now() < end) {
    if (await test()) return true;
    await sleep(300);
  }
  return false;
}

// Everything started here is stopped in `finally`, and on a signal.
const pids = new Set();
// Every app this run started, kept after it quits, so the sound check at the end can name them.
const launched = new Set();
const speakers = listen();
const servers = new Set();
const suites = new Set();
const services = new Set();
const cameToFront = [];
let frontChecks = 0;
const freePort = () => new Promise(resolve => {
  const probe = net.createServer().listen(0, '127.0.0.1', () => {
    const { port } = probe.address();
    probe.close(() => resolve(port));
  });
});
const readPassword = server => fs.readFileSync(server.passwordFile, 'utf8').trim();

// The app runs in the background the whole time and is driven through accessibility only (apple/scripts/ax.swift), so nothing here sends a key or a click.
// Each node from tree() is { path, role, subrole, desc, title, value, help, id, disclosing, orientation, focused, selected, pos, size, kid(...indexes) }.
// Its path is child indexes from the window, in the same depth-first order as AppleScript's `entire contents`.
class App {
  constructor(bundle, { address, appearance, tag, notify = false }) {
    this.notify = notify;
    this.appearance = appearance;
    this.tag = tag;
    this.count = 0;
    this.service = `gs-test-${crypto.randomBytes(6).toString('hex')}`;
    this.suite = `com.kulesy.ghostshell.test.${this.service}`;
    this.bundle = bundle;
    this.address = address;
    this.pid = undefined;
    this.shotDir = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-shot-'));
    this.alertLog = path.join(this.shotDir, 'alerts.log');
    services.add(this.service);
    suites.add(this.suite);
  }

  // `open -g -n` starts a new instance without activating it. NSAppSleepDisabled stops App Nap from slowing the shot timer and the polling.
  // Another process is also named GhostShell (the installed app, and a Chrome app), so the launched app is found by its unique Keychain service.
  async launch() {
    fs.mkdirSync(this.shotDir, { recursive: true });
    spawnSync(AX, ['park'], { timeout: 10_000 });
    // A runner with no trackpad reserves room for scroll bars, and the page's headless browser hides its own.
    const opened = spawnSync('open', ['-g', '-n', this.bundle, '--args', '-NSAppSleepDisabled', 'YES', '-AppleShowScrollBars', 'WhenScrolling', '-GSKeychainService', this.service, '-GSAddress', this.address,
      '-GSDefaultsSuite', this.suite, '-GSAppearance', this.appearance, '-GSShotDir', this.shotDir,
      ...(this.notify ? ['-GSNotify', 'on', '-GSAlertLog', this.alertLog] : [])], { encoding: 'utf8', timeout: 30_000 });
    if (opened.status !== 0) throw new Error(`open failed: ${opened.stderr}`);
    const found = await until('process', () => {
      this.pid = Number(spawnSync('pgrep', ['-f', `MacOS/GhostShell .*${this.service}`], { encoding: 'utf8' }).stdout.split('\n')[0]) || undefined;
      return this.pid;
    }, 20);
    if (!found) throw new Error('The app did not start.');
    pids.add(this.pid);
    launched.add(this.pid);
    this.cameToFront = false;
    this.watchdog = setInterval(() => this.watch(), 500);
    const shown = await until('window', () => this.tree().length > 0, 20);
    if (!shown) throw new Error('The app window did not appear.');
    await sleep(600);
  }

  // Records a failed check if the app is the frontmost app when sampled, every 500 ms while the run is awaiting something.
  watch() {
    const front = Number(spawnSync(AX, ['front'], { encoding: 'utf8', timeout: 10_000 }).stdout.trim());
    frontChecks += 1;
    if (front === this.pid && !this.cameToFront && !this.keying) {
      this.cameToFront = true;
      cameToFront.push(`${this.tag} ${this.appearance}`);
      const was = this.inFront ? spawnSync('ps', ['-p', String(this.inFront), '-o', 'comm='], { encoding: 'utf8' }).stdout.trim() || `pid ${this.inFront}` : 'nothing seen';
      check(false, `the app came to the front (pid ${this.pid}, after: ${this.last}, in front before: ${was})`);
    }
    if (front && front !== this.pid) this.inFront = front;
  }

  // Runs one helper command on this app's pid. Returns the parsed JSON, or { ok: false, error } when the helper failed.
  run(command, ...rest) {
    // Typed text can be a password, and this.last is printed in a failure.
    this.last = command === 'type' ? 'type' : [command, ...rest].join(' ').slice(0, 60);
    const r = spawnSync(AX, [command, String(this.pid), ...rest], { encoding: 'utf8', timeout: 30_000, maxBuffer: 1 << 28 });
    if (r.status !== 0) return { ok: false, error: (r.stderr || String(r.error || r.signal)).trim() };
    return JSON.parse(r.stdout);
  }

  // Every node under the main window. The window title follows the chosen session, and the system's saved-password popup is a second window, so the main window is found by its kind.
  tree() {
    const nodes = this.run('tree');
    if (!Array.isArray(nodes)) return [];
    const index = new Map(nodes.map(node => [node.path.join(','), node]));
    for (const node of nodes) node.kid = (...at) => index.get([...node.path, ...at].join(','));
    return nodes;
  }
  find(test) { return this.tree().find(test); }
  findAll(test) { return this.tree().filter(test); }
  // Actions and attribute writes go to the app by pid. `node` is a tree node, or 'focused' for the focused element. A node that was not found answers false, so one miss does not end the flows after it.
  act(node, action = 'AXPress') { return !!node && this.run('act', node === 'focused' ? 'focused' : JSON.stringify(node.path), action).ok === true; }
  get(node, attribute) { return node ? this.run('get', JSON.stringify(node.path), attribute) : null; }
  set(node, attribute, value) { return !!node && this.run('set', node === 'focused' ? 'focused' : JSON.stringify(node.path), attribute, JSON.stringify(value)).ok === true; }

  // The app is never brought to the front, except inside keys().
  front() {}
  send() { throw new Error('Global keystrokes are gone. Use menu, act, set, enter or escape.'); }
  events() { throw new Error('System Events is gone. Use tree, find, findAll, act or set.'); }

  // Appends to the focused field. A secure field reads back empty, so the text becomes its value.
  type(text) { return this.run('type', text).ok === true; }
  enter() { return this.act('focused', 'AXConfirm'); }
  submit() { return this.enter(); }
  // A popover closes on AXCancel, which is what its own Escape does.
  escape() { return this.act(this.find(node => node.role === 'AXPopover') ?? 'focused', 'AXCancel'); }
  resize([w, h]) { return this.run('set', '[]', 'AXSize', JSON.stringify([w, h])).ok === true; }

  // The text of every static text in the window, one per line.
  texts() { return this.findAll(node => node.role === 'AXStaticText' && node.value != null).map(node => `${node.value}\n`).join(''); }
  // With a value, the button must also report it, as the bell does with On and Off.
  // A button's name is its description, or only its hover text for an icon-only button in the inspector.
  label(node) { return node.desc || node.help || ''; }
  hasButton(name, value) { return !!this.find(node => node.role === 'AXButton' && this.label(node) === name && (value === undefined || node.value === value)); }
  hasText(text) { return this.texts().split('\n').some(line => line.includes(text)); }
  // A title marked as a heading is an AXHeading, which texts() leaves out.
  hasHeading(text) { return !!this.find(node => node.role === 'AXHeading' && [node.value, node.title, node.desc].some(name => typeof name === 'string' && name.includes(text))); }
  // What the app would have shown, one line per alert: "post <id> <kind> <title>", "withdraw <id>" or "badge <count|none>".
  alerts() {
    try { return fs.readFileSync(this.alertLog, 'utf8').split('\n').filter(Boolean); } catch { return []; }
  }
  // The Settings window opens in front of the main one, so tree() reads it while it is open.
  settingsOpen() { return this.find(node => node.path.length === 0)?.title === 'GhostShell Settings'; }
  openSettings() { return this.menu('GhostShell', 'Settings…'); }
  // Only the Settings window is closed, because closing the main window quits the app.
  closeSettings() {
    const close = this.settingsOpen() && this.find(node => node.path.length === 1 && node.subrole === 'AXCloseButton');
    return !!close && this.act(close);
  }
  // Session rows only. With sections, the nth AXRow is often a heading, so count only session rows.
  // A heading is a group that holds its count, "8 sessions": the value of its name button, or a second text where the section has no chat.
  isHeading(node) { return node?.role === 'AXGroup' && [node.kid(0), node.kid(1)].some(kid => /^\d+ sessions?$/.test(kid?.value ?? '')); }
  // What the sidebar list holds, for the log when a check on it fails.
  printSidebar() {
    const nodes = this.tree(), under = nodes.find(node => node.role === 'AXOutline')?.path;
    if (!under) return console.log('     no sidebar list');
    for (const node of nodes) if (node.path.length > under.length && node.path.slice(0, under.length).join() === under.join()) console.log(`     ${'  '.repeat(node.path.length - under.length)}${node.role} ${JSON.stringify([node.desc, node.title, node.value, node.help])}`);
  }
  sessionRowNodes() {
    return this.findAll(node => {
      if (node.role !== 'AXRow') return false;
      const inner = node.kid(0, 0);
      return !!inner && !this.isHeading(inner);
    });
  }
  rows() { return this.sessionRowNodes().length; }
  // Chooses the nth session row (from 0), skipping the section headings. Only exposed rows count, so a long list needs chooseRowNamed.
  chooseRow(index = 0) {
    const row = this.sessionRowNodes()[index];
    return !!row && this.set(row, 'AXSelected', true);
  }
  chooseFirstRow() { return this.chooseRow(0); }
  // Chooses the session row named `title`. A long list is exposed lazily, so only the rows near the viewport are in the tree and an index can land outside them.
  // The sidebar is scrolled from the top in steps until the row is exposed, and the choice answers false when the end has no such row.
  // The set goes by the row's path, which points at another row if the list moved after the read, so a choice counts only once the named row is the selected one.
  async chooseRowNamed(title) {
    const named = () => this.sessionRowNodes().find(row => row.kid(0, 0)?.desc === title);
    const chosen = () => this.sessionRowNodes().some(row => row.selected === true && row.kid(0, 0)?.desc === title);
    for (let at = -1; at <= 5; at++) {
      if (at >= 0) { this.scrollSidebar(at / 5); await sleep(300); }
      for (let tries = 0; tries < 3; tries++) {
        const row = named();
        if (!row) break;
        if (this.set(row, 'AXSelected', true) && await until(`${title} chosen`, chosen, 3)) return true;
        console.log(`     "${title}" was not the selected row after it was chosen, so it is chosen again`);
      }
    }
    return false;
  }
  // The chat is the last vertical scroll bar in the window, after the sidebar's. 0 is the top and 1 the end.
  chatBar() { return this.findAll(node => node.role === 'AXScrollBar' && node.orientation === 'AXVerticalOrientation').at(-1); }
  scrollChat(to) {
    const bar = this.chatBar();
    return !!bar && this.set(bar, 'AXValue', to);
  }
  // The terminal panel's scroll area, which holds its own vertical bar.
  terminalBar() {
    const nodes = this.tree();
    const panel = nodes.find(node => node.desc === 'Terminal output');
    return panel && nodes.find(node => node.role === 'AXScrollBar' && node.orientation === 'AXVerticalOrientation' && node.path.join().startsWith(`${panel.path.join()},`));
  }
  // The thread's bar when the terminal panel is open: the last vertical bar that is not the panel's.
  scrollThread(to) {
    const mine = this.terminalBar()?.path.join();
    const bar = this.findAll(node => node.role === 'AXScrollBar' && node.orientation === 'AXVerticalOrientation' && node.path.join() !== mine).at(-1);
    return !!bar && this.set(bar, 'AXValue', to);
  }
  // Presses the first button whose description or title is `name`, or starts with it. An alert's buttons are in the window's contents too.
  press(name, { prefix = false, last = false } = {}) {
    const matches = text => (prefix ? text?.startsWith(name) : text === name);
    const tree = this.tree();
    const sheet = tree.find(node => node.role === 'AXSheet')?.path.join();
    const buttons = tree.filter(node => node.role === 'AXButton' && (matches(this.label(node)) || matches(node.title)));
    // The Mac's window dialog is drawn last, over a banner button of the same name.
    if (last) buttons.reverse();
    // An open alert is in front of the window, so its buttons win over a same-named button behind it. Otherwise a same-named button that is off, such as the composer's Send, loses to one that is on.
    const button = buttons.find(node => sheet && node.path.join().startsWith(`${sheet},`)) ?? buttons.find(node => node.enabled !== false) ?? buttons[0];
    if (!button) return false;
    if (this.act(button)) return true;
    // An alert closes as its button is pressed, and an accessory app answers that press with an error, so a sheet that is gone counts.
    if (!sheet || !button.path.join().startsWith(`${sheet},`)) return false;
    for (let tries = 0; tries < 10; tries += 1) {
      if (!this.tree().some(node => node.role === 'AXSheet')) return true;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
    }
    return false;
  }
  // Sets every vertical scroll bar under the prompt stack. 0 is the top and 1 the end.
  scrollPrompts(to) {
    const nodes = this.tree();
    const stack = nodes.find(node => node.desc === 'Waiting for your answer');
    if (!stack) return false;
    const bars = nodes.filter(node => node.role === 'AXScrollBar' && node.orientation === 'AXVerticalOrientation' && node.path.join().startsWith(`${stack.path.join()},`));
    return bars.length > 0 && bars.every(bar => this.set(bar, 'AXValue', to));
  }
  // A card's buttons expose no name to accessibility, but each one's hover text names its card or question.
  // So this presses the nth button (from 0) whose hover text is `help`.
  pressHelped(help, n = 0) {
    const button = this.findAll(node => node.role === 'AXButton' && node.help === help)[n];
    return !!button && this.act(button);
  }
  // The sidebar top to bottom, a line each: "H" for a heading, "R <hover text> <Expanded|Collapsed|>" for a session row. Row titles
  // are not readable through accessibility, so a row is told apart by its hover text, which the stub varies by folder.
  outline() {
    const nodes = this.tree();
    const list = nodes.find(node => node.role === 'AXOutline');
    if (!list) return [];
    // A row's content sits under its cell, so a session row or a heading is the group three levels below the outline.
    return nodes.filter(node => ['AXGroup', 'AXUnknown', 'AXButton'].includes(node.role) && node.path.length === list.path.length + 3 && node.path.slice(0, list.path.length).join() === list.path.join())
      .map(node => this.isHeading(node) ? ['H'] : ['R', node.help ?? '', typeof node.value === 'string' ? node.value : '']);
  }
  headings() { return this.outline().filter(([kind]) => kind === 'H').length; }
  // The heading that holds a button with this hover text. AXPress on the heading folds the section.
  headingButton(help) {
    return this.find(node => this.isHeading(node) && this.tree().some(kid => kid.role === 'AXButton' && kid.help === help && kid.path.length > node.path.length && kid.path.slice(0, node.path.length).join() === node.path.join()));
  }
  pressHeadingButton(help) {
    const heading = this.headingButton(help);
    const button = heading && this.find(kid => kid.role === 'AXButton' && kid.help === help && kid.path.slice(0, heading.path.length).join() === heading.path.join());
    return !!button && this.act(button);
  }
  sessionRows() { return this.outline().filter(([kind]) => kind === 'R'); }
  // Opens or folds the nth section heading (from 0) with its fold button, which says Expanded or Collapsed.
  setSection(n, open) {
    const heading = this.findAll(node => this.isHeading(node))[n];
    const fold = heading && this.find(node => node.role === 'AXButton' && node.help?.match(/^(Fold|Unfold|Sessions in) /) && node.path.slice(0, heading.path.length).join() === heading.path.join());
    return !!fold && ((fold.value === 'Expanded') === open || this.act(fold));
  }
  // The sidebar header's Projects button, or the sheet's own head button while the sheet is open. Its value says Expanded or Collapsed, then whether a chat in another view needs you.
  projectsToggle() { return this.find(node => node.role === 'AXButton' && this.label(node) === 'Projects'); }
  // The sidebar footer's account button. Some launches give a drawn menu label the image's name, so both names count.
  accountPopup() { return this.find(node => node.role === 'AXMenuButton' && ['Account', 'account'].some(name => [node.title, node.desc].includes(name))); }
  // A Mac button or menu that can't draw its label keeps an empty, zero-width node in the tree, so its size is what shows it.
  popupShown(node) { return node?.size?.[0] >= 16 && node.size[1] >= 16; }
  railOpen() { return this.projectsToggle()?.value?.startsWith('Expanded') === true; }
  // The dot on the Projects button, which shows only while the rail is shut.
  projectsDot() { return String(this.projectsToggle()?.value ?? '').includes('needs you'); }
  // A rail row is a button named for its project, or Home.
  railRow(name) { return this.find(node => node.role === 'AXButton' && this.label(node) === name); }
  // Opens the rail from the menu bar when it is shut, then waits for it to be drawn.
  openRail() { return (this.railOpen() || this.menu('View', 'Projects')) && !!this.waitFor(node => node.role === 'AXButton' && this.label(node) === 'Home'); }
  // Shuts the rail from the menu bar when it is open, then waits for the Projects button to say so.
  async closeRail() {
    if (this.railOpen() && !this.menu('View', 'Projects')) return false;
    return until('rail shut', () => !this.railOpen(), 6);
  }
  // Picks a project (or Home) in the rail, opening it first. A docked rail stays open afterwards and a sheet closes.
  pickView(name) { return this.openRail() && !!this.railRow(name) && this.press(name); }
  // Presses an item of a project's actions menu, opened from the dots on its row.
  projectMenu(name, item) {
    if (!this.openMenuButton(`Actions for ${name}`)) return false;
    const found = this.waitFor(node => node.role === 'AXMenuItem' && node.title?.startsWith(item));
    return !!found && this.act(found);
  }
  // The same rail state at the window's default size, where it is docked, and its smallest, where it is a sheet. The rail is shut again afterwards, which ends an open name field.
  async railShots(state, setup = () => true, teardown = async () => {}) {
    for (const [size, label] of [[DEFAULT_SIZE, 'default'], [MIN_SIZE, 'min']]) {
      this.resize(size);
      await sleep(700);
      if (!check(this.openRail() && await until('set up', () => setup(), 6), `the rail is set up for ${state} at ${label}`)) return false;
      await sleep(400);
      await this.shot(`${this.tag}-${state}-${this.appearance}-${label}`);
      await teardown();
      await this.closeRail();
    }
    this.resize(DEFAULT_SIZE);
    await sleep(400);
    return true;
  }
  // The popover a Mac Move to or Nest under opens in place of a submenu. Its field is named for the list, and each choice is a button named for its place or session, with the project as its value once something is typed.
  isFindField(node) { return node.role === 'AXTextField' && ['Search places', 'Search sessions'].includes(node.desc || node.title); }
  findField() { return this.find(node => this.isFindField(node)); }
  findChoice(name, project) {
    const under = this.find(node => node.role === 'AXPopover')?.path.join();
    return this.find(node => node.role === 'AXButton' && node.desc === name && (project === undefined || node.value === project) && (!under || node.path.join().startsWith(`${under},`)));
  }
  // The place in the list (from 0) of the session row named `title`, or -1. The name is the row's own label, or sits on a node inside it.
  rowTitled(title) {
    const nodes = this.tree();
    return this.sessionRowNodes().findIndex(row => nodes.some(node => `${node.path.join()},`.startsWith(`${row.path.join()},`) && [node.desc, node.title, node.value].includes(title)));
  }
  // Opens the menu of the session row named `title`, by a right click or, when that shows no menu, from the dots the row shows once it is chosen. Returns its items.
  titledMenu(title) {
    const n = this.rowTitled(title);
    if (n < 0) return [];
    let items = this.openMenu('row', n);
    if (items.length) return items;
    console.log(`     no menu from a right click on "${title}", so its dots are pressed`);
    if (!this.chooseRow(n) || !this.openMenuButton(`Actions for ${title}`)) return [];
    this.waitFor(node => node.role === 'AXMenuItem' && node.title);
    return this.findAll(node => node.role === 'AXMenuItem' && node.title).map(node => node.title);
  }
  // Presses `item` in the menu of the session row named `title`, then waits for the list's field. The menu is tried again when the list does not come.
  openFind(item, title) {
    return until(`${item} list`, () => {
      const open = this.findField();
      if (open && (open.desc || open.title) === (item === 'Move to' ? 'Search places' : 'Search sessions')) return true;
      if (open) { this.escape(); return false; }
      if (!this.titledMenu(title).length) return false;
      const found = this.find(node => node.role === 'AXMenuItem' && node.title?.startsWith(item));
      if (found && this.act(found) && this.waitFor(node => this.isFindField(node), 6)) return true;
      this.closeMenu();
      return false;
    }, 25);
  }
  // Scrolls the session list. 0 is the top and 1 the end. A list that fits has no scroll bar, and that is fine.
  scrollSidebar(to) {
    const row = this.sessionRowNodes()[0]?.path.join();
    const bar = row && this.find(node => node.role === 'AXScrollBar' && node.orientation === 'AXVerticalOrientation' && row.startsWith(`${node.path.slice(0, -1).join()},`));
    return !!bar && this.set(bar, 'AXValue', to);
  }
  // The same open list at the default and the smallest size, with `query` typed when it is given and `see` on screen. A popover can close when the window is resized, so each size opens its own.
  async findShots(state, item, title, { query, see } = {}) {
    for (const [size, label] of [[DEFAULT_SIZE, 'default'], [MIN_SIZE, 'min']]) {
      this.resize(size);
      await sleep(700);
      // The row sits below the smallest window's edge, and a popover can't open from a row that is out of sight.
      if (label === 'min') { this.scrollSidebar(1); await sleep(400); }
      if (!check(await this.openFind(item, title), `${item} opens its list for ${state} at ${label}`)) { this.resize(DEFAULT_SIZE); await sleep(400); return false; }
      if (query !== undefined && !check(this.set(this.findField(), 'AXValue', query), `the list takes "${query}" at ${label}`)) return false;
      if (see && !check(await until('see', () => this.hasText(see), 6), `the list says "${see}" at ${label}`)) return false;
      await sleep(500);
      await this.shot(`${this.tag}-${state}-${this.appearance}-${label}`);
      this.escape();
      check(await until('closed', () => !this.findField(), 6), `Escape closes the list at ${label}`);
    }
    this.resize(DEFAULT_SIZE);
    await sleep(400);
    return true;
  }
  // The search dialog is drawn over the whole window. Its field is the text field labelled Search, and each hit carries the identifier search-hit, with the value "selected" on the chosen one.
  searchField() { return this.find(node => node.role === 'AXTextField' && [node.desc, node.title, node.help].includes('Search')); }
  hits() { return this.findAll(node => node.id === 'search-hit'); }
  // The hit's text is read from the texts under it, so a title and a time are found whatever the nesting.
  hitText(hit) {
    const under = hit.path.join();
    return [hit.desc, hit.title, ...this.findAll(node => node.role === 'AXStaticText' && node.path.length > hit.path.length && node.path.slice(0, hit.path.length).join() === under).map(node => node.value)].filter(Boolean).join(' | ');
  }
  selectedHit() { return this.hits().findIndex(hit => hit.value === 'selected'); }
  // What the dialog lists, for the log when a check on it fails.
  printHits() { for (const hit of this.hits()) console.log(`     ${hit.role} ${JSON.stringify([this.hitText(hit), hit.value, hit.selected, hit.focused])}`); }
  hasHit(text) { return this.hits().some(hit => this.hitText(hit).includes(text)); }
  // Opens the dialog from the sidebar's Search button, unless it is open already.
  openSearch() {
    if (!this.searchField() && !this.press('Search')) return false;
    return !!this.waitFor(() => this.searchField());
  }
  // Sets the query in the dialog's field, which opens the dialog first.
  search(text) {
    if (!this.openSearch()) return false;
    const box = this.searchField();
    return this.set(box, 'AXFocused', true) && this.set(box, 'AXValue', text);
  }
  // A chip is a tab in the dialog, named for what it searches.
  // The dialog is drawn last, so its button wins over a same-named one in the sidebar.
  chip(name) { return this.press(name, { last: true }); }
  // The line is whole, because the toast after an unarchive also says Unarchived.
  hasLine(text) { return this.texts().split('\n').includes(text); }
  // Puts the caret back in the dialog's field after a chip press, so the next real key goes to it.
  focusField() { const box = this.searchField(); return !!box && this.set(box, 'AXFocused', true); }
  // The account button in the sidebar footer opens a menu with Accounts, Passkeys, Settings, the notification switch and Sign out.
  notifications() {
    const button = this.find(node => node.role === 'AXMenuButton' && [node.title, node.desc].some(name => ['Account', 'account'].includes(name)));
    if (!button || !this.act(button)) return '';
    const item = this.waitFor(node => node.role === 'AXMenuItem' && node.title?.startsWith('Notifications'));
    this.closeMenu();
    // The item's hover text names what a press does.
    return item?.help === 'Turn notifications off' ? 'On' : item?.help === 'Turn notifications on' ? 'Off' : '';
  }
  toggleNotifications() { return this.pick(['Account', 'account'], 'Notifications'); }
  // The account menu's item names in order. The shots are a self-render of the window, which does not draw a native menu, so the order is read from the tree.
  accountMenuItems() {
    const button = this.openMenuButton(['Account', 'account']);
    if (!button) return [];
    const menu = this.waitFor(node => node.role === 'AXMenu' && node.path.length === button.path.length + 1 && node.path.slice(0, -1).join() === button.path.join());
    const items = menu ? this.menuItemsOf(menu).map(item => item.title) : [];
    this.closeMenu();
    return items;
  }
  // SwiftUI gives its bordered buttons no name, so a button is pressed by its place in the window.
  pressNth(n) {
    const button = this.findAll(node => node.role === 'AXButton')[n - 1];
    return !!button && this.act(button);
  }
  // Polls the tree for up to 2 seconds for a node.
  waitFor(test, tries = 10) {
    for (let attempt = 0; attempt < tries; attempt += 1) {
      const node = this.find(test);
      if (node) return node;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
    }
    return undefined;
  }
  // The items directly under a menu, with dividers left out.
  menuItemsOf(menu) {
    const under = menu.path.join();
    return this.findAll(node => node.role === 'AXMenuItem' && node.title && node.path.length === menu.path.length + 1 && node.path.slice(0, -1).join() === under);
  }
  // Cancels an open menu and waits until it has left the tree, so the next one is not mistaken for it.
  closeMenu() {
    const menu = this.find(node => node.role === 'AXMenu');
    if (!menu) return false;
    this.act(menu, 'AXCancel');
    for (let attempt = 0; attempt < 10 && this.find(node => node.role === 'AXMenu'); attempt += 1) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
    return true;
  }
  // The nth session row, counted from 0, or the section heading whose title starts with a name.
  rowNode(kind, nth) {
    if (kind !== 'heading') return this.sessionRowNodes()[nth];
    return this.findAll(node => node.role === 'AXRow' && this.isHeading(node.kid(0, 0)) && node.kid(0, 0).desc?.startsWith(nth))[0];
  }
  // Opens the right-click menu of the nth row or heading, then lists its items (no path) or presses down the path, opening each submenu on the way.
  // The app answers AXShowMenu late and with an error while the menu is open, so the answer is ignored and the tree is watched for the menu instead.
  rowMenu(kind, nth, ...path) {
    for (let attempt = 0; attempt < 3; attempt += 1) {
      const done = this.openMenu(kind, nth, ...path);
      if (done && (done === true || done.length)) return done;
      this.closeMenu();
    }
    return path.length ? false : [];
  }
  openMenu(kind, nth, ...path) {
    const row = this.rowNode(kind, nth);
    if (!row) return path.length ? false : [];
    const inRow = node => node.role === 'AXMenu' && node.path.length > row.path.length && node.path.slice(0, row.path.length).join() === row.path.join();
    let menu;
    for (const target of kind === 'heading' ? [row.kid(0, 0), row.kid(0, 0, 0)] : [row.kid(0, 0), row.kid(0, 0)]) {
      if (!target) continue;
      this.run('act', JSON.stringify(target.path), 'AXShowMenu');
      menu = this.waitFor(inRow, 15);
      if (menu) break;
    }
    if (!menu) return path.length ? false : [];
    if (!path.length) return this.menuItemsOf(menu).map(item => item.title);
    for (const [i, name] of path.entries()) {
      const item = this.menuItemsOf(menu).find(entry => entry.title === name || entry.title.startsWith(name));
      if (!item || !this.act(item)) return false;
      if (i < path.length - 1) {
        menu = this.waitFor(node => node.role === 'AXMenu' && node.path.length === item.path.length + 1 && node.path.slice(0, -1).join() === item.path.join());
        if (!menu) return false;
      }
    }
    return true;
  }
  // The names of a row's or heading's menu items. The menu is closed again.
  menuItems(kind, nth) {
    const items = this.rowMenu(kind, nth);
    this.closeMenu();
    return items;
  }
  // Selects several session rows at once through each row's Select item, because accessibility can only select one row.
  async selectRows(...indexes) {
    for (const index of indexes) if (!await until('select row', () => this.rowMenu('row', index, 'Select'), 10)) return false;
    return true;
  }
  selectedCount() { return this.sessionRowNodes().filter(node => node.selected === true).length; }
  // The sheet on show, and the text field in it.
  sheet() { return this.find(node => node.role === 'AXSheet'); }
  fillSheet(text) {
    const sheet = this.sheet();
    const under = sheet?.path.join();
    const field = this.find(node => node.role === 'AXTextField' && under && node.path.join().startsWith(`${under},`));
    return !!field && this.set(field, 'AXFocused', true) && this.set(field, 'AXValue', text);
  }
  // A button's centre in screen points, by its description or title, or undefined.
  centerOf(name) {
    const node = this.find(n => n.role === 'AXButton' && (n.desc === name || n.title === name) && n.pos && n.size);
    return node && [Math.round(node.pos[0] + node.size[0] / 2), Math.round(node.pos[1] + node.size[1] / 2)];
  }
  // A widget counts only a real owner click, which AXPress is not. The Debug app sends a mouse down and up at this point to its own window (ClickWatcher),
  // so the pointer, the front app and the keyboard are untouched.
  async clickAt([x, y]) {
    this.clicks = (this.clicks ?? 0) + 1;
    this.last = `click ${this.clicks}`;
    writeWhole(path.join(this.shotDir, 'click.txt'), `${this.clicks} ${x} ${y}`);
    const done = await until('click', () => {
      try { return fs.readFileSync(path.join(this.shotDir, 'clicked.txt'), 'utf8').trim() === `${this.clicks} ok`; } catch { return false; }
    }, 10);
    return check(done, `the app took click ${this.clicks}`);
  }
  // The chat comes through twice, the first copy with frames from before it scrolled. The last node that matches is the live one, and an
  // action works on either, so nothing here needs a position.
  // A link's own AXPress hands its URL to the system, which has no app for it, so the line of text that holds the link carries an action
  // named "Open <link text>" that goes through the app's link handler.
  clickLink(text) {
    const nodes = this.tree();
    // macOS 27.2 names a link by its description and puts it one level deeper, inside a copy of its line, so both names and both lines are tried.
    const link = nodes.filter(node => node.role === 'AXLink' && (node.title === text || node.desc === text)).at(-1);
    const lines = link ? [1, 2].map(up => nodes.find(node => node.path.join() === link.path.slice(0, -up).join())).filter(Boolean) : [];
    return lines.some(line => this.act(line, `Open ${text}`));
  }
  // A picture tile's name is "View image 1 of 5, from browser" (the tool's own name), or "View 2 more images" for the last. The nth (from 0) is pressed, in the order they sit.
  clickTile(n) {
    const tiles = new Map();
    for (const node of this.findAll(node => node.role === 'AXButton' && /^View (image \d+ of \d+, from .+|\d+ more images)$/.test(node.desc ?? ''))) tiles.set(node.desc, node);
    const tile = [...tiles.values()].sort((a, b) => a.pos[0] - b.pos[0])[n];
    return !!tile && this.act(tile);
  }
  // The file editor's text view, a text area named "File text".
  fileText() { return this.findAll(node => node.role === 'AXTextArea' && node.desc === 'File text').at(-1); }
  focusFileText() {
    const field = this.fileText();
    return !!field && this.set(field, 'AXFocused', true);
  }
  // Replaces the text of the first text field whose value is `was`.
  replaceField(was, text) {
    const field = this.find(node => node.role === 'AXTextField' && node.value === was);
    return !!field && this.set(field, 'AXFocused', true) && this.set(field, 'AXValue', text);
  }
  menu(bar, item) { return this.run('menu', bar, item).ok === true; }
  // Presses a menu or pop-up button, trying for up to 5 seconds, because right after a resize the runner can refuse the first press.
  openMenuButton(name) {
    const names = [].concat(name);
    let button;
    for (let attempt = 0; attempt < 10; attempt += 1) {
      button = this.find(node => ['AXMenuButton', 'AXPopUpButton'].includes(node.role) && [node.desc, node.title, node.help].some(text => names.includes(text)));
      const pressed = button && this.run('act', JSON.stringify(button.path), 'AXPress');
      // An error can still leave the menu open, and a second press would close it.
      if (pressed && (pressed.ok === true || this.find(node => node.role === 'AXMenu' && node.path.slice(0, -1).join() === button.path.join()))) return button;
      if (attempt === 9) console.log(`     no press on ${names[0]}: ${pressed ? JSON.stringify(pressed) : `the menu buttons are ${this.findAll(node => node.role === 'AXMenuButton').map(node => node.desc || node.title || node.help || '-').join(', ') || 'none'}`}`);
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 500);
    }
    return undefined;
  }
  // Opens a menu or pop-up button by its name, then presses one of its items.
  // `name` can be a list, because an icon-only menu button is named by its label or by its icon's name, whichever the system reports.
  pick(name, item) {
    if (!this.openMenuButton(name)) return false;
    const entry = this.waitFor(node => node.role === 'AXMenuItem' && node.title === item);
    return !!entry && this.act(entry);
  }
  signOutFromMenu() { return this.menu('File', 'Sign Out'); }

  // The composer. Everything goes through accessibility except the keys its text view reads off the key event (Shift+Enter, and the slash list's Tab and Escape).
  composerBox() { return this.findAll(node => node.role === 'AXTextArea').at(-1); }
  composerText() { return String(this.composerBox()?.value ?? '').replace(/\n$/, ''); }
  // The composer's parts that are missing, empty or outside the window, so a prompt stack above it can't push any of them out of view.
  composerGaps() {
    const nodes = this.tree();
    const win = nodes[0];
    const inside = n => !!n?.pos && !!n.size && n.size[0] > 0 && n.size[1] > 0 && n.pos[0] >= win.pos[0] - 1 && n.pos[1] >= win.pos[1] - 1
      && n.pos[0] + n.size[0] <= win.pos[0] + win.size[0] + 1 && n.pos[1] + n.size[1] <= win.pos[1] + win.size[1] + 1;
    const button = part => nodes.find(n => ['AXButton', 'AXMenuButton', 'AXPopUpButton'].includes(n.role) && [n.desc, n.help, n.title].some(text => text?.includes(part)));
    const box = this.composerBox();
    // The chips' scroll area must be as tall as the picture chip, or the chip is on screen but squeezed to a strip (https://github.com/kulesy/ghostshell/issues/202).
    const picture = nodes.find(n => [n.desc, n.title].includes('Image screenshot.png'));
    const chipScroll = picture && nodes.filter(n => n.role === 'AXScrollArea' && picture.path.join().startsWith(`${n.path.join()},`)).at(-1);
    // With a prompt stack up it must show at least 150pt, and the first card's Allow and Deny (its first and last button, its siblings in the tree) must come whole into it
    // by scrolling it. The card has no inner scroll, so at the smallest window the composer keeps its room. Two cards can share a hover text, so the card is found by its place in the tree.
    const stackOf = list => {
      const found = list.find(n => n.desc === 'Waiting for your answer');
      const helped = found ? list.filter(n => n.role === 'AXButton' && n.help && n.path.join().startsWith(`${found.path.join()},`)) : [];
      return { stack: found, card: helped.filter(n => n.path.slice(0, -1).join() === (helped[0] && helped[0].path.slice(0, -1).join())) };
    };
    const inStack = (n, stack) => inside(n) && n.pos[1] >= stack.pos[1] - 1 && n.pos[1] + n.size[1] <= stack.pos[1] + stack.size[1] + 1;
    const reaches = ({ stack, card }) => !!card[0] && inStack(card[0], stack) && inStack(card.at(-1), stack);
    const { stack } = stackOf(nodes);
    const parts = { box, 'a box tall enough to type in': box && box.size[1] >= 16 ? box : null, Send: button('Send'), Attach: button('Attach files'),
      Model: button(MODEL_BUTTON), Permissions: button('Permission mode: '), 'a chip': button('Remove screenshot.png'),
      'a whole picture chip': chipScroll && chipScroll.size[1] >= picture.size[1] - 1 ? picture : null };
    const gaps = Object.entries(parts).filter(([, node]) => !inside(node)).map(([name]) => name);
    if (stack) {
      if (!inside(stack) || stack.size[1] < 150) gaps.push('a stack tall enough to show a card');
      let found = reaches(stackOf(nodes));
      for (const at of [0.1, 0.2, 0.3, 0.4, 0.5]) {
        if (found || !this.scrollPrompts(at)) break;
        Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 400);
        found = reaches(stackOf(this.tree()));
      }
      this.scrollPrompts(0);
      if (!found) gaps.push('the card\'s Allow and Deny buttons, scrolled to');
    }
    return gaps;
  }
  focusComposer() { const box = this.composerBox(); return !!box && this.set(box, 'AXFocused', true); }
  setComposer(text) { const box = this.composerBox(); return !!box && this.set(box, 'AXFocused', true) && this.set(box, 'AXValue', text); }
  // The one step that takes the focus: under the keys lock, ax activates the app, posts the keys to its pid and gives the focus back.
  async keys(...names) {
    return check((await this.keysQuiet(...names)).ok === true, `keys ${names.join(' ')} were sent`);
  }
  // The same, answering with the helper's result and not failing the run, for a journey step that records its own failure.
  async keysQuiet(...names) {
    return withLock(KEYS_LOCK, async () => {
      this.keying = true;
      try {
        const r = this.run('keys', ...names);
        this.noteMissedHandBack(r, `keys ${names.join(' ')}`);
        await sleep(800);
        return r;
      } finally {
        this.keying = false;
      }
    });
  }
  // Drags the mouse from the start of the first static text containing `from` to the end of the first containing `to`, which takes the focus like keys().
  async dragText(from, to) {
    const first = this.find(n => n.role === 'AXStaticText' && String(n.value ?? '').includes(from) && n.pos && n.size);
    const last = this.find(n => n.role === 'AXStaticText' && String(n.value ?? '').includes(to) && n.pos && n.size);
    if (!first || !last) return false;
    return withLock(KEYS_LOCK, async () => {
      this.keying = true;
      try {
        const r = this.run('drag', String(first.pos[0] + 1), String(first.pos[1] + 8), String(last.pos[0] + last.size[0] - 1), String(last.pos[1] + last.size[1] - 6));
        await sleep(800);
        const frontNow = Number(spawnSync(AX, ['front'], { encoding: 'utf8', timeout: 10_000 }).stdout.trim());
        console.log(`     drag: front was ${r.was}, handed back ${r.gaveBack} times${r.hid ? ', hid and showed the app' : ''}, then ${r.front}, and ${frontNow === this.pid ? 'the app' : 'another app'} after a pause`);
        return r.ok === true;
      } finally {
        this.keying = false;
      }
    });
  }
  // The helper answers back: false when neither the app that was in front, Finder nor hiding the app put it behind, which the focus watchdog then reports.
  noteMissedHandBack(r, step) {
    if (r?.back === 'com.apple.finder') console.log(`note the focus went to Finder after ${step}`);
    if (r?.back === 'hid') console.log(`note the app was hidden and shown to hand the focus back after ${step}`);
    if (r?.back === false) console.log(`note the focus stayed with the app after ${step}: neither the app that was in front nor Finder came forward`);
  }
  // A click or a hover on the middle of the node's left part, the way a person's pointer goes to a row, under the same lock as the keys. A modifier is held through the click.
  async click(node, ...modifiers) { return this.pointer('click', node, ...modifiers); }
  async hover(node) { return this.pointer('hover', node); }
  async pointer(command, node, ...modifiers) {
    return withLock(KEYS_LOCK, async () => {
      this.keying = true;
      try {
        const r = this.run(command, String(Math.round(node.pos[0] + Math.min(40, node.size[0] / 2))), String(Math.round(node.pos[1] + node.size[1] / 2)), ...modifiers);
        this.noteMissedHandBack(r, command);
        await sleep(800);
        return check(r.ok === true, `${command} ${modifiers.join(' ')} was sent`);
      } finally {
        this.keying = false;
      }
    });
  }
  // SwiftUI puts a button's label in its description, its help or its title depending on the style, so all three are read.
  buttonsLike(part) {
    return this.findAll(node => ['AXButton', 'AXMenuButton', 'AXPopUpButton'].includes(node.role) && [node.desc, node.help, node.title].some(text => text?.includes(part)));
  }
  hasButtonLike(part) { return this.buttonsLike(part).length > 0; }
  // Picks "Quote" from the context menu of the first static text containing `text`. The menu opens on the text or on one of its parents, so each is tried until a chip is added.
  quote(text) {
    const before = this.buttonsLike('Remove quote').length;
    const wait = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
    // The thread can still be settling after a chat opens, so a miss is retried before it counts.
    for (let attempt = 0; attempt < 3; attempt += 1) {
      const node = this.find(n => n.role === 'AXStaticText' && String(n.value ?? '').includes(text));
      for (let up = 0; node && up < 6 && up < node.path.length; up += 1) {
        const target = JSON.stringify(node.path.slice(0, node.path.length - up));
        const picked = this.run('pick', target, 'Quote').ok === true;
        if (picked) wait(500);
        if (this.buttonsLike('Remove quote').length > before) return true;
      }
      wait(1000);
    }
    return false;
  }
  menuButton(name) { return this.buttonsLike(name).find(node => node.role !== 'AXButton') ?? this.buttonsLike(name)[0]; }
  // Opens the menu of the button described `name` and lists its items' titles.
  buttonMenuItems(name) {
    const button = this.menuButton(name);
    if (!button || !this.act(button)) return [];
    for (let attempt = 0; attempt < 10; attempt += 1) {
      const items = this.findAll(node => node.role === 'AXMenuItem').map(node => node.title);
      if (items.length) return items;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
    }
    return [];
  }
  // With a menu open, presses its item `title` and lists the items that opened under it. Given `row`, it waits for that row, which can arrive after the menu opens.
  menuItemsUnder(title, row) {
    const item = this.find(node => node.role === 'AXMenuItem' && node.title === title);
    if (!item || !this.act(item)) return [];
    let items = [];
    for (let attempt = 0; attempt < 15; attempt += 1) {
      items = this.findAll(node => node.role === 'AXMenuItem' && node.path.length > item.path.length && node.path.join().startsWith(`${item.path.join()},`)).map(node => node.title);
      if (row ? items.includes(row) : items.length) return items;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
    }
    return items;
  }
  // The composer attaches the file named in attach.txt (a Debug hook), because the file panel and the pasteboard can't be driven in the background.
  attachFile(file) {
    this.attachCount = (this.attachCount ?? 0) + 1;
    writeWhole(path.join(this.shotDir, 'attach.txt'), `${this.attachCount} ${file}`);
  }
  // The Debug build sets the sidebar's width to the number in sidebar.txt, and back to its own rule for anything else.
  setSidebar(width) {
    this.sidebarCount = (this.sidebarCount ?? 0) + 1;
    writeWhole(path.join(this.shotDir, 'sidebar.txt'), `${this.sidebarCount} ${width}`);
  }
  // The Debug build puts the sidebar into the drag named in drag.txt (a held pointer can't be driven in the background), and out of it for any other word.
  async setDrag(state) {
    this.dragCount = (this.dragCount ?? 0) + 1;
    fs.writeFileSync(path.join(this.shotDir, 'drag.txt'), `${this.dragCount} ${state}`);
    await sleep(900);
  }
  // For a failed check: the buttons and fields in the window, so the next run can be fixed from the log.
  dump() {
    const nodes = this.tree().filter(node => ['AXButton', 'AXMenuButton', 'AXPopUpButton', 'AXTextArea', 'AXMenuItem', 'AXSheet', 'AXRow'].includes(node.role));
    console.log(nodes.slice(0, 80).map(node => `${node.role} | ${node.desc ?? ''} | ${node.title ?? ''} | ${node.help ?? ''} | ${node.value ?? ''} | ${node.path.join('.')}`).join('\n'));
  }

  async shot(name) {
    this.count += 1;
    const n = this.count;
    writeWhole(path.join(this.shotDir, 'request.txt'), `${n} ${name}`);
    const saved = await until(name, () => {
      try { return fs.readFileSync(path.join(this.shotDir, 'done.txt'), 'utf8').trim() === `${n} ok`; } catch { return false; }
    }, 10);
    if (!saved) return check(false, `screenshot ${name}`);
    const picture = path.join(this.shotDir, `${name}.png`);
    // The app answers by number, so a request it read wrong still says ok. Naming what it did save shows where the picture went.
    if (!fs.existsSync(picture)) return check(false, `screenshot ${name} (the app said ok, and the folder holds ${fs.readdirSync(this.shotDir).join(', ')})`);
    fs.renameSync(picture, path.join(OUT, `${name}.png`));
    return true;
  }
  // The same state at the default size and at the smallest size the window allows. A `settle` set on the app runs after each resize, to put a scroll position back.
  // `restage` runs once the window is small, for a state the page's shot reaches at that size.
  async both(state, restage) {
    const base = `${this.tag}-${state}-${this.appearance}`;
    this.resize(DEFAULT_SIZE);
    await sleep(700);
    await this.settle?.();
    await this.shot(`${base}-default`);
    this.resize(MIN_SIZE);
    await sleep(700);
    await this.settle?.();
    await restage?.();
    await this.shot(`${base}-min`);
    this.resize(DEFAULT_SIZE);
    await sleep(400);
  }

  // Quits the way the Dock would, and kills the app if it is still there after 6 seconds.
  async quit() {
    clearInterval(this.watchdog);
    if (!this.pid || !alive(this.pid)) { pids.delete(this.pid); return; }
    this.run('quit');
    if (!await until('quit', () => !alive(this.pid), 6)) {
      process.kill(this.pid, 'SIGKILL');
      await until('killed', () => !alive(this.pid), 2);
    }
    pids.delete(this.pid);
  }
}

// Sends the same requests the app would, so a chat can be started without touching the window.
async function ownerCall(server, route, body, token) {
  const origin = server.address;
  return fetch(`${origin}/${route}`, {
    method: 'POST',
    redirect: 'manual',
    headers: { Origin: origin, 'Content-Type': body === undefined || typeof body === 'string' ? 'application/x-www-form-urlencoded' : 'application/json', ...(token ? { Cookie: `capcom=${token}` } : {}) },
    body: body === undefined ? undefined : typeof body === 'string' ? body : JSON.stringify(body),
  });
}
async function signInDirect(server) {
  const response = await ownerCall(server, 'login', `password=${encodeURIComponent(readPassword(server))}`);
  return /capcom=([0-9a-f]+)/.exec(response.headers.get('set-cookie') || '')?.[1];
}

const titleOf = (stub, id) => stub.rows.find((r) => r.id === id).title;

// Opens a stub's chat by its title. A miss fails here, naming the chat, and not at the next check.
async function openChat(app, stub, id) {
  const title = titleOf(stub, id);
  if (await app.chooseRowNamed(title)) return true;
  check(false, `the sidebar has a row for ${id}, "${title}"`);
  app.printSidebar();
  return false;
}

// Launches the app, signs in to a chat stub and waits for its chats to be listed.
async function signInToChatStub(app, stub) {
  await app.launch();
  app.type('whatever');
  app.submit();
  check(await until('rows', () => app.rows() === stub.rows.length), 'the chat stub lists its chats');
}

// Listens on a free port and opens the app pointed at it. The caller closes the stub.
async function appOn(stub, bundle, appearance, tag) {
  await new Promise(resolve => stub.listen(0, '127.0.0.1', resolve));
  return new App(bundle, { address: `http://localhost:${stub.address().port}`, appearance, tag });
}

// Polls the server's own list until the session is neither working nor waiting.
function waitFinished(server, token, id, seconds) {
  return until('finished', async () => {
    const index = await (await fetch(`${server.address}/api/sessions`, { headers: { Cookie: `capcom=${token}` } })).json();
    const rows = [];
    (function walk(value) {
      if (Array.isArray(value)) value.forEach(walk);
      else if (value && typeof value === 'object') { if (value.id === id && 'state' in value) rows.push(value); Object.values(value).forEach(walk); }
    })(index);
    return rows.length > 0 && rows.every(row => row.state !== 'working' && row.state !== 'waiting');
  }, seconds);
}


async function chatFlow(bundle, appearance) {
  const stub = await startChatStub();
  console.log(`\n== ${appearance}: reading chats`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '6' });
  try {
    await signInToChatStub(app, stub);

    await openChat(app, stub, 'rich');
    // A lazy thread lists only the rows near the bottom to accessibility on macOS 27.2, so the chat is known by its last reply.
    check(await until('rich', () => app.hasText('Done. I added one line under'), 20), 'a rich chat shows its last reply');
    await sleep(800);
    await app.both('chat-rich');
    app.scrollChat(0.35);
    await sleep(800);
    await app.shot(`6-chat-rich-middle-${appearance}`);
    app.resize(MIN_SIZE);
    await sleep(700);
    app.scrollChat(0.35);
    await sleep(800);
    await app.shot(`6-chat-rich-middle-min-${appearance}`);
    app.resize(DEFAULT_SIZE);
    await sleep(700);

    await openChat(app, stub, 'stream');
    check(await until('stream', () => app.texts().includes('Go on, I am ready.'), 20), 'a streaming chat shows its last message');
    await sleep(5000);
    await app.both('chat-streaming');

    await openChat(app, stub, 'long');
    check(await until('long', () => app.texts().includes('Question 600: what does step 600 of the migration do?'), 20), 'a long chat opens at its end');
    await sleep(800);
    await app.both('chat-long-end');
    app.resize(DEFAULT_SIZE);
    await sleep(700);
    app.scrollChat(0);
    await sleep(2500);
    await app.shot(`6-chat-long-scrolled-up-${appearance}`);

    await openChat(app, stub, 'empty');
    check(await until('empty', () => !app.texts().includes('Question 600: what does step 600 of the migration do?'), 20), 'an empty chat opens blank, as the page does');
    await app.both('chat-empty');

    // Archiving the open chat from its header toasts it with Undo, opens the next chat and keeps the toast in the window's corner at both sizes.
    const listed = stub.rows.length;
    check(app.press('Archive'), `Archive is pressed in the chat header (the window offers: ${offered(app)})`);
    check(await until('archived', () => app.hasText('Archived \u201CA chat with nothing in it yet\u201D.') && stub.rows.length === listed - 1), 'the toast says the chat is archived and its row is gone');
    check(await until('next', () => app.hasText('Show me a widget that tries to send a message on its own.'), 20), 'the next chat in the list opens in its place');
    await sleep(800);
    await app.both('archived-toast');
    check(app.press('Undo'), 'Undo is pressed on the toast');
    check(await until('unarchived', () => app.hasText('Unarchived \u201CA chat with nothing in it yet\u201D.') && app.rows() === listed), 'Undo brings the chat back and says so');

    // The notices above the prompt box, paired with the page's `chat-notice-*` shots. Nothing is dismissed or switched.
    await openChat(app, stub, 'usage');
    check(await until('usage', () => app.hasText('You have hit your usage limit. It resets at 5:00 pm.') && app.hasButtonLike('Switch to Personal and continue'), 20), 'a chat that ran out of usage offers the switch');
    await sleep(800);
    await app.both('chat-notice-usage');
    await openChat(app, stub, 'blocked');
    check(await until('blocked', () => app.hasText('This session is pinned to Personal, which is signed out. Sign it in first.') && app.hasButtonLike('Sign in to Personal'), 20), 'a blocked chat says why and offers the sign in');
    await sleep(800);
    await app.both('chat-notice-blocked');
    await openChat(app, stub, 'spill');
    check(await until('spill', () => app.hasText('Work is out of usage, so this session runs on Personal until Work resets.'), 20), 'a chat on its overflow account says so');
    await sleep(800);
    await app.both('chat-notice-spill');
    await openChat(app, stub, 'holds');
    check(await until('holds', () => app.hasText('2 messages from Release notes are held') && app.hasText('Message from Build agent was not delivered'), 20), 'held messages show their cards and the undelivered one');
    await sleep(800);
    await app.both('chat-notice-holds');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// A held message cut at the foot, with its hidden character warning. It has its own stub, so the other chat shots keep their sidebar.
async function heldCutFlow(bundle, appearance) {
  const stub = await startChatStub({ extra: ['holds-cut'] });
  console.log(`\n== ${appearance}: a cut held message`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '6' });
  try {
    await signInToChatStub(app, stub);
    await openChat(app, stub, 'holds-cut');
    check(await until('cut hold', () => app.hasText('This message has hidden characters, so it may say more than it shows.'), 20), 'a held message with hidden characters says so');
    await sleep(800);
    await app.both('chat-notice-holds-cut');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// Messages held while a restart waits, with the draining banner beside them, paired with the page's `chat-held` shot.
async function chatsHeldFlow(bundle, appearance) {
  const stub = await startChatStub({ held: true });
  console.log(`\n== ${appearance}: messages held for a restart`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '6' });
  try {
    await signInToChatStub(app, stub);
    await openChat(app, stub, 'held');
    check(await until('held', () => app.hasText('Sends once GhostShell has restarted.') && app.hasText('Restarting once 1 running chat finishes. New messages wait until then.'), 20), 'held messages show their note and the banner says new messages wait');
    await sleep(800);
    await app.both('chat-held');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The chats only `more` adds: sent quotes, thread dividers and a thread that fails to load.
async function chatsMoreFlow(bundle, appearance) {
  const stub = await startChatStub({ more: true });
  console.log(`\n== ${appearance}: quotes, dividers and a chat that will not open`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '6' });
  try {
    await signInToChatStub(app, stub);
    await openChat(app, stub, 'quotes');
    check(await until('quotes', () => app.hasText('It ends with the same timeout, three times in a row.'), 20), 'a chat with sent quotes shows its last reply');
    await sleep(800);
    await app.both('chat-quotes');
    await openChat(app, stub, 'dividers');
    check(await until('dividers', () => app.hasText('Starting on the release notes now.'), 20), 'a chat with dividers shows its last reply');
    await sleep(800);
    await app.both('chat-dividers');
    // The pencil shows on hover or keyboard focus, so focus stands in for the hover the harness cannot make.
    const pencil = app.buttonsLike('Rename session')[0];
    check(!!pencil && app.set(pencil, 'AXFocused', true), 'the chat header has a Rename session pencil that takes focus');
    await sleep(500);
    await app.both('chat-rename-pencil');
    check(app.press('Rename session'), 'the pencil opens the title field');
    const titleField = () => app.find(node => node.role === 'AXTextField' && !!node.value);
    check(await until('title field', () => !!titleField()), 'the header title turns into a field holding the title');
    await sleep(500);
    await app.both('chat-rename-field');
    // The app sits behind the runner, so its window never gives the field the focus SwiftUI asks for, and the check hands it over.
    check(app.set(titleField(), 'AXFocused', true) && await until('field focused', () => !!titleField()?.focused, 5), 'the title field takes the focus');
    check((await app.keysQuiet('escape')).ok === true && await until('title closed', () => !titleField()), 'Escape closes the title field');
    await openChat(app, stub, 'broken');
    check(await until('failed', () => app.tree().some(node => [node.value, node.desc, node.title].some(text => String(text ?? '').includes('Could not open this chat'))), 20), 'a thread that fails to load says so');
    await sleep(800);
    await app.both('chat-failed');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// A reply that links pull requests and issues in each state: the badges after the links, then a badge's card open, at both sizes. The same fixture is behind the page's shots.
async function chatLinksFlow(bundle, appearance) {
  const stub = await startChatStub({ extra: ['linkreply'] });
  console.log(`\n== ${appearance}: link badges`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '6' });
  const states = ['Merged, pull request status', 'Open, pull request status', 'Draft, pull request status', 'Closed, pull request status', 'Open, issue status', 'Closed, issue status'];
  try {
    await signInToChatStub(app, stub);
    await openChat(app, stub, 'linkreply');
    check(await until('link reply', () => app.hasText('so look at it before the others.'), 20), 'a reply with links shows its last line');
    check(await until('badges', () => states.every(state => app.hasButtonLike(state)), 20), 'each state of a pull request or issue link gets its badge');
    check(app.buttonsLike('pull request status').length + app.buttonsLike('issue status').length === 7, 'a link that appears twice gets two badges and a link the server cannot read gets none');
    await sleep(800);
    await app.both('chat-links');
    for (const [size, to] of [['default', DEFAULT_SIZE], ['min', MIN_SIZE]]) {
      app.resize(to);
      await sleep(700);
      check(app.press('Merged, pull request status'), `the merged badge presses at the ${size} size`);
      check(await until('link card', () => app.hasText('kulesy/ghostshell #101'), 10), `the badge opens its card at the ${size} size`);
      await sleep(400);
      await app.shot(`6-link-card-${appearance}-${size}`);
      app.escape();
      await sleep(500);
    }
    app.resize(DEFAULT_SIZE);
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// Chats that stop on a prompt. The stub holds each chat's `pending` list, so the cards can be drawn without a model.
async function approvalsFlow(bundle, appearance) {
  const stub = await startChatStub();
  console.log(`\n== ${appearance}: approval cards`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '7' });
  const shown = async (id, title) => {
    await openChat(app, stub, id);
    return check(await until(title, () => app.texts().includes(title), 20), `the card "${title}" is drawn`);
  };
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.rows() === stub.rows.length), 'the chat stub lists its chats');

    await shown('ask-bash', 'Bash wants to run a command');
    await sleep(800);
    await app.both('approval-bash');
    // The stub has no approve route, so the decision fails and the card keeps its buttons, with the reason in the message box notice as on the page.
    // The stub's Bash card offers Always allow, so its third button is Deny.
    check(app.pressHelped('Bash wants to run a command', 2), 'Deny is pressed on the Bash card');
    check(await until('error', () => app.hasText('The server answered with an error (404). Try again.')), 'a failed decision shows its reason in the message box notice');
    await sleep(500);
    await app.shot(`7-approval-bash-error-${appearance}-default`);

    await shown('ask-edit', 'Edit wants to change');
    await sleep(800);
    await app.both('approval-edit');

    await shown('ask-nest', 'Claude wants to nest a session under another');
    await sleep(800);
    await app.both('approval-nest');

    await shown('ask-question', 'Claude is asking');
    await sleep(800);
    await app.both('approval-question');
    // At the smallest window the card keeps the page's height: the second option shows whole and the own answer field at least half, with the message box below the fold.
    app.resize(MIN_SIZE);
    await sleep(700);
    const nodes = app.tree();
    const second = nodes.filter(n => n.role === 'AXButton' && n.help === 'Which test runner should the new tests use?')[1];
    const own = nodes.find(n => n.role === 'AXTextField' && [n.desc, n.title].includes('Your own answer'));
    const body = n => n && nodes.filter(a => a.role === 'AXScrollArea' && n.path.join().startsWith(`${a.path.join()},`)).at(-1);
    const shows = (n, share) => { const area = body(n); return !!n?.pos && !!area?.pos && n.pos[1] >= area.pos[1] - 1 && n.pos[1] + n.size[1] * share <= area.pos[1] + area.size[1] + 1; };
    check(shows(second, 1), 'at the smallest window the question card shows its second option whole');
    check(shows(own, 0.5), 'at the smallest window the question card shows its own answer field');
    const inWindow = n => !!n?.pos && n.pos[1] >= nodes[0].pos[1] && n.pos[1] + n.size[1] <= nodes[0].pos[1] + nodes[0].size[1] + 1;
    const named = name => nodes.find(n => n.role === 'AXButton' && [app.label(n), n.title].includes(name));
    check(['Send answers', 'Skip'].every(name => inWindow(named(name))), 'at the smallest window Send answers and Skip are inside the window');
    app.setComposer('Use the first one');
    await sleep(700);
    check(inWindow(app.composerBox()), 'typing brings the message box into the window');
    await app.shot(`7-approval-question-typed-${appearance}-min`);
    app.setComposer('');
    app.resize(DEFAULT_SIZE);
    await sleep(700);
    check(app.pressHelped('Which test runner should the new tests use?', 0), 'an option is picked');
    check(app.pressHelped('Which checks should run before each commit?', 0) && app.pressHelped('Which checks should run before each commit?', 1), 'two checks are picked');
    await sleep(600);
    // Scrolls the questions to their end, where the second question's last option and field sit.
    check(app.scrollPrompts(1), 'the question card scrolls to its end');
    await sleep(600);
    await app.both('approval-question-picked');

    await shown('ask-plan', 'ExitPlanMode wants to run');
    await sleep(800);
    await app.both('approval-plan');

    await shown('ask-two', 'Bash wants to run a command');
    await sleep(800);
    await app.both('approval-stacked');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the approvals stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// A widget is Claude's own page in a web view. This checks that a click on its button sends one message, that a widget that sends without a click is
// asked about instead, and that the page cannot see the app's bridge.
async function widgetFlow(bundle, appearance) {
  const stub = await startChatStub();
  console.log(`\n== ${appearance}: widgets`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '7' });
  try {
    await signInToChatStub(app, stub);

    await openChat(app, stub, 'widgets');
    check(await until('widgets', () => app.texts().includes('Say the word and I will go further on any region.'), 20), 'a chat with widgets shows its last message');
    check(await until('button', () => !!app.centerOf('Show Q4 by region'), 20), 'the widget\'s button is reachable');
    await sleep(1500);
    await app.both('widgets');
    check(stub.sends.length === 0, 'no message was sent before any click');

    const target = app.centerOf('Show Q4 by region');
    if (target) await app.clickAt(target);
    check(await until('sent', () => stub.sends.length === 1, 10), 'one click on the widget\'s button sends exactly one message');
    check(stub.sends[0]?.text === 'Break Q4 down by region' && stub.sends[0]?.id === 'widgets', 'the message is the button\'s text, in the widget\'s chat');
    check(await until('bubble', () => app.hasText('Break Q4 down by region'), 10), 'the widget\'s message shows in the thread like a typed one');
    await sleep(2500);
    check(stub.sends.length === 1, 'the click sent no second message');
    await app.shot(`7-widgets-after-click-${appearance}`);

    await openChat(app, stub, 'widgetask');
    check(await until('ask', () => app.texts().toLowerCase().includes('a widget wants to send this to claude'), 20), 'a widget that sends on its own is asked about');
    await sleep(800);
    check(stub.sends.length === 1, 'the widget with no click sent nothing');
    await app.both('widget-ask');
    app.press('Cancel');
    check(await until('gone', () => !app.texts().toLowerCase().includes('a widget wants to send this to claude'), 10), 'Cancel closes the bar');
    check(stub.sends.length === 1, 'cancelling sent nothing');

    await openChat(app, stub, 'widgets');
    check(await until('probe', () => app.texts().includes('webkit: undefined, top: blocked'), 20), 'the widget sees no bridge and cannot reach the app page');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The chats `more` adds to the stub that hold the tools the first approval chats leave out. The Mac list shows the same extra chats as the page's chatmore set.
async function approvalsMoreFlow(bundle, appearance) {
  const stub = await startChatStub({ more: true });
  console.log(`\n== ${appearance}: more approval cards`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '7' });
  try {
    await signInToChatStub(app, stub);
    const shown = async (id, title) => {
      await openChat(app, stub, id);
      check(await until(title, () => app.texts().includes(title), 20), `the card "${title}" is drawn`);
      await sleep(800);
    };
    await shown('ask-capcom', 'Claude wants to start a session in this group');
    await app.both('approval-capcom');
    await shown('ask-tools', 'Read wants to open');
    await app.both('approval-tools');
    await shown('ask-order', 'Chrome wants to use');
    const seen = app.texts();
    const order = ['tabId', 'filter', 'depth'].map(name => seen.indexOf(name));
    const inOrder = order[0] >= 0 && order[0] < order[1] && order[1] < order[2];
    if (!inOrder) console.log(`  saw at ${order}: ${JSON.stringify(seen.split('\n').filter(line => /tabId|filter|depth/.test(line)))}`);
    check(inOrder, 'a tool card lists its fields in the order the tool sent them, not alphabetical');
    await app.both('approval-order');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the approvals stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The widgets `more` adds: a long request, a link, a send the server refuses, two widgets that leave their page, one still being drawn and one with an icon.
async function widgetsMoreFlow(bundle, appearance) {
  const stub = await startChatStub({ more: true });
  console.log(`\n== ${appearance}: more widgets`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '7' });
  const asked = (id, text) => async () => {
    await openChat(app, stub, id);
    return check(await until(id, () => app.texts().toLowerCase().includes(text), 20), `${id} is asked about`);
  };
  try {
    await signInToChatStub(app, stub);
    await asked('widget-long', 'a widget wants to send this to claude')();
    await sleep(800);
    await app.both('widget-ask-long');
    await asked('widget-link', 'a widget wants to open a link')();
    await sleep(800);
    await app.both('widget-ask-link');
    await asked('widget-fail', 'a widget wants to send this to claude')();
    await sleep(800);
    app.press('Send');
    check(await until('refused', () => app.texts().includes('That did not send. Try again, or cancel.'), 10), 'a send the server refuses says in the bar that it did not send');
    check(await until('not sent', () => app.hasText('Not sent: That message is too long for this session.'), 10), 'the prompt box shows the reason above it, as the page does');
    await sleep(500);
    await app.both('widget-send-failed');
    await openChat(app, stub, 'widget-closed');
    check(await until('closed', () => app.texts().includes('This widget tried to open another page, so GhostShell closed it.'), 20), 'a widget that leaves its page is closed with a note');
    await sleep(500);
    await app.both('widget-closed');
    await openChat(app, stub, 'widget-blank');
    check(await until('blank', () => app.texts().includes('This widget tried to open another page, so GhostShell closed it.'), 20), 'a widget that sends its frame to about:blank is closed with the same note');
    await sleep(500);
    await app.both('widget-blank');
    await openChat(app, stub, 'widget-drawing');
    check(await until('drawing', () => app.find(node => [node.value, node.desc].includes('Drawing a widget')), 20), 'a widget still being drawn holds a place');
    // The box and the sidebar race for the focus when a chat opens, so its ring would come and go between runs.
    check(app.focusComposer(), 'the message box takes the focus');
    await sleep(500);
    await app.both('widget-drawing');
    await openChat(app, stub, 'widget-icon');
    check(await until('icon', () => app.texts().includes('Revenue is up'), 20), 'a widget with an icon is drawn');
    await sleep(1500);
    await app.both('widget-icon');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the widgets stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The composer, against the chat stub: quoting, attachments, the slash menu, an error, Stop, the pickers and the New Session screen.
async function composerFlow(bundle, appearance) {
  const stub = await startChatStub({ extra: ['longreply'] });
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-composer-'));
  makePng(path.join(dir, 'screenshot.png'));
  fs.writeFileSync(path.join(dir, 'release-notes.txt'), 'Release notes for 4.2\n');
  console.log(`\n== ${appearance}: composer`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '7' });
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.rows() === stub.rows.length), 'the composer stub lists its chats');

    // A quote from another session, then one from this one.
    await openChat(app, stub, 'other');
    check(await until('other', () => app.hasText('Draft the release notes for 4.2.'), 20), 'the other chat opens');
    await sleep(800);
    if (!check(app.quote('three headline changes'), 'the message to quote is found and its menu picked')) app.dump();
    await openChat(app, stub, 'composer');
    check(await until('composer chat', () => app.hasText('Rename `exportRows` to `exportTable` everywhere.') || app.hasText('Rename exportRows to exportTable everywhere.'), 20), 'the composer chat opens');
    await sleep(800);
    check(app.hasText('From Plan the release notes'), 'the quote chip names the session it came from');
    check(app.quote('renamed it in 4 files'), 'a second message to quote is found and its menu picked');
    await app.both('composer-quote');

    // Attachments, then a two-line draft.
    app.setComposer('');
    app.attachFile(path.join(dir, 'screenshot.png'));
    check(await until('image chip', () => app.hasButtonLike('Remove screenshot.png'), 10), 'an attached picture becomes a chip');
    await sleep(800);
    app.attachFile(path.join(dir, 'release-notes.txt'));
    check(await until('file uploaded', () => stub.calls.upload.length === 1, 10), 'an attached file is uploaded');
    app.setComposer('Rename it in the docs too');
    await app.keys('shift-return');
    app.type('and keep the alias for one release');
    await sleep(600);
    check(app.composerText().includes('\n'), 'Shift+Enter makes a new line');
    await app.both('composer-draft');

    // The slash menu.
    app.setComposer('/c');
    await until('slash text', () => app.composerText() === '/c', 10);
    await sleep(600);
    await app.both('composer-slash');
    // The list's rows are not in the accessibility tree, so Tab picking the first one shows it was open.
    await app.keys('tab');
    check(app.composerText().startsWith('/compact '), 'Tab picks the highlighted command');
    app.setComposer('/c');
    await sleep(500);
    await app.keys('escape', 'tab');
    check(app.composerText() === '/c', 'Escape closes the slash menu, so Tab picks nothing');
    app.setComposer('');

    // A refused send keeps everything in the box.
    app.setComposer('reject this one');
    check(app.press('Send'), 'Send is pressed');
    check(await until('error', () => app.hasText('Not sent: That message is too long for this session.'), 10), 'a refused send shows the server\'s sentence');
    check(app.composerText() === 'reject this one', 'a refused send puts the text back');
    await sleep(400);
    app.resize(MIN_SIZE);
    await sleep(1000);
    const errorGaps = app.composerGaps();
    if (!check(errorGaps.length === 0, `the composer stays whole with an error, chips and a draft at the smallest window${errorGaps.length ? ` (missing or cut off: ${errorGaps.join(', ')})` : ''}`)) console.log(app.tree().filter(n => n.pos && n.size && (n.pos[0] > 640 || n.path.length === 0)).map(n => `${n.role} ${n.desc ?? ''} ${n.pos} ${n.size} ${n.path.join('.')}`).join('\n'));
    await app.both('composer-error');
    app.setComposer('');

    // A good send lands in the thread and the box empties.
    app.setComposer('Thanks, that is all');
    check(app.press('Send'), 'Send is pressed again');
    check(await until('sent', () => stub.calls.send.length === 2 && app.hasText('Got it.'), 10), 'a send reaches the server and its reply lands in the thread');
    const sent = stub.calls.send[1];
    check(sent.images?.length === 1 && sent.images[0].mediaType === 'image/png' && !sent.images[0].data.startsWith('data:'), 'the picture goes inline as raw base64');
    check(JSON.stringify(sent.files) === '["up-1"]', 'the uploaded file goes as its id');
    check(/^> /m.test(sent.text) && sent.text.includes('From the session "Plan the release notes":') && sent.text.endsWith('Thanks, that is all'), 'the quotes lead the text');
    check(app.composerText() === '', 'the box is empty after a send');

    // A drag from the first paragraph of a long reply to the fourth offers Quote, and the chip then holds the words between.
    await openChat(app, stub, 'longreply');
    check(await until('long reply', () => app.hasText('Fourth, publish the notes.'), 20), 'the long reply opens');
    await sleep(800);
    check(await app.dragText('First, bump the version', 'Fourth, publish the notes.'), 'a drag runs from the first paragraph to the fourth');
    check(await until('quote button', () => app.hasButtonLike('Add to your message'), 10), 'the Quote button comes up beside the selection');
    await app.both('select-quote');
    const quoteButton = app.buttonsLike('Add to your message')[0];
    check(quoteButton && app.act(quoteButton), 'the Quote button is pressed');
    check(await until('selection chip', () => app.hasButtonLike('Remove quote'), 10), 'the quote becomes a chip');
    await sleep(600);
    await app.both('select-quote-chip');
    app.setComposer('Use these');
    check(app.press('Send'), 'Send is pressed with the selection quoted');
    check(await until('selection sent', () => stub.calls.send.length === 3, 10), 'the quoted selection is sent');
    const quoted = stub.calls.send[2]?.text ?? '';
    check(['First, bump the version in package.json.', 'Second, run the tests', 'Third, tag the commit', 'Fourth, publish the notes.'].every(part => quoted.includes(part)), 'the quote holds the words from every paragraph the drag crossed');

    // Pickers.
    const items = app.buttonMenuItems(MODEL_BUTTON);
    if (!check(items.includes('Haiku 5.5'), 'the model menu lists the models')) { console.log(items); app.dump(); }
    check(items.includes('Effort: High') && items.includes('More models') && !app.hasButtonLike('Effort: '), 'the effort is in the model menu, which has no button of its own');
    app.closeMenu();
    await sleep(400);

    // Remote Control. The window's self-render draws no native menu, so the shot is the button that says Remote.
    await openChat(app, stub, 'remote');
    check(await until('remote chat', () => app.hasText('I sent it the question.'), 20), 'the chat with Remote Control on opens');
    check(await until('connected', () => app.hasButtonLike('Remote Control connected'), 10), 'the model button says Remote Control is connected');
    await sleep(800);
    await app.both('composer-remote');
    check(app.buttonMenuItems(MODEL_BUTTON).includes('Remote Control'), 'the model menu has the Remote Control switch');
    app.closeMenu();
    await sleep(400);

    // A stack of approval cards above a tall composer, at the smallest window.
    await openChat(app, stub, 'ask-two');
    check(await until('cards', () => app.hasText('Bash wants to run a command'), 20), 'the chat with three prompts opens');
    app.attachFile(path.join(dir, 'screenshot.png'));
    check(await until('picture chip', () => app.hasButtonLike('Remove screenshot.png'), 10), 'a picture is attached under the cards');
    app.attachFile(path.join(dir, 'release-notes.txt'));
    check(await until('file chip', () => app.hasButtonLike('Remove release-notes.txt'), 10), 'a file is attached under the cards');
    app.setComposer('Run it once the checks pass');
    app.resize(MIN_SIZE);
    await sleep(1000);
    const gaps = app.composerGaps();
    if (!check(gaps.length === 0, `the composer stays whole under the cards at the smallest window${gaps.length ? ` (missing or cut off: ${gaps.join(', ')})` : ''}`)) app.dump();
    await app.both('composer-approval');
    app.setComposer('');
    for (const chip of app.buttonsLike('Remove ')) app.act(chip);

    // Stop on a busy chat.
    // The exact name, because the header's "Stop and archive" holds the word too.
    const showsStop = () => !!app.find(node => node.role === 'AXButton' && [node.desc, node.help, node.title].includes('Stop'));
    await openChat(app, stub, 'stream');
    check(await until('stream', () => app.hasText('Go on, I am ready.'), 20), 'the busy chat opens');
    await sleep(3000);
    check(showsStop(), 'a busy chat with an empty box shows Stop');
    await app.both('composer-busy');
    check(app.press('Stop'), 'Stop is pressed');
    check(await until('stopped', () => stub.calls.stop.length === 1, 10), 'Stop stops a busy chat');

    // Escape stops a busy chat with the focus outside the box, as the page's document listener does. A real key, because a Mac key nobody nearer uses reaches the end of the window's responder chain only that way.
    await openChat(app, stub, 'rich');
    await openChat(app, stub, 'stream');
    check(await until('stream again', () => app.hasText('Go on, I am ready.'), 20), 'the busy chat opens again');
    await sleep(3000);
    check(showsStop(), 'the busy chat shows Stop again');
    const away = app.find(node => node.role === 'AXOutline');
    check(!!away && app.set(away, 'AXFocused', true), 'the focus moves to the sidebar');
    if (!check(await until('box unfocused', () => app.composerBox()?.focused === false, 3), 'the message box no longer has the focus')) console.log(app.findAll(node => node.focused).map(node => `${node.role} | ${node.desc ?? ''}`));
    await app.keys('escape');
    check(await until('escaped', () => stub.calls.stop.length === 2, 10), 'Escape stops a busy chat with the focus outside the box');
    check(await until('idle', () => !showsStop(), 10), 'the stopped chat no longer shows Stop');
    // The sound check at the end of the run fails if this one beeps.
    await app.keys('escape');
    check(stub.calls.stop.length === 2, 'Escape on an idle chat stops nothing');

    // The model menu's number keys work while it is open, and a digit typed in the box after it closes goes to the box.
    check(app.buttonMenuItems(MODEL_BUTTON).includes('Fable 5.2'), 'the model menu opens for its number keys');
    let numbered = [];
    // The keys arrive with the redraw that follows the menu opening.
    await until('numbers', () => (numbered = app.findAll(node => node.role === 'AXMenuItem' && node.key).map(node => `${node.key} ${node.title}`)).length > 0, 4);
    if (!check(numbered.length === 4 && numbered.includes('2 Fable 5.2'), 'the four models carry the numbers 1 to 4 while the menu is open')) console.log(numbered);
    app.closeMenu();
    await sleep(400);
    await app.keys(`press:${JSON.stringify(app.menuButton(MODEL_BUTTON)?.path)}`, '2');
    check(await until('key picked', () => stub.calls.pick.some(call => call.model === 'claude-fable-5-2'), 10), 'the key 2 picks the second model while the menu is open');
    app.closeMenu();
    app.setComposer('');
    const picked = stub.calls.pick.length;
    await app.keys('1', '2', '3', '4');
    check(app.composerText() === '1234', 'the digits 1 to 4 typed in the message box all land in it');
    check(stub.calls.pick.length === picked, 'typing the digits 1 to 4 changes no model');
    app.setComposer('');

    // New Session.
    check(app.menu('File', 'New Session') || app.press('New Session'), 'New Session is opened from the File menu or the toolbar');
    check(await until('new screen', () => app.hasText('Starts Claude Code in'), 10), 'New Session opens');
    check(await until('folders', () => app.composerText() === '' && app.hasText('Say what Claude should do'), 10), 'the new session page shows its hint and an empty box');
    check(await until('focus', () => app.composerBox()?.focused === true, 5), 'the new session box has the focus');
    await sleep(1000);
    await app.both('new-session');
    app.setComposer('Add a dark mode toggle');
    check(app.press('Send'), 'Send is pressed on the new session');
    check(await until('started', () => stub.calls.created.length === 1, 10), 'Start session starts the session');
    check(stub.calls.created[0].cwd.length > 0 && stub.calls.created[0].model === undefined, 'the new session sends a folder and no unchanged model');
    check(await until('opened', () => !app.hasText('Starts Claude Code in') || app.hasText('Add a dark mode toggle'), 10), 'the new session opens');
    app.signOutFromMenu();
    check(await until('signed out', () => app.hasText('Address'), 10), 'signed out of the composer stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The composer in the stub variants the page's composer sets stage: Max effort, a status that never loads, an upload that never answers and the two upload limits.
async function composerStatesFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: composer states, max effort, no status, uploads`);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-composer-states-'));
  fs.writeFileSync(path.join(dir, 'server.log'), Buffer.alloc(1_300_000, 'a'));
  for (const name of ['one.txt', 'two.txt', 'three.txt']) fs.writeFileSync(path.join(dir, name), `${name}\n`);
  fs.writeFileSync(path.join(dir, 'release-notes.txt'), 'Release notes for 4.2\n');
  makePng(path.join(dir, 'screenshot.png'));
  const withStub = async (variant, work) => {
    const stub = await startChatStub({ more: true, composer: variant });
    const app = new App(bundle, { address: stub.address, appearance, tag: '4' });
    try {
      await signInToChatStub(app, stub);
      await openChat(app, stub, 'composer');
      check(await until('composer chat', () => app.hasText('renamed it in 4 files'), 20), `the composer chat opens (${variant})`);
      await sleep(800);
      await work(app);
    } finally {
      await app.quit();
      stub.stop();
    }
  };
  await withStub('maxeffort', async app => {
    check(app.hasButtonLike(', Max effort') && !app.hasButtonLike('Effort: '), 'the model button names the effort that is set, and no effort button is left');
    check(app.buttonMenuItems(', Max effort').includes('Effort: Max'), 'the model menu names the effort at Max');
    app.closeMenu();
    await sleep(400);
    await app.both('effort-max');
  });
  await withStub('nostatus', async app => {
    // The page disables the model and mode buttons until the status loads.
    const named = part => app.buttonsLike(part).filter(node => [node.desc, node.help, node.title].some(text => text?.startsWith(part)));
    const off = part => named(part).length > 0 && named(part).every(node => node.enabled === false);
    if (!check(off('Model') && off('Permission mode: '), 'the model and mode buttons are disabled until the status loads')) console.log([...named('Model'), ...named('Permission mode: ')]);
    await app.both('status-loading');
  });
  // A native menu cannot be drawn open in a window shot, so the rows of More models are read from the menu instead.
  const moreModels = async (variant, row) => withStub(variant, async app => {
    const open = app.buttonMenuItems(MODEL_BUTTON);
    check(open.includes('More models'), `the model menu opens while the models are ${variant === 'modelsloading' ? 'loading' : 'failing'}`);
    const nested = app.menuItemsUnder('More models', row);
    if (!check(nested.includes(row), `More models holds the row "${row}"`)) console.log(nested);
    app.closeMenu();
  });
  await moreModels('modelsloading', 'Loading models');
  await moreModels('modelsfail', 'The model list could not be read.');
  await withStub('commandsloading', async app => {
    app.focusComposer();
    app.type('/');
    check(await until('loading', () => app.hasText('Loading commands'), 10), 'the slash list says the commands are loading');
    await app.both('slash-loading');
  });
  await withStub('commandsfail', async app => {
    app.focusComposer();
    app.type('/');
    check(await until('failed', () => app.hasText('Could not load the commands.') && app.hasText('The commands could not be read.'), 10), 'the slash list says why the commands failed');
    await app.both('slash-failed');
  });
  await withStub('uploadheld', async app => {
    app.attachFile(path.join(dir, 'release-notes.txt'));
    check(await until('chip', () => app.hasButtonLike('Remove release-notes.txt'), 10), 'a file that is still uploading shows its chip');
    await sleep(600);
    await app.both('upload-held');
  });
  await withStub('newheld', async app => {
    check(app.menu('File', 'New Session') || app.press('New Session'), 'New Session is opened');
    check(await until('new screen', () => app.hasText('Starts Claude Code in'), 10), 'New Session opens');
    check(await until('hint', () => app.composerText() === '' && app.hasText('Say what Claude should do'), 10), 'the new session page shows its hint');
    app.setComposer('Add a dark mode toggle');
    check(app.press('Send'), 'Send is pressed on the new session');
    check(await until('starting', () => app.hasButtonLike('Starting'), 10), 'the send button reads Starting while the session starts');
    await sleep(600);
    await app.both('starting');
  });
  await withStub('sendheld', async app => {
    app.attachFile(path.join(dir, 'screenshot.png'));
    check(await until('picture chip', () => app.hasButtonLike('Remove screenshot.png'), 10), 'a picture is attached before the send');
    app.attachFile(path.join(dir, 'release-notes.txt'));
    check(await until('file chip', () => app.hasButtonLike('Remove release-notes.txt'), 10), 'a file is attached before the send');
    app.setComposer('Rename it in the docs too');
    check(app.press('Send'), 'Send is pressed while the server holds the answer');
    check(await until('sending', () => app.hasText('Rename it in the docs too') && !app.hasButtonLike('Remove screenshot.png'), 10), 'the message shows as sending');
    await sleep(800);
    await app.both('composer-sending');
  });
  await withStub('limits', async app => {
    app.attachFile(path.join(dir, 'server.log'));
    check(await until('too big', () => app.hasText('server.log is over the 1 MB limit.'), 10), 'a file over the limit is refused with a notice');
    await sleep(600);
    await app.both('upload-too-big');
    for (const name of ['one.txt', 'two.txt']) {
      app.attachFile(path.join(dir, name));
      check(await until(name, () => app.hasButtonLike(`Remove ${name}`), 10), `${name} becomes a chip`);
    }
    app.attachFile(path.join(dir, 'three.txt'));
    check(await until('too many', () => app.hasText('A message can hold up to 2 files.'), 10), 'a third file is refused with a notice');
    await sleep(600);
    await app.both('upload-too-many');
  });
}

async function mainFlow(bundle, appearance, withChat) {
  const server = await startScratch({ claude: withChat });
  servers.add(server);
  const pictureDir = fs.mkdtempSync(path.join(os.tmpdir(), 'gs-real-'));
  makePng(path.join(pictureDir, 'colours.png'));
  const app = new App(bundle, { address: server.address, appearance, tag: '1', notify: true });
  let draftToKeep = '';
  console.log(`\n== ${appearance}: sign in, list, chat, notifications, relaunch, sign out`);
  try {
    await app.launch();
    await app.both('signin-idle');

    // The page's password box is `required`, so a press with nothing typed names the problem in the box's own words and keeps the focus there.
    // No page partner: the browser draws that message as its own bubble, which a page screenshot does not hold.
    app.submit();
    check(await until('required', () => app.texts().includes('Please fill out this field.')), 'an empty password says the field needs filling');
    await app.both('empty-password');

    app.type('not the password');
    app.submit();
    check(await until('wrong', () => app.texts().includes('That password did not match.')), 'a wrong password shows its message');
    await app.both('wrong-password');

    app.type(readPassword(server));
    app.submit();
    check(await until('rows', () => app.sessionRows().length === 8), 'signing in shows the 8 seeded sessions') || app.printSidebar();
    await app.both('list-rows');
    check(app.popupShown(app.projectsToggle()), 'the sidebar header shows the Projects button');
    check(app.popupShown(app.accountPopup()), 'the sidebar footer shows the Account button');

    // The bell starts on (-GSNotify), turns notifications off and on again, and the pane agrees with it.
    check(app.notifications() === 'On', 'the account menu\'s notification switch starts on');
    const account = app.accountMenuItems();
    console.log('account menu:', account.join(' | '));
    check(['Accounts', 'Passkeys', 'Settings', 'Notifications', 'Sign out'].every((name, i) => account[i]?.startsWith(name)), 'the account menu lists Accounts, Passkeys, Settings, Notifications and Sign out in that order');
    await app.both('toolbar-notifications-on');
    app.toggleNotifications();
    check(await until('bell off', () => app.notifications() === 'Off'), 'choosing the notification switch turns notifications off');
    await app.both('toolbar-notifications-off');
    await settingsShot(app, 'settings-off');
    app.toggleNotifications();
    check(await until('bell on', () => app.notifications() === 'On'), 'choosing it again turns them on');
    await settingsShot(app, 'settings-on');

    app.chooseFirstRow();
    check(await until('title', () => app.texts().includes('Add dark mode to the chart')), 'choosing a row shows its title in the detail');
    await app.both('session-chosen');

    if (withChat) {
      const token = await signInDirect(server);
      const started = await ownerCall(server, 'api/new', { cwd: TEST_CWD, text: 'Reply with the single word ok.', model: 'haiku' }, token);
      const { id } = await started.json().catch(() => ({}));
      check(started.status === 200 && !!id, 'a Haiku chat starts through the server');
      check(await until('new row', () => app.sessionRows().length === 9, 20), 'the new chat appears in the list with no action in the window');
      await app.both('list-new-chat');
      const finished = await waitFinished(server, token, id, 90);
      check(finished, 'the chat finishes');
      check(await until('finished alert', () => app.alerts().some(line => line.startsWith(`post ${id} finished `)), 15), 'the finished chat raised a "finished" alert for its session');
      check(app.alerts().some(line => line.startsWith('badge ')), 'the Dock badge was set');
      await sleep(4000);
      copyTranscript(server, id);
      await app.both('list-chat-finished');
      app.chooseRow(0);
      check(await until('real chat', () => app.texts().includes('Reply with the single word ok.'), 20), 'the finished Haiku chat reads back in the window');
      await sleep(800);
      await app.both('chat-real');

      // The composer against a real Haiku chat: a draft survives a switch, then a message with a picture is sent and lands.
      const prompt = 'In five words, name the main colours of this picture.';
      app.focusComposer();
      app.type(prompt);
      await sleep(500);
      app.chooseRow(1);
      await sleep(1200);
      app.chooseRow(0);
      check(await until('draft back', () => app.composerText() === prompt, 10), 'a draft is still in the box after switching sessions');
      app.setComposer('');
      app.attachFile(path.join(pictureDir, 'colours.png'));
      check(await until('picture chip', () => app.hasButtonLike('Remove colours.png'), 10), 'an attached picture becomes a chip in a real chat');
      await sleep(800);
      app.focusComposer();
      app.type(prompt);
      await sleep(500);
      await app.both('composer-real-draft');
      check(app.press('Send'), 'Send is pressed in a real chat');
      // The scratch server reads a copy of Claude's transcript, so the copy is refreshed while the window waits for the message.
      let copied = 0;
      const landed = await until('landed', () => { if (Date.now() - copied > 3000) { copyTranscript(server, id); copied = Date.now(); } return app.texts().split('\n').some(line => line.includes(prompt)); }, 30);
      await app.shot('1-composer-real-sent-soon');
      check(landed, 'the sent message lands in the thread');
      check(await waitFinished(server, token, id, 90), 'the chat answers the message');
      await sleep(4000);
      copyTranscript(server, id);
      app.chooseRow(1);
      await sleep(800);
      app.chooseRow(0);
      await sleep(1500);
      await app.shot('1-composer-real-sent-done');
      await app.both('chat-real-after-send');
      const transcript = fs.readFileSync(path.join(os.homedir(), '.claude', 'projects', TEST_CWD.replace(/[/.]/g, '-'), `${id}.jsonl`), 'utf8');
      check(transcript.includes('"type":"image"'), 'the transcript holds the picture Claude was sent');
      app.focusComposer();
      app.type('a draft to keep');
      await sleep(500);
      draftToKeep = 'a draft to keep';
      await ownerCall(server, 'logout', undefined, token);
    }

    const posted = app.alerts().filter(line => line.startsWith('post ')).length;
    await app.quit();
    process.kill(server.pid, 'SIGSTOP');
    await app.launch();
    await sleep(1500);
    check(!app.hasButton('Sign in') && !app.texts().includes('Address'), 'a relaunch stays signed in');
    await app.both('loading');
    process.kill(server.pid, 'SIGCONT');
    check(await until('rows', () => app.sessionRows().length === (withChat ? 9 : 8), 20), 'the list loads once the server answers');
    await sleep(1500);
    check(app.alerts().filter(line => line.startsWith('post ')).length === posted, 'a relaunch raises no alerts for sessions that finished while it was closed');
    if (draftToKeep) {
      app.chooseRow(0);
      check(await until('kept draft', () => app.composerText() === draftToKeep, 15), 'a draft survives a relaunch');
      await app.both('composer-relaunched');
    }

    await server.stop();
    check(await until('foot', () => app.texts().includes("Can't reach the server. Trying again."), 20), 'the foot line shows when the server stops answering');
    await app.both('cannot-reach');

    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'Sign Out in the File menu returns to sign-in');
    await app.both('signed-out');
    const left = spawnSync('security', ['find-generic-password', '-s', app.service], { encoding: 'utf8', timeout: 15_000 });
    check(left.status === 44, 'sign out removed the Keychain item');
  } finally {
    try { process.kill(server.pid, 'SIGCONT'); } catch { /* already stopped */ }
    await app.quit();
    await server.stop();
  }
}

// Opens the Settings window from the app menu, saves it and closes it with its close button.
async function settingsShot(app, name) {
  // The account menu is still closing after the notification switch.
  await sleep(700);
  let open = false;
  for (let attempt = 0; attempt < 3 && !open; attempt++) {
    app.openSettings();
    open = await until('settings', () => app.settingsOpen(), 5);
  }
  check(open, `the app menu opens the Settings window (${name})`);
  if (!open) return;
  await sleep(500);
  await app.shot(`${app.tag}-${name}-${app.appearance}`);
  app.closeSettings();
  check(await until('closed', () => !app.settingsOpen(), 10), `its close button closes the Settings window (${name})`);
}

async function emptyAndLocked(bundle, appearance) {
  const server = await startScratch({ empty: true });
  servers.add(server);
  const app = new App(bundle, { address: server.address, appearance, tag: '2' });
  console.log(`\n== ${appearance}: empty list, locked`);
  try {
    await app.launch();
    app.type(readPassword(server));
    app.submit();
    check(await until('empty', () => app.texts().includes('No sessions found')), 'a server with no sessions shows the empty state');
    await app.both('list-empty');

    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out again');
    for (let i = 0; i < 10; i++) await ownerCall(server, 'login', 'password=wrong');
    app.type(readPassword(server));
    app.submit();
    check(await until('locked', () => app.texts().includes('Too many tries. Wait 15 minutes.')), 'ten wrong tries lock sign-in and the message says so');
    await app.both('locked');
  } finally {
    await app.quit();
    await server.stop();
  }
}

async function badAddresses(bundle, appearance) {
  console.log(`\n== ${appearance}: unreachable, bad address`);
  const dead = new App(bundle, { address: `http://localhost:${await freePort()}`, appearance, tag: '3' });
  try {
    await dead.launch();
    dead.type('whatever');
    dead.submit();
    check(await until('unreachable', () => dead.texts().includes("Can't reach that server. Check the address and that GhostShell is running.")), 'a dead address shows the unreachable message');
    await dead.both('unreachable');
  } finally {
    await dead.quit();
  }
  // Plain http off loopback is refused before any request leaves the app.
  const bad = new App(bundle, { address: 'http://example.com', appearance, tag: '4' });
  try {
    await bad.launch();
    bad.type('whatever');
    bad.submit();
    check(await until('bad', () => bad.texts().includes('That is not an address GhostShell can use. Use https, or localhost on this Mac.')), 'plain http off this Mac is refused');
    await bad.both('bad-address');
  } finally {
    await bad.quit();
  }
}

// A chat waiting on an approval or a failed turn can't be had on demand from a scratch server, so a stub answers the routes the list uses.
// Its index, from apple/scripts/sidebar-fixtures.mjs, has a pinned row, a family, a routine with earlier runs, two groups (one in a project) and every mark.
async function marks(bundle, appearance) {
  console.log(`\n== ${appearance}: every status mark, sections, project, fold kept`);
  const { index, archived, rows } = marksData();
  // The login reply is held until the signing-in shot is taken.
  let hold = true;
  const held = [];
  const answer = res => res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
  const stub = http.createServer((req, res) => {
    req.resume();
    if (req.url === '/login') { if (hold) held.push(res); else answer(res); }
    else res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(req.url.startsWith('/api/pull-links') ? { links: {}, reading: false } : req.url.startsWith('/api/archived') ? { archived } : index));
  });
  await new Promise(resolve => stub.listen(0, '127.0.0.1', resolve));
  const app = new App(bundle, { address: `http://localhost:${stub.address().port}`, appearance, tag: '5', notify: true });
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('held', () => held.length > 0, 6), 'the stub holds the sign-in request while the window waits');
    await app.both('signing-in');
    hold = false;
    held.splice(0).forEach(answer);
    // Home: Routines, Pinned, Release and Ungrouped. Pinned (1), Release (4 with its family open), Ungrouped (6) and the routine are 12 rows.
    check(await until('rows', () => app.headings() === 4 && app.sessionRows().length === 12), 'Home lists four sections and 12 rows');
    const lines = () => app.sessionRows().map(([, help]) => help);
    check(lines().some(help => help.includes('Needs input')) && lines().some(help => help.includes('Failed')) && lines().some(help => help.includes('working')),
      'rows carry their marks in the hover text');
    check(app.texts().includes('Could not read the Desktop list.'), 'the index problem shows above the list');
    await app.both('list-marks');

    app.setSection(2, false);
    check(await until('folded', () => app.sessionRows().length === 8), 'folding Release hides its four rows');
    await app.quit();
    await app.launch();
    check(await until('kept', () => app.headings() === 4 && app.sessionRows().length === 8), 'the fold is still there after a relaunch');
    await app.both('fold-kept');
    app.setSection(2, true);
    check(await until('opened', () => app.sessionRows().length === 12), 'opening Release shows its rows again');

    app.pickView('Website');
    check(await until('project', () => app.headings() === 2 && lines().some(help => help.includes('Projects/web'))), 'the Website view shows Pinned and its own group, and not Release');
    await app.both('project-view');
    check(app.railOpen(), 'a pick leaves the docked rail open');
    await app.closeRail();
    check(app.projectsDot(), 'Home needs you, so the shut rail\'s button carries the waiting dot');

    // With nothing in Home waiting, its one working chat gives no dot, because the dot is for a chat that needs you.
    index.groups[0].sessions[0].children[0].state = 'idle';
    check(await until('no dot', () => !app.projectsDot()), 'a working view gives the Projects button no dot');
    await app.both('project-view-working');

    // A project with no groups and nothing pinned says "No groups yet" once. Pinned rows show in every view, so the stub drops its own first.
    index.pinned = [];
    check(await until('pinned gone', () => app.sessionRows().length === 1), 'the next poll drops the pinned row');
    app.pickView('Empty');
    const saysNoGroups = () => app.texts().split('\n').filter(line => line === 'No groups yet').length;
    check(await until('empty project', () => app.headings() === 0 && app.sessionRows().length === 0 && saysNoGroups() === 1), 'an empty project says "No groups yet" once');
    await app.both('empty-project');
    await app.closeRail();

    // Two rows wait at the start, which is the Dock count. A row that then starts waiting raises one alert and moves the count to three.
    check(app.alerts().includes('badge 2') && !app.alerts().some(line => line.startsWith('post ')), 'the first list sets the Dock count to 2 and raises no alert');
    rows[4].dot = 'awaiting';
    check(await until('needs you', () => app.alerts().includes('post mark-4 needs-you Nothing to look at'), 15), 'a row that starts waiting raises a "needs you" alert');
    check(app.alerts().includes('badge 3'), 'the Dock count moves to 3');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the stub');
  } finally {
    await app.quit();
    held.splice(0).forEach(answer);
    stub.closeAllConnections();
    stub.close();
  }
}

// The accounts, banners, context meter and passkeys all need a server that is out of usage, mid-update and so on, which a scratch server can't be.
// A stub answers them, and records every call so the Force restart question can be shown to POST nothing until it is confirmed.
// Never point these buttons at a real server: update and force restart run `npm run restart`, and a sign-in opens a browser on this Mac.
// The Settings choice is the same: it decides which sessions can message each other with no card, so only this stub ever gets the POST.
async function accountsFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: accounts, banners, context meter, passkeys, settings`);
  const now = Date.now();
  const day = 86_400_000;
  const rows = ['Fix the flaky upload test', 'Write the release notes', 'Tidy the sidebar']
    .map((title, i) => ({ id: `acct-${i}`, title, dot: i === 0 ? 'running' : undefined, state: 'idle', sortAt: now - i * 60_000, ...(i === 0 && { account: 'work' }) }));
  const work = { id: 'work', name: 'Work' };
  const personal = { id: 'personal', name: 'Personal' };
  const chrome = { state: 'elsewhere', to: personal, on: work, email: 'me@example.com' };
  const update = { show: true, kind: 'update', stage: 'idle', count: 7, restart: true, busy: 2, force: true, blocked: '',
    changes: [['Add a context meter', 1], ['Fix the sidebar jump', 2], ['Show the plan bars', 3]].map(([title, n]) => ({ title, url: `https://github.com/kulesy/ghostshell/pull/${n}` })) };
  let banners = {
    login: { visible: true, signedOut: false, endsAt: now + 3 * day, stage: 'idle', account: 'Personal', accountId: 'personal' },
    update,
    accounts: { out: { name: 'Work', text: 'Resets at 3:00 pm', at: now, to: personal }, auto: { at: now, from: work, to: personal } },
    chrome,
  };
  const limits = [
    { kind: 'session', percent: 62, resetsAt: new Date(now + 95 * 60_000).toISOString(), severity: 'normal' },
    { kind: 'weekly_all', percent: 84, resetsAt: new Date(now + 2 * day).toISOString(), severity: 'warning' },
    { kind: 'weekly_scoped', group: 'opus', scope: 'Opus', percent: 97, resetsAt: new Date(now + 2 * day).toISOString(), severity: 'critical' },
  ];
  const accounts = {
    autoSwitch: true, waiting: true, auto: banners.accounts.auto, chrome,
    accounts: [
      { id: 'work', name: 'Work', stage: 'idle', signedOut: false, endsAt: now + 20 * day, email: 'me@example.com', planType: 'Max', active: true,
        plan: { limits, at: now }, pinned: { sessions: 2, groups: 1 },
        chats: [{ id: 'acct-0', title: 'Fix the flaky upload test', state: 'working' }, { id: 'acct-1', title: 'Write the release notes', state: 'waiting' }] },
      { id: 'personal', name: 'Personal', stage: 'idle', signedOut: false, endsAt: now + 3 * day, email: 'me@home.example', planType: 'Pro', active: false,
        plan: { limits: [limits[0]], at: now }, chromeOn: 'work', pinned: { routines: 1 }, chats: [] },
      { id: 'spare', name: 'Spare', stage: 'waiting', signedOut: true, active: false, pinned: {}, chats: [] },
    ],
  };
  const context = detail => ({ source: 'process', total: 84_000, window: 200_000, autoCompactAt: 160_000, model: 'claude-opus-4-5',
    ...(detail === 'full' ? { categories: [{ id: 'sys', name: 'System prompt', tokens: 3200 }, { id: 'tools', name: 'Tools', tokens: 14_800 }, { id: 'msgs', name: 'Messages', tokens: 66_000 }],
      free: { name: 'Free space', tokens: 116_000 }, buffer: { name: 'Autocompact buffer', tokens: 40_000 } } : {}) });
  const passkeys = { available: true, passkeys: [
    { id: 'pk-1', device: 'MacBook Pro, Safari', rpId: 'localhost', created: new Date(now - 40 * day).toISOString(), used: new Date(now - 2 * day).toISOString() },
    { id: 'pk-2', device: 'iPhone, Safari', rpId: 'localhost', created: new Date(now - 9 * day).toISOString() },
  ] };
  const settings = settingsFixture();
  const calls = [];
  const send = (res, body) => res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  const stub = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', chunk => chunks.push(chunk));
    req.on('end', () => {
      const { pathname } = new URL(req.url, 'http://stub');
      if (req.method === 'POST') calls.push(pathname);
      if (pathname === '/login') return res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
      if (pathname === '/api/accounts') return send(res, accounts);
      if (pathname === '/api/accounts/plan') return send(res, accounts);
      if (pathname === '/api/banners') return send(res, banners);
      if (pathname === '/api/banners/force-restart') return send(res, { ...banners, update: { ...update, stage: 'restarting', busy: 3, jobs: ['Write the release notes'] } });
      if (pathname === '/api/passkeys') return send(res, passkeys);
      if (pathname === '/api/settings') return settings.handle(req, Buffer.concat(chunks).toString(), res);
      // Only the first chat has a process, since the sidebar's order decides which chat the second row is.
      const mcp = mcpAnswer(pathname, Buffer.concat(chunks), ['acct-1', 'acct-2']);
      if (mcp) return sendMcp(res, mcp);
      if (pathname.endsWith('/context')) return send(res, context(JSON.parse(Buffer.concat(chunks).toString() || '{}').detail));
      if (pathname.endsWith('/plan')) return send(res, { limits });
      // The same mode, model and effort as the page's shot of this chat, so the row under the box is laid against it with its real words.
      if (pathname.endsWith('/events')) {
        openEvents(res);
        return void res.write(`event: status\ndata: ${JSON.stringify({ state: 'idle', running: true, model: 'claude-sonnet-5-6', effort: 'high', mode: 'manual', live: '' })}\n\n`);
      }
      return send(res, { ungrouped: rows, features: { sendReach: true, accountPins: true, accounts: true } });
    });
  });
  const app = await appOn(stub, bundle, appearance, '6');
  const sees = text => app.texts().includes(text);
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.rows() === rows.length), 'the stub list shows its sessions');

    const titles = ["sign-in ends in 3 days", 'Work is out of usage', 'Switched to Personal', 'Chrome is still on Work', '7 merged changes are waiting'];
    check(await until('banners', () => titles.every(sees), 20), 'each banner shows its title');
    await app.both('banners');

    // The banners are read every 15 seconds, so the four others are taken off and the update one is left to press.
    banners = { update };
    check(await until('only update', () => !sees('Work is out of usage') && sees('7 merged changes are waiting'), 30), 'the banners that are gone leave the sidebar');
    check(app.press('Force restart'), 'the update banner has a Force restart button');
    check(await until('question', () => sees('2 running chats will be cut.'), 10), 'Force restart asks what it will cut');
    await app.both('force-question');
    check(app.press('Cancel'), 'Cancel is on the question');
    await sleep(1500);
    check(!calls.includes('/api/banners/force-restart'), 'Cancel sends no restart');
    check(app.press('Force restart') && await until('question again', () => sees('2 running chats will be cut.'), 10), 'Force restart asks again');
    check(app.press('Force restart', { last: true }), 'the question has a Force restart button');
    check(await until('posted', () => calls.filter(call => call === '/api/banners/force-restart').length === 1, 10), 'confirming sends one restart');
    await sleep(1500);
    check(calls.filter(call => call === '/api/banners/force-restart').length === 1, 'the restart is sent once');
    check(sees('Restarting once 2 running chats finish and the background work in “Write the release notes” ends.'), 'the banner names the chat whose background work it waits for');
    await app.both('restarting');

    check(app.menu('View', 'Accounts'), 'the View menu has Accounts');
    check(await until('accounts', () => ['Running chats', 'Spare', 'Personal'].every(sees), 15), 'the Accounts screen shows each account');
    check(sees('Signed out') && sees('Active'), 'the Accounts screen says which is active and which is signed out');
    await app.both('accounts');

    check(app.menu('View', 'Passkeys'), 'the View menu has Passkeys');
    check(await until('passkeys', () => sees('MacBook Pro, Safari') && sees('iPhone, Safari'), 15), 'the Passkeys screen lists each passkey');
    await app.both('passkeys');

    // Settings has no View menu item, so it opens from the account menu. Opening it and looking at it posts nothing.
    check(app.accountMenuItems().slice(0, 3).join().match(/Accounts.*Passkeys.*Settings/), 'the account menu lists Settings after Passkeys');
    check(app.pick(['Account', 'account'], 'Settings'), 'the account menu opens Settings');
    check(await until('settings', () => sees('Choose which messages a session can send without asking you.') && ['Its own family', 'Its own project', 'Any session'].every(name => app.findAll(node => node.role === 'AXButton' && app.label(node)?.startsWith(name)).length > 0), 15), 'the Settings screen shows the three choices');
    check(!calls.includes('/api/settings'), 'loading Settings posts nothing');
    await app.both('settings');
    check(app.press('Its own project', { prefix: true }), 'the Its own project row can be pressed');
    check(await until('saved', () => sees('Saved.'), 10), 'choosing a row saves it and says so');
    check(calls.filter(call => call === '/api/settings').length === 1 && settings.state.sendReach === 'project', 'the choice is posted once, to the stub');
    await app.both('settings-saved');

    // The stub holds the next save, so the screen shows the tapped row and says Saving until the answer comes.
    settings.state.mode = 'hold';
    check(app.press('Its own family', { prefix: true }), 'the Its own family row can be pressed');
    check(await until('saving', () => sees('Saving'), 10), 'a choice the server has not answered says Saving');
    await app.both('settings-saving');
    settings.state.mode = 'ok';
    settings.release();
    check(await until('saved again', () => sees('Saved.'), 10), 'the held save lands and says Saved.');

    // A refused save puts the row back and shows the server's words.
    settings.state.mode = 'refuse';
    check(app.press('Any session', { prefix: true }), 'the Any session row can be pressed');
    check(await until('refused', () => sees('That choice is not allowed.'), 10), 'a refused save shows the refusal');
    await app.both('settings-refused');

    // Leaving Settings and coming back loads it again, against a server that answers 500.
    settings.state.mode = 'loadfail';
    app.chooseFirstRow();
    check(app.pick(['Account', 'account'], 'Settings'), 'the account menu opens Settings again');
    check(await until('load failed', () => sees('Could not load the settings: The server answered with an error (500). Try again.'), 15), 'a failed load says so');
    await app.both('settings-load-failed');
    settings.state.mode = 'ok';

    app.chooseFirstRow();
    check(await until('meter', () => app.hasButton('Context: 84,000 of 200,000 tokens, 42% used'), 15), 'choosing a session shows the context meter');
    await app.both('meter');

    // Under the box the row reads the account, the model and effort and then the ring, which sits below the message box.
    const row = () => {
      const [label, model, ring, box] = [app.find(node => node.desc === 'Account: Work'), app.buttonsLike(MODEL_BUTTON)[0], app.buttonsLike('Context:')[0], app.composerBox()];
      return { label, model, ring, box };
    };
    const centre = node => node.pos[1] + node.size[1] / 2;
    const checkRow = name => {
      const { label, model, ring, box } = row();
      check(!!label && !!model && label.size[0] > 0 && label.pos[0] + label.size[0] <= model.pos[0] + 1 && Math.abs(centre(label) - centre(model)) < 10, `the account label shows beside the model, before it, at the ${name} size`);
      check(!!model && !!ring && !!box && ring.pos[0] >= model.pos[0] + model.size[0] - 1 && ring.pos[1] >= box.pos[1] + box.size[1], `the ring sits right of the model button and below the message box at the ${name} size`);
    };
    app.resize(DEFAULT_SIZE);
    await sleep(700);
    checkRow('default');
    check(app.buttonMenuItems(MODEL_BUTTON).includes('Account'), 'the model menu has an Account item');
    app.closeMenu();
    await sleep(400);

    // A popover can close when the window is resized, so each size opens its own.
    for (const [name, size] of [['default', DEFAULT_SIZE], ['min', MIN_SIZE]]) {
      app.resize(size);
      await sleep(700);
      checkRow(name);
      check(app.press('Context:', { prefix: true }), `the meter opens its popover at the ${name} size`);
      // The section titles are headings, which the list of texts leaves out.
      const mcpShown = () => sees('MCP servers') || app.hasHeading('MCP servers');
      const shown = () => (sees('Plan usage') || app.hasHeading('Plan usage')) && sees('Messages') && mcpShown();
      // On macOS 27.2 the first press at the default size leaves the popover shut, for a reason not yet found, so it is pressed once more.
      if (!(await until('popover', shown, 5))) app.press('Context:', { prefix: true });
      check(await until('popover', shown, 10), `the popover shows the parts and the plan at the ${name} size`);
      await app.shot(`${app.tag}-meter-popover-${appearance}-${name}`);
      check(sees('Needs sign-in') && sees('Starting') && sees('Off'), `the popover lists each server with its state at the ${name} size`);
      check(app.press('Reload calendar'), `a server's Reload button presses at the ${name} size`);
      check(await until('refused reload', () => sees('Could not reload calendar.'), 10), `a refused reload says why under its server at the ${name} size`);
      await app.shot(`${app.tag}-mcp-failed-${appearance}-${name}`);
      check(app.press('Reload notes'), `the notes server's Reload button presses at the ${name} size`);
      // The held reload answers after HOLD_MS, so the state is read and shot straight away.
      // The busy button keeps its "Reload notes" name, as the page's aria-label does, and the runner lists it as a busy indicator (Swift run 52732136331).
      const reloading = () => app.findAll(node => node.role === 'AXBusyIndicator' && node.desc === 'Reload notes');
      const saysReloading = await until('reloading', () => reloading().length > 0, 4);
      if (!saysReloading) console.log(app.findAll(node => [node.desc, node.title, node.value, node.help].some(text => /reload|notes/i.test(String(text ?? '')))).map(node => `${node.role} | ${node.desc ?? ''} | ${node.title ?? ''} | ${node.value ?? ''} | ${node.enabled}`).join('\n'));
      check(saysReloading, `a server being reloaded says so at the ${name} size`);
      await app.shot(`${app.tag}-mcp-reloading-${appearance}-${name}`);
      // AXCancel leaves this popover open, so the real Escape key closes it.
      await app.keysQuiet('escape');
      check(await until('popover closed', () => !mcpShown(), 5), `Escape closes the popover at the ${name} size`);
      // The held reload answers on its own, so the next size starts with every button free.
      await sleep(HOLD_MS + 1000);
    }
    app.resize(DEFAULT_SIZE);
    await sleep(700);
    check(app.chooseRow(1), 'the second chat has no process');
    check(await until('meter of the idle chat', () => app.hasButtonLike('Context:'), 15), 'the idle chat shows its meter');
    app.press('Context:', { prefix: true });
    check(await until('not running', () => sees('This chat is not running. Its servers load fresh when it next starts.'), 10), 'a chat with no process says its servers load when it next starts');
    await app.shot(`${app.tag}-mcp-not-running-${appearance}-default`);
    await app.keysQuiet('escape');
    await sleep(500);

    // The same two screens with nothing on them. Passkeys is opened first so the Accounts screen is built afresh.
    accounts.accounts = [];
    passkeys.passkeys = [];
    check(app.menu('View', 'Passkeys'), 'the View menu has Passkeys again');
    check(await until('no passkeys', () => sees('No passkeys added yet.'), 20), 'the Passkeys screen says none are added');
    await app.both('passkeys-empty');
    check(app.menu('View', 'Accounts'), 'the View menu has Accounts again');
    check(await until('no accounts', () => !sees('Spare') && sees('Add an account'), 30), 'the Accounts screen leaves the account list out when there are none');
    await app.both('accounts-empty');
  } finally {
    await app.quit();
    stub.closeAllConnections();
    stub.close();
  }
}

// One banner at a time, from the banner fixtures the page's banner sets read too: an account that is signed out, a sign-in that waits on the Mac or failed, and an update held by the quiet window or under way.
async function bannerStatesFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: sidebar banners, signed out, sign-in waiting and failed, update blocked and updating`);
  const rows = ['Fix the flaky upload test', 'Write the release notes', 'Tidy the sidebar'].map((title, i) => ({ id: `banner-${i}`, title, state: 'idle', sortAt: Date.now() - i * 60_000 }));
  const withBanner = async (name, work) => {
    const send = (res, body) => res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
    const stub = http.createServer((req, res) => {
      req.resume();
      req.on('end', () => {
        const { pathname } = new URL(req.url, 'http://stub');
        if (pathname === '/login') return res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
        if (pathname === '/api/banners') return send(res, bannerState(name));
        return send(res, { ungrouped: rows, features: { sendReach: true, accountPins: true, accounts: true } });
      });
    });
    const app = await appOn(stub, bundle, appearance, '6');
    try {
      await app.launch();
      app.type('whatever');
      app.submit();
      check(await until(`${name} rows`, () => app.rows() === rows.length), `the ${name} stub shows its sessions`);
      check(await until(`${name} banner`, () => app.texts().includes(BANNER_STATES[name].text), 20), `the ${name} banner says its words`);
      await work(app);
    } finally {
      await app.quit();
      stub.closeAllConnections();
      stub.close();
    }
  };
  await withBanner('signedout', app => app.both('banner-signed-out'));
  await withBanner('waiting', app => app.both('banner-sign-in-waiting'));
  await withBanner('failed', app => app.both('banner-sign-in-failed'));
  await withBanner('blocked', app => app.both('banner-update-blocked'));
  await withBanner('updating', app => app.both('banner-updating'));
}

// The Accounts and Passkeys screens in the variants the page's account sets stage: out of usage, the same account, a failed and a signed out account, Chrome closed, a refused rename, a list that loads slowly or fails, and the remove question.
async function accountStatesFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: account states, Chrome closed, rename, loading, passkey remove`);
  const withStub = async (variant, work, signIn = signInToChatStub) => {
    const stub = await startAccountsStub(variant);
    const app = new App(bundle, { address: stub.address, appearance, tag: '6' });
    try {
      await signIn(app, stub);
      await work(app, text => app.texts().includes(text));
    } finally {
      await app.quit();
      stub.stop();
    }
  };
  await withStub('rows', async (app, sees) => {
    check(app.menu('View', 'Accounts'), 'the View menu has Accounts');
    check(await until('account rows', () => sees('Out of usage: Resets at 3:00 pm') && sees('Old'), 20), 'the Accounts screen shows the out of usage and signed out rows');
    check(sees('This is the same Claude account as Work. The browser approved the sign-in page with the account it already had. Sign in again and approve it with a different account.'), 'the same account row says so');
    check(sees('The sign-in page was closed before it finished.'), 'the failed sign-in shows its problem');
    await app.both('accounts-states');
  });
  await withStub('chrome', async (app, sees) => {
    check(await until('chrome banner', () => sees(CHROME_CLOSED), 20), 'the Chrome closed banner says to check Chrome');
    await app.both('banner-chrome-closed');
  });
  await withStub('rename', async (app, sees) => {
    check(app.menu('View', 'Accounts'), 'the View menu has Accounts');
    check(await until('accounts', () => sees('Personal'), 20), 'the Accounts screen shows the accounts');
    check(app.press('Rename Work', { prefix: true }), 'the Work row has a Rename button');
    await sleep(600);
    await app.both('accounts-rename');
    // The page's box has no Save button, so Return sends it.
    check(app.replaceField('Work', 'Personal') && app.submit(), 'a name is typed and sent');
    check(await until('refused', () => sees(RENAME_REFUSED), 10), 'a refused rename shows the server words');
    await app.both('accounts-rename-refused');
  });
  await withStub('loading', async (app, sees) => {
    check(app.menu('View', 'Accounts'), 'the View menu has Accounts');
    check(await until('loading', () => sees('Loading accounts'), 20), 'a list that has not answered says Loading accounts');
    await app.both('accounts-loading');
  });
  await withStub('loadfail', async (app, sees) => {
    check(app.menu('View', 'Accounts'), 'the View menu has Accounts');
    check(await until('load failed', () => sees('Could not load the accounts: The server answered with an error (500). Try again.'), 20), 'a failed load says so');
    await app.both('accounts-load-failed');
  });
  await withStub('passkeys', async (app, sees) => {
    check(app.menu('View', 'Passkeys'), 'the View menu has Passkeys');
    check(await until('passkeys', () => sees('iPhone, Safari'), 20), 'the Passkeys screen lists each passkey');
    check(app.press('Remove the passkey for iPhone', { prefix: true }), 'a passkey has a Remove button');
    check(await until('question', () => sees('Remove this passkey?'), 10), 'Remove asks first');
    await app.both('passkey-remove-question');
  });
  await withStub('listfail', async (app, sees) => {
    check(await until('list failed', () => sees(`Could not load sessions: ${LIST_FAILED}`), 20), 'a list that cannot load prints the server words in its place');
    await app.both('list-load-failed');
  }, async app => {
    await app.launch();
    app.type('whatever');
    app.submit();
  });
}

// Organising from the sidebar: a new group, a row's menu, a rename field, a selection of three, a move into the group, and deleting the group.
async function organiseFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: organise sessions, groups and selections`);
  const server = await startScratch();
  servers.add(server);
  const app = new App(bundle, { address: server.address, appearance, tag: '8' });
  try {
    await app.launch();
    app.type(readPassword(server));
    app.submit();
    check(await until('rows', () => app.sessionRows().length === 8), 'signing in shows the 8 seeded sessions') || app.printSidebar();
    const before = app.headings();

    check(app.pick(['New session or group', 'add'], 'New group'), 'the + menu in the sidebar header has New group');
    // The inline name field is a text field in the list. The search field sits above it.
    const nameField = () => app.find(node => node.role === 'AXTextField' && node.path.slice(0, 4).join() === '0,0,0,5');
    const naming = () => nameField();
    check(await until('field', () => !!naming()), 'New group asks for a name in a field at the top of the list');
    check(app.set(naming(), 'AXValue', 'Release work'), 'the field takes the name');
    await app.both('new-group-sheet');
    check(app.enter(), 'Return saves the name');
    check(await until('made', () => app.headings() === before + 1 && !naming()), 'the new group shows as a heading straight away');

    const items = app.menuItems('row', 0);
    console.log('row menu:', items.join(' | '));
    check(['Rename', 'Move to', 'Pin', 'Archive'].every(name => items.some(item => item.startsWith(name))), 'a session row menu offers rename, move, pin and archive');
    check(await until('rename menu', () => app.rowMenu('row', 0, 'Rename\u2026'), 10), 'Rename is pressed in the row menu');
    check(await until('rename', () => !!nameField()?.value), 'Rename turns the row into a field holding the title');
    await app.both('rename-field');
    check(app.enter() && await until('closed', () => !nameField()), 'Return with the title unchanged closes the rename field');

    check(await app.selectRows(0, 1, 2) && await until('selected', () => app.selectedCount() === 3), 'three rows can be selected together');
    await app.both('multi-selection');
    const bulk = app.menuItems('row', 1);
    console.log('selection menu:', bulk.join(' | '));
    check(bulk.some(item => item.startsWith('Archive 3 sessions')), 'a row inside the selection offers the bulk archive');

    check(app.rowMenu('row', 1, 'Move to') && await until('choice', () => !!app.findChoice('Release work')) && app.act(app.findChoice('Release work')), 'Move to Release work is pressed in the selection menu, from the list it opens');
    check(await until('moved', () => app.sessionRows().length === 8 && app.headings() === before + 1), 'moving three rows into the group keeps all eight rows');
    await app.both('moved-into-group');

    check(app.rowMenu('heading', 'Release work', 'Delete group'), 'Delete group is pressed in the heading menu');
    check(await until('ask', () => app.texts().includes('3 sessions become ungrouped')), 'Delete group asks first, naming the group and its three sessions');
    await app.both('delete-group-confirm');
    check(app.press('Delete group'), 'the question is confirmed');
    check(await until('gone', () => app.headings() === before && !app.texts().includes('Release work')), 'the group is gone and its sessions stay');
    await app.both('after-delete');

    check(app.openRail() && !!app.press('New project'), 'the Projects rail offers New project');
    await app.closeRail();
    app.signOutFromMenu();
  } finally {
    await app.quit();
    await server.stop();
  }
}

// The search dialog, against the sidebar stub the page's shots use. It is drawn over the whole window, so the default and the smallest window are both shot.
// The stub accepts an archive and records it, so Shift+Return on an archived hit is shown to POST the unarchive.
async function searchFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: the search dialog`);
  const stub = await startSidebarStub();
  const app = new App(bundle, { address: stub.address, appearance, tag: '14' });
  const closed = () => until('closed', () => !app.searchField(), 10);
  // Opens the dialog with Cmd+F, which works whatever has the focus, then waits for the field.
  const findWithKeys = async () => (await app.keys('cmd-f'), await until('open', () => !!app.searchField(), 10));
  const query = async text => { app.focusField(); return app.set(app.searchField(), 'AXValue', text); };
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.sessionRows().length > 0), 'signing in lists the stub sessions');

    check(app.openSearch(), 'the Search button opens the dialog');
    check(await until('recents', () => app.hits().length > 0), 'opened empty, the dialog lists Recents, Projects and Actions');
    check(app.hasLine('Change type') && app.hasLine('Open') && !app.hasLine('Unarchive'), 'the footer says Close, Change type and Open, and Unarchive only for an archived hit');
    await app.both('find-empty');

    await query('release');
    check(await until('hits', () => app.hasHit('Ship the release')), 'a query lists the sessions that match it');
    check(await until('selected', () => app.selectedHit() === 0), 'the first hit is selected') || app.printHits();
    await app.both('find-results');

    await query('zzzz');
    check(await until('none', () => app.hits().length === 0 && app.hasLine('Nothing matches.')), 'a query with no match says "Nothing matches."');
    await app.both('find-none');

    check(app.chip('Archived'), 'the Archived chip is pressed');
    await query('release');
    check(await until('archived', () => app.hasHit('Old release rehearsal') && app.selectedHit() === 0 && app.hasLine('Unarchive')), 'an archived hit is found under Archived and the footer offers Unarchive') || app.printHits();
    await app.both('find-archived');
    await app.keys('escape');
    check(await closed(), 'Esc closes the dialog');

    // Real key events, so the shortcuts are tried the way a person would press them.
    check(await findWithKeys(), 'Cmd+F opens the dialog');
    check(app.chip('Projects'), 'the Projects chip is pressed');
    await query('website');
    check(await until('project', () => app.hasHit('Website')), 'a project is found by name');
    app.focusField();
    await app.keys('return');
    check(await closed(), 'Return on a project closes the dialog');
    check(await until('project view', () => app.headings() === 2 && app.sessionRows().length === 2), 'choosing the project shows Pinned and its own group only') || console.log(`     ${JSON.stringify(app.outline())}`);

    check(await findWithKeys(), 'Cmd+F opens the dialog again');
    check(app.chip('Groups'), 'the Groups chip is pressed');
    await query('release');
    check(await until('group', () => app.hasHit('Release')), 'a group is found by name');
    app.focusField();
    await app.keys('return');
    check(await closed(), 'Return on a group closes the dialog');

    check(await findWithKeys(), 'Cmd+F opens the dialog for an archived session');
    check(app.chip('Archived'), 'the Archived chip is pressed again');
    await query('rehearsal');
    check(await until('archived', () => app.hasHit('Old release rehearsal') && app.selectedHit() === 0), 'an archived session is found') || app.printHits();
    app.focusField();
    await app.keys('return');
    check(await closed(), 'Return on an archived session closes the dialog');

    check(await findWithKeys(), 'Cmd+F opens the dialog to unarchive');
    check(app.chip('Archived'), 'the Archived chip is pressed a third time');
    await query('rehearsal');
    check(await until('archived', () => app.selectedHit() === 0 && app.hasLine('Unarchive')), 'the archived hit is selected') || app.printHits();
    app.focusField();
    await app.keys('shift-return');
    check(await until('unarchived', () => stub.calls.some(call => call.includes('arch-1') && call.includes('false')), 10), 'Shift+Return posts the unarchive');
    check(await until('gone', () => !app.hasHit('Old release rehearsal')), 'the unarchived hit leaves the list');
    await app.keys('escape');
    check(await closed(), 'Esc closes the dialog again');
    app.signOutFromMenu();
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The routine and scheduled screens against a stub with fixed data: a heading with only idle routines, a loose idle routine, a routine with a run,
// a pending and a skipped scheduled session. Every write is recorded and refused, so no real routine is made, changed, started or deleted.
// Never point this at a real server: a Run now there starts a real session.
async function routinesFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: routines, scheduled sessions, idle routine rows, a refused save`);
  const { server: stub, writes } = routinesStub();
  const app = await appOn(stub, bundle, appearance, '9');
  const sees = text => app.texts().includes(text);
  // An idle or scheduled row is one button named "<title>, <its line>".
  const hasRow = title => app.hasButtonLike(`${title}, `);
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    // Home: Scheduled, Routines, Release and Ungrouped. The idle rows are plain buttons, so they are read by name.
    check(await until('home', () => app.headings() >= 4 && hasRow('Weekly report') && hasRow('Old backup')), 'Home lists the idle routines under Routines');
    // Scheduled loads on its own fetch, so it can land after the routines.
    check(await until('scheduled', () => hasRow('Draft the release notes') && hasRow('Rotate the keys') && !hasRow('Archive the old logs')), 'Scheduled lists the pending and skipped sessions and not the started one');
    await app.both('sidebar-routines');

    // Delete from a routine's run row asks over the sidebar, as the page does, and Cancel sends nothing.
    // The run row is found by its routine's title, because the Scheduled rows above it are not plain buttons either.
    const under = (node, kid) => kid.path.length > node.path.length && kid.path.slice(0, node.path.length).join() === node.path.join();
    const run = app.sessionRowNodes().findIndex(node => app.findAll(kid => under(node, kid) && [kid.value, kid.desc, kid.help].some(text => typeof text === 'string' && text.includes('Nightly check'))).length > 0);
    check(run >= 0 && app.rowMenu('row', run, 'Delete'), 'Delete is pressed in a routine run row\'s menu');
    check(await until('delete question', () => app.hasText('It stops running.')), 'Delete asks in place and names what goes');
    check(app.press('Cancel'), 'the question is cancelled');
    await sleep(500);
    check(writes.length === 0, 'cancelling the question sends no call');

    // A routine in a project shows in that project's view, above Pinned. The view is set in the defaults and the app relaunched, which also leaves the rail shut.
    await app.quit();
    spawnSync('defaults', ['write', app.suite, 'sidebar.project', 'web'], { stdio: 'ignore', timeout: 10_000 });
    await app.launch();
    check(await until('project routines', () => app.headings() === 3 && !hasRow('Weekly report')), 'the Website view lists Routines, Pinned and Launch');
    check(!hasRow('Old backup') && !hasRow('Weekly report'), 'the Website view leaves out the routines that have no project');
    await app.both('project-routines');
    await app.quit();
    spawnSync('defaults', ['delete', app.suite, 'sidebar.project'], { stdio: 'ignore', timeout: 10_000 });
    await app.launch();
    check(await until('home again', () => hasRow('Weekly report') && hasRow('Old backup')), 'Home lists its routines again');

    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    check(await until('routines', () => sees('Weekdays at 07:30') && sees('Off')), 'the Routines page lists the routines');
    await app.both('routines-list');
    // https://github.com/kulesy/ghostshell/issues/229: a List in the detail pane made the window drop the sidebar header and footer. Both have to stay with rows showing.
    check(app.popupShown(app.projectsToggle()) && app.popupShown(app.accountPopup()), 'the sidebar keeps its header and footer beside the Routines list');

    check(app.press('Weekly report', { prefix: true }), 'an idle routine in the sidebar can be pressed');
    check(await until('form', () => sees('The full path of the folder each run starts in.')), 'the routine form opens');
    await sleep(1200);
    await app.both('routine-form');

    check(app.press('Save'), 'Save is in the toolbar');
    check(await until('back', () => !sees('The full path of the folder each run starts in.') && sees('Weekdays at 07:30')), 'saving with nothing changed goes back to the list');
    await sleep(1000);
    check(writes.length === 0, 'saving with nothing changed makes no call');

    check(app.press('Weekly report', { prefix: true }) && await until('form again', () => sees('The full path of the folder each run starts in.')), 'the routine form opens again');
    await sleep(1000);
    check(app.replaceField('Weekly report', 'Weekly report, Mondays'), 'the title can be changed');
    check(app.press('Save'), 'Save is in the toolbar again');
    check(await until('refused', () => sees('Use five fields, such as 30 7 * * 1-5.')), 'a refused save shows the server\'s message on the field');
    check(writes.length === 1 && writes[0].method === 'PATCH' && Object.keys(writes[0].body).join() === 'title', 'the save sent only the title and not the schedule');
    await sleep(500);
    await app.both('routine-refused');
    check(app.press('Cancel'), 'Cancel is in the toolbar');

    check(app.press('Scheduled'), 'Scheduled is a link in the sidebar footer');
    check(await until('scheduled', () => sees('Archive the old logs')), 'the Scheduled page lists the sessions');
    await app.both('scheduled-list');
    check(app.popupShown(app.projectsToggle()) && app.popupShown(app.accountPopup()), 'the sidebar keeps its header and footer beside the Scheduled list');

    check(app.press('Quarterly review', { prefix: true }), 'a pending row in the sidebar can be pressed');
    check(await until('scheduled form', () => sees('The session is called this.')), 'the scheduled form opens');
    await sleep(1000);
    await app.both('scheduled-form');
    check(app.press('Save') && await until('scheduled back', () => !sees('The session is called this.')), 'saving a scheduled session with nothing changed goes back');
    await sleep(1000);
    check(writes.length === 1, 'saving a scheduled session with nothing changed makes no call');

    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the routines stub');
  } finally {
    await app.quit();
    stub.closeAllConnections();
    stub.close();
  }
}

// The Routines and Scheduled pages with nothing on them, from a stub that serves no routines and no scheduled sessions.
async function routinesEmptyFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: routines and scheduled sessions, empty`);
  const { server: stub } = routinesStub({ empty: true });
  const app = await appOn(stub, bundle, appearance, '9');
  const sees = text => app.texts().includes(text);
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('sidebar', () => app.rows() >= 1), 'the empty stub still lists its sessions');
    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    check(await until('no routines', () => sees('No routines yet.'), 20), 'the Routines page says there are none');
    await app.both('routines-empty');
    check(app.press('Scheduled'), 'Scheduled is a link in the sidebar footer');
    check(await until('no scheduled', () => sees('No scheduled sessions.'), 20), 'the Scheduled page says there are none');
    await app.both('scheduled-empty');
  } finally {
    await app.quit();
    stub.closeAllConnections();
    stub.close();
  }
}

// The routines stub's other states, each from a stub of its own so the shots above keep their data: notes on the rows, the server's problem line,
// a failed and a slow load, a server without routineEdits and a long title. The page shots of the same names read the same stub variants.
async function routinesStatesFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: routines and scheduled sessions, notes, problems, failed and slow loads, read only, long title`);
  const withRoutines = async (variant, work) => {
    const { server: stub } = routinesStub({ variant });
    const app = await appOn(stub, bundle, appearance, '9');
    const sees = text => app.texts().includes(text);
    try {
      await app.launch();
      app.type('whatever');
      app.submit();
      check(await until(`${variant} sidebar`, () => app.rows() >= 1), `the ${variant} stub lists its sessions`);
      await work(app, sees);
    } finally {
      await app.quit();
      stub.closeAllConnections();
      stub.close();
    }
  };
  await withRoutines('notes', async (app, sees) => {
    check(await until('notes rows', () => app.headings() >= 2 && app.hasButtonLike('Send the invoices, ')), 'Home lists the pending scheduled session that has a retry');
    await sleep(1000);
    await app.both('sidebar-routine-notes');
    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    check(await until('routine notes', () => sees('The last try said') && sees('Skipped the run due') && sees('The last run did not start') && sees('Running')), 'the Routines page shows the retry, skip and failed-start notes and the running mark');
    await app.both('routines-notes');
    check(app.press('Scheduled'), 'Scheduled is a link in the sidebar footer');
    check(await until('scheduled notes', () => sees('Close the sprint') && sees('The prompt is empty.') && sees('The last try said')), 'the Scheduled page shows the retry and problem notes and a started entry with no session');
    await app.both('scheduled-notes');
  });
  await withRoutines('problem', async (app, sees) => {
    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    check(await until('routines problem', () => sees('routines.json could not be read.')), 'the Routines page shows the server\'s problem line');
    await app.both('routines-problem');
    check(app.press('Scheduled'), 'Scheduled is a link in the sidebar footer');
    check(await until('scheduled problem', () => sees('scheduled.json could not be read.')), 'the Scheduled page shows the server\'s problem line');
    await app.both('scheduled-problem');
  });
  // The stub refuses a save with a message and no field problems, so the notice shows after the last field. The form scrolls to its foot to show it.
  await withRoutines('notice', async (app, sees) => {
    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    check(await until('routines', () => sees('Weekdays at 07:30')), 'the Routines page lists the routines');
    check(app.press('Weekly report', { prefix: true }) && await until('form', () => sees('The full path of the folder each run starts in.')), 'the routine form opens');
    await sleep(1000);
    check(app.replaceField('Weekly report', 'Weekly report, Mondays'), 'the title can be changed');
    check(app.press('Save'), 'Save is in the toolbar');
    check(await until('notice', () => sees('The server could not save that right now.')), 'a refused save with no field problems shows the server\'s message as a notice');
    app.scrollChat(1);
    await sleep(800);
    await app.both('routine-notice');
  });
  await withRoutines('failing', async (app, sees) => {
    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    check(await until('routines failed', () => sees('Could not load routines')), 'the Routines page says it could not load');
    await app.both('routines-failed');
    check(app.press('Scheduled'), 'Scheduled is a link in the sidebar footer');
    check(await until('scheduled failed', () => sees('Could not load scheduled sessions')), 'the Scheduled page says it could not load');
    await app.both('scheduled-failed');
  });
  await withRoutines('loading', async (app, sees) => {
    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    await sleep(1500);
    check(!sees('No routines yet.') && !sees('Could not load routines'), 'the Routines page is still waiting for its list');
    await app.both('routines-loading');
  });
  // Leaving Routines cancels its held request and the store keeps that as a failure, so Scheduled loads on an app of its own.
  await withRoutines('loading', async (app, sees) => {
    check(app.press('Scheduled'), 'Scheduled is a link in the sidebar footer');
    await sleep(1500);
    check(!sees('No scheduled sessions.') && !sees('Could not load scheduled sessions'), 'the Scheduled page is still waiting for its list');
    await app.both('scheduled-loading');
  });
  await withRoutines('readonly', async (app, sees) => {
    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    check(await until('routines read only', () => sees('Routines are listed here once they are in routines.json')), 'a server without routineEdits says where routines come from');
    await app.both('routines-readonly');
  });
  await withRoutines('long', async (app, sees) => {
    check(app.press('Routines'), 'Routines is a link in the sidebar footer');
    check(await until('long title', () => sees('Never run')), 'the Routines page lists the routine with the long title');
    await app.both('routines-long-title');
  });
}

async function filesFlow(bundle, appearance) {
  const stub = await startFilesStub();
  console.log(`\n== ${appearance}: linked files and pictures`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '10' });
  // The Mac's file panel fills the chat pane, so it is closed before the next link in the chat can be pressed.
  let panel = false;
  const follow = async link => {
    if (panel) { app.press('Close panel'); await sleep(600); panel = false; }
    // A link in a row the thread has not drawn is not in the tree, so the thread is stepped from the top to the end until the link shows.
    let at = -1;
    const found = await until(link, () => app.clickLink(link) || (app.scrollChat(Math.min(1, (at += 1) * 0.1)), false), 20);
    panel = found;
    return found;
  };
  const opens = async (what, link, shown, seconds = 20) => {
    check(await follow(link), `${what} has a link`);
    return check(await until(what, () => app.hasText(shown), seconds), `${what} opens`);
  };
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.rows() === stub.rows.length), 'the files stub lists its chat');
    // A reply with Markdown images: one draws inline, a refused path and an https image stay links.
    await openChat(app, stub, 'pictures');
    check(await until('pictures chat', () => app.hasText('That is the whole flow.'), 20), 'the pictures chat shows its last line');
    await sleep(1500);
    await app.both('inline-pictures');
    check(app.press('Upload flow diagram'), 'the inline picture is a button');
    check(await until('inline viewer', () => app.hasButton('Close'), 15), 'an inline picture opens the viewer');
    await sleep(800);
    check(!app.hasButton('Next image'), 'the viewer leaves out the refused picture');
    await app.shot(`10-inline-picture-viewer-${appearance}`);
    check(app.press('Close'), 'the inline picture\'s viewer has a Close button');
    check(await until('inline viewer closed', () => !app.hasButton('Close'), 10), 'Close closes the inline picture\'s viewer');

    await openChat(app, stub, 'files');
    check(await until('chat', () => app.hasText('All five match the notes.'), 20), 'the files chat shows its last message');
    await sleep(1200);

    // The tool result's pictures sit at the end of the chat, and the last tile reads "+2".
    await app.shot(`10-tool-tiles-${appearance}`);
    check(app.clickTile(0), 'the first tool tile is there');
    check(await until('viewer', () => app.hasText('3 of 7'), 15), 'a tool tile opens the viewer on the whole chat\'s pictures');
    await sleep(800);
    await app.both('viewer-tool');
    const pan = async () => {
      check(app.press('Actual size'), 'the viewer has an Actual size button');
      await sleep(400);
      await app.keys('end', 'right');
      await sleep(600);
    };
    await pan();
    await app.both('viewer-zoomed', async () => {
      check(app.press('Fit to screen'), 'the small viewer has a Fit to screen button');
      await sleep(400);
      await pan();
    });
    check(app.press('Fit to screen'), 'the zoomed viewer has a Fit to screen button');
    await sleep(400);
    check(app.press('Next image'), 'the viewer has a Next image button');
    check(await until('next', () => app.hasText('4 of 7'), 10), 'the viewer steps to the next picture');
    await sleep(600);
    await app.shot(`10-viewer-next-${appearance}`);
    await app.keys('right');
    check(await until('right', () => app.hasText('5 of 7'), 10), 'the right arrow steps to the next picture');
    await app.keys('escape');
    check(await until('viewer closed', () => !app.hasText('5 of 7'), 10), 'Esc closes the viewer');

    // The message the person sent, with two pictures and a file.
    app.scrollChat(0);
    await sleep(1000);
    await app.shot(`10-attachments-${appearance}`);

    await opens('a markdown file', 'NOTES.md:14', 'Upload notes');
    await sleep(800);
    // A file opened at a line shows its source, so the toggle offers the rendered view.
    await app.both('file-markdown');
    check(app.press('Show rendered'), 'a markdown file at a line offers its rendered view');
    await sleep(800);
    await app.shot(`10-file-markdown-rendered-${appearance}-default`);

    await opens('a text file at a line', 'server.js:42', 'const RETRIES = 5;');
    await sleep(800);
    await app.both('file-text-line');

    check(await follow('report.pdf'), 'the PDF has a link');
    await sleep(2500);
    await app.both('file-pdf');

    check(await follow('intro.wav'), 'the audio clip has a link');
    check(await until('clips', () => app.hasText('1 of 2'), 15), 'an audio file lists the chat\'s clips');
    await sleep(600);
    await app.both('file-audio');

    await opens('a binary file', 'archive.zip', 'ZIP file');
    await sleep(600);
    await app.both('file-binary');

    await opens('a missing file', 'gone.txt', 'There is no file at that path.');
    await sleep(600);
    await app.both('file-missing');
    check(!app.hasText('Cannot open this file'), 'a missing file is a note in the panel, not an alert');

    // The notes the panel draws for an empty file, a long log cut short and a file past the size limit. Written blind: no Mac run has shot these yet.
    if (panel) { app.press('Close panel'); await sleep(600); panel = false; }
    await openChat(app, stub, 'notes');
    check(await until('notes chat', () => app.hasText('That is everything it left.'), 20), 'the notes chat shows its last line');
    await sleep(800);
    await opens('an empty file', 'empty.txt', 'This file is empty.');
    await sleep(600);
    await app.both('file-empty');
    await opens('a long log', 'build.log', 'Showing the first 240 lines');
    // With the panel open its scroll bar is the last in the window, and the page's shot is scrolled to the same end.
    app.scrollChat(1);
    await sleep(600);
    await app.both('file-truncated');
    await opens('a file past the size limit', 'dump.bin', 'This file is too large to open here.');
    await sleep(600);
    await app.both('file-too-large');

    if (panel) { app.press('Close panel'); await sleep(600); panel = false; }
    await openChat(app, stub, 'files');
    check(await until('files chat again', () => app.hasText('All five match the notes.'), 20), 'the files chat shows its last message again');
    await sleep(800);

    // A failed save, a draft that comes back when the file is opened again, and a save after the file changed on disk, which meets the server's 409.
    await opens('a markdown file again', 'NOTES.md:14', 'Upload notes');
    check(app.press('Edit file'), 'a markdown file can be edited');
    await sleep(800);
    await app.shot(`10-file-editing-${appearance}-default`);
    check(app.focusFileText(), 'the editor takes the text');
    app.type('x');
    stub.failNext();
    check(app.press('Save'), 'the editor has a Save button');
    check(await until('failed save', () => app.hasText('The disk is full, so nothing was saved.'), 15), 'a refused save says why in the panel');
    await sleep(600);
    await app.shot(`10-file-save-failed-${appearance}-default`);
    // Leaving the chat leaves the file, and the changed text stays as a draft.
    await openChat(app, stub, 'pictures');
    check(await until('pictures chat', () => app.hasText('That is the whole flow.'), 20), 'another chat is opened while a file is being edited');
    await openChat(app, stub, 'files');
    check(await until('files chat', () => app.hasText('All five match the notes.'), 20), 'the files chat is opened again');
    await sleep(800);
    await opens('the markdown file again', 'NOTES.md:14', 'These are your unsaved edits from earlier.');
    await sleep(600);
    await app.shot(`10-file-restored-${appearance}-default`);
    stub.touch('/work/example/NOTES.md');
    check(app.press('Save'), 'the restored draft has a Save button');
    check(await until('conflict', () => app.hasText('This file changed on disk after you opened it, so nothing was saved.'), 15), 'a stale save says the file changed');
    check(app.hasButton('Copy text') && app.hasButton('Open the new version'), 'the conflict note has Copy text and Open the new version in the panel');
    check(!app.hasButton('Keep editing'), 'a conflict is a note in the panel, not an alert');
    await sleep(600);
    await app.shot(`10-file-conflict-${appearance}-default`);

    app.signOutFromMenu();
    check(await until('signed out', () => app.hasText('Address'), 10), 'signed out of the files stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}


// Group chats and session cards. The stub holds sessions in every part, pull requests in two states, a chat with suggested tasks, a first Start that fails
// and a reply the server refuses. Nothing here touches a real server.
async function groupsFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: group heading, sub sessions panel, cards, reply box, chips`);
  const stub = await startGroupStub();
  const app = new App(bundle, { address: stub.address, appearance, tag: '11' });
  const sees = text => app.texts().includes(text) || app.hasButton(text);
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('heading button', () => app.headingButton("Open Release's session"), 20), 'the Release heading has its chat link, named as the page names it');
    await app.both('sidebar-heading');

    // Only the chevron folds a group heading, as on the page, and the name opens the chat.
    check(app.pressHeadingButton('Sessions in Release') && await until('folded', () => app.sessionRows().length < 6, 5) && !sees('Draft the release notes, Waiting on you'), 'pressing the chevron folds the section and opens no chat');
    check(app.pressHeadingButton('Sessions in Release') && await until('unfolded', () => app.sessionRows().length >= 6, 5), 'pressing it again opens the section');
    check(app.pressHeadingButton("Open Release's session"), 'the heading name opens the group');
    await sleep(800);
    check(await until('fold', () => app.sessionRows().length >= 6, 5), 'the Release section stays open after its chat is opened');
    check(await until('chat', () => app.texts().includes('Two things are left. I have split them into tasks you can start from here.'), 20), 'the group chat opens');
    // The group screen is the chat with its panel, which covers the chat below 704pt, so the header button opens it.
    check(await until('subs button', () => !!app.find(node => node.role === 'AXButton' && app.label(node).startsWith('Sub sessions: ')), 20), 'the group chat head has a Sub sessions button');
    check(app.press('Sub sessions: ', { prefix: true }), 'the Sub sessions button is pressed');
    check(await until('panel', () => sees('Draft the release notes, Waiting on you') && sees('Write the changelog, Working'), 20), 'the panel shows a waiting card and a working card');
    check(sees('Add the audit log, Waiting on you'), 'a pull request that needs a review counts as waiting on you');
    check(sees('Fix the flaky build, Idle') || sees('Fix the flaky build, Unread'), 'a merged pull request session is in the panel');
    await sleep(800);
    await app.both('view');

    check(app.press('Details of Fix the flaky build'), 'a card opens its details');
    check(await until('details', () => app.texts().includes('npm run build && npm test'), 15), 'the details show the latest reply, code block included');
    // The card is the fifth, so the panel is scrolled to show it. The panel's bar is the last vertical one, which scrollChat finds.
    app.scrollChat(1);
    await sleep(500);
    await app.both('details');
    app.scrollChat(0);
    check(app.press('Details of Fix the flaky build'), 'the details close again');

    // The press is answered with an error as the card redraws, so the box opening is the check.
    app.press('Reply to Draft the release notes');
    check(await until('note', () => app.texts().includes("It's waiting on a card in its chat, so this reaches it after you answer that."), 10), 'the reply box says the session is waiting on a card');
    check(!!app.find(node => node.role === 'AXTextArea' && node.desc === 'Message to Draft the release notes') && app.set(app.find(node => node.role === 'AXTextArea' && node.desc === 'Message to Draft the release notes'), 'AXFocused', true), 'the reply box takes focus');
    app.type('Go ahead with the tests.');
    check(app.press('Send'), 'Send is pressed');
    check(await until('refused', () => app.texts().includes('Not sent: That session is busy with another reply.'), 10), 'a refused reply shows Not sent with the reason');
    await app.both('reply-error');
    check(stub.calls.some(call => call.startsWith('/api/sessions/s-wait/send') && call.includes('"text":"Go ahead with the tests."') && !call.includes('mode')), 'the reply was sent as text with no mode');

    // The panel covers the chat at the default size, so it closes to show the chips in the chat.
    check(app.press('Close panel'), 'the panel closes');
    app.resize(DEFAULT_SIZE);
    await sleep(700);
    check(await until('chips', () => app.hasButton('Start session') && app.hasButton('Open the session'), 15), 'an open chip shows Start session and a started chip shows Open the session');
    await app.shot(`${app.tag}-chip-open-${appearance}-default`);
    check(app.press('Start session'), 'Start session is pressed');
    check(await until('chip error', () => app.texts().includes('Not done: This chip has no prompt or folder to start from.'), 10), 'a failed start shows its reason and keeps the buttons');
    await app.shot(`${app.tag}-chip-error-${appearance}-default`);
    check(app.press('Start session') && await until('chip started', () => !app.hasButton('Start session'), 10), 'the second Start session settles the chip as started');
    check(stub.calls.filter(call => call.startsWith('/api/chips/start')).length === 2, 'Start was posted twice');
    await app.shot(`${app.tag}-chip-started-${appearance}-default`);
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The sidebar's session rows and group headings on the group stub with groupEdits, which has a group with a chat, a family and a working child.
// Hover is not staged: the app is driven through accessibility with no pointer, so the hovered row and heading are on the page's side only.
async function sidebarFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: sidebar rows, group heading, family fold, delete group question`);
  const stub = await startGroupStub('edits');
  const app = new App(bundle, { address: stub.address, appearance, tag: '14' });
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('heading', () => app.headingButton("Open Release's session"), 20), "the group heading is named as the page names it, with the group's state") || app.printSidebar();
    check(!!app.headingButton('Sessions in Release'), 'the chevron has the page\'s words');
    await app.both('sidebar-heading');

    // An open family's chevron says how many sessions are nested, and folded it says what the most urgent one is doing.
    const open = app.sessionRows().length;
    check(app.press('1 nested session'), 'the open family folds from its chevron') || app.printSidebar();
    check(await until('folded', () => app.sessionRows().length < open, 5), 'the family hides its child');
    check(app.hasButton('1 nested session, 1 working'), 'the folded family says what its child is doing');
    await app.both('sidebar-family-folded');

    check(app.rowMenu('heading', 'Release', 'Delete group'), 'Delete group is pressed in the heading menu');
    check(await until('ask', () => app.texts().includes('Delete group \u201CRelease\u201D?') || app.hasText('Delete group \u201CRelease\u201D?')), 'the question names the group in quotes after the words Delete group');
    await app.both('delete-group-confirm');
    check(app.press('Cancel'), 'the question is cancelled');

    // The page's sidebar keys, sent as real key events to the list once it has the focus. Each press is checked on the rows, and the stub records the archive.
    const list = () => app.find(node => node.role === 'AXOutline');
    const openAt = () => app.sessionRowNodes().findIndex(node => node.selected === true);
    // A chat that opens takes the focus into its message box a moment later, so the list has to hold it through a pause.
    const focusList = () => until('list focus', async () => {
      app.set(list(), 'AXFocused', true);
      await sleep(600);
      return list()?.focused === true;
    }, 6);
    // The fold button says Collapsed, not the row it sits in.
    const folded = () => {
      const shut = app.findAll(node => node.role === 'AXButton' && node.value === 'Collapsed').map(node => node.path.join());
      return app.sessionRowNodes().findIndex(row => shut.some(at => at.startsWith(`${row.path.join()},`)));
    };
    // The pointer is left off the list, so no row is drawn hovered in a shot.
    const park = () => app.hover(app.composerBox());
    check(app.chooseRow(0) && await until('first', () => openAt() === 0, 5), 'the first row is open');
    check(await focusList(), 'the list takes the focus');
    await app.keys('option-down');
    check(await until('next', () => openAt() === 1, 5), 'Option+Down opens the next session');
    await app.keys('option-up');
    check(await until('previous', () => openAt() === 0, 5), 'Option+Up opens the previous session');

    check(folded() >= 0 && app.chooseRow(folded()) && await focusList(), 'the folded family is open with the list focused');
    const hidden = app.sessionRows().length;
    await app.keys('right');
    check(await until('unfolded', () => app.sessionRows().length > hidden, 5), 'Right unfolds the open family');
    check(await focusList(), 'the list keeps the focus');
    await app.keys('left');
    check(await until('refolded', () => app.sessionRows().length === hidden, 5), 'Left folds the open family');

    // Right on an unfolded family moves the key ring to its first child and Left moves it back, so the open chat stays the family's. Enter opens the child.
    const family = folded() >= 0 ? folded() : openAt();
    check(app.chooseRow(family) && await focusList(), 'the folded family is open with the list focused again');
    await app.keys('right');
    check(await until('unfolded again', () => app.sessionRows().length > hidden, 5), 'Right unfolds the family');
    await app.keys('right');
    await sleep(600);
    check(openAt() === family && app.sessionRows().length > hidden, 'Right on the unfolded family moves the ring to its child and keeps the same chat open');
    await app.keys('left');
    await sleep(600);
    check(openAt() === family && app.sessionRows().length > hidden, 'Left moves the ring back to the family and keeps the same chat open');
    await app.keys('right', 'return');
    check(await until('child opens', () => openAt() === family + 1, 5), 'Enter on the ringed child opens it');
    await app.both('sidebar-ring');
    check(app.chooseRow(family) && await focusList(), 'the family is open again with the list focused');
    await app.keys('left');
    await app.keys('left');
    check(await until('folded again', () => app.sessionRows().length === hidden, 5), 'Left folds the family again');

    // Cmd+A in the message box selects its text, with the pointer over a sidebar row, and archives nothing.
    const archives = () => stub.calls.filter(call => call.startsWith('/api/layout/archive')).length;
    check(app.chooseRow(0) && await until('first', () => openAt() === 0, 5), 'the first row is open for the Cmd+A check');
    check(app.setComposer('keep this text'), 'the message box holds text');
    const before = archives();
    check(await app.hover(app.sessionRowNodes()[1]), 'the pointer rests over a sidebar row');
    await app.keys('command-a');
    await sleep(800);
    check(archives() === before, 'Cmd+A in the message box archives nothing, with the pointer over a row');
    check(app.get(app.composerBox(), 'AXSelectedText') === 'keep this text', 'Cmd+A in the message box selects its text');
    await park();

    check(await app.selectRows(0, 1, 2) && await until('picked', () => app.selectedCount() === 3 && app.hasText('3 selected')), 'three rows are picked and the bar says 3 selected');
    await app.both('sidebar-pick-bar');
    check(await focusList(), 'the list takes the focus with rows picked');
    await app.keys('escape');
    check(await until('cleared', () => !app.hasText('3 selected') && app.selectedCount() <= 1), 'Esc clears the pick and the bar goes');

    // A Cmd click picks the row under the pointer and a Shift click picks the range from it, as the page's do. The first row is open and stays out of the pick.
    check(app.chooseRow(0) && await until('first', () => openAt() === 0, 5), 'the first row is open for the click pick');
    await app.click(app.sessionRowNodes()[1], 'command');
    check(await until('one picked', () => app.selectedCount() === 1 && app.sessionRowNodes()[1]?.selected === true), 'a Cmd click picks the row under the pointer');
    await app.keys('shift-down');
    check(await until('two picked', () => app.selectedCount() === 2 && [1, 2].every(at => app.sessionRowNodes()[at]?.selected === true)), 'Shift+Down after a Cmd click grows the pick from the clicked row');
    await app.click(app.sessionRowNodes()[3], 'shift');
    check(await until('range', () => app.selectedCount() === 3 && [1, 2, 3].every(at => app.sessionRowNodes()[at]?.selected === true)), 'a Shift click picks the range from the Cmd clicked row');
    check(app.hasText('3 selected'), 'the bar says 3 selected');
    await app.keys('escape');
    await park();
    check(await until('range cleared', () => !app.hasText('3 selected') && app.selectedCount() <= 1), 'Esc clears the click pick');
    // The list's selection doesn't change on this click, so only the click handler can end the pick, as the page's does.
    await app.click(app.sessionRowNodes()[1], 'command');
    check(await until('one picked again', () => app.hasText('1 selected')), 'a Cmd click picks one row again');
    await app.click(app.sessionRowNodes()[1]);
    await park();
    check(await until('click ends pick', () => !app.hasText('1 selected') && openAt() === 1, 5), 'a plain click on the only picked row opens it and ends the pick');

    // The New session buttons are pressed through accessibility, and each opens the screen for its own parent or group. They run before the Cmd+A archive below, so its toast stays out of their shots.
    check(app.press('New session under Ship the release'), 'the family row has its New session button');
    check(await until('under', () => app.hasButton('Start outside Ship the release'), 10), 'the row button opens New session under that session');
    await app.both('new-session-under');
    check(app.press('New session in Release'), 'the Release heading has its New session button');
    check(await until('group', () => app.hasButton('Start outside Release'), 10), 'the heading button opens New session in Release');
    await app.both('new-session-group');
    check(app.pick(['New session or group', 'add'], 'New session in Home'), 'New session in Home is picked from the Add menu');
    check(await until('home', () => app.hasText('Starts Claude Code in your home folder') && !app.hasButtonLike('Start outside'), 10), 'New session in Home starts in the home folder, outside every group and parent');

    // The last row is a session outside every group with nothing running, so Cmd+A archives it with no question.
    check(app.chooseRow(app.rows() - 1) && await focusList(), 'the last row is open with the list focused');
    await app.keys('command-a');
    check(await until('archived', () => stub.calls.some(call => call.startsWith('/api/layout/archive') && call.includes('"solo"')), 10), 'Cmd+A in the list archives the open session');
  } finally {
    await app.quit();
    stub.stop();
  }

  // A project with a pinned session and no group draws the page's whole "No groups yet" block under Pinned.
  const marksStub = await startSidebarStub();
  const project = new App(bundle, { address: marksStub.address, appearance, tag: '14' });
  try {
    await project.launch();
    project.type('whatever');
    project.submit();
    check(await until('marks list', () => project.sessionRows().length > 1, 20), 'the marks list loads') || project.printSidebar();
    check(project.pickView('Empty'), 'the project with no groups is picked');
    // The page's pair has the rail shut, so the sidebar is the same width on both sides.
    await project.closeRail();
    check(await until('empty project', () => project.headings() === 1 && project.texts().split('\n').includes('No groups yet') && project.hasButton('New group')), 'a project with only a pinned session offers New group under it') || project.printSidebar();
    await project.both('empty-project-pinned');
  } finally {
    await project.quit();
    marksStub.stop();
  }
}

// The terminal panel under a chat. The stub answers the terminal routes and records each call, so Run, Stop and a typed line are checked on the wire.
async function terminalFlow(bundle, appearance) {
  const stub = await startChatStub();
  console.log(`\n== ${appearance}: the terminal`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '12' });
  const toggle = () => app.find(node => node.role === 'AXButton' && app.label(node) === 'Terminal');
  const input = () => app.find(node => ['AXTextField', 'AXTextArea'].includes(node.role) && /^(Send to|Command in|That command)/.test(node.desc ?? ''));
  const called = (route, test) => stub.requests.some(r => r.route === route && test(r.body));
  try {
    await signInToChatStub(app, stub);

    await openChat(app, stub, 'term');
    const hasRun = await until('term', () => app.hasButton('Run in terminal'), 20);
    if (process.env.GSSHAPE) {
      const name = `${process.env.GSPROBE}-${process.env.GSSHAPE}`;
      const look = async label => {
        const b = app.chatBar();
        const last = app.findAll(node => [node.value, node.desc, node.title].some(text => typeof text === 'string' && text.includes('And again'))).map(node => `${node.role}@${node.pos}x${node.size}`).join(' ');
        console.log(`BLANK [${name}] ${label}: bar=${b?.value} barpos=${b?.pos} barsize=${b?.size} button=${app.hasButton('Scroll to end')} last=${last}`);
        await app.shot(`blank-${name}-${label}`);
      };
      await sleep(1500); await look('open');
      for (const act of ['bar', 'button']) for (let n = 1; n <= 5; n++) {
        app.scrollChat(0); await sleep(1500);
        if (act === 'bar') app.scrollChat(1); else app.press('Scroll to end');
        await sleep(1500); await look(`${act}-${n}`);
      }
      for (const [label, size] of [['small', MIN_SIZE], ['back', DEFAULT_SIZE], ['small2', MIN_SIZE]]) { app.resize(size); await sleep(1500); await look(label); }
      return;
    }
    check(hasRun, 'a command block shows its Run button');
    check(toggle()?.enabled === true, 'the Terminal toggle is on in a chat that has a terminal');
    check(app.hasButton('Run in terminal, unavailable because the block holds hidden characters'), 'a block with a hidden character shows a Run button that is off');
    await sleep(800);
    await app.both('term-chat');
    if (process.env.GSPROBE) {
    const diagLog = path.join(app.shotDir, 'scroll.log');
    const mark = text => fs.appendFileSync(diagLog, `${(Date.now() / 1000).toFixed(3)} MARK ${text}\n`);
    const bar = () => app.findAll(node => node.role === 'AXScrollBar' && node.orientation === 'AXVerticalOrientation').at(-1)?.value;
    const sample = label => { const line = `${label}: bar=${bar()} button=${app.hasButton('Scroll to end')}`; mark(line); console.log(`DIAG ${appearance} ${line}`); };
    const barNode = () => app.findAll(node => node.role === 'AXScrollBar' && node.orientation === 'AXVerticalOrientation').at(-1);
    const probes = {
      ax: () => app.scrollChat(1),
      button: () => app.press('Scroll to end'),
      wheel: () => { const b = barNode(); return app.run('wheel', String(b.pos[0] - 200), String(b.pos[1] + 200), '-5', '30'); },
      wheelslow: () => { const b = barNode(); return app.run('wheel', String(b.pos[0] - 200), String(b.pos[1] + 200), '-1', '120'); },
      drag: () => { const b = barNode(); const x = b.pos[0] + b.size[0] - 5; return app.run('drag', String(x), String(b.pos[1] + 60), String(x), String(b.pos[1] + b.size[1] + 20), 'bar'); },
      upwheel: async () => { app.scrollChat(1); await sleep(1500); sample('upwheel at end'); const b = barNode(); return app.run('wheel', String(b.pos[0] - 200), String(b.pos[1] + 200), '3', '5'); },
      upbar: async () => { app.scrollChat(1); await sleep(1500); sample('upbar at end'); app.scrollChat(0.5); },
      upsoon: async () => { app.scrollChat(1); await sleep(150); app.scrollChat(0.5); },
    };
    for (const [name, act] of Object.entries(probes)) for (let n = 1; n <= 3; n++) {
      app.scrollChat(0); await sleep(1500);
      const b = barNode();
      mark(`probe ${name} ${n}`);
      const from = fs.readFileSync(diagLog, 'utf8').length;
      sample(`probe ${name} ${n} before (bar at ${b?.pos} size ${b?.size})`);
      const r = await act();
      await sleep(1500);
      sample(`probe ${name} ${n} after ${JSON.stringify(r)}`);
      console.log(`MATRIX [${process.env.GSPROBE}] ${name} ${n}: ${bar()} ${app.hasButton('Scroll to end')}`);
      await app.shot(`probe-${name}-${n}-${appearance}`);
      console.log(fs.readFileSync(diagLog, 'utf8').slice(from).split('\n').map(line => `PROBELOG ${appearance} ${name} ${n} ${line}`).join('\n'));
    }
    return;
    }
    // A leading ! puts the box in command mode: the Run command button, the mono text and the line naming the folder.
    check(app.setComposer('!ls'), 'the message box takes a command');
    check(await until('bang', () => app.hasButton('Run command') && app.hasText('Claude sees the result.'), 10), 'a leading ! shows Run command and the folder line');
    await sleep(500);
    await app.both('term-bang-mode');
    check(app.setComposer(''), 'the message box is cleared');
    check(await until('bang off', () => !app.hasButton('Run command'), 10), 'an empty box leaves command mode');
    app.scrollChat(0);
    await sleep(1200);
    await app.both('term-blocks-top');
    app.scrollChat(1);
    await sleep(1200);
    // The bar's own end can be past the last message, so where that message sits counts too.
    const rise = () => {
      const bar = app.chatBar();
      const last = app.findAll(node => node.role === 'AXStaticText' && node.value?.includes('await server.ready();')).at(-1);
      return bar && last ? bar.pos[1] + bar.size[1] - last.pos[1] - last.size[1] : null;
    };
    const atEnd = where => {
      const [bar, up] = [app.chatBar()?.value, rise()];
      return check(bar > 0.99 && up > 0 && up < 120 && !app.hasButton('Scroll to end'), `a chat scrolled to its end ${where} (scroll bar at ${bar}, last message ${up} above the edge)`);
    };
    const reached = atEnd('reaches it before any resize');
    await app.both('term-blocks-end', () => { if (reached) atEnd('stays there in a small window'); });
    if (reached) atEnd('stays there through a resize');

    check(app.press('Terminal'), 'the chat head has a Terminal button');
    check(await until('panel', () => app.hasText('npm run dev'), 20), 'the terminal panel shows its runs');
    check(app.hasButton('Stop command'), 'a running command has a Stop button');
    check(await until('bottom', () => (app.terminalBar()?.value ?? 0) > 0.95, 10), 'the panel opens scrolled to its last output');
    check(app.hasText('localhost:5173'), 'the last run\'s output is in the panel');
    await sleep(1200);
    await app.both('term-panel');
    app.resize(MIN_SIZE);
    await sleep(2500);
    await app.shot(`${app.tag}-term-panel-min-settled-${appearance}`);
    app.resize(DEFAULT_SIZE);
    await sleep(1200);
    // At this size the panel covers the chat, so a pointer user closes it to reach a block's Run button, and Run opens it again.
    check(app.press('Close panel'), 'the panel has a Close button');
    check(await until('run button', () => { app.scrollThread(0); return app.hasButton('Run in terminal'); }, 10) && app.press('Run in terminal'), 'a block can be run');
    check(await until('ran', () => called('run', body => body.source === 'block' && body.command === 'npm test -- upload'), 10), 'the Run button sends the block as a block run');
    await sleep(1200);
    await app.both('term-after-run');

    const field = await until('input', () => input(), 10) && input();
    check(!!field, 'the panel has its input line');
    // A key press needs the app in front, so the line is set through accessibility and sent with the panel's own Send line button.
    check(!!field && app.set(field, 'AXFocused', true) && app.set(field, 'AXValue', 'echo hi'), 'a line is typed into the input');
    await sleep(600);
    await app.both('term-typed');
    check(app.press('Send line'), 'the Send line button is pressed');
    // The fixture's last run is still going, so the line goes to it as input and no command starts.
    check(await until('typed', () => called('input', body => body.run === 'r3' && body.text === 'echo hi\n'), 10), 'a typed line is sent to the running command as input');
    await sleep(1200);
    await app.both('term-after-input');

    check(app.press('Stop command'), 'Stop is pressed');
    check(await until('stopped', () => called('stop', body => body.run === 'r3'), 10), 'Stop sends the running command\'s id');
    await sleep(1200);
    await app.both('term-after-stop');

    // The file is the panel's third tab. Closing it goes back to the terminal as the page's does, and a panel over the chat hides the chat's own buttons, so the file is opened with the panel closed.
    check(app.press('Close panel'), 'the panel is closed to reach the reply');
    check(await until('file link', () => { app.scrollThread(0); return app.clickLink('NOTES.md'); }, 10), 'the reply has a file link');
    check(await until('file', () => app.hasText('Run the upload test, then the build.'), 15), 'the file opens in its panel');
    await sleep(1200);
    await app.both('term-file-open');
    check(app.press('Close file'), 'the file is closed');
    check(await until('file closed', () => !app.hasText('Run the upload test, then the build.') && !!input(), 10), 'closing the file goes back to the terminal');

    // The chat pane is 704pt or more when the panel sits beside the thread, as the page's does. The runner's screen caps the window near 992pt, so the Debug build narrows the sidebar to 270pt to give the pane that width.
    // The file is a tab of the same panel, so the thread stays where it is.
    const runButton = () => app.find(node => node.role === 'AXButton' && app.label(node) === 'Run in terminal');
    const beside = () => { const run = runButton(); const box = input(); return !!run && !!box && run.pos[0] + run.size[0] <= box.pos[0] + 1; };
    app.resize(WIDE_SIZE);
    await sleep(1500);
    app.setSidebar(270);
    await sleep(2500);
    check(await until('beside', () => { app.scrollThread(0); return beside(); }, 10), 'at the wide size the terminal sits beside the thread');
    check(!!app.find(node => node.role === 'AXSlider' && [node.desc, node.title].includes('Resize panel')), 'the panel beside the chat has its resize handle');
    await sleep(1200);
    await app.shot(`${app.tag}-term-wide-${appearance}`);
    check(await until('wide file link', () => { app.scrollThread(0); return app.clickLink('NOTES.md'); }, 10), 'the reply has a file link beside the terminal');
    check(await until('wide file', () => app.hasText('Run the upload test, then the build.') && !!runButton(), 15), 'the file opens in the panel and the thread stays beside it');
    await sleep(1200);
    await app.shot(`${app.tag}-term-wide-file-${appearance}`);
    check(app.press('Close file'), 'the file is closed at the wide size');
    check(await until('wide file closed', () => !app.hasText('Run the upload test, then the build.') && beside(), 10), 'closing the file goes back to the terminal beside the thread');
    await sleep(1500);
    app.setSidebar('default');
    // A modal terminal hides the thread from the accessibility tree, so the Run button is gone or sits under the panel.
    app.resize(DEFAULT_SIZE);
    await sleep(2500);
    check(await until('covers', () => { app.scrollThread(0); const run = runButton(); const box = input(); return !!box && (!run || run.pos[0] >= box.pos[0]); }, 10), 'at the default size the terminal covers the thread again');
    await sleep(1200);
    await app.shot(`${app.tag}-term-covers-again-${appearance}`);

    await openChat(app, stub, 'rich');
    check(await until('rich', () => app.hasText('Done. I added one line under'), 20), 'a chat with no terminal opens');
    check(!toggle(), 'the Terminal toggle is not there in a chat that has no terminal');
    await sleep(800);
    await app.both('term-toggle-off');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The Sub sessions button and panel on a plain chat that has two sessions under it. The chat stub's `nested` chat gives it, so this runs where the groups flow cannot.
async function subSessionsFlow(bundle, appearance) {
  const stub = await startChatStub({ nested: true });
  console.log(`\n== ${appearance}: the Sub sessions button and panel`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '14' });
  const sees = text => app.texts().includes(text) || app.hasButton(text);
  const button = () => app.find(node => node.role === 'AXButton' && app.label(node).startsWith('Sub sessions: '));
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.rows() >= stub.rows.length), 'the chat stub lists its chats');
    await openChat(app, stub, 'nested');
    check(await until('chat', () => app.hasText('Two sessions are running under this chat.'), 20), 'the chat with sessions under it opens');
    check(await until('button', () => !!button(), 20), 'the chat head has a Sub sessions button');
    check(app.label(button()) === 'Sub sessions: 2, 1 waiting on you', 'the button names its count and how many wait');
    check(!sees('Draft the release notes, Waiting on you'), 'the panel is closed at the default size');
    await sleep(800);
    await app.both('subs-button');

    // The pane is 704pt or more beside the chat, and the panel opens by itself on Sub sessions when nothing is saved.
    app.resize(WIDE_SIZE);
    await sleep(1500);
    app.setSidebar(270);
    await sleep(2500);
    check(await until('beside', () => sees('Draft the release notes, Waiting on you') && sees('Write the changelog, Working'), 20), 'the panel opens by itself beside the chat with a waiting card and a working card');
    check(!!app.find(node => node.role === 'AXSlider' && [node.desc, node.title].includes('Resize panel')), 'the panel beside the chat has its resize handle');
    await sleep(1200);
    await app.shot(`${app.tag}-subs-beside-${appearance}`);
    app.setSidebar('default');
    app.resize(DEFAULT_SIZE);
    await sleep(2500);
    check(await until('closed', () => !sees('Draft the release notes, Waiting on you'), 10), 'a panel that opened by itself goes when the chat has no room beside it');

    check(app.press('Sub sessions: ', { prefix: true }), 'the Sub sessions button is pressed');
    check(await until('over', () => sees('Draft the release notes, Waiting on you') && app.hasButton('Close panel'), 15), 'the panel covers the chat at the default size');
    await sleep(1200);
    await app.both('subs-over');
    // Esc reaches only the view with the keyboard, and a resize can take it from the panel, so the panel gets it back first.
    const panel = app.find(node => node.role === 'AXGroup' && node.desc?.startsWith('Sub sessions'));
    if (!panel || !app.set(panel, 'AXFocused', true)) console.log('note the panel over the chat could not be given the keyboard');
    await app.keys('escape');
    check(await until('over closed', () => !sees('Draft the release notes, Waiting on you'), 10), 'Esc closes the panel over the chat');
    check(app.press('Sub sessions: ', { prefix: true }), 'the Sub sessions button is pressed again');
    check(await until('over again', () => app.hasButton('Close panel'), 15), 'the panel covers the chat again');
    check(app.press('Close panel'), 'the panel closes');
    check(await until('closed again', () => !sees('Draft the release notes, Waiting on you'), 10), 'the chat is back');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The Subagents button and tab on the chat that has had three helpers: a running card open to its steps, then the Finished fold with the done card open to its reply.
async function subagentsFlow(bundle, appearance) {
  const stub = await startChatStub();
  console.log(`\n== ${appearance}: the Subagents button and panel`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '14' });
  const sees = text => app.texts().includes(text) || app.hasButton(text);
  const button = () => app.find(node => node.role === 'AXButton' && app.label(node).startsWith('Subagents: '));
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.rows() >= stub.rows.length), 'the chat stub lists its chats');
    await openChat(app, stub, 'subagents');
    check(await until('chat', () => app.hasText('I started three helpers.'), 20), 'the chat with helpers opens');
    check(await until('button', () => !!button(), 20), 'the chat head has a Subagents button');
    check(app.label(button()) === 'Subagents: 1 running, 2 finished', 'the button names how many run and how many finished');
    check(!sees('Running (1)'), 'the panel is closed until the button is pressed');
    check(app.press('Subagents: ', { prefix: true }), 'the Subagents button is pressed');
    check(await until('panel', () => sees('Running (1)') && sees('Finished (2)'), 15), 'the panel shows the Running list and the Finished fold');
    check(app.hasText('1 running, 2 finished'), 'the panel opens with the summary line');
    check(app.press('Compare the changelog with the release notes', { prefix: true, last: true }), 'the running card is pressed');
    check(await until('steps', () => app.hasText('Read docs/release-notes.md'), 15), 'the running card opens to its steps');
    await sleep(800);
    await app.both('agents-running');
    check(app.press('Finished (2)'), 'the Finished fold is pressed');
    check(await until('fold', () => sees('List the files the release touches') || app.hasText('List the files the release touches'), 10), 'the fold lists the finished cards');
    check(app.press('List the files the release touches', { prefix: true }), 'the done card is pressed');
    check(await until('reply', () => app.hasText('Twelve files change in this release:'), 15), 'the done card opens to its reply');
    await sleep(800);
    await app.both('agents-finished');

    // Beside the chat the panel keeps what the owner chose, so it stays on Subagents.
    app.resize(WIDE_SIZE);
    await sleep(1500);
    app.setSidebar(270);
    await sleep(2500);
    check(await until('beside', () => sees('Running (1)') && !!app.find(node => node.role === 'AXSlider' && [node.desc, node.title].includes('Resize panel')), 20), 'the Subagents tab sits beside the chat with its resize handle');
    await sleep(1200);
    await app.shot(`${app.tag}-agents-beside-${appearance}`);
    app.setSidebar('default');
    app.resize(DEFAULT_SIZE);
    await sleep(2500);
    check(app.press('Close panel'), 'the panel closes');
    check(await until('closed', () => !sees('Running (1)'), 10), 'the chat is back');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The terminal panel in the states the page's `termstates` set stages: no commands yet, a panel still connecting and a command the server refuses.
async function terminalStatesFlow(bundle, appearance) {
  const stub = await startChatStub({ more: true });
  console.log(`\n== ${appearance}: terminal states`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '8' });
  const input = () => app.find(node => ['AXTextField', 'AXTextArea'].includes(node.role) && /^(Send to|Command in|That command)/.test(node.desc ?? ''));
  // Text in the panel, which the panel's combined elements report as a description or value rather than a line of text.
  const shows = text => app.tree().some(node => [node.value, node.desc, node.title].some(part => String(part ?? '').includes(text)));
  const open = async id => {
    await openChat(app, stub, id);
    // A panel left open covers the chat, so either the chat's reply or the panel's Close button shows the chat is open.
    check(await until(id, () => app.hasText('It is open and waiting for a command.') || app.hasButton('Close panel'), 20), `the ${id} chat opens`);
    if (!app.hasButton('Close panel')) check(app.press('Terminal'), 'the chat head has a Terminal button');
    check(await until(`${id} panel`, () => app.hasButton('Close panel'), 20), `the ${id} panel opens`);
    await sleep(800);
  };
  try {
    await signInToChatStub(app, stub);
    await open('termconnecting');
    await app.both('terminal-connecting');
    // Closed first, so the next chat's wait can't pass on this panel's Close panel button.
    check(app.press('Close panel'), 'the connecting panel closes');
    check(await until('panel closed', () => !app.hasButton('Close panel'), 10), 'the connecting panel is gone');
    await open('termempty');
    await app.both('terminal-empty');
    const field = await until('input', () => input(), 10) && input();
    check(!!field && app.set(field, 'AXFocused', true) && app.set(field, 'AXValue', 'refuse this command'), 'a command the server refuses is typed');
    check(app.press('Run command'), 'the Run command button is pressed');
    const refusal = 'The session\'s folder does not exist on this Mac.';
    check(await until('run asked', () => stub.requests.some(r => r.route === 'run' && r.body.command === 'refuse this command'), 10), 'the server is asked to run the command');
    // NOTE: [2 Dec 2026] EK - The Mac draws the sentence in the error line (TerminalPanel.swift:137-147), a combined element whose words are in no value, description or title of the tree, so its Dismiss control shows the line is up. The shot shows the sentence.
    const dismiss = () => app.tree().some(node => [node.value, node.desc, node.title, node.help].some(part => String(part ?? '') === 'Dismiss'));
    if (!check(await until('refused', () => shows(refusal) || dismiss(), 10), 'a refused run draws the error line')) {
      const panel = app.find(node => node.desc === 'Terminal' && node.role !== 'AXButton');
      const inside = panel ? app.tree().filter(node => node.path.length > panel.path.length && node.path.slice(0, panel.path.length).join() === panel.path.join()) : [];
      console.log(inside.map(node => `${node.role} | ${node.desc ?? ''} | ${node.title ?? ''} | ${node.help ?? ''} | ${node.value ?? ''} | ${node.path.join('.')}`).join('\n'));
    }
    if (!shows(refusal)) console.log('     the error line is up but its sentence is not in the tree');
    await sleep(600);
    await app.both('terminal-error');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The cards of commands run with `!`, which the page's `termstates` set stages too: a long output cut to its last lines, a run still going with its Stop button,
// and a passed, a failed and a hidden-character command, whose Open in terminal button takes the panel to its run.
async function bashCardsFlow(bundle, appearance) {
  const stub = await startChatStub({ more: true });
  console.log(`\n== ${appearance}: bash cards`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '8' });
  const open = async (id, reply) => {
    if (!await openChat(app, stub, id)) return;
    check(await until(id, () => app.hasText(reply) && app.hasButton('Copy command'), 20), `the ${id} chat shows its command cards`);
    await sleep(800);
  };
  try {
    await signInToChatStub(app, stub);
    await open('bashlong', 'The build ran. Here is what it printed.');
    await app.both('bash-cut');
    await open('bashlive', 'I have asked for it to start.');
    check(await until('stop', () => app.hasButton('Stop command'), 10), 'a run the transcript does not hold has a Stop button');
    await app.both('bash-live');
    await open('bash', 'I ran both. The lint passed and one test failed.');
    check(app.hasButton('Run again, unavailable because the command holds hidden characters'), 'a command with a hidden character has a Run again button that is off');
    await app.both('bash-cards');
    check(app.press('Open in terminal'), 'the first card has an Open in terminal button');
    check(await until('panel', () => app.hasButton('Close panel'), 10), 'Open in terminal opens the panel');
    await sleep(1200);
    await app.both('bash-terminal');
    check(app.press('Close panel'), 'the panel closes');
    check(await until('panel closed', () => !app.hasButton('Close panel'), 10), 'the panel is gone');
    check(app.press('Run again'), 'the first card has a Run again button');
    check(await until('run asked', () => stub.requests.some(r => r.route === 'run' && r.body.command === 'npm run lint' && r.body.source === 'block'), 10), 'Run again asks the server to run the command as a block');
    app.signOutFromMenu();
    check(await until('signed out', () => app.texts().includes('Address'), 10), 'signed out of the chat stub');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The suggested-task card: where and on what it starts, for a card naming a model and an effort, a model alone, neither, and one from Desktop in a folder long enough to wrap.
async function chipsFlow(bundle, appearance) {
  const stub = await startChipStub();
  console.log(`\n== ${appearance}: suggested task cards`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '13' });
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.rows() === stub.rows.length), 'the chip stub lists its chats');
    for (const [id, line, desktop] of [
      ['chip-named', 'Starts in ~/Projects/site on Opus 5.5 at High effort'],
      ['chip-out', 'Starts in ~/Projects/site on Sonnet 5.5'],
      ['chip-pins', 'Starts in ~/Projects/site'],
      ['chip-desktop', 'Starts in ~/Projects/site/.claude/worktrees/upload-retry on Opus 5.5 at Extra effort', true],
    ]) {
      await openChat(app, stub, id);
      const lines = () => app.texts().split('\n');
      if (!check(await until(id, () => lines().includes(line), 20), `${id} says "${line}"`)) console.log(app.texts());
      check(lines().includes('Suggested task from Desktop') === !!desktop && lines().includes('Suggested task') === !desktop, `${id} ${desktop ? 'says' : 'does not say'} it is from Desktop`);
      await sleep(800);
      await app.both(id);
    }
  } finally {
    await app.quit();
    stub.stop();
  }
}

// Sessions on a linked computer, on linked-fixtures.mjs: their rows, cards and panel, a group's chips and sub sessions, the Chips page, a new session
// whose computer is offline, and a project's Runs on menu, whose items are read since a native menu can't be shot while it is open.
async function linkedFlow(bundle, appearance) {
  const stub = await startLinkedStub();
  console.log(`\n== ${appearance}: linked computers`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '17' });
  const sees = text => app.hasText(text) || app.hasHeading(text) || !!app.find(node => node.desc === text || node.title === text);
  const open = async (title, shown) => check(await until(`${title} opens`, () => {
    const n = app.rowTitled(title);
    return n >= 0 && app.chooseRow(n) && sees(shown);
  }, 15), `${title} opens and shows ${shown}`) || app.dump();
  const wait = async (text, label) => check(await until(label, () => sees(text), 20), label) || app.dump();
  try {
    await signInToChatStub(app, stub);
    await app.both('linked-rows');

    await open('Add a dark mode', 'npm test');
    check(app.hasButton('Allow') && !app.hasButton('Send'), 'a waiting session has its card and no composer');
    await app.both('linked-card');
    check(app.press('Allow'), 'Allow is pressed');
    check(await until('answered', () => !app.hasButton('Allow') && sees('Open on claude.ai'), 15), 'the card goes and the panel says where the session runs') || app.dump();
    await app.both('linked-away');
    await fetch(`${stub.address}/__mode?to=cardsoff`);
    check(await until('cards off', () => app.hasText('answer its prompts on claude.ai'), 20), 'a computer whose prompts do not come here says to answer them on claude.ai') || app.dump();
    await app.both('linked-cardsoff');

    await open('Migrate the database', 'This is too long to show in full.');
    check(!app.hasButton('Allow'), 'a cut card has no Allow');
    await app.both('linked-cut');
    await open('Update the dependencies', 'Your answer is on its way to Work laptop.');
    await app.both('linked-answering');
    await open('Rebuild the search index', 'GhostShell could not reach the session on Work laptop.');
    await app.both('linked-unreachable');
    await open('Choose a logo colour', 'Claude is asking');
    await app.both('linked-question');

    // On the runner (macOS 27.0.1) a press on the sidebar's Release heading opens nothing, so the chat is opened from the Chips page.
    check(app.press('Chips') && await until('chips page', () => app.press('Release'), 10), 'the Release chat is opened from the Chips page');
    await wait('Two tasks are left.', 'the group chat loads');
    if (!sees('On another computer')) check(app.press('Sub sessions: ', { prefix: true }), 'the Sub sessions button is pressed');
    await wait('On another computer', 'the sub sessions list the ones on another computer');
    await app.both('linked-subs');
    if (app.hasButton('Close panel')) app.press('Close panel');
    await wait('Starts on Work laptop', 'an open chip says where it starts');
    await wait('Started on Work laptop', 'a started chip says where it started');
    await app.both('linked-chip');
    check(app.press('Start session') && await until('starting', () => app.hasButton('Starting'), 10), 'a chip for another computer says Starting');
    await app.both('linked-chip-starting');

    check(app.press('Chips'), 'the Chips tab opens the page');
    await wait('Cover the retry with a test', 'the Chips page lists the chips');
    await app.both('linked-chips-page');
    check(app.press('Start session', { last: true }) && await until('starting', () => app.hasButton('Starting'), 10), 'a chip on the page says Starting');
    await app.both('linked-chips-starting');

    for (const [project, group, computer, state] of [['Website', 'Launch', 'Home desktop', 'offline'], ['Scripts', 'Cleanup', 'Office PC', 'cannot']]) {
      check(app.pickView(project) && await until('group', () => app.hasButton(`New session in ${group}`), 10), `${project} is picked`);
      check(app.press(`New session in ${group}`), `New session in ${group} is pressed`);
      await wait(`Starts on ${computer} in`, 'the new session says where it starts');
      if (state === 'offline') await app.both('linked-draft');
      app.setComposer('Add a footer to the page');
      check(app.press('Send'), 'Send is pressed');
      await wait(`${computer} is offline`, 'the start asks about the offline computer');
      check(app.hasButton('Start on this Mac') === (state === 'offline'), `Start on this Mac is ${state === 'offline' ? 'offered' : 'not offered'}`);
      await sleep(600);
      if (state === 'offline') await app.both('linked-offline');
      else await app.both('linked-cannot');
      check(app.press(state === 'offline' ? 'Cancel' : 'Close'), 'the question is closed');
      app.setComposer('');
    }
  } finally {
    await app.quit();
    stub.stop();
  }

  for (const [variant, expected] of [['', ['This Mac', 'Work laptop', 'Home desktop']], ['none', ['No computer is online.']], ['fail', ['Main: claude.ai could not be reached.']]]) {
    const menuStub = await startLinkedStub(variant);
    const menuApp = new App(bundle, { address: menuStub.address, appearance, tag: '17' });
    let items = [];
    try {
      await signInToChatStub(menuApp, menuStub);
      check(menuApp.openRail(), 'the projects rail opens');
      check(await until('runs on', () => {
        if (!menuApp.openMenuButton('Actions for Website')) return false;
        const item = menuApp.waitFor(node => node.role === 'AXMenuItem' && node.title?.startsWith('Runs on'));
        items = item ? menuApp.menuItemsUnder(item.title) : [];
        menuApp.closeMenu();
        return expected.every(name => items.some(title => title?.startsWith(name)));
      }, 30), `Runs on lists ${expected.join(', ')}`) || console.log(items);
    } finally {
      await menuApp.quit();
      menuStub.stop();
    }
  }
}

// The Chips tab and page against the stub's list: its tab and count, the page's list, its failure and its empty state, and Start and Dismiss on the chips of a chat the Mac no longer has.
async function chipsPageFlow(bundle, appearance) {
  const stub = await startChipStub({ list: true });
  console.log(`\n== ${appearance}: Chips tab and page`);
  const app = new App(bundle, { address: stub.address, appearance, tag: '13' });
  const posted = kind => stub.calls.filter(call => call.startsWith(`/api/chips/${kind}`)).map(call => JSON.parse(call.slice(call.indexOf('{'))));
  const settled = async (kind, n) => until(`${kind} ${n}`, () => posted(kind).length === n, 15);
  // A group's heading is a button when it opens its chat and text when it does not, and either may carry its words as a name rather than a value.
  const sees = text => app.hasText(text) || !!app.find(node => node.desc === text || node.title === text);
  const toEnd = async () => { app.scrollChat(1); await sleep(700); };
  // The page's scroll bar is drawn a beat after its rows, so the scroll is asked again on each poll until the rows below the fold are there.
  const scrolledTo = (name, seen) => until(name, () => { app.scrollChat(1); return seen(); }, 15);
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.rows() === stub.rows.length), 'the chip stub lists its chats');
    if (!check(await until('tab', () => app.hasButton('Chips', '5 waiting'), 15), 'the sidebar has a Chips tab that counts the 5 chips waiting')) app.dump();
    await app.both('chips-tab');

    check(app.press('Chips'), 'the Chips tab opens the page');
    if (!check(await until('page', () => app.hasText('Add a retry to the upload step'), 15), 'the page lists the chips of every chat')) console.log(app.texts());
    const lines = app.texts().split('\n');
    check(['5 chips waiting', 'Add a retry to the upload step', 'Starts in ~/Projects/site on Opus 5.5 at High effort'].every(line => lines.includes(line)) && sees('Suggest a task on a named account'), 'the page counts its chips, names the maker and says where a chip starts');
    await sleep(800);
    await app.both('chips-page');

    // The chats the Mac no longer has come last, under the fold of the window.
    if (!check(await scrolledTo('gone', () => sees('Chat no longer on this Mac') && app.hasText('Remove the old upload script')), 'the chips of a gone chat sit together under their own heading')) app.dump();
    app.settle = () => toEnd();
    await app.both('chips-gone');
    app.settle = null;

    stub.setMode('error');
    app.chooseRow(0);
    await sleep(600);
    check(app.press('Chips'), 'the Chips tab opens the page again');
    check(await until('error', () => app.hasText('Could not load chips: The stub is down.'), 15), 'a failed list says why, with Try again');
    check(app.hasButton('Try again'), 'the failure offers Try again');
    await sleep(600);
    await app.both('chips-error');
    stub.setMode('list');
    check(app.press('Try again') && await until('retry', () => app.hasText('Add a retry to the upload step'), 15), 'Try again lists the chips');
    check(await scrolledTo('retry gone', () => app.hasText('Remove the old upload script')), 'the gone chat chips are listed again');

    // The last Start session and Dismiss are on the chat-less chips, which have no home folder, so the post must carry the folder they start in.
    await scrolledTo('start button', () => app.hasText('Archive the upload logs'));
    await toEnd();
    check(app.press('Start session', { last: true }) && await settled('start', 1), 'Start session on a chip of a gone chat posts');
    const start = posted('start')[0] ?? {};
    check(start.sessionId === 'chip-gone' && start.toolUseId === 'chip-gone-tool-2' && start.confirmCwd === '/Users/me/Projects/site', `the start names the gone chat's chip and the folder it starts in (${JSON.stringify(start)})`);
    check(await until('count 4', () => app.hasButton('Chips', '4 waiting'), 15), 'the tab count falls to 4 without a relaunch');
    check(await until('start gone', () => !app.hasText('Archive the upload logs'), 15), 'the started chip leaves the list');
    await scrolledTo('dismiss button', () => app.hasText('Remove the old upload script'));
    await toEnd();
    check(app.press('Dismiss', { last: true }) && await settled('dismiss', 1), 'Dismiss on a chip of a gone chat posts');
    const dismiss = posted('dismiss')[0] ?? {};
    check(dismiss.sessionId === 'chip-gone' && dismiss.toolUseId === 'chip-gone-tool' && dismiss.confirmCwd === '/Users/me/Projects/site', `the dismissal names the gone chat's chip and its folder (${JSON.stringify(dismiss)})`);
    check(await until('count 3', () => app.hasButton('Chips', '3 waiting'), 15), 'the tab count falls to 3');
    check(await until('no gone group', () => !sees('Chat no longer on this Mac'), 15), 'a group with no chips left goes');

    for (let n = 2; n <= 4; n += 1) {
      await toEnd();
      check(app.press('Dismiss', { last: true }) && await settled('dismiss', n), `Dismiss posts for the ${n === 4 ? 'last' : 'next'} chip`);
    }
    check(await until('empty', () => app.hasText('No chips waiting.'), 15), 'with none left the page says so');
    check(await until('toast gone', () => !app.hasText('Dismissed'), 20), 'the toast clears');
    await sleep(600);
    await app.both('chips-empty');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// The projects rail, docked at the default size and a sheet at the smallest: the menu bar command, a pick, the waiting dot, and naming a project in the rail with no sheet.
// The page's `rail` set (apple/scripts/page-shots.mjs) draws the same data and states.
async function railFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: projects rail, docked and sheet, naming in the rail`);
  const stub = await startSidebarStub({ variant: 'rail', anyIndex: true });
  const app = new App(bundle, { address: stub.address, appearance, tag: '14' });
  const field = () => app.find(node => node.role === 'AXTextField');
  const lists = title => !!app.find(node => [node.desc, node.title, node.value, node.help].some(text => String(text ?? '').includes(title)));
  const listed = () => console.log(`     the list holds: ${JSON.stringify(app.outline())}`);
  const saved = (route, text) => stub.calls.some(call => call.startsWith(`/api/${route} `) && call.includes(text));
  // Types a name into the rail's open field and saves it with Return.
  const name = async text => {
    const steps = [() => app.set(field(), 'AXFocused', true), () => app.set(field(), 'AXValue', text), () => app.act(field(), 'AXConfirm')];
    const refused = steps.findIndex(step => !(field() && step()));
    if (refused < 0 && await until('saved', () => !field())) return true;
    console.log(`     ${refused < 0 ? 'the field stayed open' : `the field refused its ${['focus', 'text', 'Return'][refused]}`}. The stub was asked: ${stub.calls.slice(-3).join(' | ') || 'nothing'}`);
    return false;
  };
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.sessionRows().length > 0), 'the rail stub lists its chats');
    check(!app.railOpen() && app.projectsDot(), 'the rail starts shut, and the button carries a dot because Docs has a chat waiting');
    await app.both('rail-closed');

    check(app.menu('View', 'Projects') && await until('opened', () => app.railOpen() && !!app.railRow('Website')), 'the Projects command in the View menu opens the rail');
    check(!app.projectsDot(), 'the dot goes while the rail is open');
    if (!check(app.press('Website') && await until('website', () => lists('Redo the landing page')), 'a pick shows the project\'s chats')) listed();
    check(app.railOpen(), 'a pick leaves the docked rail open');
    await app.railShots('rail-open');

    // At the smallest size the rail is a sheet that a pick closes.
    app.resize(MIN_SIZE);
    await sleep(700);
    if (!check(app.openRail() && app.press('Docs') && await until('picked', () => !app.railOpen() && lists('Review the handbook')), 'a pick in the sheet shows the project and closes the sheet')) listed();
    check(app.pickView('Website') && await until('shut', () => !app.railOpen()), 'a second pick closes the sheet again');
    app.resize(DEFAULT_SIZE);
    await sleep(700);
    check(await app.closeRail(), 'the command shuts the docked rail');

    await app.railShots('rail-new-project', () => !!field() || (app.press('New project') && !!field()));
    await app.railShots('rail-rename', () => !!field() || (app.projectMenu('Website', 'Rename') && !!field()));
    const asks = 'Delete project \u201CEmpty\u201D?';
    await app.railShots('rail-delete-ask', () => app.hasText(asks) || (app.projectMenu('Empty', 'Delete project') && app.hasText(asks)), async () => { app.press('Cancel'); await sleep(400); });

    check(app.openRail() && app.press('New project') && await until('field', () => !!field()), 'New project turns into a field in the rail');
    check(!app.find(node => node.role === 'AXSheet'), 'naming a project opens no sheet');
    check(await name('Archive') && await until('added', () => saved('layout/project/add', 'Archive') && !!app.railRow('Archive')), 'a new project is saved and listed');
    check(app.projectMenu('Docs', 'Rename') && await until('rename', () => !!field()), 'Rename turns the project\'s row into a field');
    check(!app.find(node => node.role === 'AXSheet'), 'renaming a project opens no sheet');
    check(await name('Handbook') && await until('renamed', () => saved('layout/project/rename', 'Handbook') && !!app.railRow('Handbook')), 'an inline rename is saved and shows');

    // A click on the Projects button closes the rail and saves the name typed in it, as clicking away does on the page.
    check(app.press('New project') && await until('field', () => !!field()) && app.set(field(), 'AXFocused', true) && app.set(field(), 'AXValue', 'Later'), 'a name is typed and left unsaved');
    check(app.press('Projects') && await until('kept', () => !app.railOpen() && saved('layout/project/add', 'Later')), 'the Projects button closes the rail and saves the name');
    check(app.openRail() && await until('listed', () => !!app.railRow('Later')) && await app.closeRail(), 'the saved project is listed, and the command shuts the rail again');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// Move to and Nest under on a Mac open the page's search list in a popover. Shoots it open, with a query that finds something, with one that finds nothing and for sessions,
// then checks that choosing a result, by a press and by Return, sends the move. The page's `find` set (apple/scripts/page-shots.mjs) draws the same data and states.
async function findFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: search in Move to and Nest under`);
  const stub = await startSidebarStub({ variant: 'rail', anyIndex: true });
  const app = new App(bundle, { address: stub.address, appearance, tag: '15' });
  const sent = (route, text) => stub.calls.some(call => call.startsWith(`/api/layout/${route} `) && call.includes(text));
  const row = 'Still working';
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    if (!check(await until('rows', () => app.rowTitled(row) >= 0), 'the stub lists its chats')) console.log(`     the list holds: ${JSON.stringify(app.outline())}`);
    const items = app.titledMenu(row);
    app.closeMenu();
    check(['Move to', 'Nest under'].every(name => items.some(item => item.startsWith(name))), `the row menu offers Move to and Nest under (${items.join(' | ')})`);

    await app.findShots('find-places', 'Move to', row);
    await app.findShots('find-places-query', 'Move to', row, { query: 'doc' });
    await app.findShots('find-places-none', 'Move to', row, { query: 'zzzz', see: 'Nothing matches.' });
    await app.findShots('find-sessions', 'Nest under', row);

    check(await app.openFind('Move to', row) && app.set(app.findField(), 'AXValue', 'doc'), 'Move to takes a query');
    check(await until('found', () => !!app.findChoice('Handbook', 'Docs') && !app.findChoice('Pipeline')), 'doc finds Handbook, with its project Docs as its value, and nothing else');
    check(app.act(app.findChoice('Handbook', 'Docs')) && await until('moved', () => sent('move', '"group":"g3"')), 'pressing Handbook sends the move to its group');
    check(await until('closed', () => !app.findField(), 6), 'choosing a place closes the list');

    check(await app.openFind('Nest under', row) && app.set(app.findField(), 'AXValue', 'nothing'), 'Nest under takes a query');
    check(await until('found', () => !!app.findChoice('Nothing to look at') && !app.findChoice('This turn failed')), 'nothing finds the session by its title');
    check(app.enter() && await until('nested', () => sent('nest', '"parent":"mark-4"')), 'Return chooses the lit first result and sends the nest');
    check(await until('closed', () => !app.findField(), 6), 'choosing a session closes the list');
  } finally {
    await app.quit();
    stub.stop();
  }
}

// A group, a project and a row in the middle of a drag, which the Debug build puts the sidebar into (drag.txt): a group over the slot after Support with the Move strip
// over the header, a group over the Docs row of the rail, a project over the slot before Website, a row under Nest here and a selection under Can't nest,
// a family over the edge of Support with the ring round the whole section, and a row over the empty Started here with its Drop here line.
// The page's `drag` set (apple/scripts/page-shots.mjs) holds a real pointer drag over the same data.
async function dragFlow(bundle, appearance) {
  console.log(`\n== ${appearance}: drags in the sidebar`);
  const stub = await startSidebarStub({ variant: 'drag', anyIndex: true });
  const app = new App(bundle, { address: stub.address, appearance, tag: '16' });
  try {
    await app.launch();
    app.type('whatever');
    app.submit();
    check(await until('rows', () => app.sessionRows().length > 0), 'the drag stub lists its chats');
    check(await app.closeRail(), 'the rail starts shut');

    await app.setDrag('group-slot');
    check(await until('strip', () => app.hasText('Move to')), 'a carried group puts the Move strip over the header');
    await app.both('drag-group-slot');
    await app.setDrag('none');

    await app.setDrag('nest');
    check(await until('nest', () => app.hasText('Nest here')), 'a row under a carried row says Nest here');
    await app.both('drag-nest');
    await app.setDrag('cant-nest');
    check(await until('refused', () => app.hasText("Can't nest")), "a selection over one of its own rows says Can't nest");
    await app.both('drag-cant-nest');
    await app.setDrag('none');
    check(await until('cleared', () => !app.hasText('Nest here') && !app.hasText("Can't nest")), 'ending the drag clears the hint');

    await app.setDrag('section');
    check(await until('hint', () => app.hasText('Drop here')), 'a carried row shows Drop here in the lists with nothing in them');
    await app.both('drag-section-ring');
    await app.setDrag('drop-here');
    check(await until('hint', () => app.hasText('Drop here')), 'a carried row over an empty list keeps its Drop here line');
    await app.both('drag-drop-here');
    await app.setDrag('none');
    check(await until('hint gone', () => !app.hasText('Drop here')), 'ending the drag takes the Drop here lines away');

    check(app.openRail(), 'the rail opens');
    await app.setDrag('group-rail');
    check(await until('strip gone', () => !app.hasText('Move to')), 'the Move strip steps aside while the rail is open');
    await app.shot(`${app.tag}-drag-group-rail-${app.appearance}-default`);
    await app.setDrag('none');
    await app.railShots('drag-project-slot', async () => { await app.setDrag('project-slot'); return true; }, async () => { await app.setDrag('none'); });
  } finally {
    await app.quit();
    stub.stop();
  }
}

// MARK: Journeys

// The stub for each journey's `stub`: where the app signs in, when its sidebar is ready, and how a chat id becomes its title.
async function journeyStub(kind) {
  if (kind === 'routines') {
    const { server } = routinesStub({ accept: true });
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    return { address: `http://localhost:${server.address().port}`, ready: app => app.headings() >= 4, stop: () => { server.closeAllConnections(); server.close(); } };
  }
  const stub = kind === 'chip' ? await startChipStub() : kind === 'files' ? await startFilesStub() : await startChatStub({ decisions: true, archive: kind === 'archive' });
  // The archive stub's family row has a session under it, which the sidebar may draw as a row of its own.
  return { address: stub.address, ready: app => (kind === 'archive' ? app.rows() >= stub.rows.length : app.rows() === stub.rows.length), titleOf: id => titleOf(stub, id), stop: () => stub.stop() };
}

// What the window offers when a step can't find its button, so the next run can be fixed from the record.
const offered = app => app.findAll(node => node.role === 'AXButton').map(node => app.label(node) || node.title || '').filter(Boolean).slice(0, 14).join(', ');
const FORM_FIELDS = ['Title', 'Group', 'Schedule', 'Jitter', 'Folder'];

// Each verb of journeys.mjs on the Mac, through accessibility. A verb throws the reason a step failed.
const MAC_VERBS = {
  open: async (app, stub, id) => {
    const title = stub.titleOf(id);
    if (!await app.chooseRowNamed(title)) throw new Error(`the sidebar has no row for ${id}, "${title}"`);
  },
  type: async (app, stub, text) => {
    if (!(app.focusComposer() && app.type(text))) throw new Error('the composer could not be typed into');
    await sleep(400);
    if (!app.composerText().includes(text)) throw new Error(`the composer holds "${app.composerText()}"`);
  },
  key: async (app, stub, key) => {
    const r = await app.keysQuiet(key === 'Enter' ? 'return' : key.toLowerCase());
    if (r.ok !== true) throw new Error(`the ${key} key was not sent: ${r.error ?? 'no reason'}`);
  },
  press: async (app, stub, name, { card, nth = 0, mac = name } = {}) => {
    if (!(card ? app.pressHelped(card, nth) : app.press(mac))) throw new Error(`no ${name} button${card ? ` on the card "${card}"` : ''} (the window offers: ${offered(app)})`);
  },
  pick: async (app, stub, [question, ...options]) => {
    for (const o of options) if (!app.pressHelped(question, o)) throw new Error(`no option ${o} on the question "${question}"`);
  },
  // A link in a row the thread has not drawn is not in the tree, so the thread is stepped from the top to the end until the link shows.
  link: async (app, stub, text) => {
    let at = -1;
    if (!await until(text, () => app.clickLink(text) || (app.scrollChat(Math.min(1, (at += 1) * 0.1)), false), 20)) throw new Error(`the chat has no link ${text}`);
  },
  search: async (app, stub, text) => {
    if (!app.openSearch()) throw new Error(`no Search button (the window offers: ${offered(app)})`);
    const box = app.searchField();
    app.set(box, 'AXFocused', true);
    const put = app.run('set', JSON.stringify(box.path), 'AXValue', JSON.stringify(text));
    if (put.ok !== true) throw new Error(`the search field would not take text: ${put.error ?? JSON.stringify(put)} (field ${box.pos.join('x')} role ${box.role} path ${box.path.join('.')})`);
  },
  // A hit is pressed where it is, and the dialog closes on the choice.
  choose: async (app, stub, n) => { const hit = app.hits()[n]; if (!hit || !app.act(hit)) throw new Error(`the dialog has no result ${n}`); },
  route: async (app, stub, name) => { if (!app.press(name[0].toUpperCase() + name.slice(1))) throw new Error(`no ${name} link in the sidebar footer`); },
  // A menu button is a menu button, a pop-up button or a plain button by how the window draws it, so it is found by name in all three.
  menu: async (app, stub, name) => {
    const button = app.find(node => ['AXMenuButton', 'AXPopUpButton', 'AXButton'].includes(node.role) && [app.label(node), node.title, node.desc].includes(name));
    if (!button || !app.act(button)) throw new Error(`no ${name} menu button (the window offers: ${offered(app)})`);
  },
  item: async (app, stub, name) => {
    const entry = app.waitFor(node => node.role === 'AXMenuItem' && node.title?.startsWith(name));
    if (!entry || !app.act(entry)) throw new Error(`the open menu has no ${name} item`);
  },
  // A field is found by its label, or by its place among the form's text fields. The prompt is the form's text area.
  fill: async (app, stub, { field, text }) => {
    const fields = app.findAll(node => node.role === 'AXTextField' && node.path.length > 4);
    const box = field === 'Prompt text' ? app.findAll(node => node.role === 'AXTextArea').at(-1)
      : fields.find(node => [node.desc, node.title, node.help].includes(field)) ?? fields[FORM_FIELDS.indexOf(field)];
    if (!box || !(app.set(box, 'AXFocused', true) && app.set(box, 'AXValue', text))) throw new Error(`the form has no ${field} field (it has ${fields.length} text fields)`);
  },
};

// A search's results are the dialog's hits.
const results = app => app.hits().length;
// Each sidebar row's roles and hover text, for a failed count.
const rowDump = app => {
  const nodes = app.tree();
  return app.sessionRowNodes().map(row => nodes.filter(node => node.path.length > row.path.length && node.path.slice(0, row.path.length).join() === row.path.join())
    .map(node => `${node.path.length - row.path.length}:${node.role}${node.help ? `[${node.help}]` : ''}${typeof node.value === 'string' && node.value ? `=${node.value}` : ''}`).join(' '));
};

// What the window should show once the step is done.
const macShows = (app, expect) => !expect || ('results' in expect ? results(app) === expect.results : 'gone' in expect ? !app.hasText(expect.gone) : [].concat(expect.text).every(text => app.hasText(text)));

// Plays one journey in a fresh app on a fresh stub. A failed step is recorded and still shot, and the rest are skipped. Nothing here goes through check().
// A setup that fails (the stub, the launch, sign-in) fails the journey's first step with its reason, so the next journey still runs.
async function playJourney(bundle, appearance, journey) {
  console.log(`\n== ${appearance}: journey ${journey.id}`);
  const records = [];
  let stub;
  let app;
  try {
    let ready = false;
    let setupError = null;
    try {
      stub = await journeyStub(journey.stub);
      app = new App(bundle, { address: stub.address, appearance, tag: 'j' });
      await app.launch();
      app.type('whatever');
      app.submit();
      ready = await until('ready', () => stub.ready(app), 20);
    } catch (e) {
      setupError = e;
    }
    let failedAt = null;
    for (const [i, step] of journey.steps.entries()) {
      const record = { journey: journey.id, step: step.id, n: i + 1, status: 'ok', reason: '' };
      records.push(record);
      if (failedAt) Object.assign(record, { status: 'skipped', reason: `after ${failedAt}` });
      else {
        try {
          if (setupError) throw setupError;
          if (!ready) throw new Error('the app did not list its chats');
          const verb = verbOf(step);
          await MAC_VERBS[verb](app, stub, step.do[verb], step.do);
          // A results count that is off names what the sidebar held, so the run says which rows were counted.
          if (!await until(step.id, () => macShows(app, step.expect), 15)) throw new Error(`${JSON.stringify(step.expect)} did not show${'results' in (step.expect ?? {}) ? ` (sidebar ${JSON.stringify(app.outline())}, ${app.rows()} rows: ${JSON.stringify(rowDump(app))})` : ''}`);
        } catch (e) {
          failedAt = step.id;
          Object.assign(record, { status: 'failed', reason: e.message.split('\n')[0] });
        }
      }
      if (record.status === 'failed') console.log(`JOURNEY mac ${journey.id}/${step.id}: ${record.reason}`);
      // An open native menu stops the window drawing its own shot, so a menu step that opened one has none.
      if (record.status !== 'skipped' && !setupError && !(record.status === 'ok' && verbOf(step) === 'menu')) {
        await sleep(800);
        await app.shot(`${shotName(journey.id, i + 1, step.id)}-${appearance}-default`);
      }
    }
  } finally {
    // The app refuses a quit with a beep while an alert is open, so a journey that ends on one closes it first.
    try { if (app?.tree().some(node => node.role === 'AXSheet')) app.press('OK') || app.press('Cancel'); } catch { /* the app is gone */ }
    await app?.quit();
    stub?.stop();
  }
  return records;
}

// Every journey in light, the record written after each so a crash keeps what was played.
async function journeysFlow(bundle, appearance) {
  const wanted = (option('--journey') || '').split(',').filter(Boolean);
  const records = [];
  for (const journey of JOURNEYS.filter(j => !wanted.length || wanted.includes(j.id))) {
    records.push(...await playJourney(bundle, appearance, journey));
    fs.writeFileSync(path.join(OUT, 'journeys-mac.json'), JSON.stringify(records, null, 2));
  }
  const bad = records.filter(r => r.status !== 'ok').length;
  console.log(`Journeys: ${records.length - bad} of ${records.length} steps ok.`);
}

const cleanup = async () => {
  for (const pid of pids) { try { process.kill(pid, 'SIGKILL'); } catch { /* already gone */ } }
  for (const server of servers) { try { process.kill(server.pid, 'SIGCONT'); } catch {} await server.stop(); }
  for (const suite of suites) spawnSync('defaults', ['delete', suite], { stdio: 'ignore', timeout: 10_000 });
};
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => cleanup().finally(() => process.exit(130)));

fs.mkdirSync(OUT, { recursive: true });
let exitCode = 1;
try {
  const bundle = await withLock(BUILD_LOCK, () => {
    const built = build({ release: false });
    compileHelper();
    return built;
  });
  const flows = argv.includes('--files-only') ? ['files'] : argv.includes('--approvals-only') ? ['approvals'] : argv.includes('--widgets-only') ? ['widgets'] : argv.includes('--chats-only') ? ['chats', 'widgets'] : FLOW ? FLOW : FLOWS.filter(flow => flow !== 'journeys' && (flow !== 'files' || !argv.includes('--no-files')));
  for (const appearance of APPEARANCES) {
    if (flows.includes('main')) {
      await mainFlow(bundle, appearance, !argv.includes('--no-chat'));
      await emptyAndLocked(bundle, appearance);
      await badAddresses(bundle, appearance);
    }
    if (flows.includes('marks')) await marks(bundle, appearance);
    if (flows.includes('chats')) await chatFlow(bundle, appearance);
    if (flows.includes('chats')) await heldCutFlow(bundle, appearance);
    if (flows.includes('chats')) await chatsMoreFlow(bundle, appearance);
    if (flows.includes('chats')) await chatsHeldFlow(bundle, appearance);
    if (flows.includes('chats')) await chatLinksFlow(bundle, appearance);
    if (flows.includes('widgets')) await widgetFlow(bundle, appearance);
    if (flows.includes('widgets')) await widgetsMoreFlow(bundle, appearance);
    if (flows.includes('accounts')) await accountsFlow(bundle, appearance);
    if (flows.includes('accounts')) await bannerStatesFlow(bundle, appearance);
    if (flows.includes('accounts')) await accountStatesFlow(bundle, appearance);
    if (flows.includes('approvals')) await approvalsFlow(bundle, appearance);
    if (flows.includes('approvals')) await approvalsMoreFlow(bundle, appearance);
    if (flows.includes('organise')) await organiseFlow(bundle, appearance);
    if (flows.includes('routines')) await routinesFlow(bundle, appearance);
    if (flows.includes('routines')) await routinesEmptyFlow(bundle, appearance);
    if (flows.includes('routines')) await routinesStatesFlow(bundle, appearance);
    if (flows.includes('files')) await filesFlow(bundle, appearance);
    if (flows.includes('files')) await subSessionsFlow(bundle, appearance);
    if (flows.includes('files')) await subagentsFlow(bundle, appearance);
    if (flows.includes('groups')) await groupsFlow(bundle, appearance);
    if (flows.includes('terminal')) await terminalFlow(bundle, appearance);
    if (flows.includes('terminal')) await terminalStatesFlow(bundle, appearance);
    if (flows.includes('terminal')) await bashCardsFlow(bundle, appearance);
    if (flows.includes('composer')) await composerFlow(bundle, appearance);
    if (flows.includes('composer')) await composerStatesFlow(bundle, appearance);
    if (flows.includes('chips')) { await chipsFlow(bundle, appearance); await chipsPageFlow(bundle, appearance); }
    if (flows.includes('search')) await searchFlow(bundle, appearance);
    if (flows.includes('rail')) await railFlow(bundle, appearance);
    if (flows.includes('find')) await findFlow(bundle, appearance);
    if (flows.includes('drag')) await dragFlow(bundle, appearance);
    if (flows.includes('sidebar')) await sidebarFlow(bundle, appearance);
    if (flows.includes('linked')) await linkedFlow(bundle, appearance);
    if (flows.includes('journeys') && appearance === 'light') await journeysFlow(bundle, appearance);
  }
  // watch() has already failed a check for each app that came forward.
  if (!cameToFront.length) check(true, `no test app came to the front (${frontChecks} samples)`);
  const sounds = await speakers.heard(launched).catch(error => [error.message]);
  check(!sounds.length, `no test app made a sound (${launched.size} apps)${sounds.map(line => `\n    ${line}`).join('')}`);
  console.log(failures.length ? `\n${failures.length} check(s) failed:\n${failures.map(f => `  ${f}`).join('\n')}` : '\nAll checks passed.');
  console.log(`Screenshots: ${OUT}`);
  exitCode = failures.length ? 1 : 0;
} catch (error) {
  console.error(error.stack || error);
} finally {
  await cleanup();
}
const left = [...services].filter(service => spawnSync('security', ['find-generic-password', '-s', service], { timeout: 15_000 }).status !== 44);
if (left.length) console.log(`Keychain items left for: ${left.join(', ')}`);
process.exit(exitCode);
