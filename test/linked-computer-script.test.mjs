// Run with `npm test`. The one test that runs claude through the real `script` terminal wrapper, which only macOS takes these arguments for.
// Every other linked computer test leaves the wrapper out. See docs/adr/20261225-sessions-on-a-linked-computer.md.
import test from 'node:test';
import assert from 'node:assert/strict';
import { as, cliCalls, request, setCloud, signIn, start, until } from './harness.mjs';

const LAPTOP = { id: 'env_01WorkLaptop0000', label: 'WORK-LAPTOP:app-folder:1a2b' };
const LINK = { id: LAPTOP.id, name: 'WORK-LAPTOP', folder: 'app-folder', account: 'main' };
const gone = pid => { try { process.kill(pid, 0); return false; } catch { return true; } };

test('the menu is read and a session opened through script, with the prompt as one argument, and no process is left', async () => {
  const s = await start({ claude: true, groups: [{ id: 'cg-work', name: 'Work', project: 'p-linked' }], layout: { projects: [{ id: 'p-linked', name: 'Linked', runsOn: LINK }] }, env: { CAPCOM_SCRIPT: '/usr/bin/script' } });
  setCloud(s, { computers: [LAPTOP] });
  const { token } = await signIn(s);
  const headers = { connection: 'close', origin: s.origin, ...as(token) };
  const listed = await request(s, 'GET', '/api/computers', { headers });
  assert.deepEqual(listed.body(), { computers: [LINK], failed: [] }, listed.text);
  const prompt = `Fix "quotes", $HOME, 'single' and; semicolons`;
  const made = await request(s, 'POST', '/api/new', { headers, json: { text: prompt, group: 'cg-work' } });
  assert.equal(made.status, 200, made.text);
  assert.ok(cliCalls(s).some(x => x.started?.[0].replace(/\n\n\[ghostshell [0-9a-f-]+ session_\w+\]$/, '') === `--cloud=${prompt}`));
  await until(() => cliCalls(s).filter(x => x.pid).every(x => gone(x.pid)), 8000);
});
