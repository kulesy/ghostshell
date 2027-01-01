#!/usr/bin/env node
// Installs origin/main's iPhone app on the owner's phone, and its watch app on the watch when one is set. A scheduler runs it every hour, and each run prints one line.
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

// 'watch' is a current phone with a watch behind it: another commit, or a copy older than the phone's last re-sign.
export function decide({ expiresAt, installedAt, changed, now, force, watch, installedCommit, watchCommit, watchInstalledAt }) {
  if (force || changed || profileDue({ expiresAt, installedAt, now })) return 'install';
  return watch && (watchCommit !== installedCommit || !(Date.parse(watchInstalledAt) >= Date.parse(installedAt))) ? 'watch' : 'current';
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

// Why a device can't take an install, or '' when it can. `disconnected` is a paired device in reach, because devicectl connects when asked.
// Xcode 27 moves these fields to `properties`, so both shapes are read.
export function deviceProblem(devices, udid) {
  const device = devices.find(d => (d.properties?.hardware?.udid ?? d.hardwareProperties?.udid) === udid);
  if (!device) return 'not in the device list';
  const link = device.properties?.connection ?? device.connectionProperties ?? {};
  if (link.pairingState !== 'paired') return `pairing state ${link.pairingState}`;
  const state = link.state ?? link.tunnelState;
  return state === 'connected' || state === 'disconnected' ? '' : `connection state ${state}`;
}

// Why the built watch app can't run on the watch, or ''. `provisioned` is its profile's device list, null when unreadable.
export function watchProfileProblem(provisioned, watch) {
  if (!watch) return '';
  if (!provisioned) return "can't read the watch app's signing profile";
  return provisioned.includes(watch) ? '' : "the watch app's signing profile doesn't list the watch";
}

export function redact(text, { team, device, watch }) {
  if (team) text = text.replaceAll(team, '<team>');
  if (device) text = text.replaceAll(device, '<device>');
  if (watch) text = text.replaceAll(watch, '<watch>');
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
function profileField(file, key, format = 'raw') {
  try {
    const plist = run('security', ['cms', '-D', '-i', file]);
    return run('plutil', ['-extract', key, format, '-o', '-', '-'], plist);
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

const APP = path.join(DERIVED, 'Build', 'Products', 'Release-iphoneos', 'GhostShelliPhone.app');
const WATCH_APP = path.join(APP, 'Watch', 'GhostShellWatch.app');
const WATCH_PROFILE = path.join(WATCH_APP, 'embedded.mobileprovision');

const watchDevices = () => JSON.parse(profileField(WATCH_PROFILE, 'ProvisionedDevices', 'json'));

// Builds the iPhone app, which embeds the watch app. Returns why the watch's own build failed, or ''.
function build(main, commit, settings, { renew, watch }) {
  if (fs.existsSync(path.join(CHECKOUT, '.git'))) git(CHECKOUT, 'checkout', '--quiet', '--force', '--detach', commit);
  else git(main, 'worktree', 'add', '--force', '--detach', CHECKOUT, commit);

  // The build number rises with main, so the watch gets a copy it can tell from the last one.
  const number = git(main, 'rev-list', '--count', commit);
  // The queue that takes turns on heavy work, on a Mac that has one.
  const heavy = path.join(os.homedir(), '.claude', 'scripts', 'heavy');
  const xcodebuild = (scheme, udid) => {
    // The checkout has no Local.xcconfig, so the settings go on the command line.
    const [command, ...args] = [...(fs.existsSync(heavy) ? [heavy, 'job', '--'] : []), 'taskpolicy', '-b',
      'xcodebuild', '-quiet', '-project', path.join(CHECKOUT, 'apple', 'GhostShell.xcodeproj'), '-scheme', scheme,
      '-configuration', 'Release', '-derivedDataPath', DERIVED, '-destination', `id=${udid}`, '-allowProvisioningUpdates', '-allowProvisioningDeviceRegistration',
      `DEVELOPMENT_TEAM=${settings.DEVELOPMENT_TEAM}`, `GHOSTSHELL_COMMIT=${commit}`, `CURRENT_PROJECT_VERSION=${number}`,
      `GHOSTSHELL_IPHONE_ENTITLEMENTS=${settings.GHOSTSHELL_IPHONE_ENTITLEMENTS ?? ''}`, `GHOSTSHELL_PASSKEY_DOMAIN=${settings.GHOSTSHELL_PASSKEY_DOMAIN ?? ''}`, 'build'];
    logged(command, args, { cwd: CHECKOUT });
  };
  if (renew) setAsideProfiles();
  // Building for the watch registers it with the team, so the iPhone build after it embeds a watch app the watch can run.
  let watchFailed = '';
  if (watch) {
    try { xcodebuild('GhostShellWatch', watch); } catch (error) { watchFailed = `watch build failed: ${error.message}`; }
  }
  xcodebuild('GhostShelliPhone', settings.GHOSTSHELL_PHONE_DEVICE);
  checkNoHooks(APP, [path.join(APP, 'GhostShelliPhone'), ...fs.readdirSync(APP).filter(n => n.endsWith('.dylib')).map(n => path.join(APP, n))]);
  return watchFailed;
}

const install = (udid, app) => logged('xcrun', ['devicectl', 'device', 'install', 'app', '--device', udid, app], { timeout: 10 * 60_000 });

// Returns why the built watch app didn't go on the watch, or ''.
function installWatch(watch, watchFailed) {
  try {
    const problem = watchProfileProblem(fs.existsSync(WATCH_PROFILE) ? watchDevices() : null, watch);
    if (problem) return watchFailed || problem;
    install(watch, WATCH_APP);
    return '';
  } catch (error) {
    return `watch install failed: ${error.message}`;
  }
}

async function phone(argv) {
  const dry = argv.includes('--dry-run');
  const main = path.dirname(path.resolve(repo, git(repo, 'rev-parse', '--git-common-dir')));
  const config = path.join(main, 'apple', 'Local.xcconfig');
  const settings = fs.existsSync(config) ? parseXcconfig(fs.readFileSync(config, 'utf8')) : {};
  const ids = { team: settings.DEVELOPMENT_TEAM, device: settings.GHOSTSHELL_PHONE_DEVICE, watch: settings.GHOSTSHELL_WATCH_DEVICE };
  const on = Boolean(ids.team && ids.device);
  if (argv.includes('--status')) {
    let watch = 'watch not set';
    if (ids.watch) {
      const provisioned = fs.existsSync(WATCH_PROFILE) ? watchDevices() : undefined;
      const profile = provisioned === undefined ? 'not built yet' : provisioned === null ? "can't be read"
        : watchProfileProblem(provisioned, ids.watch) ? "doesn't list the watch" : 'lists the watch';
      watch = `watch set, watch profile ${profile}`;
    }
    console.log(redact(`installs ${on ? 'on' : 'off'}, ${watch}, state ${JSON.stringify(readState())}`, ids));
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
  // Records how the watch did, apart from the phone, so a watch failure never fails the phone's install.
  const watched = (commit, error) => record(error ? { watchError: redact(error, ids), watchErrorAt: new Date().toISOString() }
    : { watchCommit: commit, watchInstalledAt: new Date().toISOString(), watchError: null, watchErrorAt: null });

  try {
    git(main, 'fetch', '--quiet', 'origin', 'main');
    const ref = argv.includes('--ref') ? argv[argv.indexOf('--ref') + 1] : 'origin/main';
    const head = git(main, 'rev-parse', '--verify', `${ref}^{commit}`);
    const short = head.slice(0, 7);
    const now = Date.now();
    const verdict = decide({ expiresAt: state.expiresAt, installedAt: state.installedAt, changed: appleChanged(main, state.installedCommit, head), now,
      force: argv.includes('--now'), watch: ids.watch, installedCommit: state.installedCommit, watchCommit: state.watchCommit,
      watchInstalledAt: state.watchInstalledAt });
    if (verdict === 'current') {
      const days = Math.floor((now - Date.parse(state.installedAt)) / DAY);
      say(`up to date, installed ${state.installedCommit.slice(0, 7)} ${days} day${days === 1 ? '' : 's'} ago`);
      return 0;
    }
    record({ lastAttemptAt: new Date(now).toISOString() });
    const devices = listDevices();
    const watchAway = ids.watch ? deviceProblem(devices, ids.watch) : '';
    const watchDown = watchAway && `watch not reachable: ${watchAway}`;
    if (verdict === 'watch') {
      const commit = state.installedCommit;
      let error = watchDown;
      if (!error && dry) {
        say(`would build ${commit.slice(0, 7)} and install it on the watch`);
        return 0;
      }
      if (!error) {
        try {
          error = installWatch(ids.watch, build(main, commit, settings, { watch: ids.watch }));
        } catch (caught) {
          error = `watch install failed: ${caught.message}`;
        }
      }
      watched(commit, error);
      say(!error ? `installed ${commit.slice(0, 7)} on the watch` : error);
      return 0;
    }
    const problem = deviceProblem(devices, ids.device);
    if (problem) {
      fail(`phone not reachable: ${problem}`);
      say(`phone not reachable: ${problem}`);
      return 0;
    }
    if (dry) {
      say(`would build ${short} and install it on the phone${!ids.watch ? '' : watchDown ? `, ${watchDown}` : ' and the watch'}`);
      return 0;
    }
    const watch = watchDown ? undefined : ids.watch;
    const watchFailed = build(main, head, settings, { renew: profileDue({ expiresAt: state.expiresAt, installedAt: state.installedAt, now }), watch });
    const expiresAt = profileField(path.join(APP, 'embedded.mobileprovision'), 'ExpirationDate');
    install(ids.device, APP);
    const stale = unrenewed(state.expiresAt, expiresAt, now);
    record({ installedCommit: head, installedAt: new Date().toISOString(), expiresAt, lastError: null, lastErrorAt: null });
    if (stale) fail(stale);
    let outcome = '';
    if (ids.watch) {
      const error = watchDown || installWatch(watch, watchFailed);
      watched(head, error);
      outcome = !error ? `${stale ? ', and installed it on' : ' and'} the watch` : error.startsWith('watch ') ? `, ${error}` : `, but ${error}`;
    }
    say(`installed ${short} on the phone${stale ? `, but the ${stale}` : ''}${outcome}`);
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
