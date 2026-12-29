// What the model menu offers and what its button says, with no page in it so node can test it. The names are Claude Desktop's.
import { modelLabel } from './format.js';

// NOTE: [22 Dec 2026] EK - The models come from the CLI's list, so ALIASES name no version. ALIASES, LONG_ALIAS and EFFORTS are copied in
// apple/GhostShellKit/Sources/GhostShellKit (Composer/ComposerOptions.swift, and EFFORTS in Models/Choices.swift too), and the menu rules are ported to
// Rules/ModelMenuRules.swift with their tests in ModelMenuRulesTests.swift. A change here needs the same one there.
export const ALIASES = [['opus', 'Opus'], ['fable', 'Fable'], ['sonnet', 'Sonnet'], ['haiku', 'Haiku']];
export const LONG_ALIAS = ['opus[1m]', 'Opus (1M)'];
export const EFFORTS = [['low', 'Low'], ['medium', 'Medium'], ['high', 'High'], ['xhigh', 'Extra'], ['max', 'Max']];
export const MAX_TIP = 'May use excessive tokens resulting in long response times and may hit token limits. Use sparingly for the hardest tasks.';

// Opus 5.5 is one fixed model known to take fast mode, which keeps Fast on its button before the list. The list's own flag decides after.
const FAST_BEFORE_LIST = ['claude-opus-5-5'];

// An alias, with or without [1m], stands for the model the list names by it. Anything else comes back as it is.
export function resolveModel(model, listed) {
  const [, base, long = ''] = /^(.*?)(\[1m\])?$/i.exec(model || '');
  const found = base && listed?.find(m => m.alias === base);
  return found ? found.id + long : model;
}

// The main rows: the listed models that have an alias, or the aliases themselves before the list and from a server that names none.
function mainModels(listed) {
  const named = (listed || []).filter(m => m.alias);
  return named.length ? named : ALIASES.map(([alias, label]) => ({ id: alias, alias, label }));
}

// The CLI lists no [1m] ids, so its list is asked about the model without that suffix.
export function takesFast(model, listed) {
  const id = (resolveModel(model, listed) || '').replace(/\[1m\]$/i, '');
  const found = listed?.find(m => m.id === id);
  return found ? found.fast : FAST_BEFORE_LIST.includes(id);
}

// A model the list does not hold, such as one Desktop recorded, is named by what its id says.
export function modelName(model, listed) {
  const id = resolveModel(model, listed) || '';
  const long = listed?.find(m => `${m.id}[1m]` === id);
  return listed?.find(m => m.id === id)?.label ?? (long ? `${long.label} (1M)` : modelLabel(id));
}

export const effortName = effort => EFFORTS.find(([id]) => id === effort)?.[1] ?? effort ?? '';

// The words on the button: the model (null before there is one), whether Fast shows, the effort (null when none is set) and whether it is max.
export function buttonOf({ model, effort, fast, listed }) {
  return {
    model: model ? modelName(model, listed) : null,
    fast: !!model && !!fast && takesFast(model, listed),
    effort: effort ? effortName(effort) : null,
    max: effort === 'max',
  };
}

// The button's name for assistive technology, which begins with the words it shows.
export function buttonLabel({ model, fast, effort }) {
  return `${[model || 'Model', fast && 'Fast'].filter(Boolean).join(' ')}${effort ? `, ${effort} effort` : ''}`;
}

// The menu's items. `listed` is the CLI's models while they are known and null before, `error` says why they could not be loaded,
// and `pick(kind, value)` is what a row does. A checked row does nothing, and a model or effort the lists do not hold gets one of its own.
// A main row's id is its alias, so the row the focus is on stays under it when the CLI's list arrives.
export function modelMenu({ model, effort, fast, listed, error, pick }) {
  const row = (kind, now, [value, label], extra, name = value) => ({ id: `${kind}:${name}`, label, checked: value === now, run: value === now ? undefined : () => pick(kind, value), ...extra });
  const now = resolveModel(model, listed);
  const mains = mainModels(listed);
  const main = mains.map((m, n) => row('model', now, [m.id, m.label], n < 9 ? { key: String(n + 1), hint: String(n + 1) } : null, m.alias));

  const efforts = EFFORTS.map(entry => row('effort', effort, entry, entry[0] === 'max' ? { warn: true, tip: MAX_TIP } : null));
  if (effort && !EFFORTS.some(([id]) => id === effort)) efforts.push({ id: `effort:${effort}`, label: effort, checked: true });

  // The 1M row is the current Opus, and a list whose main models have no Opus gets none.
  const opus = mains.find(m => m.alias === 'opus');
  const long = opus && [`${opus.id}[1m]`, `${opus.label} (1M)`];
  const held = new Set([...mains.map(m => m.id), long?.[0]]);
  const more = (listed || []).filter(m => !held.has(m.id)).map(m => [m.id, m.label]);
  const models = [...(long ? [row('model', now, long, null, LONG_ALIAS[0])] : []), ...more.map(entry => row('model', now, entry))];
  if (model && !held.has(now) && !more.some(([id]) => id === now)) models.push({ id: `model:${model}`, label: modelName(model, listed), checked: true });
  if (error) models.push({ label: error, disabled: true });
  else if (!listed) models.push({ label: 'Loading models', disabled: true });

  return [
    { group: 'Model', heading: false, items: main },
    { separator: true },
    { id: 'effort', label: 'Effort', value: effort ? effortName(effort) : null, warn: effort === 'max', items: efforts },
    { separator: true },
    { id: 'more', label: 'More models', items: models },
    ...(model && takesFast(model, listed) ? [{ separator: true }, { group: 'Fast mode', items: [{ label: 'Enable fast mode', switch: !!fast, run: () => pick('fast', !fast) }] }] : []),
  ];
}
