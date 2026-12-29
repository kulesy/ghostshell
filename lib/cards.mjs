// The permission cards of sessions on a linked computer: taken from a mailbox, drawn like a chat's and answered back to the session.
// See docs/adr/20261229-cards-from-a-linked-computer.md.
import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { toolSummary } from './transcripts.mjs';

const MESSAGE = /ghostshell-(ask|done) ([A-Za-z0-9+/=]+)/g;
const CODE = /^[0-9a-f]{32}$/;
const MAX_ASK = 1_000_000;
const MAX_TOOL = 200;
const MAX_CWD = 1000;
const MAX_PER_ROW = 20;
const MAX_RESOLVED = 1000;
const ASKS = ['AskUserQuestion', 'ExitPlanMode'];

const isObject = v => !!v && typeof v === 'object' && !Array.isArray(v);
const sessionOf = url => url.slice(url.lastIndexOf('/') + 1);
// The page draws a question card from these fields, so a question without them is not one.
const questions = input => Array.isArray(input.questions) && input.questions.every(q => isObject(q) && typeof q.question === 'string'
  && (q.options === undefined || (Array.isArray(q.options) && q.options.every(isObject))));

// `rowOf` finds a remote row, `since` says when an account's mailbox connected (0 while it is not), `send` reaches a session on claude.ai
// and `emit` tells a row's open pages. A card's `code` is what lets an answer through, so it never leaves this file except to the computer.
export function makeCards({ stateDir, rowOf, since, send, emit, doneMs, staleMs, dropMs, log = console.error }) {
  const file = path.join(stateDir, 'remote-cards.json');
  const cards = new Map();
  const resolved = new Set();
  const booted = Date.now();

  try {
    const kept = JSON.parse(fs.readFileSync(file, 'utf8'));
    for (const c of kept.cards) if (CODE.test(c?.code) && typeof c.row === 'string' && typeof c.tool === 'string' && isObject(c.input)) cards.set(c.code, c);
    for (const code of kept.resolved) resolved.add(code);
  } catch (e) {
    if (e.code !== 'ENOENT') log(`remote-cards.json cannot be read: ${e.name}`);
  }

  function save() {
    try {
      const temp = `${file}.${process.pid}.tmp`;
      const kept = [...cards.values()].map(({ answering, attempt, timer, ...card }) => card);
      fs.writeFileSync(temp, `${JSON.stringify({ cards: kept, resolved: [...resolved] })}\n`, { mode: 0o600 });
      fs.renameSync(temp, file);
    } catch (e) {
      log(`remote-cards.json cannot be written: ${e.code ?? e.name}`);
    }
  }

  const ofRow = id => [...cards.values()].filter(c => c.row === id);

  // A card out of reach is still shown, but it cannot be answered here, so it does not make its row wait on the owner.
  const stateOf = id => (ofRow(id).some(c => !c.unreachable) ? 'waiting' : 'idle');
  // Every change to a row's cards goes through here, so its pages hear each time the row starts or stops waiting.
  function change(id, work) {
    const was = stateOf(id);
    work();
    const now = stateOf(id);
    if (now !== was) emit(id, 'state', { state: now });
  }

  // The same shape a chat's pending entry has, with no Always allow.
  function entry(c) {
    const { url, computer } = rowOf(c.row) ?? {};
    return { requestId: c.requestId, tool: c.tool, label: c.tool, input: c.input, summary: c.summary, description: c.description,
      suggestions: [], always: false, at: c.at, cwd: c.cwd, ...(url && { remote: { url, computer } }),
      ...(c.cut && { cut: true }), ...(c.answering && { answering: true }), ...(c.unreachable && { unreachable: true }) };
  }

  // A page puts a repeat of a requestId in place of the card it has.
  const show = c => emit(c.row, 'approval', entry(c));

  function remove(c, decision) {
    clearTimeout(c.timer);
    change(c.row, () => {
      cards.delete(c.code);
      resolved.add(c.code);
      if (resolved.size > MAX_RESOLVED) resolved.delete(resolved.values().next().value);
      save();
      emit(c.row, 'approval-resolved', { requestId: c.requestId, decision });
    });
  }

  function failed(c) {
    clearTimeout(c.timer);
    change(c.row, () => {
      c.answering = false;
      c.unreachable = true;
      save();
      show(c);
    });
  }

  function ask(row, { code, tool, input, cut, cwd }) {
    const have = cards.get(code);
    if (have) {
      // The computer repeats an open card, which is how it is known to be still there.
      if (have.row !== row.id) return;
      have.heard = Date.now();
      if (have.unreachable && !have.answering) {
        change(row.id, () => {
          have.unreachable = false;
          save();
          show(have);
        });
      }
      return;
    }
    if (resolved.has(code) || typeof tool !== 'string' || !tool || tool.length > MAX_TOOL || !isObject(input)) return;
    if (tool === 'AskUserQuestion' && !questions(input)) return;
    if (ofRow(row.id).length >= MAX_PER_ROW) return;
    const where = typeof cwd === 'string' ? cwd.slice(0, MAX_CWD) : '';
    let summary = '';
    try { summary = String(toolSummary(tool, input, where)); } catch { /* an input of a shape the summary does not expect */ }
    const card = { code, row: row.id, requestId: randomUUID(), tool, input, summary, cwd: where,
      description: typeof input.description === 'string' ? input.description : '', cut: !!cut, at: Date.now(), heard: Date.now() };
    change(row.id, () => {
      cards.set(code, card);
      save();
    });
    show(card);
  }

  function tick() {
    const now = Date.now();
    for (const c of [...cards.values()]) {
      if (now - c.at > dropMs) {
        remove(c, 'cancelled');
        continue;
      }
      // Silence counts from when the mailbox connected, or from this start while it is down, so a restart marks no card at once.
      const from = since(rowOf(c.row)?.account) || booted;
      if (!c.unreachable && !c.answering && now - Math.max(c.heard, from) > staleMs) failed(c);
    }
  }
  setInterval(tick, Math.min(Math.ceil(staleMs / 4), Math.ceil(dropMs / 4), 30_000)).unref();

  return {
    // A prompt the mailbox of `account` blocked. Any session on that account can write one, so nothing in it is trusted.
    receive(account, prompt) {
      for (const [, kind, encoded] of prompt.matchAll(MESSAGE)) {
        if (encoded.length > Math.ceil(MAX_ASK / 3) * 4) continue;
        const bytes = Buffer.from(encoded, 'base64');
        if (bytes.length > MAX_ASK) continue;
        let body;
        try { body = JSON.parse(bytes.toString('utf8')); } catch { continue; }
        if (!isObject(body) || typeof body.code !== 'string' || !CODE.test(body.code) || typeof body.session !== 'string') continue;
        const row = rowOf(body.session);
        if (!row?.account || row.account !== account) continue;
        if (kind === 'ask') ask(row, body);
        else {
          const card = cards.get(body.code);
          if (card?.row === row.id) remove(card, ['allow', 'deny'].includes(body.behavior) ? body.behavior : 'cancelled');
        }
      }
    },

    pending: id => ofRow(id).map(entry),
    state: stateOf,

    // Sends the owner's answer and marks the card until the computer says it acted. Answers { status, error }.
    answer(row, requestId, decision, answers) {
      const card = ofRow(row.id).find(c => c.requestId === requestId);
      if (!card) return { status: 410, error: 'That prompt is gone. It was already answered, or its session moved on.' };
      if (decision === 'always') return { status: 400, error: 'Always allow is not offered for a session on another computer.' };
      if (!['allow', 'deny', 'answer'].includes(decision) || (decision === 'answer' && !ASKS.includes(card.tool))) return { status: 400, error: 'That is no answer to this card.' };
      if (card.cut && decision !== 'deny') return { status: 409, error: `This card was cut, so GhostShell has not shown all of it. Allow it on claude.ai: ${row.url}` };
      if (card.answering) return { status: 409, error: 'Your answer is still on its way.' };
      const deny = card.tool === 'AskUserQuestion' ? 'The user skipped these questions in GhostShell.' : 'The user denied this from GhostShell.';
      const body = { code: card.code, behavior: decision === 'deny' ? 'deny' : 'allow', ...(decision === 'deny' && { message: deny }), ...(decision === 'answer' && { answers }) };
      const attempt = (card.attempt ?? 0) + 1;
      // A send that fails late never undoes a newer one, or a card that is gone.
      const lost = () => { if (cards.get(card.code) === card && card.attempt === attempt && card.answering) failed(card); };
      card.timer = setTimeout(lost, doneMs);
      card.timer.unref();
      change(row.id, () => {
        Object.assign(card, { attempt, answering: true, unreachable: false });
        show(card);
      });
      send(row.account, sessionOf(row.url), `ghostshell-answer ${Buffer.from(JSON.stringify(body)).toString('base64')}`)
        .then(sent => { if (!sent) lost(); }, lost);
      return { status: 200 };
    },
  };
}
