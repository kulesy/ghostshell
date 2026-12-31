#!/usr/bin/env node
// Installs origin/main's iPhone app on the owner's phone. A scheduler runs it every hour, and each run prints one line.
// It stays off until apple/Local.xcconfig in the main checkout names a team and a phone. Setup is in apple/README.md.
//   node apple/scripts/phone.mjs [--now] [--dry-run] [--status] [--ref <commit>]
// --ref builds another commit, such as a branch to try on the phone before it merges.
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { acquire } from '../../lib/lock.mjs';
import { checkNoHooks } from './build.mjs';
import { writeWhole } from './request-file.mjs';

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const STATE_DIR = path.join(os.homedir(), '.config', 'ghostshell-phone');
const STATE = path.join(STATE_DIR, 'state.json');
// A checkout of its own, so a build never reads or moves the live one.
const CHECKOUT = path.join(STATE_DIR, 'checkout');
const DERIVED = path.join(STATE_DIR, 'build');
const LOG = path.join(os.homedir(), 'Library', 'Logs', 'ghostshell-phone', 'phone.log');
const LOCK = '/tmp/ghostshell-phone.lock';
const DAY = 86_400_000;
const PROFILES = path.join(os.homedir(), 'Library', 'Developer', 'Xcode', 'UserData', 'Provisioning Profiles');
const OLD_PROFILES = path.join(STATE_DIR, 'old-profiles');
const BUNDLE = 'com.kulesy.ghostshell.iphone';

export function parseXcconfig(text) {
  const settings = {};
  for (const line of text.split('\n')) {
    const match = /^\s*(\w+)\s*=\s*(.*?)\s*$/.exec(line.replace(/\/\/.*/, ''));
    if (match?.[2]) settings[match[1]] = match[2];
  }
  return settings;
}

// True with under 2 days left on the signing profile, or 5 days after the install when its expiry isn't known.
export function profileDue({ expiresAt, installedAt, now }) {
  if (expiresAt) return Date.parse(expiresAt) - now < 2 * DAY;
  return !installedAt || now - Date.parse(installedAt) > 5 * DAY;
}

// Reinstalls when the profile is due, and a build waits for the Swift runner's VMs until the last day.
// With no expiry known, the install date stands in for the last day too: urgent after 6 days.
export function decide({ expiresAt, installedAt, changed, now, force, vmRunning }) {
  if (force) return 'install';
  const left = expiresAt ? (Date.parse(expiresAt) - now) / DAY : null;
  const days = installedAt ? (now - Date.parse(installedAt)) / DAY : null;
  if (!changed && !profileDue({ expiresAt, installedAt, now })) return 'current';
  const urgent = left !== null ? left < 1 : days > 6;
  return vmRunning && !urgent ? 'wait' : 'install';
}

// What to report when a reinstall that was due on expiry got no later date, or ''.
export function unrenewed(before, after, now) {
  if (!before || !after || Date.parse(before) - now >= 2 * DAY || Date.parse(after) > Date.parse(before)) return '';
  return `signing profile did not renew, expires ${after}`;
}

// The cached profiles of the app and what it embeds. `appId` is `<team>.<bundle id>`.
export function ownProfiles(profiles) {
  return profiles.filter(({ appId }) => `${appId.slice(appId.indexOf('.') + 1)}.`.startsWith(`${BUNDLE}.`)).map(p => p.file);
}

// Why the phone can't take an install, or '' when it can. `disconnected` is a paired phone in reach, because devicectl connects when asked.
// Xcode 27 moves these fields to `properties`, so both shapes are read.
export function phoneProblem(devices, udid) {
  const phone = devices.find(d => (d.properties?.hardware?.udid ?? d.hardwareProperties?.udid) === udid);
  if (!phone) return 'not in the device list';
  const link = phone.properties?.connection ?? phone.connectionProperties ?? {};
  if (link.pairingState !== 'paired') return `pairing state ${link.pairingState}`;
  const state = link.state ?? link.tunnelState;
  return state === 'connected' || state === 'disconnected' ? '' : `connection state ${state}`;
}

export function redact(text, { team, device }) {
  if (team) text = text.replaceAll(team, '<team>');
  if (device) text = text.replaceAll(device, '<device>');
  return text;
}

// The first few `error:` lines of a failed command, or its last line when it has none.
export function failure(output) {
  const lines = output.split('\n').map(l => l.trim()).filter(Boolean);
  const errors = [...new Set(lines.filter(l => /\berror:/i.test(l)))].slice(0, 3);
  return (errors.join(' | ') || lines.at(-1) || 'no output').slice(0, 600);
}

