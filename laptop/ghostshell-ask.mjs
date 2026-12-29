// Runs on a linked computer as a Claude Code hook. It sends each permission card of a session GhostShell started there to GhostShell, and answers with what
// the owner pressed. claude.ai shows the same card all along, so if this fails or finds nothing to do, the session waits there as it does without it.
// See docs/adr/20261229-cards-from-a-linked-computer.md.
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

// The longest text one field of a card carries. The page shows less, and says when there is more.
const FIELD = 100_000;
const ANSWER = /ghostshell-answer ([A-Za-z0-9+/=]+)/g;
const POLL_MS = Number(process.env.GHOSTSHELL_POLL_MS) || 500;
const RETRY_MS = Number(process.env.GHOSTSHELL_RETRY_MS) || 10_000;
const BEAT_MS = Number(process.env.GHOSTSHELL_BEAT_MS) || 180_000;
const SEND_MS = 60_000;
// The tool call waits for this script to exit, so the report that a card is over is tried only this often.
const DONE_TRIES = 3;
// The tools whose answer the owner gives as part of the call's own input.
const QUESTIONS = ['AskUserQuestion', 'ExitPlanMode'];

const hook = JSON.parse(fs.readFileSync(0, 'utf8'));
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

const rowsOf = file => {
  let text = '';
  try { text = fs.readFileSync(file, 'utf8'); } catch { /* not written yet */ }
  return text.split('\n').flatMap(line => {
    try { return [JSON.parse(line)]; } catch { return []; }
  });
};
const partsOf = row => (Array.isArray(row.message?.content) ? row.message.content : []);

// GhostShell ends the first message of a session it starts with this line. Only that message counts, so no file or web page can name another mailbox.
// The last such line is GhostShell's own, and it says `none` when the cards stay on claude.ai.
function tag() {
  const content = rowsOf(hook.transcript_path).find(row => row.type === 'user')?.message.content ?? '';
  const text = typeof content === 'string' ? content : content.map(part => part.text ?? '').join('\n');
  const [, session, mailbox] = [...text.matchAll(/^\[ghostshell ([\w-]+) (session_\w+|none)\]$/gm)].at(-1) ?? [];
  return session && mailbox !== 'none' ? { session, mailbox } : null;
}

// Windows starts an .exe directly but a .cmd, which npm installs, only through a shell. Every argument is fixed or checked, and the message goes in on stdin.
function claude(args) {
  const windows = process.platform === 'win32';
  const dirs = (process.env.PATH ?? '').split(path.delimiter);
  const exe = !windows || dirs.some(dir => dir && fs.existsSync(path.join(dir, 'claude.exe')));
  // Windows' shell looks in the current folder first, so this runs beside the hook and never finds a claude.cmd in the project.
  const cwd = path.dirname(fileURLToPath(import.meta.url));
  return spawn(exe ? 'claude' : 'claude.cmd', args, { cwd, shell: !exe, stdio: ['pipe', 'ignore', 'ignore'], windowsHide: true, timeout: SEND_MS });
}

function send(mailbox, kind, body) {
  return new Promise(resolve => {
    const child = claude(['-p', '--cloud', mailbox]);
    child.on('error', () => resolve(false));
    child.on('close', code => resolve(code === 0));
    child.stdin.on('error', () => {});
    child.stdin.end(`ghostshell-${kind} ${Buffer.from(JSON.stringify(body)).toString('base64')}`);
  });
}

function cardOf({ session }, code) {
  let cut = false;
  const input = JSON.parse(JSON.stringify(hook.tool_input ?? {}, (_, value) => {
    if (typeof value !== 'string' || value.length <= FIELD) return value;
    cut = true;
    return value.slice(0, FIELD);
  }));
  return { code, session, tool: hook.tool_name, input, cut, cwd: hook.cwd };
}

// A subagent's tool calls are in a file of their own, while messages always reach the session's.
const calls = hook.agent_id ? path.join(hook.transcript_path.replace(/\.jsonl$/, ''), 'subagents', `agent-${hook.agent_id}.jsonl`) : hook.transcript_path;

