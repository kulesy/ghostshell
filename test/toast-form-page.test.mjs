// Run with `npm test`. A note on the routine and schedule forms, in the real browser: Save takes the tap while the note shows, at 375 and 402
// wide, light and dark, and the form ends above the note at desktop width too. It needs Playwright's Chromium headless shell, and every test
// skips with a reason that names where it looked.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { findChromium, launch, notFound } from './browser.mjs';
import { PASSWORD, restart, start } from './harness.mjs';

const chromium = findChromium();
const skip = chromium ? false : notFound();
const timeout = 60_000;
const LOGIN = `!!document.querySelector('#password')`;
const LIST = `!document.querySelector('#boot') && !!document.querySelector('.list-foot')`;
const FORMS = [{ name: 'routine', hash: '#/routines/alpha', id: '#routine-form' }, { name: 'schedule', hash: '#/scheduled/new', id: '#scheduled-form' }];
let app;
let browser;

before(async () => {
  if (skip) return;
  const first = await start({ sessions: [], claude: true });
  const work = path.join(first.home, 'work');
  const alpha = path.join(first.state, 'routines', 'alpha.md');
  fs.mkdirSync(work);
  fs.mkdirSync(path.dirname(alpha), { recursive: true });
  fs.writeFileSync(alpha, 'Read the morning notes.\n');
  fs.writeFileSync(path.join(first.state, 'routines.json'), JSON.stringify({
    routines: [{ id: 'alpha', title: 'Alpha check', cron: '0 9 * * *', jitterSeconds: 0, file: alpha, cwd: work, model: null, effort: null, mode: null, enabled: false }],
  }, null, 2));
  app = await restart(first);
  browser = await launch(chromium);
});

after(async () => { await browser?.close(); });

async function login(page) {
  await page.until(`document.readyState === 'complete' && (${LOGIN} || ${LIST})`);
  if (!(await page.evaluate(LOGIN))) return;
  await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
  await page.click('.gate-actions button[type=submit]');
  await page.until(LIST, 10_000);
  if (await page.until(`!!document.querySelector('.offer')`, 3000).then(() => true, () => false)) {
    await page.evaluate(`[...document.querySelectorAll('.offer .btn')].find(button => button.textContent === 'Not now').click()`);
    await page.until(`!document.querySelector('.offer')`);
  }
}

const rect = (page, selector) => page.evaluate(`(r => ({ top: r.top, bottom: r.bottom, left: r.left, right: r.right }))(document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect())`);
const say = (page, text) => page.evaluate(`import('/ui/toast.js').then(m => m.say(${JSON.stringify(text)}, { action: { label: 'Open', onClick: () => { window.opened = true; } } }))`);

for (const width of [375, 402]) {
  for (const scheme of ['light', 'dark']) {
    test(`Save takes the tap while a note shows on the routine and schedule forms, ${width} wide, ${scheme}`, { skip, timeout }, async t => {
      const page = await browser.open(`${app.origin}/`, { phone: true });
      t.after(() => page.close());
      await page.resize(width, 874);
      await page.call('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
      await login(page);
      for (const form of FORMS) {
        await page.evaluate(`location.hash = ${JSON.stringify(form.hash)}`);
        await page.until(`!!document.querySelector('${form.id} button[type=submit]') && !!document.querySelector('${form.id} input')`);
        await say(page, 'Started “A session with a long enough title to wrap onto a second line on a phone”.');
        await page.until(`!!document.querySelector('[data-sonner-toast] [data-button]')`);
        await page.until(`getComputedStyle(document.querySelector('${form.id}')).paddingBottom !== '0px'`);
        await page.evaluate(`window.opened = false; document.querySelector('${form.id} .routines-body').scrollTop = 1e6`);
        const save = `${form.id} button[type=submit]`;
        await page.until(`document.querySelector('[data-sonner-toast]').getBoundingClientRect().bottom === ${874 - 16}`);
        const note = await rect(page, '[data-sonner-toast]');
        const button = await rect(page, save);
        assert.ok(button.bottom <= note.top, `${form.name}: Save ends at ${button.bottom} and the note starts at ${note.top}`);
        assert.equal(note.bottom, 874 - 16, `${form.name}: the note keeps its place at the bottom`);
        assert.equal(await page.evaluate(`(b => { const at = document.elementFromPoint((b.left + b.right) / 2, (b.top + b.bottom) / 2); return !!at && !!at.closest('${save}'); })(document.querySelector('${save}').getBoundingClientRect())`), true, `${form.name}: Save is what a tap at its middle reaches`);
        await page.tap(save);
        assert.equal(await page.evaluate('window.opened'), false, `${form.name}: the tap did not reach the note's action`);
        await page.evaluate(`location.hash = '#/'`);
        await page.until(`!document.querySelector('${form.id}')`);
      }
      assert.deepEqual(page.problems, []);
    });
  }
}

test('a form ends above the note at desktop width, and has its whole height back once the note has gone', { skip, timeout }, async t => {
  const page = await browser.open(`${app.origin}/#/scheduled/new`, { phone: true });
  t.after(() => page.close());
  await page.resize(402, 874);
  await login(page);
  await page.until(`!!document.querySelector('#scheduled-form button[type=submit]')`);
  const room = () => page.evaluate(`getComputedStyle(document.querySelector('#scheduled-form')).paddingBottom`);
  assert.equal(await room(), '0px');
  await say(page, 'Started “A session”.');
  await page.until(`getComputedStyle(document.querySelector('#scheduled-form')).paddingBottom !== '0px'`);
  await page.resize(1000, 800);
  await page.until(`document.querySelector('[data-sonner-toast]').getBoundingClientRect().bottom === ${800 - 24}`);
  const note = await rect(page, '[data-sonner-toast]');
  await page.until(`document.querySelector('#scheduled-form .routines-body').getBoundingClientRect().bottom <= ${note.top}`);
  await page.evaluate(`import('/ui/toast.js').then(m => m.dismiss('note'))`);
  await page.until(`getComputedStyle(document.querySelector('#scheduled-form')).paddingBottom === '0px'`, 5000);
  assert.deepEqual(page.problems, []);
});
