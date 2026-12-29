// Run with `npm test`. What the model menu offers and what its button says: the main models and their keys, the effort sub-menu, More
// models from the CLI's list, a row for a model or effort the lists do not hold, the fast mode switch, and the words on the button.
import test from 'node:test';
import assert from 'node:assert/strict';
import { buttonLabel, buttonOf, effortName, MAX_TIP, modelMenu, modelName, resolveModel, takesFast } from '../public/ui/model-rules.js';

// The CLI's list as the server sends it, the main models by alias and then older ones. Opus 6.0 is made up, so nothing here can know it.
const LISTED = [
  { id: 'claude-opus-6-0', label: 'Opus 6.0', fast: true, alias: 'opus' },
  { id: 'claude-fable-5-2', label: 'Fable 5.2', fast: false, alias: 'fable' },
  { id: 'claude-sonnet-5-6', label: 'Sonnet 5.6', fast: false, alias: 'sonnet' },
  { id: 'claude-haiku-5-5', label: 'Haiku 5.5', fast: false, alias: 'haiku' },
  { id: 'claude-haiku-4-5-20251001', label: 'Haiku 4.5', fast: false, alias: null },
  { id: 'claude-opus-5-5', label: 'Opus 5.5', fast: true, alias: null },
  { id: 'claude-opus-4-8', label: 'Opus 4.8', fast: true, alias: null },
];
const picked = [];
const menu = (over = {}) => modelMenu({ model: 'claude-opus-6-0', effort: 'high', fast: false, listed: LISTED, pick: (kind, value) => picked.push([kind, value]), ...over });
const group = (items, name) => items.find(i => i.group === name);
const row = (items, label) => items.find(i => i.label === label);
const labels = items => items.map(i => i.label);
const checked = items => items.filter(i => i.checked).map(i => i.label);
const press = item => { picked.length = 0; item.run?.(); return [...picked]; };
const main = over => group(menu(over), 'Model').items;
const efforts = over => row(menu(over), 'Effort').items;
const more = over => row(menu(over), 'More models').items;

test('the main models are the ones the list names by alias, in a group named Model with no visible heading, keyed by number', () => {
  const items = menu();
  assert.equal(items[0].group, 'Model');
  assert.equal(items[0].heading, false);
  assert.deepEqual(labels(items[0].items), ['Opus 6.0', 'Fable 5.2', 'Sonnet 5.6', 'Haiku 5.5']);
  assert.deepEqual(items[0].items.map(i => i.key), ['1', '2', '3', '4']);
  assert.deepEqual(items[0].items.map(i => i.hint), ['1', '2', '3', '4']);
  assert.deepEqual(items[1], { separator: true });
});

test('the keys stop at 9, however many main models the list names', () => {
  const listed = Array.from({ length: 10 }, (_, n) => ({ id: `claude-x-${n}`, label: `X ${n}`, fast: false, alias: `x${n}` }));
  assert.deepEqual(main({ listed }).map(i => i.key), ['1', '2', '3', '4', '5', '6', '7', '8', '9', undefined]);
});

test('before the list, and from a list that names no alias, the main rows are the aliases themselves', () => {
  const old = LISTED.map(({ alias, ...m }) => m);
  for (const listed of [null, undefined, [], old]) {
    assert.deepEqual(labels(main({ listed })), ['Opus', 'Fable', 'Sonnet', 'Haiku']);
    assert.deepEqual(main({ listed, model: 'x' }).map(press).flat().map(p => p[1]), ['opus', 'fable', 'sonnet', 'haiku']);
    const rows = row(menu({ listed, model: 'opus' }), 'More models')?.items ?? [];
    assert.deepEqual(labels(rows), listed ? listed.map(m => m.label) : ['Loading models']);
  }
  assert.deepEqual(checked(main({ listed: old, model: 'opus' })), ['Opus']);
});

test('the menu runs Model, Effort, More models and then Fast mode, with a separator before each after the first', () => {
  const items = menu();
  assert.deepEqual(items.map(i => i.group || i.label || 'separator'), ['Model', 'separator', 'Effort', 'separator', 'More models', 'separator', 'Fast mode']);
});

test('the model in use is the one checked, and a main model picks its own full id unless it is the checked one', () => {
  assert.deepEqual(checked(main()), ['Opus 6.0']);
  assert.deepEqual(checked(main({ model: 'claude-sonnet-5-6' })), ['Sonnet 5.6']);
  assert.deepEqual(main().map(press), [
    [], [['model', 'claude-fable-5-2']], [['model', 'claude-sonnet-5-6']], [['model', 'claude-haiku-5-5']],
  ]);
});

