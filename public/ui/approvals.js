// The cards above the prompt box: what Claude is about to do, and its multiple-choice questions.
import { choose, typeOther } from './ask-form-rules.js';
import { Choices } from './ask-form.js';
import { chromeTool, clip, pre, toolLabel, toolSource } from './format.js';
import { useStore } from './hooks.js';
import { html, useEffect, useState } from './html.js';

const CHROME_FORMS = new Map(Object.entries({
  navigate: i => ['open a page', [['URL', i.url], ['Tab', i.tabId]]],
  computer: i => [`${i.action || 'act'} on a page`, [['Action', i.action], ['Text', i.text], ['Where', (Array.isArray(i.coordinate) && i.coordinate.join(', ')) || i.ref], ['Tab', i.tabId]]],
  javascript_tool: i => ['run JavaScript in a tab', [['Script', i.text], ['Tab', i.tabId]]],
  form_input: i => ['fill in a form field', [['Field', i.ref], ['Value', i.value === undefined ? '' : String(i.value)], ['Tab', i.tabId]]],
  find: i => ['search a page', [['Looking for', i.query], ['Tab', i.tabId]]],
  file_upload: i => ['upload a file', [['Files', (i.paths || []).join('\n')], ['Field', i.ref], ['Tab', i.tabId]]],
}));

function chromeCard(tool, i) {
  const form = CHROME_FORMS.get(tool)?.(i);
  if (form) return { title: `Chrome wants to ${form[0]}`, fields: form[1] };
  return { title: `Chrome wants to use ${toolLabel(tool)}`, fields: Object.entries(i).map(([k, v]) => [k, typeof v === 'string' ? v : JSON.stringify(v)]) };
}

const capitalised = s => `${s.charAt(0).toUpperCase()}${s.slice(1)}`;

const LAYOUT_CARDS = {
  mcp__capcom__archive_session: 'Claude wants to archive another session',
  mcp__capcom__unarchive_session: 'Claude wants to unarchive a session',
  mcp__capcom__set_session_title: 'Claude wants to rename a session',
  mcp__capcom__move_session_to_group: 'Claude wants to move a session to a group',
  mcp__capcom__nest_session: 'Claude wants to nest a session under another',
  mcp__capcom__unnest_session: 'Claude wants to take a session out from under another',
  mcp__capcom__create_project: 'Claude wants to create a project',
  mcp__capcom__create_group: 'Claude wants to create a group',
  mcp__capcom__move_group_to_project: 'Claude wants to move a group to a project',
  mcp__capcom__move_project: 'Claude wants to move a project',
  mcp__capcom__move_routine_to_project: 'Claude wants to move a routine to a project',
  mcp__capcom__set_remote_control: 'Claude wants to change Remote Control',
  mcp__capcom__use_account: 'Claude wants to switch the active account',
  mcp__capcom__pin_account: 'Claude wants to change an account pin',
};

