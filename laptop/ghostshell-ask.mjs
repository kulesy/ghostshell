// Runs on a linked computer as a Claude Code hook. It sends each permission card of a session GhostShell started there to GhostShell, and answers with what
// the owner pressed. claude.ai shows the same card all along, so if this fails or finds nothing to do, the session waits there as it does without it.
// See docs/adr/20261229-cards-from-a-linked-computer.md.
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

// The longest text one field of a card carries. The page shows less, and says when there is more.
const FIELD = 100_000;
const ANSWER = /ghostshell-answer ([A-Za-z0-9+/=]+)/g;
const POLL_MS = Number(process.env.GHOSTSHELL_POLL_MS) || 500;
const RETRY_MS = Number(process.env.GHOSTSHELL_RETRY_MS) || 10_000;
const BEAT_MS = Number(process.env.GHOSTSHELL_BEAT_MS) || 180_000;
const SEND_MS = 60_000;
// The tools whose answer the owner gives as part of the call's own input.
const QUESTIONS = ['AskUserQuestion', 'ExitPlanMode'];

const hook = JSON.parse(fs.readFileSync(0, 'utf8'));

const rowsOf = file => {
  let text = '';
  try { text = fs.readFileSync(file, 'utf8'); } catch { /* not written yet */ }
  return text.split('\n').flatMap(line => {
    try { return [JSON.parse(line)]; } catch { return []; }
  });
};
const partsOf = row => (Array.isArray(row.message?.content) ? row.message.content : []);

// GhostShell ends the first message of a session it starts with this line. Only that message counts, so no file or web page can name another mailbox.
function tag() {
  const content = rowsOf(hook.transcript_path).find(row => row.type === 'user')?.message.content ?? '';
  const text = typeof content === 'string' ? content : content.map(part => part.text ?? '').join('\n');
  const [, session, mailbox] = [...text.matchAll(/^\[ghostshell ([\w-]+) (session_\w+)\]$/gm)].at(-1) ?? [];
  return session ? { session, mailbox } : null;
}

// Windows starts an .exe directly but a .cmd, which npm installs, only through a shell. Every argument is fixed or checked, and the message goes in on stdin.
function claude(args) {
  const windows = process.platform === 'win32';
  const dirs = (process.env.PATH ?? '').split(path.delimiter);
  const exe = !windows || dirs.some(dir => dir && fs.existsSync(path.join(dir, 'claude.exe')));
  return spawn(exe ? 'claude' : 'claude.cmd', args, { shell: !exe, stdio: ['pipe', 'ignore', 'ignore'], windowsHide: true, timeout: SEND_MS });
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

// The hook is told no id for the call it asks about, so it is the last call with the same tool and input.
function callId() {
  const input = JSON.stringify(hook.tool_input);
  return rowsOf(calls).flatMap(partsOf).findLast(part => part.type === 'tool_use' && part.name === hook.tool_name && JSON.stringify(part.input) === input)?.id;
}
const settled = id => !!id && rowsOf(calls).flatMap(partsOf).some(part => part.type === 'tool_result' && part.tool_use_id === id);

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
  // Claude Code leaves this running when the card is answered on claude.ai, so the call's own result ends the wait too.
  while (!(answer = answerIn(code)) && !settled(id ??= callId())) await new Promise(resolve => setTimeout(resolve, POLL_MS));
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
  // Sent once: the tool call waits for this script to exit, and GhostShell drops a card it stops hearing from.
  if (accepted) await send(to.mailbox, 'done', { session: to.session, code, behavior: answer?.behavior ?? null });
}

// An answer is for this script, so Claude never reads it as a message from someone else.
function drop() {
  if (tag() && /ghostshell-answer [A-Za-z0-9+\/=]{40,}/.test(hook.prompt)) process.stdout.write(JSON.stringify({ decision: 'block', reason: 'Answered in GhostShell.' }));
}

await (hook.hook_event_name === 'PermissionRequest' ? ask() : drop());
