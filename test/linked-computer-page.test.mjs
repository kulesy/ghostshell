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
import { as, cliCalls, forCards, PASSWORD, request, setCloud, signIn, start, until, withSecondAccount } from './harness.mjs';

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

async function open({ computers = [LAPTOP], chips = CHIPS, second = false, sessions = SESSIONS } = {}) {
  const first = await start({ claude: true, sessions, groups: GROUPS, layout: { projects: PROJECTS }, chips });
  setCloud(first, { computers });
  return second ? withSecondAccount(first) : { s: first, ...(await signIn(first)) };
}

const index = async c => (await request(c.s, 'GET', '/api/sessions', { headers: as(c.token) })).body();
const link = async (c, id, computer) => {
  const res = await request(c.s, 'POST', '/api/layout/runs-on', { headers: { connection: 'close', origin: c.s.origin, ...as(c.token) }, json: { id, computer } });
  assert.equal(res.status, 200, res.text);
};
const started = c => cliCalls(c.s).filter(x => x.started && !forCards(x.started)).map(x => x.started);
const cloudStarts = c => started(c).filter(args => args.some(a => a.startsWith('--cloud=')));
const localStarts = c => started(c).filter(args => !args.includes('/remote-env') && !args.some(a => a.startsWith('--cloud=')));
const startedIn = (c, dir) => cliCalls(c.s).filter(x => x.started && x.configDir === dir && !forCards(x.started)).length;
const pin = async (c, id, account) => {
  const res = await request(c.s, 'POST', '/api/layout/account', { headers: { connection: 'close', origin: c.s.origin, ...as(c.token) }, json: { kind: 'group', id, account } });
  assert.equal(res.status, 200, res.text);
};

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
const question = page => page.evaluate(`document.querySelector('#ask-detail').textContent`);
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

test('a group panel shows a session on the computer with no state and no Reply, a link to claude.ai and a working Archive', { skip, timeout }, async t => {
  const here = '7c2d9a14-5b3e-4c81-a9f0-2e6b8d4c1a75';
  const c = await open({ sessions: [...SESSIONS, { id: here, title: 'Fix the login page', source: 'cli', group: 'cg-work', ago: 2 }] });
  const made = await request(c.s, 'POST', '/api/new', { headers: { connection: 'close', origin: c.s.origin, ...as(c.token) }, json: { text: 'Add a health check', group: 'cg-work' } });
  assert.equal(made.status, 200, made.text);
  const { id } = made.body();
  const page = await openPage(t, c, `#/s/${CHAT}`);
  await page.until(`!!document.querySelector('#subsButton')`, 15_000);
  if (!(await page.evaluate(`!!document.querySelector('.subs [data-sub-card]')`))) await page.click('#subsButton');
  const card = `document.querySelector('[data-sub-card="${id}"]').closest('.sub-card')`;
  await page.until(`!!document.querySelector('[data-sub-card="${id}"]') && !!document.querySelector('[data-sub-card="${here}"]')`, 15_000);
  const far = await page.evaluate(`(card => ({
    title: (a => [a.getAttribute('href'), a.target, a.rel, a.textContent])(card.querySelector('.sub-title')),
    open: (a => a && [a.textContent, a.getAttribute('href'), a.target, a.rel])(card.querySelector('.sub-acts a')),
    pill: card.querySelector('.sub-pill').textContent,
    part: card.closest('.status-part').querySelector('h3').textContent,
    buttons: [...card.querySelectorAll('button')].map(b => b.textContent),
    lines: card.querySelectorAll('.sub-next, .sub-said, .sub-pull').length,
  }))(${card})`);
  const { href } = { href: far.title[0] };
  assert.match(href, /^https:\/\/claude\.ai\/code\/session_\w+$/);
  assert.deepEqual(far, {
    title: [href, '_blank', 'noopener noreferrer', 'Add a health check'],
    open: ['Open on claude.ai', href, '_blank', 'noopener noreferrer'],
    pill: 'Runs on WORK-LAPTOP',
    part: 'On another computer (1)',
    buttons: ['Archive'],
    lines: 0,
  });
  assert.equal(await page.evaluate(`!!document.querySelector('[data-reply-card="${here}"]')`), true, 'a session here keeps Reply');
  await page.until(`!!document.querySelector('[data-sub-card="${here}"]').closest('.sub-card').querySelector('.sub-next')`, 15_000);
  await shot(page, 'panel-linked');

  await page.click(`[data-archive-card="${id}"]`);
  await page.until(`!document.querySelector('[data-sub-card="${id}"]')`, 15_000);
});