test('no main model is checked when the model in use is another one', () => {
  assert.deepEqual(checked(main({ model: 'claude-opus-4-8' })), []);
  assert.deepEqual(checked(main({ model: null })), []);
});

test('the Effort row names the effort in use, and opens Low, Medium, High, Extra and Max with xhigh named Extra', () => {
  const effort = row(menu(), 'Effort');
  assert.equal(effort.value, 'High');
  assert.equal(effort.warn, false);
  assert.deepEqual(labels(effort.items), ['Low', 'Medium', 'High', 'Extra', 'Max']);
  assert.deepEqual(checked(effort.items), ['High']);
  assert.deepEqual(effort.items.map(press), [[['effort', 'low']], [['effort', 'medium']], [], [['effort', 'xhigh']], [['effort', 'max']]]);
  assert.equal(row(menu({ effort: 'xhigh' }), 'Effort').value, 'Extra');
});

test('Max is the one effort with the warning icon and Desktop\'s tip, and it shows on the Effort row while max is in use', () => {
  assert.deepEqual(efforts().map(i => i.warn), [undefined, undefined, undefined, undefined, true]);
  assert.deepEqual(efforts().map(i => i.tip), [undefined, undefined, undefined, undefined, MAX_TIP]);
  assert.equal(MAX_TIP, 'May use excessive tokens resulting in long response times and may hit token limits. Use sparingly for the hardest tasks.');
  const max = row(menu({ effort: 'max' }), 'Effort');
  assert.deepEqual([max.value, max.warn], ['Max', true]);
  assert.deepEqual(checked(max.items), ['Max']);
});

test('an effort the list does not hold gets its own checked row at the end, with its raw value, and no effort checks nothing', () => {
  const odd = efforts({ effort: 'ludicrous' });
  assert.deepEqual(labels(odd), ['Low', 'Medium', 'High', 'Extra', 'Max', 'ludicrous']);
  assert.deepEqual(checked(odd), ['ludicrous']);
  assert.equal(odd[5].run, undefined, 'the row records nothing the server would refuse');
  assert.equal(row(menu({ effort: 'ludicrous' }), 'Effort').value, 'ludicrous');
  const none = row(menu({ effort: null }), 'Effort');
  assert.equal(none.value, null);
  assert.deepEqual(labels(none.items), ['Low', 'Medium', 'High', 'Extra', 'Max']);
  assert.deepEqual(checked(none.items), []);
});

test('More models is the CLI\'s other models in its order, leaving out the main ones, with no 1M row added', () => {
  assert.deepEqual(labels(more()), ['Haiku 4.5', 'Opus 5.5', 'Opus 4.8']);
  assert.deepEqual(more().map(press).flat().map(p => p[1]), ['claude-haiku-4-5-20251001', 'claude-opus-5-5', 'claude-opus-4-8']);
  assert.deepEqual(checked(more()), [], 'a main model is checked in the main group, not here');
});

test('a model in More models is checked there and gets no second row', () => {
  assert.deepEqual(checked(more({ model: 'claude-opus-5-5' })), ['Opus 5.5']);
  assert.deepEqual(labels(more({ model: 'claude-opus-4-8' })), labels(more()));
});

test('a chat on a 1M model, by alias or full id, gets its own checked row at the end of More models that picks nothing', () => {
  for (const [model, listed, label] of [['claude-opus-6-0[1m]', LISTED, 'Opus 6.0 (1M)'], ['opus[1m]', LISTED, 'Opus 6.0 (1M)'], ['opus[1m]', null, 'Opus (1M)']]) {
    const rows = more({ model, listed }).filter(i => !i.disabled);
    assert.deepEqual([rows.at(-1).label, checked(rows), rows.at(-1).run], [label, [label], undefined], model);
    assert.deepEqual(checked(main({ model, listed })), [], 'the 1M model is not the plain one');
  }
});

