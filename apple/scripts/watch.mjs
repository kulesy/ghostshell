#!/usr/bin/env node
// Builds the watch app on its own. It is also built into the iPhone app, so `npm run apple:ios-build` covers it for a device.
//   node apple/scripts/watch.mjs build [--release]
// A Debug build is for the Simulator. A Release build is for a device with signing off, then searched for the Debug hooks like the Mac one.
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkNoHooks } from './build.mjs';

const apple = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DERIVED = path.join(apple, 'build', 'watch');

// The recording needs the microphone reason and the audio background mode in the built Info.plist. This checks they landed, since a
// watch that cannot record with the wrist down fails only on a device.
export function checkPlist(app) {
  const r = spawnSync('plutil', ['-convert', 'json', '-o', '-', path.join(app, 'Info.plist')], { encoding: 'utf8' });
  const plist = JSON.parse(r.stdout || '{}');
  if (!plist.NSMicrophoneUsageDescription) throw new Error('The watch Info.plist has no NSMicrophoneUsageDescription.');
  if (!plist.UIBackgroundModes?.includes('audio')) throw new Error('The watch Info.plist has no audio background mode.');
  console.error('Plist check: microphone reason and audio background mode are in the watch Info.plist.');
}

// The complication is an extension inside the watch app. Without it, the watch face lists no GhostShell and no build fails.
export function checkComplication(app) {
  const appex = path.join(app, 'PlugIns', 'GhostShellComplication.appex');
  const plist = path.join(appex, 'Info.plist');
  if (!fs.existsSync(plist)) throw new Error('The watch app has no PlugIns/GhostShellComplication.appex.');
  const r = spawnSync('plutil', ['-extract', 'NSExtension.NSExtensionPointIdentifier', 'raw', '-o', '-', plist], { encoding: 'utf8' });
  if (r.stdout?.trim() !== 'com.apple.widgetkit-extension') throw new Error('The complication is not marked as a WidgetKit extension in its Info.plist.');
  console.error('Complication check: the WidgetKit extension is inside the watch app.');
  return appex;
}

export function build({ release = false } = {}) {
  const args = release
    ? ['-configuration', 'Release', '-destination', 'generic/platform=watchOS', 'CODE_SIGNING_ALLOWED=NO']
    : ['-configuration', 'Debug', '-destination', 'generic/platform=watchOS Simulator'];
  const r = spawnSync('xcodebuild', ['-project', path.join(apple, 'GhostShell.xcodeproj'), '-scheme', 'GhostShellWatch', '-derivedDataPath', DERIVED, ...args, 'build'],
    { encoding: 'utf8', maxBuffer: 1 << 28 });
  if (r.status !== 0) {
    console.error(r.stdout.split('\n').filter(l => /error:|BUILD FAILED/.test(l)).join('\n') || r.stderr);
    throw new Error(`The watch ${release ? 'Release' : 'Debug'} build failed.`);
  }
  const app = path.join(DERIVED, 'Build', 'Products', release ? 'Release-watchos' : 'Debug-watchsimulator', 'GhostShellWatch.app');
  checkPlist(app);
  const appex = checkComplication(app);
  // The watch bundle is flat, so its binaries are the executable, any dylib beside it and the extension's executable.
  if (release) checkNoHooks(app, [path.join(app, 'GhostShellWatch'), ...fs.readdirSync(app).filter(n => n.endsWith('.dylib')).map(n => path.join(app, n)), path.join(appex, 'GhostShellComplication')]);
  return app;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv[2] !== 'build') throw new Error('Usage: watch.mjs build [--release]');
  const app = build({ release: process.argv.includes('--release') });
  if (!fs.existsSync(app)) throw new Error(`No app at ${app}`);
  console.log(app);
}
