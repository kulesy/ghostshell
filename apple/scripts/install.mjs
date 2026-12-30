#!/usr/bin/env node
// Builds Release and installs it to ~/Applications/GhostShell.app. An old copy moves to
// ~/junk/ghostshell-builds.noindex first, never deleted. The build is signed with
// GHOSTSHELL_MAC_SIGNING_IDENTITY from apple/Local.xcconfig when that is set, and stays ad hoc otherwise.
// It never touches bin/build-app.mjs or the Capcom app. --dry-run builds and says what it would do.
//   node apple/scripts/install.mjs [--dry-run]
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { build, macSigningIdentity } from './build.mjs';

const dry = process.argv.includes('--dry-run');
const app = build({ release: true });
const identity = macSigningIdentity();
const target = path.join(os.homedir(), 'Applications', 'GhostShell.app');
// The .noindex suffix is what keeps Spotlight from listing the old copies, so keep it.
const junk = path.join(os.homedir(), 'junk', 'ghostshell-builds.noindex');
const old = fs.existsSync(target) ? path.join(junk, `GhostShell-${new Date().toISOString().replace(/[:.]/g, '-')}.app`) : null;

if (identity) {
  // The Keychain trusts a build by its signature, so one identity on every install keeps the sign-in.
  execFileSync('codesign', ['--force', '--preserve-metadata=entitlements', '--sign', identity, app]);
  execFileSync('codesign', ['--verify', '--strict', app]);
}
if (dry) {
  console.log(`Built ${app}${identity ? ' and signed it with the identity in apple/Local.xcconfig' : ''}`);
  console.log(old ? `Would move ${target} to ${old}` : `Nothing at ${target} to move`);
  console.log(`Would copy the build to ${target}`);
  process.exit(0);
}
fs.mkdirSync(path.dirname(target), { recursive: true });
if (old) {
  fs.mkdirSync(junk, { recursive: true });
  fs.renameSync(target, old);
  console.log(`Moved the old copy to ${old}`);
}
execFileSync('ditto', [app, target]);
console.log(`Installed ${target}`);
console.log(identity
  ? 'Signed with the identity in apple/Local.xcconfig. If an ad hoc build made the Keychain item, run `security delete-generic-password -s com.kulesy.ghostshell` once and sign in again, so later installs open with no dialog.'
  : 'The first launch asks once for Keychain access, because each ad hoc build has a new signature. apple/README.md says how to sign with one identity instead.');
