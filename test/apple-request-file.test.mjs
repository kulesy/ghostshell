// Run with `npm test`. The Mac shots script writes requests the Debug app polls, and a cut one saves a picture under the wrong name.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Worker } from 'node:worker_threads';
import { writeWhole } from '../apple/scripts/request-file.mjs';

const READER = `
const fs = require('node:fs');
const { workerData: { file, stop }, parentPort } = require('node:worker_threads');
const flag = new Int32Array(stop);
let reads = 0;
const cut = [];
while (Atomics.load(flag, 0) === 0) {
  const text = fs.readFileSync(file, 'utf8');
  reads += 1;
  if (!/^\\d+ (short|6-chat-long-scrolled-up-again-light)$/.test(text) && cut.length < 5) cut.push(text);
}
parentPort.postMessage({ reads, cut });
`;

test('a request read while it is being rewritten is always a whole one', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'request-file-'));
  const file = path.join(dir, 'request.txt');
  writeWhole(file, '0 short');
  const stop = new SharedArrayBuffer(4);
  const reader = new Worker(READER, { eval: true, workerData: { file, stop } });
  const result = new Promise((resolve, reject) => { reader.once('message', resolve); reader.once('error', reject); });
  await new Promise(resolve => reader.once('online', resolve));
  const end = Date.now() + 1500;
  for (let n = 1; Date.now() < end; n += 1) writeWhole(file, `${n} ${n % 2 ? '6-chat-long-scrolled-up-again-light' : 'short'}`);
  Atomics.store(new Int32Array(stop), 0, 1);
  const { reads, cut } = await result;
  const left = fs.readdirSync(dir);
  fs.rmSync(dir, { recursive: true, force: true });
  assert.ok(reads > 1000, `the reader only got ${reads} reads in`);
  assert.deepEqual(cut, []);
  assert.deepEqual(left, ['request.txt'], 'no temporary file is left behind');
});
