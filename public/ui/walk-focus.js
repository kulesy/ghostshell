// After a keyboard move between sessions the prompt box takes the focus, so what the owner types lands in it. Until the owner types, clicks
// or presses another key, the list keeps its own keys, so a walk goes on from the box. See docs/adr/20261014-desktop-like-prompt-box-flow.md.
import { isWide } from './hooks.js';
import { onMac } from './shortcuts.js';

export const MODAL = '[aria-modal="true"], [data-slot$="dialog-content"], [data-mobile="true"]';

const MODIFIERS = ['Shift', 'Alt', 'Meta', 'Control'];
const WALK_KEYS = ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Home', 'End'];

// The session whose box should take the focus when it can, and whether the box holds the focus for a walk.
let wanted = null;
let walking = false;
// The box on screen and the id of its draft, and where each draft's caret was left.
let mounted = null;
const carets = new Map();

// The focus is free on the page, in the list (but not in a name box) and in a prompt box. Anything else, such as a field in the search or the
// projects sidebar, keeps it.
const free = at => !at || at === document.body || at.id === 'text' || (!!at.closest('#sections') && !at.closest('input, textarea, form'));

function take() {
  wanted = null;
  if (!matchMedia('(pointer: fine)').matches || document.querySelector(MODAL) || !free(document.activeElement)) return;
  mounted.area.focus({ preventScroll: true });
  // Below 56rem an open chat hides the list, so the plain arrows stay with the box.
  walking = isWide();
}

// Asks for the box of session `id`, now when it is on screen and else when it mounts. A newer ask replaces the last.
export function askBox(id) {
  wanted = id;
  if (mounted?.id === id) take();
}

// The box of draft `id` mounts: its caret goes back where it was left, and it takes the focus when it was asked for.
export function claimBox(id, area) {
  const kept = carets.get(id);
  if (kept) area.setSelectionRange(...kept);
  mounted = { id, area };
  if (wanted === id) take();
}

export function releaseBox(area) {
  if (mounted?.area !== area) return;
  if (area.value) carets.set(mounted.id, [area.selectionStart, area.selectionEnd, area.selectionDirection]);
  else carets.delete(mounted.id);
  mounted = null;
}

// Whether `e` is a key the list keeps while the box holds the focus for a walk. Plain Enter is one: it opens the session being walked to and never sends.
export function walkKey(e) {
  if (!walking || mounted?.area !== document.activeElement || e.isComposing || e.keyCode === 229) return false;
  // An open / menu keeps its own keys.
  if (mounted.area.getAttribute('aria-expanded') === 'true') return false;
  if (e.altKey || e.ctrlKey) return false;
  if (e.metaKey) return !e.shiftKey && onMac() && e.key?.toLowerCase() === 'a';
  if (e.shiftKey) return e.key === 'ArrowUp' || e.key === 'ArrowDown';
  return e.key === 'Enter' || WALK_KEYS.includes(e.key);
}

// Ends the walk, so the box keeps the next keys for typing.
export function endWalk() {
  walking = false;
}

// A walk key that moved nowhere, such as Down on the last row, leaves the focus in the box and the walk going.
export function stayInBox() {
  mounted.area.focus({ preventScroll: true });
  walking = true;
}

// Ends the walk on anything that is not the walk: another key, typing, a click, or the focus leaving the box. Returns the undo.
export function watchWalk() {
  const drop = () => { wanted = null; walking = false; };
  // Focus moved within the list to anything but the walked row, such as by Tab, drops the ask, so a box that mounts late cannot take it.
  const moved = e => { if (e.target.closest?.('#sections') && e.target.dataset?.id !== wanted) wanted = null; };
  const onKey = e => { if (!MODIFIERS.includes(e.key) && !walkKey(e)) endWalk(); };
  const on = [['keydown', onKey], ['input', endWalk], ['compositionstart', endWalk], ['focusout', endWalk], ['pointerdown', drop], ['focusin', moved]];
  for (const [type, fn] of on) document.addEventListener(type, fn, true);
  return () => { for (const [type, fn] of on) document.removeEventListener(type, fn, true); };
}
