// Run with `npm test`. A project linked to a computer, in the real page against the real server and the fake CLI of test/harness.mjs: picking the computer in the
// project's menu, a session's row and its panel, and the question asked when the computer is offline. It needs Playwright's Chromium headless shell, and every
// test skips with a reason that names where it looked when there is none. CAPCOM_SHOTS=<folder> also saves a screenshot of each state there, and
// CAPCOM_SHOT_PHONE=1 takes them at phone width.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { findChromium, launch, notFound } from './browser.mjs';
import { as, cliCalls, PASSWORD, request, setCloud, signIn, start, until } from './harness.mjs';

const chromium = findChromium();
const skip = chromium ? false : notFound();
const timeout = 90_000;
const MENU = '.menu:not([data-sub])';
const SUB = '.menu[data-sub]';
let browser;

before(async () => {
  if (!skip) browser = await launch(chromium);
});
after(async () => {
  await browser?.close();
});

const LAPTOP = { id: 'env_01WorkLaptop0000', label: 'WORK-LAPTOP:app-folder:1a2b' };
const SPARE = { id: 'env_01SpareDesktop00', label: 'SPARE-DESKTOP:other-folder:9f0e' };
const LINK = { id: LAPTOP.id, name: 'WORK-LAPTOP', folder: 'app-folder', account: 'main' };
const CHAT = '3b1f6c0e-8a2d-4f57-9c14-d27e50a6b8c1';
const PROJECTS = [{ id: 'p-linked', name: 'Linked', runsOn: LINK }, { id: 'p-here', name: 'Here' }];
const GROUPS = [{ id: 'cg-work', name: 'Work', project: 'p-linked', session: CHAT }, { id: 'cg-home', name: 'Home work', project: 'p-here' }];
const SESSIONS = [{ id: CHAT, title: 'Talk about the work', source: 'cli', group: 'cg-work', ago: 1 }];
// The folder is used only when the chip is started on this Mac, and the fake CLI begins a session on these words.
const CHIPS = [{ toolUseId: 'toolu_chat', sessionId: CHAT, title: 'From the group chat', prompt: 'begin a session', cwd: os.tmpdir(), at: Date.now() }];

async function open({ computers = [LAPTOP] } = {}) {
  const s = await start({ claude: true, sessions: SESSIONS, groups: GROUPS, layout: { projects: PROJECTS }, chips: CHIPS });
  setCloud(s, { computers });
  return { s, ...(await signIn(s)) };
}

const index = async c => (await request(c.s, 'GET', '/api/sessions', { headers: as(c.token) })).body();
const started = c => cliCalls(c.s).filter(x => x.started).map(x => x.started);
const cloudStarts = c => started(c).filter(args => args.some(a => a.startsWith('--cloud=')));
const localStarts = c => started(c).filter(args => !args.includes('/remote-env') && !args.some(a => a.startsWith('--cloud=')));

async function shot(page, name) {
  if (!process.env.CAPCOM_SHOTS) return;
  fs.mkdirSync(process.env.CAPCOM_SHOTS, { recursive: true });
  await new Promise(resolve => setTimeout(resolve, 400));
  const { data } = await page.call('Page.captureScreenshot', { format: 'png' });
  fs.writeFileSync(path.join(process.env.CAPCOM_SHOTS, `after-${name}-${process.env.CAPCOM_SHOT_PHONE ? 390 : 1280}.png`), Buffer.from(data, 'base64'));
}

// Taking a screenshot at phone width moves the pointer, which closes the sub-menu or opens it afresh. So the list is answered from a copy, to be drawn at
// once, and a menu that closed is opened again and taken again.
async function shotSub(page, name) {
  if (!process.env.CAPCOM_SHOTS) return;
  await page.evaluate(`(async () => { const real = window.fetch; const kept = await (await real('api/computers')).text(); window.fetch = async (url, init) => (String(url) === 'api/computers' ? new Response(kept) : real(url, init)); })()`);
  const open = `document.querySelector('${SUB}')?.dataset.state === 'open'`;
  await shot(page, name);
  if (!(await page.evaluate(open))) await choose(page, MENU, 'Runs on');
  await page.until(open);
  await shot(page, name);
  if (!(await page.evaluate(open))) await choose(page, MENU, 'Runs on');
  await page.until(open);
}

