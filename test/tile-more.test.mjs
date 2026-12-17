// Run with `npm test`. The "+2" tile must not share a class with the sidebar's `.more` menu button, which hides itself until hover.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const rows = readFileSync(new URL('../public/ui/rows.js', import.meta.url), 'utf8');
const css = readFileSync(new URL('../public/app.css', import.meta.url), 'utf8');

test('the overflow tile carries its own class and the stylesheet fades its picture by that class', () => {
  assert.match(rows, /last \? 'thumb thumb-more' : 'thumb'/);
  assert.doesNotMatch(rows, /'thumb more'/);
  assert.match(css, /^\.thumb-more img \{ opacity: 0\.35; \}$/m);
  assert.doesNotMatch(css, /\.thumb\.more\b/);
});