// The calls a row says are past asking. One allowed on claude.ai is logged as started long before a slow command has its result, but a subagent's is not.
const pastAsking = row => [...(row.type === 'call-started' ? [row.toolUseId] : []), ...partsOf(row).filter(part => part.type === 'tool_result').map(part => part.tool_use_id)];
// An identical call that had already started or finished is never the one asked about, and this hook's own is not in the transcript yet when it starts.
const finished = new Set(rowsOf(calls).flatMap(pastAsking));
// The transcript can lack a default the hook is given, so every key it has must match. An empty copy of a row matches only an empty input.
function sameInput(logged = {}, asked = {}) {
  const keys = Object.keys(logged);
  return keys.length ? keys.every(key => isDeepStrictEqual(logged[key], asked[key])) : !Object.keys(asked).length;
}

// The hook is told no id for the call it asks about, so it is the last unfinished call with the same tool and input.
function callId() {
  return rowsOf(calls).flatMap(partsOf)
    .findLast(part => part.type === 'tool_use' && part.name === hook.tool_name && !finished.has(part.id) && sameInput(part.input, hook.tool_input))?.id;
}
const settled = id => !!id && rowsOf(calls).some(row => pastAsking(row).includes(id));

// The answer is matched by this card's own code, which only GhostShell has been sent.
function answerIn(code) {
  let text = '';
  try { text = fs.readFileSync(hook.transcript_path, 'utf8'); } catch { return null; }
  for (const [, body] of text.matchAll(ANSWER)) {
    try {
      const answer = JSON.parse(Buffer.from(body, 'base64').toString('utf8'));
      if (answer.code === code && ['allow', 'deny'].includes(answer.behavior)) return answer;
    } catch { /* not one of ours */ }
  }
  return null;
}

async function ask() {
  const to = tag();
  if (!to) return;
  const code = randomBytes(16).toString('hex');
  const card = cardOf(to, code);
  // A send can be lost, and GhostShell marks a card it stops hearing from as out of reach, so the same ask repeats while the card is open.
  let open = true;
  let accepted = false;
  let sending;
  let next;
  const beat = () => {
    sending = send(to.mailbox, 'ask', card).then(ok => {
      accepted ||= ok;
      if (open) next = setTimeout(beat, ok ? BEAT_MS : RETRY_MS);
    });
  };
  beat();
  let answer = null;
  let id;
  // Claude Code leaves this running when the card is answered on claude.ai, so the call starting or finishing ends the wait too.
  while (!(answer = answerIn(code)) && !settled(id ??= callId())) await sleep(POLL_MS);
  open = false;
  clearTimeout(next);
  if (answer) {
    const { behavior, message, answers } = answer;
    // GhostShell never says what a tool runs: a question's answers join this call's own input, which also leaves a cut card whole.
    const decision = behavior === 'deny' ? { behavior, message: message || 'Denied in GhostShell.' }
      : { behavior, ...(QUESTIONS.includes(hook.tool_name) && { updatedInput: { ...hook.tool_input, ...(answers && { answers }) } }) };
    process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: 'PermissionRequest', decision } }));
  }
  await sending;
  // GhostShell drops a card it stops hearing from, so a report that never gets through still clears in the end.
  const done = { session: to.session, code, behavior: answer?.behavior ?? null };
  for (let tries = 1; accepted && !(await send(to.mailbox, 'done', done)) && tries < DONE_TRIES; tries++) await sleep(Math.min(RETRY_MS, 2000));
}

// An answer is for this script, so Claude never reads it as a message from someone else.
function drop() {
  if (tag() && /ghostshell-answer [A-Za-z0-9+\/=]{40,}/.test(hook.prompt)) process.stdout.write(JSON.stringify({ decision: 'block', reason: 'Answered in GhostShell.' }));
}

await (hook.hook_event_name === 'PermissionRequest' ? ask() : drop());