// Says exactly what is about to happen, so the answer is an informed one.
function cardParts(p, names, place) {
  const i = p.input || {};
  if (p.tool === 'Bash') return { title: 'Bash wants to run a command', fields: [['Command', i.command]] };
  if (p.tool === 'Edit') return { title: 'Edit wants to change', path: p.summary, diff: [i.old_string, i.new_string] };
  if (p.tool === 'Write') return { title: 'Write wants to create or replace', path: p.summary, fields: [['New content', clip(i.content)]] };
  if (p.tool === 'NotebookEdit') return { title: 'NotebookEdit wants to change', path: p.summary, fields: [['New source', clip(i.new_source)]] };
  if (p.tool === 'Read') return { title: 'Read wants to open', path: p.summary, fields: [] };
  if (p.tool === 'WebFetch') return { title: 'WebFetch wants to fetch a page', fields: [['URL', i.url], ['Asks', i.prompt]] };
  if (p.tool === 'WebSearch') return { title: 'WebSearch wants to search the web', fields: [['Query', i.query]] };
  if (p.tool === 'Agent' || p.tool === 'Task') return { title: 'Claude wants to start a subagent', fields: [['Task', i.description], ['Prompt', clip(i.prompt, 12)]] };
  if (p.tool === 'mcp__capcom__start_group_session') return { title: `Claude wants to start a session in this ${place}`, fields: [['Folder', i.cwd], ['Title', i.title], ['First message', clip(i.prompt, 12)]] };
  if (p.tool === 'mcp__capcom__send_session') return { title: 'Claude wants to message another session', path: p.summary, fields: [['Message', clip(i.message, 12)]] };
  if (Object.hasOwn(LAYOUT_CARDS, p.tool)) {
    const [path, ...notes] = String(p.summary ?? '').split('\n');
    return { title: LAYOUT_CARDS[p.tool], path, notes, fields: [] };
  }
  if (p.tool === 'SendMessage') return { title: 'Claude wants to message another session', fields: [['To', i.to], ['Message', clip(i.message, 12)]] };
  const chrome = chromeTool(p.tool);
  if (chrome !== null) return chromeCard(chrome, i);
  const mcp = p.tool?.match(/^mcp__(.+?)__(.+)$/);
  const fields = Object.entries(i).filter(([, v]) => v !== '' && v != null).slice(0, 8).map(([k, v]) => [k, typeof v === 'string' ? v : JSON.stringify(v, null, 2)]);
  return { title: mcp ? `${capitalised(toolSource(p.tool, names))} wants to use ${toolLabel(p.tool)}` : `${p.label} wants to run`, fields };
}

function Diff({ before, after }) {
  const lines = [];
  clip(before, 30).split('\n').forEach((l, n) => lines.push(n ? '\n' : null, html`<span class="del">- ${l}</span>`));
  lines.push('\n');
  clip(after, 30).split('\n').forEach((l, n) => lines.push(n ? '\n' : null, html`<span class="add">+ ${l}</span>`));
  return html`<pre class="diff">${lines}</pre>`;
}

// Resolves once the server has the answer; the card then waits for the event that takes it away.
// A linked computer's card can come back unanswered, and its buttons with it.
function useDecide(p, onDecide) {
  const [busy, setBusy] = useState(false);
  useEffect(() => { if (p.unreachable) setBusy(false); }, [p]);
  const locked = busy || !!p.answering;
  const decide = async (decision, answers) => {
    if (locked) return;
    setBusy(true);
    if (!(await onDecide(p.requestId, decision, answers))) setBusy(false);
  };
  // Such a card stays up while its answer travels, so its buttons refuse the press and keep the keyboard focus.
  const held = p.remote ? { 'aria-disabled': locked ? 'true' : undefined } : { disabled: locked };
  return { locked, held, decide };
}

// What stands between the owner and an answer to a linked computer's card. It stays mounted, so a screen reader hears a new line.
function FarNotes({ p }) {
  if (!p.remote) return null;
  const { computer, url } = p.remote;
  const lines = [
    p.cut && 'This is too long to show in full.',
    p.answering && `Your answer is on its way to ${computer}.`,
    p.unreachable && `GhostShell could not reach the session on ${computer}.`,
  ].filter(Boolean);
  return html`<p class="approval-far" role="status">${lines.join(' ')}${p.cut || p.unreachable ? html` <a href=${url} target="_blank" rel="noopener noreferrer">Open on claude.ai</a>` : null}</p>`;
}

// Always allow shows only where the runner says it sticks. The runner drops it for Chrome, so the page keeps no list of its own.
function ApprovalCard({ p, names, place, onDecide }) {
  const { held, decide } = useDecide(p, onDecide);
  const c = cardParts(p, names, place);
  const fields = (c.fields || []).filter(([, v]) => v !== undefined && v !== null && v !== '');
  return html`<article class="approval" data-id=${p.requestId}>
    <h3><span class="lamp" data-state="waiting" aria-hidden="true"></span>${c.title}</h3>
    ${c.path ? html`<p class="approval-path">${c.path}</p>` : null}
    ${(c.notes || []).map(note => html`<p class="approval-note">${note}</p>`)}
    ${fields.length ? html`<dl class="fields">${fields.map(([k, v]) => html`<dt>${k}</dt><dd><pre>${pre(v)}</pre></dd>`)}</dl>` : null}
    ${c.diff ? html`<${Diff} before=${c.diff[0]} after=${c.diff[1]} />` : null}
    ${p.description ? html`<p>${p.description}</p>` : null}
    <details><summary class="system-more">All input</summary><pre>${JSON.stringify(p.input ?? {}, null, 2)}</pre></details>
    <${FarNotes} p=${p} />
    <div class="approval-actions">
      ${p.cut ? null : html`<button class="btn" type="button" data-decision="allow" ...${held} onClick=${() => decide('allow')}>Allow</button>`}
      ${p.always ? html`<button class="btn" data-variant="outline" type="button" data-decision="always" ...${held} onClick=${() => decide('always')}>Always allow</button>` : null}
      <button class="btn" data-variant="outline" type="button" data-decision="deny" ...${held} onClick=${() => decide('deny')}>Deny</button>
    </div></article>`;
}