test('a new session for an offline computer asks first, keeps the words on Cancel and starts here when told to', { skip, timeout }, async t => {
  const c = await open({ computers: [] });
  const page = await openPage(t, c, '#/new/cg-work');
  await page.until(`!!document.querySelector('#text') && !!document.querySelector('.start-group')`, 15_000);
  assert.equal(await page.evaluate(`document.querySelector('#meta').textContent`), 'Starts on WORK-LAPTOP in app-folder');
  await type(page, 'begin a session');
  await page.click('#send');
  await asked(page);
  assert.equal(await question(page), 'Nothing was started. Start this session on this Mac instead, in your home folder?');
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
  assert.equal(await question(page), `Nothing was started. Start this session on this Mac instead, in ${os.tmpdir()}?`);
  await shot(page, 'offline-chip');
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

// The composer's controls that pick something for a chat on this Mac.
const controls = page => page.evaluate(`['.composer-bar', '#mode', '#model'].filter(s => document.querySelector(s))`);
const meta = (page, words) => page.until(`document.querySelector('#meta')?.textContent.startsWith(${JSON.stringify(words)})`, 20_000);

test('a draft for a linked project has none of the controls the computer ignores, at either width', { skip, timeout }, async t => {
  const c = await open();
  const page = await openPage(t, c, '#/new/cg-work');
  await meta(page, 'Starts on WORK-LAPTOP in app-folder');
  for (const [width, height] of [[1280, 860], [390, 844]]) {
    await page.resize(width, height);
    assert.deepEqual(await controls(page), [], `linked at ${width}`);
  }
  await page.resize(...(process.env.CAPCOM_SHOT_PHONE ? [390, 844] : [1280, 860]));
  await shot(page, 'draft');

  await page.evaluate(`location.hash = '#/new/cg-home'`);
  await page.until(`!!document.querySelector('#model')`, 15_000);
  for (const [width, height] of [[1280, 860], [390, 844]]) {
    await page.resize(width, height);
    assert.deepEqual(await controls(page), ['.composer-bar', '#mode', '#model'], `unlinked at ${width}`);
  }
});

test('a mode and a model picked before the draft moved to a computer are not posted, here or there', { skip, timeout }, async t => {
  const c = await open();
  const page = await openPage(t, c, '#/new/cg-home');
  await page.until(`!!document.querySelector('#model') && !document.querySelector('#model').disabled`, 15_000);
  await page.evaluate(`(el => { el.value = 'plan'; el.dispatchEvent(new Event('change', { bubbles: true })); })(document.querySelector('#mode'))`);
  await page.click('#model');
  await choose(page, MENU, 'Haiku 5.5');
  await page.until(`document.querySelector('#mode').value === 'plan' && document.querySelector('#model').textContent.includes('Haiku')`);
  await page.evaluate(`(() => { window.__sent = []; const real = window.fetch; window.fetch = (url, init) => { if (String(url) === 'api/new') window.__sent.push(JSON.parse(init.body)); return real(url, init); }; })()`);

  await link(c, 'p-here', LAPTOP.id);
  setCloud(c.s, { computers: [] });
  await meta(page, 'Starts on WORK-LAPTOP');
  await type(page, 'begin a session');
  await page.click('#send');
  await asked(page);
  await page.click('[data-slot=alert-dialog-action]');
  await page.until(`location.hash.startsWith('#/s/')`, 20_000);
  const sent = await page.evaluate(`window.__sent`);
  assert.deepEqual(sent.map(body => body.here ?? false), [false, true]);
  for (const body of sent) assert.deepEqual(['mode', 'model', 'effort', 'fast', 'account'].filter(key => key in body), []);
});

// A card in the chat for each way one is drawn: from a stored chip, and from the transcript alone, by GhostShell's own tool and by Desktop's.
const CARDS = [['toolu_chat', 'mcp__capcom__spawn_task'], ['toolu_bare', 'mcp__capcom__spawn_task'], ['toolu_desk', 'mcp__ccd_session__spawn_task']];
const plant = (c, more) => fs.appendFileSync(path.join(c.s.home, '.claude', 'projects', '-test-folder', `${CHAT}.jsonl`), CARDS.map(([id, name]) => `${JSON.stringify({ type: 'assistant', message: { id: `m-${id}`, role: 'assistant', content: [{ type: 'tool_use', id, name, input: { title: 'Follow up', prompt: 'begin a session', model: 'opus', effort: 'high', ...more } }] } })}\n`).join(''));
const cardWords = page => page.evaluate(`[...document.querySelectorAll('.chip-card')].map(card => card.querySelector('.chip-folder').textContent)`);

test('cards and chip rows name the computer and no model or effort, and Start on a card reaches it', { skip, timeout }, async t => {
  const c = await open({ chips: CHIPS.map(chip => ({ ...chip, model: 'opus', effort: 'high' })) });
  plant(c);
  const page = await openPage(t, c, '#/chips');
  await page.until(`!!document.querySelector('.chip-row-meta')`, 15_000);
  assert.equal(await page.evaluate(`document.querySelector('.chip-row-meta').textContent`), 'Starts on WORK-LAPTOP');

  await page.evaluate(`location.hash = ${JSON.stringify(`#/s/${CHAT}`)}`);
  await page.until(`[...document.querySelectorAll('.chip-card .chip-folder')].filter(p => p.textContent.startsWith('Starts on ')).length === 3`, 20_000);
  assert.deepEqual(await cardWords(page), Array(3).fill('Starts on WORK-LAPTOP'));
  await shot(page, 'chip');

  await page.click('[data-chip=start][data-tool=toolu_desk]');
  await until(() => cloudStarts(c).length === 1, 20_000);
  await page.until(`[...document.querySelectorAll('.chip-card')][2].textContent.includes('Open the session')`, 20_000);
  assert.equal(localStarts(c).length, 0);
  assert.equal((await cardWords(page))[2], 'Started on WORK-LAPTOP');
  await page.evaluate(`document.querySelectorAll('.chip-card')[2].scrollIntoView({ block: 'center' })`);
  await shot(page, 'started');

  // Unlinked, both open ones say the folder, the model and the effort again, and the started one still says where it ran.
  await link(c, 'p-linked', null);
  const words = /^Starts in .+ on Opus.* at High effort$/;
  await page.until(`document.querySelector('.chip-card .chip-folder').textContent.startsWith('Starts in ')`, 20_000);
  for (const line of (await cardWords(page)).slice(0, 2)) assert.match(line, words);
  await page.reload();
  await page.until(`document.querySelectorAll('.chip-card').length === 3 && document.querySelector('.chip-card .chip-folder').textContent.startsWith('Starts in ')`, 20_000);
  assert.equal((await cardWords(page))[2], 'Started on WORK-LAPTOP');
  await page.evaluate(`location.hash = '#/chips'`);
  await page.until(`document.querySelector('.chip-row-meta')?.textContent.startsWith('Starts in ')`, 20_000);
  assert.match(await page.evaluate(`document.querySelector('.chip-row-meta').textContent`), words);
});

// Start on the chips page, which is where each of these questions is asked from.
const PRESS = '.chip-row[data-chip-row=toolu_chat] [data-chip=start]';
const press = async page => {
  await page.until(`document.querySelector('${PRESS}')?.disabled === false`, 20_000);
  await page.click(PRESS);
  await asked(page);
};

test('the question names the account, asks again when it changes and starts on the one it showed', { skip, timeout }, async t => {
  const c = await open({ computers: [], second: true });
  await pin(c, 'cg-work', 'second');
  const page = await openPage(t, c, '#/chips');
  await press(page);
  assert.equal(await question(page), `Nothing was started. Start this session on this Mac instead, in ${os.tmpdir()}? Starts on Second, pinned to the group Work.`);
  await shot(page, 'offline-two-accounts');

  await pin(c, 'cg-work', 'main');
  await page.click('[data-slot=alert-dialog-action]');
  await page.until(`document.querySelector('#ask-detail')?.textContent.startsWith('The folder or account changed')`, 20_000);
  assert.equal(await question(page), `The folder or account changed, so nothing was started. Start this session on this Mac instead, in ${os.tmpdir()}? Starts on Main, pinned to the group Work.`);
  assert.equal(localStarts(c).length, 0);

  await page.click('[data-slot=alert-dialog-action]');
  await page.until(`!document.querySelector('.chip-row')`, 20_000);
  await until(() => localStarts(c).length === 1, 20_000);
  assert.equal(startedIn(c, c.dir), 0);
});

test('a chip that names an account starts here on that account', { skip, timeout }, async t => {
  const c = await open({ computers: [], second: true, chips: CHIPS.map(chip => ({ ...chip, account: 'second' })) });
  const page = await openPage(t, c, '#/chips');
  await press(page);
  assert.equal(await question(page), `Nothing was started. Start this session on this Mac instead, in ${os.tmpdir()}? Starts on Second, chosen by this chip.`);
  await page.click('[data-slot=alert-dialog-action]');
  await page.until(`!document.querySelector('.chip-row')`, 20_000);
  await until(() => startedIn(c, c.dir) === 1, 20_000);
});

test('a chip this Mac cannot start gets no button to start it here', { skip, timeout }, async t => {
  const c = await open({ computers: [], chips: CHIPS.map(({ cwd, ...chip }) => chip) });
  const page = await openPage(t, c, '#/chips');
  await press(page);
  assert.match(await question(page), /^Nothing was started, and it can't start on this Mac\. This chip names no folder/);
  assert.equal(await page.evaluate(`document.querySelector('[data-slot=alert-dialog-action]')`), null);
  assert.equal(await page.evaluate(`document.querySelector('[data-slot=alert-dialog-cancel]').textContent`), 'Close');
  await page.click('[data-slot=alert-dialog-cancel]');
  await answered(page);
  assert.equal(await page.evaluate(`document.querySelectorAll('.chip-row').length`), 1);
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);
});

// Keeps a list as it is now until a press is sent: a page that has not redrawn since a project's link changed somewhere else.
const holdStill = (page, list) => page.evaluate(`(async () => { const real = window.fetch; const kept = await (await real('${list}')).text(); let held = true; window.fetch = (url, init) => { if (/^api\\/(new$|chips\\/)/.test(String(url))) held = false; return held && String(url) === '${list}' ? Promise.resolve(new Response(kept)) : real(url, init); }; })()`);
const says = (page, selector, words) => page.until(`[...document.querySelectorAll('${selector}')].some(el => el.textContent.includes(${JSON.stringify(words)}))`, 20_000);
const AGAIN = 'so nothing was started. Check the card, then press Start again.';

test('a chip row that showed a computer since unlinked starts nothing, redraws with the folder and account, and starts on the second press', { skip, timeout }, async t => {
  const c = await open({ second: true });
  await pin(c, 'cg-work', 'second');
  const page = await openPage(t, c, '#/chips');
  await page.until(`document.querySelector('.chip-row-meta')?.textContent === 'Starts on WORK-LAPTOP'`, 15_000);
  await holdStill(page, 'api/chips');
  await link(c, 'p-linked', null);
  await page.click(PRESS);
  await says(page, '[data-sonner-toast]', `This now starts on this Mac, ${AGAIN}`);
  await page.until(`document.querySelector('.chip-row-meta')?.textContent === ${JSON.stringify(`Starts in ${os.tmpdir()}`)}`, 20_000);
  await says(page, '.chip-row', 'Starts on Second, pinned to the group Work.');
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);
  await shot(page, 'moved-row');

  await page.until(`document.querySelector('${PRESS}')?.disabled === false`, 20_000);
  await page.click(PRESS);
  await until(() => startedIn(c, c.dir) === 1, 20_000);
  assert.equal(cloudStarts(c).length, 0);
});

test('a card in a chat starts only on the computer it showed, stored or not, in both directions', { skip, timeout }, async t => {
  const c = await open();
  // The group's chat has no folder of its own, so a card there starts on this Mac only with one named.
  plant(c, { cwd: os.tmpdir() });
  await link(c, 'p-linked', null);
  const page = await openPage(t, c, `#/s/${CHAT}`);
  const drawn = start => page.until(`[...document.querySelectorAll('.chip-card .chip-folder:not(.chip-opens)')].filter(p => p.textContent.startsWith('${start}')).length === 3`, 20_000);
  const button = id => `[data-chip=start][data-tool=${id}]`;
  const pressCard = async id => {
    await page.until(`document.querySelector('${button(id)}')?.disabled === false`, 20_000);
    await page.click(button(id));
  };
  await drawn('Starts in ');

  // The stored chip's card shows this Mac, and the project is linked since.
  await holdStill(page, `api/sessions/${CHAT}/chips`);
  await link(c, 'p-linked', LAPTOP.id);
  await pressCard('toolu_chat');
  await says(page, '#notice', `This now starts on WORK-LAPTOP, ${AGAIN}`);
  await drawn('Starts on WORK-LAPTOP');
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);
  await pressCard('toolu_chat');
  await until(() => cloudStarts(c).length === 1, 20_000);

  // A card with no stored chip shows the computer, and the project is unlinked since.
  await holdStill(page, `api/sessions/${CHAT}/chips`);
  await link(c, 'p-linked', null);
  await pressCard('toolu_bare');
  await says(page, '#notice', `This now starts on this Mac, ${AGAIN}`);
  await page.until(`document.querySelector('${button('toolu_bare')}').closest('.chip-card').querySelector('.chip-folder').textContent.startsWith('Starts in ')`, 20_000);
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [1, 0]);
  await page.evaluate(`document.querySelector('${button('toolu_bare')}').closest('.chip-card').scrollIntoView({ block: 'center' })`);
  await shot(page, 'moved-card');
  await pressCard('toolu_bare');
  await until(() => localStarts(c).length === 1, 20_000);
  assert.equal(cloudStarts(c).length, 1);
});