// `scope` shows that project's list, and `docked` shows the projects beside it.
async function openPage(t, c, hash = '', { docked = false, scope } = {}) {
  const page = await browser.open(`${c.s.origin}/`, { phone: !!process.env.CAPCOM_SHOT_PHONE });
  t.after(() => page.close());
  await page.until(`document.readyState === 'complete' && (!!document.querySelector('#password') || !!document.querySelector('.list-foot'))`);
  if (await page.evaluate(`!!document.querySelector('#password')`)) {
    await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
    await page.click('.gate-actions button[type=submit]');
  }
  await page.until(`!document.querySelector('#boot') && !!document.querySelector('.list-foot')`, 10_000);
  if (await page.until(`!!document.querySelector('.offer')`, 1500).then(() => true, () => false)) {
    await page.evaluate(`[...document.querySelectorAll('.offer .btn')].find(b => b.textContent === 'Not now')?.click()`);
  }
  if (docked || scope) {
    await page.evaluate(`localStorage.setItem('capcom.projectsDocked', '${docked}'); localStorage.setItem('capcom.scope', ${JSON.stringify(JSON.stringify(scope ?? null))})`);
    await page.reload();
  }
  if (hash) await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
  return page;
}

const itemsOf = (page, menu) => page.evaluate(`[...document.querySelectorAll('${menu} [role^=menuitem], ${menu} .menu-note')].map(el => el.classList.contains('menu-note') ? el.textContent : [el.querySelector('.menu-text').textContent, el.querySelector('.menu-value')?.textContent, el.getAttribute('aria-checked') === 'true' && '(checked)'].filter(Boolean).join(' | '))`);
const choose = async (page, menu, label) => {
  await page.until(`[...document.querySelectorAll('${menu} [role^=menuitem] .menu-text')].some(el => el.textContent === ${JSON.stringify(label)})`, 15_000);
  await page.evaluate(`[...document.querySelectorAll('${menu} [role^=menuitem]')].find(el => el.querySelector('.menu-text').textContent === ${JSON.stringify(label)}).setAttribute('data-picked', '')`);
  await page.click(`${menu} [data-picked]`);
};
// A right click on the project's row, which a long press is on a phone. There the projects are a sheet that its button opens.
const openRunsOn = async (page, project) => {
  const row = `.scope[data-key="${project}"]`;
  await page.until(`!document.querySelector('.menu') && !!document.querySelector('.row, [data-slot=empty]')`, 15_000);
  if (!(await page.evaluate(`!!document.querySelector('${row}')`))) await page.click('.projects-toggle');
  await page.until(`!!document.querySelector('${row}')`);
  await page.evaluate(`(el => { const r = el.getBoundingClientRect(); el.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, button: 2, clientX: r.x + 40, clientY: r.y + r.height / 2 })); })(document.querySelector('${row}'))`);
  await choose(page, MENU, 'Runs on');
  await page.until(`document.querySelector('${SUB}')?.dataset.state === 'open'`);
};
const type = (page, text) => page.evaluate(`(el => { el.focus(); el.value = ${JSON.stringify(text)}; el.dispatchEvent(new Event('input', { bubbles: true })); })(document.querySelector('#text'))`);
const asked = page => page.until(`document.querySelector('#ask-title')?.textContent === 'WORK-LAPTOP is offline'`, 20_000);
const answered = page => page.until(`!document.querySelector('#ask-title')`);

test('the project menu lists this Mac and the computers online, and links the project to the one picked', { skip, timeout }, async t => {
  const c = await open({ computers: [LAPTOP, SPARE] });
  const page = await openPage(t, c, '', { docked: true });
  // The list is held until released, so the line shown while it loads can be read.
  await page.evaluate(`(() => { const real = window.fetch; const gate = new Promise(resolve => { window.__release = resolve; }); window.fetch = async (url, init) => { if (String(url) === 'api/computers') await gate; return real(url, init); }; })()`);
  await openRunsOn(page, 'p-here');
  assert.deepEqual(await itemsOf(page, SUB), ['This Mac | (checked)', 'Looking for computers']);
  await page.evaluate(`window.__release()`);
  await page.until(`document.querySelectorAll('${SUB} [role^=menuitem]').length === 3`, 20_000);
  assert.deepEqual(await itemsOf(page, SUB), ['This Mac | (checked)', 'WORK-LAPTOP | app-folder', 'SPARE-DESKTOP | other-folder']);
  await shotSub(page, 'menu');
  await choose(page, SUB, 'SPARE-DESKTOP');
  await until(async () => (await index(c)).projects.find(p => p.id === 'p-here').runsOn?.name === 'SPARE-DESKTOP', 20_000);
});