function run(command, args, input) {
  const r = spawnSync(command, args, { input, encoding: 'utf8', maxBuffer: 1 << 26, timeout: 5 * 60_000 });
  if (r.status !== 0) throw new Error(`${command} failed: ${failure(r.stderr || r.error?.message || r.stdout)}`);
  return r.stdout.trim();
}

const git = (dir, ...args) => run('git', ['-C', dir, ...args]);

const log = line => fs.appendFileSync(LOG, `${new Date().toISOString()} ${line}\n`);

// Runs with its output going to the log, and throws the errors from this command's part of it.
function logged(command, args, options) {
  const from = fs.existsSync(LOG) ? fs.statSync(LOG).size : 0;
  const fd = fs.openSync(LOG, 'a');
  const r = spawnSync(command, args, { ...options, stdio: ['ignore', fd, fd] });
  fs.closeSync(fd);
  if (r.status !== 0) throw new Error(failure(r.error?.message ?? fs.readFileSync(LOG).subarray(from).toString()));
}

function readState() {
  try { return JSON.parse(fs.readFileSync(STATE, 'utf8')); } catch (error) {
    if (error.code === 'ENOENT' || error instanceof SyntaxError) return {};
    throw error;
  }
}

const save = state => writeWhole(STATE, `${JSON.stringify(state, null, 2)}\n`);

// True when something under apple/ changed since the installed commit, or that commit can't be compared.
function appleChanged(dir, from, to) {
  if (from === to) return false;
  if (!from || spawnSync('git', ['-C', dir, 'merge-base', '--is-ancestor', from, to]).status !== 0) return true;
  return git(dir, 'log', '--format=%H', `${from}..${to}`, '--', 'apple') !== '';
}

// The Swift runner names its throwaway VMs sr-*. No tart means no VMs. A scheduler's PATH may lack Homebrew.
function runnerVmRunning() {
  const r = spawnSync('tart', ['list', '--source', 'local', '--format', 'json'],
    { encoding: 'utf8', timeout: 60_000, env: { ...process.env, PATH: `${process.env.PATH}:/opt/homebrew/bin` } });
  return r.status === 0 && JSON.parse(r.stdout).some(vm => vm.Name.startsWith('sr-') && vm.State === 'running');
}

function listDevices() {
  const file = path.join(os.tmpdir(), `ghostshell-phone-devices-${process.pid}.json`);
  try {
    run('xcrun', ['devicectl', 'list', 'devices', '--json-output', file]);
    return JSON.parse(fs.readFileSync(file, 'utf8')).result.devices;
  } finally {
    fs.rmSync(file, { force: true });
  }
}

// One field of a signing profile, or null when it can't be read.
function profileField(file, key) {
  try {
    const plist = run('security', ['cms', '-D', '-i', file]);
    return run('plutil', ['-extract', key, 'raw', '-o', '-', '-'], plist);
  } catch {
    return null;
  }
}

// Xcode reuses a cached profile until it runs out, so these move aside for it to fetch new ones.
function setAsideProfiles() {
  if (!fs.existsSync(PROFILES)) return;
  const cached = fs.readdirSync(PROFILES).map(name => path.join(PROFILES, name));
  const own = ownProfiles(cached.map(file => ({ file, appId: profileField(file, 'Entitlements.application-identifier') ?? '' })));
  fs.mkdirSync(OLD_PROFILES, { recursive: true });
  for (const file of own) fs.renameSync(file, path.join(OLD_PROFILES, path.basename(file)));
}

// Returns the installed app's expiry.
function buildAndInstall(main, head, settings, renew) {
  if (fs.existsSync(path.join(CHECKOUT, '.git'))) git(CHECKOUT, 'checkout', '--quiet', '--force', '--detach', head);
  else git(main, 'worktree', 'add', '--force', '--detach', CHECKOUT, head);

  const udid = settings.GHOSTSHELL_PHONE_DEVICE;
  // The checkout has no Local.xcconfig, so the settings go on the command line.
  const xcodebuild = ['xcodebuild', '-quiet', '-project', path.join(CHECKOUT, 'apple', 'GhostShell.xcodeproj'), '-scheme', 'GhostShelliPhone',
    '-configuration', 'Release', '-derivedDataPath', DERIVED, '-destination', `id=${udid}`, '-allowProvisioningUpdates', '-allowProvisioningDeviceRegistration',
    `DEVELOPMENT_TEAM=${settings.DEVELOPMENT_TEAM}`, `GHOSTSHELL_COMMIT=${head}`,
    `GHOSTSHELL_IPHONE_ENTITLEMENTS=${settings.GHOSTSHELL_IPHONE_ENTITLEMENTS ?? ''}`, `GHOSTSHELL_PASSKEY_DOMAIN=${settings.GHOSTSHELL_PASSKEY_DOMAIN ?? ''}`, 'build'];
  // The queue that takes turns on heavy work, on a Mac that has one.
  const heavy = path.join(os.homedir(), '.claude', 'scripts', 'heavy');
  const [command, ...args] = [...(fs.existsSync(heavy) ? [heavy, 'job', '--'] : []), 'taskpolicy', '-b', ...xcodebuild];
  if (renew) setAsideProfiles();
  logged(command, args, { cwd: CHECKOUT });

  const app = path.join(DERIVED, 'Build', 'Products', 'Release-iphoneos', 'GhostShelliPhone.app');
  checkNoHooks(app, [path.join(app, 'GhostShelliPhone'), ...fs.readdirSync(app).filter(n => n.endsWith('.dylib')).map(n => path.join(app, n))]);
  const expiresAt = profileField(path.join(app, 'embedded.mobileprovision'), 'ExpirationDate');
  logged('xcrun', ['devicectl', 'device', 'install', 'app', '--device', udid, app], { timeout: 10 * 60_000 });
  return expiresAt;
}

