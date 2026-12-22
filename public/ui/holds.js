// Messages from other sessions that the CLI holds for approval. One the CLI can deliver gets a card of its own with Allow and Deny, and the
// rest are grouped by sender and reason. A hold that ends without the message arriving stays until the owner dismisses it.
import { groupHolds, holdCause, holdEnd, plural } from './format.js';
import { useStore } from './hooks.js';
import { html, useLayoutEffect, useRef, useState } from './html.js';

const SHOWN = 3;

const lead = (n, from) => (n === 1 ? 'Message' : `${n} messages`) + ` from ${from || 'another session'}`;

function HeldCard({ g }) {
  const n = g.ids.length;
  return html`<article class="hold">
    <span class="lamp" data-state="waiting" aria-hidden="true"></span>
    <div>
      <h3>${lead(n, g.from)} ${n === 1 ? 'is' : 'are'} held</h3>
      <p>${holdCause(g.why)}</p>
    </div></article>`;
}

// The preview is text from another machine or session, so it goes in as text only.
function DecideCard({ hold, bypass, onDecide }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const from = hold.from || 'another session';
  const decide = async decision => {
    setBusy(true);
    setError('');
    const failed = await onDecide(hold.id, decision);
    if (failed) {
      setError(failed);
      setBusy(false);
    }
  };
  return html`<article class="hold" aria-label=${`Held message from ${from}`}>
    <span class="lamp" data-state="waiting" aria-hidden="true"></span>
    <div>
      <h3>${lead(1, hold.from)} is held</h3>
      <p>${holdCause(hold.cause)}</p>
      ${hold.preview ? html`<pre class="hold-preview" tabindex="0" aria-label=${`Message from ${from}`}>${hold.preview.text}</pre>` : html`<p>GhostShell has no preview of this message.</p>`}
      ${hold.preview?.partial ? html`<p>Part of the message is not shown.</p>` : null}
      ${bypass ? html`<p class="hold-risk">This chat is in Bypass permissions, so Claude may act on it without asking.</p>` : null}
      ${error ? html`<p class="hold-error" role="alert">${error}</p>` : null}
      <div class="approval-actions">
        <button class="btn" type="button" aria-label=${`Allow message from ${from}`} disabled=${busy} onClick=${() => decide('deliver')}>Allow</button>
        <button class="btn" data-variant="outline" type="button" aria-label=${`Deny message from ${from}`} disabled=${busy} onClick=${() => decide('drop')}>Deny</button>
      </div>
    </div></article>`;
}

function EndedCard({ g, onDismiss }) {
  const n = g.ids.length;
  return html`<article class="hold">
    <span class="lamp" aria-hidden="true"></span>
    <div>
      <h3>${lead(n, g.from)} ${n === 1 ? 'was' : 'were'} not delivered</h3>
      <p>${holdEnd(g.why)}</p>
      <button class="btn" data-variant="ghost" data-size="xs" type="button" onClick=${() => onDismiss(g.ids)}>Dismiss</button>
    </div></article>`;
}

const More = ({ n, what }) => (n ? html`<p class="quiet hold-more">${plural(n, what)}</p>` : null);

export function Holds({ ctrl }) {
  const holds = useStore(ctrl.store, s => s.status?.holds);
  const endedHolds = useStore(ctrl.store, s => s.holdsEnded);
  const bypass = useStore(ctrl.store, s => s.status?.mode === 'bypassPermissions');
  const answerable = (holds || []).filter(h => h.holdId && h.canDeliver);
  const asked = answerable.slice(-SHOWN);
  const held = groupHolds((holds || []).filter(h => !answerable.includes(h)), h => h.cause, SHOWN);
  const ended = groupHolds(endedHolds, d => d.outcome, SHOWN);
  // The box is capped in height, so the newest card is at its foot and would be cut off on a phone.
  const box = useRef(null);
  useLayoutEffect(() => { box.current.scrollTop = box.current.scrollHeight; }, [holds, endedHolds]);
  return html`<div class="holds" role="status" ref=${box}>
    <${More} n=${held.hidden + answerable.length - asked.length} what="earlier held message" />
    ${held.groups.map(g => html`<${HeldCard} key=${g.key} g=${g} />`)}
    ${held.groups.length ? html`<p class="quiet hold-more">Claude has seen none of it. GhostShell cannot approve these, as the CLI offers no way to.</p>` : null}
    ${asked.map(h => html`<${DecideCard} key=${h.id} hold=${h} bypass=${bypass} onDecide=${ctrl.decideHold} />`)}
    <${More} n=${ended.hidden} what="earlier undelivered message" />
    ${ended.groups.map(g => html`<${EndedCard} key=${g.key} g=${g} onDismiss=${ctrl.dismissHold} />`)}
  </div>`;
}
