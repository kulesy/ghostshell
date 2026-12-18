// Run with `npm test`. What the Chips page groups and says, with no page: the groups by maker, their order, the age words and the place a chip opens.
import test from 'node:test';
import assert from 'node:assert/strict';
import { ageWords, chipCount, countWords, GONE_WORDS, groupChips, opensWords, supportsChips } from '../public/ui/chips-rules.js';

const chip = (toolUseId, sessionId, at, extra = {}) => ({ toolUseId, sessionId, at, makerTitle: `Chat ${sessionId}`, ...extra });

test('chips group by maker, the group with the newest chip first and each group newest first', () => {
  const groups = groupChips([chip('a', 'one', 100), chip('b', 'two', 300), chip('c', 'one', 200), chip('d', 'three', 50)]);
  assert.deepEqual(groups.map(g => [g.id, g.chips.map(c => c.toolUseId)]), [['two', ['b']], ['one', ['c', 'a']], ['three', ['d']]]);
  assert.equal(groups[1].title, 'Chat one');
});

test('the chips of chats that are gone stand together in one group with no session to link, placed by its newest chip', () => {
  const gone = (id, sessionId, at) => ({ toolUseId: id, sessionId, at, makerGone: true });
  const groups = groupChips([chip('a', 'one', 100), gone('g1', 'x', 500), gone('g2', 'y', 200)]);
  assert.deepEqual(groups.map(g => [g.id, g.title, g.gone, g.chips.map(c => c.toolUseId)]), [[null, GONE_WORDS, true, ['g1', 'g2']], ['one', 'Chat one', false, ['a']]]);
});

test('a chip stored with no time sorts last, and a maker with no title is Untitled', () => {
  const groups = groupChips([{ toolUseId: 'a', sessionId: 'one' }, chip('b', 'two', 10)]);
  assert.deepEqual(groups.map(g => g.id), ['two', 'one']);
  assert.equal(groups[1].title, 'Untitled');
});

test('the age is in a few words', () => {
  const now = 1_000_000_000_000;
  const ago = ms => ageWords(now - ms, now);
  assert.deepEqual([ago(5000), ago(12 * 60_000), ago(5 * 3_600_000), ago(86_400_000), ago(55 * 86_400_000), ago(200 * 86_400_000)], ['just now', '12 min ago', '5 h ago', '1 day ago', '55 days ago', '6 months ago']);
  assert.equal(ageWords(undefined), '');
});

test('the count and the support come from the index, and a server without the page has neither', () => {
  assert.deepEqual([chipCount({ chipCount: 4 }), chipCount({}), chipCount(null), chipCount({ chipCount: -1 })], [4, 0, 0, 0]);
  assert.deepEqual([supportsChips({ features: { chips: true } }), supportsChips({ features: {} }), supportsChips(null)], [true, false, false]);
  assert.deepEqual([countWords(1), countWords(68)], ['1 chip waiting', '68 chips waiting']);
});

test('a place a chip opens names its chat as "its chat", not "this session"', () => {
  assert.equal(opensWords('Opens under this session, in Work'), 'Opens under its chat, in Work');
  assert.equal(opensWords('Opens in Work'), 'Opens in Work');
  assert.equal(opensWords(undefined), '');
});