test('with the list loaded and nothing for More models to hold, it and its separator are left out', () => {
  const mains = LISTED.filter(m => m.alias);
  const shape = over => menu({ listed: mains, ...over }).map(i => i.group || i.label || 'separator');
  assert.deepEqual(shape(), ['Model', 'separator', 'Effort', 'separator', 'Fast mode']);
  assert.deepEqual(shape({ model: 'claude-fable-5-2' }), ['Model', 'separator', 'Effort']);
  assert.deepEqual(shape({ model: 'claude-opus-4-1' }), ['Model', 'separator', 'Effort', 'separator', 'More models'], 'an unlisted model brings it back');
  assert.deepEqual(shape({ error: 'No models came back.' }), ['Model', 'separator', 'Effort', 'separator', 'More models', 'separator', 'Fast mode'], 'and so does an error');
});

test('a model the lists do not hold gets its own checked row at the end of More models, named by modelLabel, and picks nothing', () => {
  const odd = more({ model: 'claude-opus-4-1' });
  assert.deepEqual(labels(odd), ['Haiku 4.5', 'Opus 5.5', 'Opus 4.8', 'Opus 4.1']);
  assert.deepEqual(checked(odd), ['Opus 4.1']);
  assert.equal(odd.at(-1).run, undefined);
  assert.deepEqual(checked(main({ model: 'claude-opus-4-1' })), []);
});

test('a plain alias ticks the row of the model it stands for and adds no row', () => {
  assert.deepEqual(checked(main({ model: 'opus' })), ['Opus 6.0']);
  assert.deepEqual(labels(more({ model: 'opus' })), labels(more()));
  assert.deepEqual(checked(more({ model: 'opus' })), []);
  assert.deepEqual(checked(more({ model: 'default' })), ['default'], 'default is not an alias in this list');
});

test('resolveModel turns a listed alias into its id, keeping [1m], and leaves anything else', () => {
  assert.equal(resolveModel('opus', LISTED), 'claude-opus-6-0');
  assert.equal(resolveModel('opus[1m]', LISTED), 'claude-opus-6-0[1m]');
  assert.equal(resolveModel('claude-opus-5-5', LISTED), 'claude-opus-5-5');
  assert.equal(resolveModel('default', LISTED), 'default');
  assert.equal(resolveModel('default', [{ id: 'claude-opus-6-0', alias: 'default' }]), 'claude-opus-6-0');
  assert.equal(resolveModel('opus', null), 'opus');
  assert.equal(resolveModel(null, LISTED), null);
});

test('the row for a model the lists do not hold comes before the Loading or error row', () => {
  assert.deepEqual(labels(more({ model: 'claude-opus-4-1', listed: null })), ['Opus 4.1', 'Loading models']);
  assert.deepEqual(labels(more({ model: 'claude-opus-4-1', listed: null, error: 'No models came back.' })), ['Opus 4.1', 'No models came back.']);
});

test('the main rows and a 1M chat\'s own row keep their ids when the CLI\'s list arrives, so the menu keeps the focus on that row', () => {
  const ids = items => items.map(i => i.id);
  assert.deepEqual(ids(main({ listed: null })), ['model:opus', 'model:fable', 'model:sonnet', 'model:haiku']);
  assert.deepEqual(ids(main()), ids(main({ listed: null })));
  assert.equal(more({ model: 'opus[1m]' }).at(-1).id, 'model:opus[1m]');
  assert.equal(more({ model: 'opus[1m]', listed: null })[0].id, 'model:opus[1m]');
  assert.deepEqual(ids(efforts()), ['effort:low', 'effort:medium', 'effort:high', 'effort:xhigh', 'effort:max']);
  const before = more({ model: 'claude-opus-4-8', listed: null }).find(i => i.checked);
  const after = more({ model: 'claude-opus-4-8' }).find(i => i.checked);
  assert.equal(after.id, before.id, 'the same row, though it moved');
  assert.equal(more({ model: 'claude-opus-4-1' }).at(-1).id, 'model:claude-opus-4-1');
  assert.equal(efforts({ effort: 'ludicrous' }).at(-1).id, 'effort:ludicrous');
});

test('while the CLI\'s models load, More models shows a disabled Loading models row', () => {
  const loading = more({ model: 'opus', listed: null });
  assert.deepEqual(labels(loading), ['Loading models']);
  assert.equal(loading[0].disabled, true);
  assert.equal(loading[0].run, undefined);
  assert.equal(labels(more()).includes('Loading models'), false);
});

test('when the CLI\'s models cannot be loaded, More models shows the error in a disabled row', () => {
  const failed = more({ model: 'opus', listed: null, error: 'Claude did not answer in time.' });
  assert.deepEqual(labels(failed), ['Claude did not answer in time.']);
  assert.equal(failed[0].disabled, true);
});