// ---- questions: Claude's multiple-choice asks, answered with buttons ----------------------------------------

function answersFor(qs, picks) {
  const answers = {};
  qs.forEach((q, qi) => {
    const labels = picks[qi].chosen.map(oi => q.options?.[oi]?.label).filter(Boolean);
    if (picks[qi].other.trim()) labels.push(picks[qi].other.trim());
    if (labels.length) answers[q.question] = labels.join(', ');
  });
  return answers;
}

function QuestionCard({ p, onDecide }) {
  const qs = p.input?.questions || [];
  const { locked, held, decide } = useDecide(p, onDecide);
  const [picks, setPicks] = useState(() => qs.map(() => ({ chosen: [], other: '' })));
  const answers = answersFor(qs, picks);
  const change = (qi, fn) => setPicks(all => all.map((pick, n) => (n === qi ? fn(pick, qs[qi]) : pick)));
  return html`<article class="approval question" data-id=${p.requestId}>
    <h3><span class="lamp" data-state="waiting" aria-hidden="true"></span>Claude is asking</h3>
    <div class="ask-body">${qs.map((q, qi) => html`<fieldset class="ask" key=${qi} data-q=${qi}>
      <legend>${q.header ? html`<span class="badge ask-head" data-variant="secondary">${q.header}</span>` : null}${q.question}${q.multiSelect ? html` <span class="quiet">(pick any)</span>` : null}</legend>
      <${Choices} q=${qi} options=${q.options || []} chosen=${picks[qi].chosen} other=${picks[qi].other} busy=${locked || !!p.cut}
        onChoose=${o => change(qi, (pick, q) => choose(pick, o, q.multiSelect))} onOther=${text => change(qi, (pick, q) => typeOther(pick, text, q.multiSelect))} />
    </fieldset>`)}</div>
    <${FarNotes} p=${p} />
    <div class="approval-actions">
      ${p.cut ? null : html`<button class="btn" type="button" data-decision="answer" ...${held} disabled=${Object.keys(answers).length !== qs.length || held.disabled} onClick=${() => decide('answer', answers)}>Send answers</button>`}
      <button class="btn" data-variant="outline" type="button" data-decision="deny" ...${held} onClick=${() => decide('deny')}>Skip</button>
    </div></article>`;
}

// Whether a card is on screen waiting for an answer, which a reload of the page would take away.
const showing = new Set();
export const approvalsOpen = () => showing.size > 0;

// `place` is what the chat's session belongs to, a group or a section, for the card that asks to start a session in it.
export function Approvals({ ctrl, place = 'group' }) {
  const pending = useStore(ctrl.store, s => s.status?.pending);
  const names = useStore(ctrl.store, s => s.session?.connectors);
  const waiting = !!pending?.length;
  useEffect(() => {
    if (!waiting) return undefined;
    const mark = {};
    showing.add(mark);
    return () => showing.delete(mark);
  }, [waiting]);
  return html`<div class="approvals" id="approvals">${(pending || []).map(p => (p.tool === 'AskUserQuestion'
    ? html`<${QuestionCard} key=${p.requestId} p=${p} onDecide=${ctrl.decide} />`
    : html`<${ApprovalCard} key=${p.requestId} p=${p} names=${names} place=${place} onDecide=${ctrl.decide} />`))}</div>`;
}
