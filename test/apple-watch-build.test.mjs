// Run with `npm test`. The check apple/scripts/watch.mjs makes on a built watch app. It needs plutil, so it runs on a Mac.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { checkComplication } from '../apple/scripts/watch.mjs';

test('a watch app passes only with the complication inside it, marked as a WidgetKit extension', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'watch-build-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const app = path.join(dir, 'GhostShellWatch.app');
  const appex = path.join(app, 'PlugIns', 'GhostShellComplication.appex');
  assert.throws(() => checkComplication(app), /has no PlugIns/);

  fs.mkdirSync(appex, { recursive: true });
  const write = plist => assert.equal(spawnSync('plutil', ['-convert', 'binary1', '-o', path.join(appex, 'Info.plist'), '-'], { input: JSON.stringify(plist) }).status, 0);
  write({ CFBundleName: 'GhostShellComplication' });
  assert.throws(() => checkComplication(app), /not marked as a WidgetKit extension/);
  write({ NSExtension: { NSExtensionPointIdentifier: 'com.apple.widgetkit-extension' } });
  assert.equal(checkComplication(app), appex);
});
