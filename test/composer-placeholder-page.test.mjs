// Run with `npm test`. In a session with a terminal the composer's placeholder fits its one-line box at phone and desktop widths, so no word wraps out of sight.
// It needs Playwright's Chromium headless shell, and the test skips with a reason that names where it looked when there is none.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { findChromium, launch, notFound } from './browser.mjs';
import { PASSWORD, signIn, start } from './harness.mjs';

const chromium = findChromium();
const skip = chromium ? false : notFound();
let browser;

before(async () => {
  if (skip) return;
  browser = await launch(chromium);
});

after(async () => {
  await browser?.close();
});

test('the terminal hint fits the composer from 360 wide to desktop', { skip, timeout: 60_000 }, async () => {
  const app = await start({ sessions: [{ id: 'live', title: 'live' }], claude: true });
  await signIn(app);
  const page = await browser.open(`${app.origin}/#/s/live`, { phone: true });
  try {
    await page.until(`!!document.querySelector('#password') || !!document.querySelector('.list-foot')`, 10_000);
    if (await page.evaluate(`!!document.querySelector('#password')`)) {
      await page.evaluate(`document.querySelector('#password').value = ${JSON.stringify(PASSWORD)}`);
      await page.click('.gate-actions button[type=submit]');
      await page.until(`!!document.querySelector('.list-foot')`, 10_000);
    }
    await page.evaluate(`location.hash = '#/s/live'`);
    const SHORT = '/ for commands, ! for shell';
    const FULL = 'Type / for commands, or ! to run a command';
    const box = async (width, text) => {
      await page.resize(width, 874);
      await page.until(`document.querySelector('#text')?.placeholder === ${JSON.stringify(text)}`, 10_000);
      return page.evaluate(`(() => { const t = document.querySelector('#text'); return { scroll: t.scrollHeight, client: t.clientHeight }; })()`);
    };
    for (const [width, text] of [[360, SHORT], [402, SHORT], [1280, FULL]]) {
      const { scroll, client } = await box(width, text);
      assert.ok(scroll <= client, `at ${width} wide the placeholder needs ${scroll}px in a ${client}px box`);
    }
  } finally {
    await page.close();
  }
});
