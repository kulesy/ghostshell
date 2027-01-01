#!/usr/bin/env node
// Takes the watch app's record screens and complication gallery in the Simulator, at the smallest watch and one near 46mm. Nothing here opens the Simulator window or takes the keyboard:
// devices start with `simctl boot` and the shots come from `simctl io screenshot`. The Debug hooks fake the microphone and the iPhone, so no state needs either.
//   node apple/scripts/watch-shot.mjs [--out <folder>] [--only <scenario>[,<scenario>...]]
import { spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { acquire } from '../../lib/lock.mjs';
import { build } from './watch.mjs';

const apple = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const BUNDLE = 'com.kulesy.ghostshell.iphone.watchkitapp';
const SIMULATOR_LOCK = '/tmp/ghostshell-simulator.lock';
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const simctl = (...args) => spawnSync('xcrun', ['simctl', ...args], { encoding: 'utf8', maxBuffer: 1 << 26 });

// Each one is a launch with the Debug hooks' arguments. The list shots show the page below the record screen.
export const SCENARIOS = [
  { name: 'recording', args: ['-GSWatchRecord', 'recording'] },
  { name: 'countdown', args: ['-GSWatchRecord', 'countdown'] },
  { name: 'sent', args: ['-GSWatchRecord', 'sent'] },
  { name: 'kept', args: ['-GSWatchRecord', 'kept'] },
  { name: 'kept-list', args: ['-GSWatchRecord', 'kept', '-GSWatchPage', 'list'] },
  { name: 'noinbox', args: ['-GSWatchRecord', 'noinbox'] },
  { name: 'speechoff', args: ['-GSWatchRecord', 'speechoff'] },
  { name: 'micrefused', args: ['-GSWatchRecord', 'micrefused'] },
  { name: 'question', args: ['-GSWatchRecord', 'question'] },
  { name: 'list', args: ['-GSWatchFixture', 'list', '-GSWatchPage', 'list'] },
  { name: 'complications', args: ['-GSWatchComplication', '1'] },
];

const argv = process.argv.slice(2);
const option = name => (argv.includes(name) ? argv[argv.indexOf(name) + 1] ?? '' : undefined);

const millimetres = type => Number(/(\d+)mm/.exec(type.name)?.[1] ?? 0);

// The newest watchOS runtime that is installed, or the one named by GS_WATCH_RUNTIME.
function pickRuntime() {
  const runtimes = JSON.parse(simctl('list', 'runtimes', '-j').stdout).runtimes.filter(r => r.isAvailable && r.platform === 'watchOS');
  const wanted = process.env.GS_WATCH_RUNTIME;
  const found = wanted ? runtimes.find(r => r.identifier === wanted) : runtimes.sort((a, b) => b.version.localeCompare(a.version, undefined, { numeric: true }))[0];
  if (!found) throw new Error('No watchOS runtime is installed. Install one with `xcodebuild -downloadPlatform watchOS`, or set GS_WATCH_RUNTIME to one that is.');
  return found;
}

// The smallest watch the runtime has, and the one nearest 46mm, so a layout that fits both fits those between.
function pickTypes(runtime) {
  const watches = runtime.supportedDeviceTypes.filter(t => t.productFamily === 'Apple Watch' && millimetres(t) > 0);
  const small = [...watches].sort((a, b) => millimetres(a) - millimetres(b))[0];
  const large = [...watches].sort((a, b) => Math.abs(millimetres(a) - 46) - Math.abs(millimetres(b) - 46) || /Ultra/.test(a.name) - /Ultra/.test(b.name))[0];
  if (!small || !large) throw new Error(`The ${runtime.name} runtime has no watch device types.`);
  return small === large ? [small] : [small, large];
}

// Each worktree gets its own simulators, named with a short hash of the repo path, so two runs never drive the same device.
const WORKTREE = crypto.createHash('sha1').update(path.resolve(apple, '..')).digest('hex').slice(0, 6);

function findOrCreate(runtime, type) {
  const name = `GhostShell ${type.name} (${WORKTREE})`;
  const found = (JSON.parse(simctl('list', 'devices', '-j', 'available').stdout).devices[runtime.identifier] ?? []).find(d => d.name === name);
  if (found) return found.udid;
  const made = simctl('create', name, type.identifier, runtime.identifier);
  if (made.status !== 0) throw new Error(`Could not create the ${name} simulator: ${made.stderr}`);
  return made.stdout.trim();
}

function boot(runtime, udid) {
  const state = JSON.parse(simctl('list', 'devices', '-j').stdout).devices[runtime.identifier].find(d => d.udid === udid)?.state;
  if (state !== 'Booted') simctl('boot', udid);
  if (spawnSync('xcrun', ['simctl', 'bootstatus', udid, '-b'], { encoding: 'utf8', timeout: 600_000 }).status !== 0) throw new Error(`The watch simulator ${udid} did not boot.`);
}

async function shoot(udid, scenario, file) {
  // A fresh defaults suite for each launch, so a recording kept by one scenario is not on the list of the next.
  const launched = simctl('launch', '--terminate-running-process', udid, BUNDLE, '-GSDefaultsSuite', `gs-watch-${scenario.name}`, ...scenario.args);
  if (launched.status !== 0) throw new Error(`Could not launch ${scenario.name}: ${launched.stderr}`);
  await sleep(4000);
  const shot = simctl('io', udid, 'screenshot', '--type=png', file);
  if (shot.status !== 0 || !fs.existsSync(file)) throw new Error(`No screenshot of ${scenario.name}: ${shot.stderr}`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const out = path.resolve(option('--out') || path.join(apple, 'screenshots', 'watch'));
  const only = option('--only')?.split(',');
  const scenarios = only ? SCENARIOS.filter(s => only.includes(s.name)) : SCENARIOS;
  if (!scenarios.length) throw new Error(`No scenario is named ${only}. They are ${SCENARIOS.map(s => s.name).join(', ')}.`);
  fs.mkdirSync(out, { recursive: true });
  const app = build();
  const runtime = pickRuntime();
  const types = pickTypes(runtime);
  console.log(`Runtime ${runtime.name}, watches ${types.map(t => t.name).join(' and ')}.`);
  const release = await acquire(SIMULATOR_LOCK, { what: 'the Simulators', checkout: path.resolve(apple, '..') });
  let failed = 0;
  try {
    for (const type of types) {
      const udid = findOrCreate(runtime, type);
      boot(runtime, udid);
      const installed = simctl('install', udid, app);
      if (installed.status !== 0) throw new Error(`Could not install the watch app on ${type.name}: ${installed.stderr}`);
      for (const scenario of scenarios) {
        try {
          await shoot(udid, scenario, path.join(out, `${scenario.name}-${millimetres(type)}mm.png`));
          console.log(`${scenario.name} on ${type.name}`);
        } catch (error) {
          failed += 1;
          console.error(error.message);
        }
      }
      simctl('shutdown', udid);
    }
  } finally {
    release();
  }
  if (failed) throw new Error(`${failed} shots failed.`);
}