test('an empty list from the CLI leaves no More models', () => {
  assert.equal(row(menu({ model: 'opus', listed: [] }), 'More models'), undefined);
});

test('the fast mode switch shows for a model that takes it, off or on, and a press asks for the other', () => {
  const [, fast] = menu().slice(-2);
  assert.equal(fast.group, 'Fast mode');
  assert.notEqual(fast.heading, false, 'its heading shows');
  assert.equal(fast.items.length, 1);
  assert.equal(fast.items[0].label, 'Enable fast mode');
  assert.equal(fast.items[0].switch, false);
  assert.deepEqual(press(fast.items[0]), [['fast', true]]);
  const on = group(menu({ fast: true }), 'Fast mode').items[0];
  assert.equal(on.switch, true);
  assert.deepEqual(press(on), [['fast', false]]);
  assert.equal(on.checked, undefined, 'a switch is a checkbox item, not a radio item');
});

test('the fast mode section is left out for a model that cannot take it', () => {
  assert.equal(group(menu({ model: 'claude-fable-5-2' }), 'Fast mode'), undefined);
  assert.equal(group(menu({ model: 'fable' }), 'Fast mode'), undefined);
  assert.equal(group(menu({ model: 'claude-haiku-4-5-20251001' }), 'Fast mode'), undefined);
  assert.equal(group(menu({ model: null }), 'Fast mode'), undefined);
  assert.deepEqual(menu({ model: 'claude-fable-5-2' }).at(-1).label, 'More models', 'no separator is left hanging at the end');
});

test('the fast mode section shows for a listed model whose flag is set', () => {
  assert.ok(group(menu({ model: 'claude-opus-4-8' }), 'Fast mode'));
  assert.ok(group(menu({ model: 'opus' }), 'Fast mode'), 'an alias takes the flag of its model');
});

test('before the CLI\'s list arrives only Opus 5.5 is known to take fast mode, and the 1M one counts as it', () => {
  assert.ok(group(menu({ listed: null, model: 'claude-opus-5-5' }), 'Fast mode'));
  assert.ok(group(menu({ listed: null, model: 'claude-opus-5-5[1m]' }), 'Fast mode'));
  assert.equal(group(menu({ listed: null, model: 'claude-opus-4-8' }), 'Fast mode'), undefined);
  assert.equal(group(menu({ listed: null, model: 'claude-sonnet-5-5' }), 'Fast mode'), undefined);
  assert.equal(group(menu({ listed: null, model: 'opus' }), 'Fast mode'), undefined, 'which Opus it is is not known yet');
});

test('once the CLI\'s list holds a model its flag decides, even for Opus 5.5', () => {
  const none = [{ id: 'claude-opus-5-5', label: 'Opus 5.5', fast: false }];
  assert.equal(group(menu({ listed: none, model: 'claude-opus-5-5' }), 'Fast mode'), undefined);
  assert.ok(group(menu({ listed: [{ id: 'claude-opus-5-5', label: 'Opus 5.5', fast: true }], model: 'claude-opus-5-5' }), 'Fast mode'));
});

test('takesFast strips a trailing [1m] before it asks the list, and a model the list lacks falls back to what is known', () => {
  assert.equal(takesFast('claude-opus-4-8[1m]', LISTED), true);
  assert.equal(takesFast('claude-opus-4-8[1M]', LISTED), true);
  assert.equal(takesFast('claude-fable-5-2[1m]', LISTED), false);
  assert.equal(takesFast('claude-opus-5-5', LISTED), true);
  assert.equal(takesFast('claude-opus-5-5', null), true);
  assert.equal(takesFast('claude-opus-5-5', [{ id: 'claude-opus-5-5', label: 'Opus 5.5', fast: false }]), false, 'the list decides once it holds the model');
  assert.equal(takesFast('claude-opus-4-8', null), false);
  assert.equal(takesFast('opus', LISTED), true);
  assert.equal(takesFast('opus[1m]', LISTED), true);
  assert.equal(takesFast('', LISTED), false);
  assert.equal(takesFast(null, null), false);
});