test('with no computer online the menu says so, marks the linked one offline and can unlink it', { skip, timeout }, async t => {
  const c = await open({ computers: [] });
  const page = await openPage(t, c, '', { docked: true });
  await openRunsOn(page, 'p-linked');
  await page.until(`!!document.querySelector('${SUB} .menu-note') && document.querySelector('${SUB} .menu-note').textContent !== 'Looking for computers'`, 20_000);
  assert.deepEqual(await itemsOf(page, SUB), ['This Mac', 'WORK-LAPTOP | Offline | (checked)', 'No computer is online. Run claude remote-control on one.']);
  await shotSub(page, 'menu-offline');
  await choose(page, SUB, 'This Mac');
  await until(async () => !(await index(c)).projects.find(p => p.id === 'p-linked').runsOn, 20_000);
});

test('a session on the computer has a row that opens claude.ai, and its page has that link and no prompt box', { skip, timeout }, async t => {
  const c = await open();
  const made = await request(c.s, 'POST', '/api/new', { headers: { connection: 'close', origin: c.s.origin, ...as(c.token) }, json: { text: 'Add a health check', group: 'cg-work' } });
  assert.equal(made.status, 200, made.text);
  const { id } = made.body();
  const page = await openPage(t, c, '', { scope: 'p-linked' });
  const row = `a.row[data-id="${id}"]`;
  await page.until(`!!document.querySelector('${row}')`, 15_000);
  const link = await page.evaluate(`(a => ({ href: a.getAttribute('href'), target: a.target, rel: a.rel, mark: a.querySelector('.row-remote').textContent }))(document.querySelector('${row}'))`);
  assert.match(link.href, /^https:\/\/claude\.ai\/code\/session_\w+$/);
  assert.deepEqual([link.target, link.rel, link.mark], ['_blank', 'noopener noreferrer', 'Runs on WORK-LAPTOP']);
  await shot(page, 'row');

  await page.evaluate(`location.hash = ${JSON.stringify(`#/s/${id}`)}`);
  await page.until(`!!document.querySelector('#session [data-slot=empty] a.btn')`, 15_000);
  const panel = await page.evaluate(`({ title: document.querySelector('[data-slot=empty-title]').textContent, href: document.querySelector('#session [data-slot=empty] a.btn').getAttribute('href'), box: !!document.querySelector('#text'), subs: !!document.querySelector('#subsButton, #terminalButton, .terminal-slot') })`);
  assert.deepEqual(panel, { title: 'This session runs on WORK-LAPTOP', href: link.href, box: false, subs: false });
  await shot(page, 'panel');
  assert.equal(localStarts(c).length, 0);
});

test('a new session for an offline computer asks first, keeps the words on Cancel and starts here when told to', { skip, timeout }, async t => {
  const c = await open({ computers: [] });
  const page = await openPage(t, c, '#/new/cg-work');
  await page.until(`!!document.querySelector('#text') && !!document.querySelector('.start-group')`, 15_000);
  assert.equal(await page.evaluate(`document.querySelector('#meta').textContent`), 'Starts on WORK-LAPTOP in app-folder');
  await type(page, 'begin a session');
  await page.click('#send');
  await asked(page);
  await shot(page, 'offline');
  await page.click('[data-slot=alert-dialog-cancel]');
  await answered(page);
  assert.equal(await page.evaluate(`document.querySelector('#text').value`), 'begin a session');
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);

  await page.until(`!document.querySelector('#send').disabled`);
  await page.click('#send');
  await asked(page);
  await page.click('[data-slot=alert-dialog-action]');
  await page.until(`location.hash.startsWith('#/s/')`, 20_000);
  await until(() => localStarts(c).length === 1, 20_000);
  assert.equal(cloudStarts(c).length, 0);
});

test('a chip for an offline computer stays open on Cancel and starts here when told to', { skip, timeout }, async t => {
  const c = await open({ computers: [] });
  const page = await openPage(t, c, '#/chips');
  const press = '.chip-row[data-chip-row=toolu_chat] [data-chip=start]';
  await page.until(`!!document.querySelector('${press}')`, 15_000);
  assert.match(await page.evaluate(`document.querySelector('.chip-row-meta').textContent`), /^Starts on WORK-LAPTOP/);
  await page.click(press);
  await asked(page);
  await page.click('[data-slot=alert-dialog-cancel]');
  await answered(page);
  assert.equal(await page.evaluate(`document.querySelectorAll('.chip-row').length`), 1);
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);

  await page.until(`!document.querySelector('${press}').disabled`);
  await page.click(press);
  await asked(page);
  await page.click('[data-slot=alert-dialog-action]');
  await page.until(`!document.querySelector('.chip-row')`, 20_000);
  await until(() => localStarts(c).length === 1, 20_000);
  assert.equal(cloudStarts(c).length, 0);
});