test('a draft that showed another computer keeps the words, redraws and sends on the second press', { skip, timeout }, async t => {
  const c = await open();
  const page = await openPage(t, c, '#/new/cg-work');
  const send = async () => {
    await page.until(`document.querySelector('#send')?.disabled === false`, 20_000);
    await page.click('#send');
  };
  const refused = async (where, starts) => {
    await holdStill(page, 'api/sessions');
    await link(c, 'p-linked', starts);
    await type(page, 'begin a session');
    await send();
    await says(page, '#notice', `This now starts on ${where}, so nothing was started. Check where it starts, then send it again.`);
    assert.equal(await page.evaluate(`document.querySelector('#text').value`), 'begin a session');
  };

  await meta(page, 'Starts on WORK-LAPTOP in app-folder');
  await refused('this Mac', null);
  await meta(page, 'Starts Claude Code in ');
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 0]);
  await send();
  await page.until(`location.hash.startsWith('#/s/')`, 20_000);
  await until(() => localStarts(c).length === 1, 20_000);

  await page.evaluate(`location.hash = '#/new/cg-work'`);
  await meta(page, 'Starts Claude Code in ');
  await refused('WORK-LAPTOP', LAPTOP.id);
  await meta(page, 'Starts on WORK-LAPTOP in app-folder');
  assert.deepEqual([cloudStarts(c).length, localStarts(c).length], [0, 1]);
  await send();
  await until(() => cloudStarts(c).length === 1, 20_000);
  assert.equal(localStarts(c).length, 1);
});
