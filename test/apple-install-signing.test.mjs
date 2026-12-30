// Run with `npm test`. The install signs with the identity in apple/Local.xcconfig, and stays ad hoc without one.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { macSigningIdentity } from '../apple/scripts/build.mjs';

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'install-signing-'));
const read = text => {
  const file = path.join(dir, 'Local.xcconfig');
  fs.writeFileSync(file, text);
  return macSigningIdentity(file);
};

test('a missing Local.xcconfig leaves the install ad hoc', () => {
  assert.equal(macSigningIdentity(path.join(dir, 'missing.xcconfig')), null);
});

test('the identity is read from its own line, trimmed and without a trailing comment', () => {
  assert.equal(read('DEVELOPMENT_TEAM = ABCDE12345\n  GHOSTSHELL_MAC_SIGNING_IDENTITY =  0123456789ABCDEF0123456789ABCDEF01234567  // mine\n'), '0123456789ABCDEF0123456789ABCDEF01234567');
  assert.equal(read('GHOSTSHELL_MAC_SIGNING_IDENTITY = Apple Development: Someone (ABCDE12345)\n'), 'Apple Development: Someone (ABCDE12345)');
});

test('a commented out, empty or absent setting leaves the install ad hoc', () => {
  assert.equal(read(fs.readFileSync(new URL('../apple/Local.xcconfig.example', import.meta.url), 'utf8')), null);
  assert.equal(read('GHOSTSHELL_MAC_SIGNING_IDENTITY =\n'), null);
  assert.equal(read('GHOSTSHELL_MAC_SIGNING_IDENTITY = // later\n'), null);
  assert.equal(read('DEVELOPMENT_TEAM = ABCDE12345\n'), null);
});