test('modelName gives the list\'s name for a listed model or alias and modelLabel\'s for any other', () => {
  assert.equal(modelName('claude-fable-5-1'), 'Fable 5.1', 'a chat started on the old Fable keeps its name');
  assert.equal(modelName('claude-opus-5-5[1m]'), 'Opus 5.5 (1M)');
  assert.equal(modelName('opus', LISTED), 'Opus 6.0');
  assert.equal(modelName('opus[1m]', LISTED), 'Opus 6.0 (1M)');
  assert.equal(modelName('opus'), 'Opus');
  assert.equal(modelName('opus[1m]'), 'Opus (1M)');
  assert.equal(modelName('claude-opus-4-8', LISTED), 'Opus 4.8');
  assert.equal(modelName('claude-haiku-4-5-20251001', [{ id: 'claude-haiku-4-5-20251001', label: 'Haiku 4.5 (CLI)', fast: false }]), 'Haiku 4.5 (CLI)');
  assert.equal(modelName('some-other-model'), 'some-other-model');
  assert.equal(modelName(null), '');
});

test('effortName gives Desktop\'s name for an effort, the raw value for any other and nothing for none', () => {
  assert.deepEqual(['low', 'medium', 'high', 'xhigh', 'max'].map(effortName), ['Low', 'Medium', 'High', 'Extra', 'Max']);
  assert.equal(effortName('ludicrous'), 'ludicrous');
  assert.equal(effortName(null), '');
  assert.equal(effortName(undefined), '');
});

test('the button shows the model, Fast when it is on and the model takes it, the effort, and whether it is max', () => {
  assert.deepEqual(buttonOf({ model: 'claude-opus-5-5', effort: 'high', fast: true, listed: null }), { model: 'Opus 5.5', fast: true, effort: 'High', max: false });
  assert.deepEqual(buttonOf({ model: 'claude-opus-5-5', effort: 'max', fast: false, listed: LISTED }), { model: 'Opus 5.5', fast: false, effort: 'Max', max: true });
  assert.deepEqual(buttonOf({ model: 'sonnet', effort: 'xhigh', fast: false, listed: LISTED }), { model: 'Sonnet 5.6', fast: false, effort: 'Extra', max: false });
});

test('the button leaves Fast out when the model cannot take it, so a recorded fast mode never shows against it', () => {
  assert.equal(buttonOf({ model: 'claude-fable-5-2', effort: 'high', fast: true, listed: LISTED }).fast, false);
  assert.equal(buttonOf({ model: 'claude-opus-4-8', effort: 'high', fast: true, listed: null }).fast, false);
  assert.equal(buttonOf({ model: 'claude-opus-4-8', effort: 'high', fast: true, listed: LISTED }).fast, true);
  assert.equal(buttonOf({ model: 'claude-opus-5-5[1m]', effort: 'high', fast: true, listed: null }).fast, true);
  assert.equal(buttonOf({ model: null, effort: 'high', fast: true, listed: null }).fast, false);
});

test('the button shows the same truth as the menu for a model or effort the lists do not hold', () => {
  assert.deepEqual(buttonOf({ model: 'opus[1m]', effort: 'ludicrous', fast: false, listed: LISTED }), { model: 'Opus 6.0 (1M)', fast: false, effort: 'ludicrous', max: false });
  assert.deepEqual(buttonOf({ model: 'claude-opus-4-1', effort: null, fast: false, listed: LISTED }), { model: 'Opus 4.1', fast: false, effort: null, max: false });
});

test('with no model the button has no model or effort to show', () => {
  assert.deepEqual(buttonOf({ model: null, effort: null, fast: false, listed: null }), { model: null, fast: false, effort: null, max: false });
  assert.deepEqual(buttonOf({ model: '', effort: undefined, fast: undefined, listed: undefined }), { model: null, fast: false, effort: null, max: false });
});

test('the button\'s name for assistive technology begins with the words it shows', () => {
  assert.equal(buttonLabel({ model: 'Opus 5.5', fast: true, effort: 'Max' }), 'Opus 5.5 Fast, Max effort');
  assert.equal(buttonLabel({ model: 'Opus 5.5', fast: false, effort: 'High' }), 'Opus 5.5, High effort');
  assert.equal(buttonLabel({ model: 'Sonnet 5.5', fast: false, effort: null }), 'Sonnet 5.5');
  assert.equal(buttonLabel({ model: null, fast: false, effort: null }), 'Model');
  assert.equal(buttonLabel(buttonOf({ model: 'claude-opus-5-5', effort: 'max', fast: true, listed: null })), 'Opus 5.5 Fast, Max effort');
});