async function phone(argv) {
  const dry = argv.includes('--dry-run');
  const main = path.dirname(path.resolve(repo, git(repo, 'rev-parse', '--git-common-dir')));
  const config = path.join(main, 'apple', 'Local.xcconfig');
  const settings = fs.existsSync(config) ? parseXcconfig(fs.readFileSync(config, 'utf8')) : {};
  const ids = { team: settings.DEVELOPMENT_TEAM, device: settings.GHOSTSHELL_PHONE_DEVICE };
  const on = Boolean(ids.team && ids.device);
  if (argv.includes('--status')) {
    console.log(redact(`installs ${on ? 'on' : 'off'}, state ${JSON.stringify(readState())}`, ids));
    return 0;
  }
  if (!on) {
    console.log('phone installs are off: set DEVELOPMENT_TEAM and GHOSTSHELL_PHONE_DEVICE in apple/Local.xcconfig');
    return 0;
  }

  const say = line => {
    const clean = redact(line, ids).replaceAll('\n', ' ');
    if (!dry) log(clean);
    console.log(dry ? `dry run: ${clean}` : clean);
  };
  if (!dry) {
    fs.mkdirSync(STATE_DIR, { recursive: true });
    fs.mkdirSync(path.dirname(LOG), { recursive: true });
    await acquire(LOCK, { what: 'the phone install', checkout: repo, log });
  }
  let state = readState();
  const record = changes => { if (!dry) save(state = { ...state, ...changes }); };
  const fail = lastError => record({ lastError, lastErrorAt: new Date().toISOString() });

  try {
    git(main, 'fetch', '--quiet', 'origin', 'main');
    const ref = argv.includes('--ref') ? argv[argv.indexOf('--ref') + 1] : 'origin/main';
    const head = git(main, 'rev-parse', '--verify', `${ref}^{commit}`);
    const short = head.slice(0, 7);
    const now = Date.now();
    const verdict = decide({ expiresAt: state.expiresAt, installedAt: state.installedAt, changed: appleChanged(main, state.installedCommit, head), now,
      force: argv.includes('--now'), vmRunning: runnerVmRunning() });
    if (verdict === 'current') {
      const days = Math.floor((now - Date.parse(state.installedAt)) / DAY);
      say(`up to date, installed ${state.installedCommit.slice(0, 7)} ${days} day${days === 1 ? '' : 's'} ago`);
      return 0;
    }
    if (verdict === 'wait') {
      say(`waiting to install ${short}: a Swift runner VM is running`);
      return 0;
    }
    record({ lastAttemptAt: new Date(now).toISOString() });
    const problem = phoneProblem(listDevices(), ids.device);
    if (problem) {
      fail(`phone not reachable: ${problem}`);
      say(`phone not reachable: ${problem}`);
      return 0;
    }
    if (dry) {
      say(`would build ${short} and install it on the phone`);
      return 0;
    }
    const expiresAt = buildAndInstall(main, head, settings, profileDue({ expiresAt: state.expiresAt, installedAt: state.installedAt, now }));
    const stale = unrenewed(state.expiresAt, expiresAt, now);
    record({ installedCommit: head, installedAt: new Date().toISOString(), expiresAt, lastError: null, lastErrorAt: null });
    if (stale) fail(stale);
    say(`installed ${short} on the phone${stale ? `, but the ${stale}` : ''}`);
    return 0;
  } catch (error) {
    const reason = redact(error.message, ids);
    fail(reason);
    say(`install failed: ${reason}`);
    return 1;
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  try {
    process.exitCode = await phone(process.argv.slice(2));
  } catch (error) {
    console.log(`install failed: ${error.message.replaceAll('\n', ' ')}`);
    process.exitCode = 1;
  }
}
