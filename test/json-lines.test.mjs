import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { jsonLines } from './json-lines.mjs';

test('a log read while its last line is half written gives the finished lines only, and that line once it ends', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'json-lines-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const log = path.join(dir, 'cli.log');
  fs.writeFileSync(log, '{"a":1}\n\n{"b":2}\n{"c":');
  assert.deepEqual(jsonLines(log), [{ a: 1 }, { b: 2 }]);
  fs.appendFileSync(log, '3}\n');
  assert.deepEqual(jsonLines(log), [{ a: 1 }, { b: 2 }, { c: 3 }]);
  assert.throws(() => jsonLines(path.join(dir, 'none.log')), { code: 'ENOENT' }, 'a log that was never written is still an error for the caller to guard');
});
