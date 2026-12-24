// The harness itself: a server gets its port even when another process takes it first. See https://github.com/kulesy/ghostshell/issues/399.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { freePort, restart, signIn, start } from './harness.mjs';

const hold = port => new Promise((resolve, reject) => {
  const holder = net.createServer().once('error', reject).listen(port, '127.0.0.1', () => resolve(holder));
});

test('a server whose port is taken just before it starts comes up on another', async t => {
  const given = [];
  const s = await start({ nextPort: async () => {
    const port = await freePort();
    given.push(port);
    if (given.length === 1) { const holder = await hold(port); t.after(() => holder.close()); }
    return port;
  } });
  assert.equal(given.length, 2);
  assert.equal(s.port, given[1]);
  await signIn(s);
});

test('a restart that keeps its port waits for a process that has taken it', async () => {
  const s = await start();
  const again = restart(s, { samePort: true });
  let holder = null;
  while (!holder) holder = await hold(s.port).catch(() => new Promise(resolve => setTimeout(resolve, 1)));
  let up = false;
  again.then(() => { up = true; }, () => {});
  await new Promise(resolve => setTimeout(resolve, 1500));
  assert.equal(up, false);
  holder.close();
  assert.equal((await again).port, s.port);
  await signIn(await again);
});
