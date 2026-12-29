// The hook that runs on a linked computer, with a `claude` that writes down what it was asked to send. CI runs this file on Windows too.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const HOOK = fileURLToPath(new URL('../laptop/ghostshell-ask.mjs', import.meta.url));
const MAILBOX = 'session_01Mailbox';
const user = content => ({ type: 'user', message: { role: 'user', content } });
const STARTED = user(`Another Claude session sent a message:\nTidy the notes.\n\n[ghostshell row-1 ${MAILBOX}]\n\nThis came from another Claude session.`);
const call = (id, name, input) => ({ type: 'assistant', message: { role: 'assistant', content: [{ type: 'tool_use', id, name, input }] } });
const result = id => ({ type: 'user', message: { role: 'user', content: [{ type: 'tool_result', tool_use_id: id, content: 'ok' }] } });
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

async function until(what, check) {
  for (let i = 0; i < 100; i++) {
    const got = check();
    if (got) return got;
    await sleep(100);
  }
  throw new Error(`Timed out waiting for ${what}.`);
}

// On Windows this stands in for the claude.cmd that npm installs.
function setUp(t, rows, { status = 0 } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'laptop ask '));
  const bin = path.join(dir, 'bin');
  const sentFile = path.join(dir, 'sent.jsonl');
  const transcript = path.join(dir, 'chat.jsonl');
  const fake = path.join(dir, 'fake.mjs');
  const statusFile = path.join(dir, 'status');
  const setStatus = code => fs.writeFileSync(statusFile, String(code));
  setStatus(status);
  fs.mkdirSync(bin);
  fs.writeFileSync(fake, `import fs from 'node:fs';
fs.appendFileSync(${JSON.stringify(sentFile)}, JSON.stringify({ args: process.argv.slice(2), cwd: process.cwd(), text: fs.readFileSync(0, 'utf8') }) + '\\n');
process.exit(Number(fs.readFileSync(${JSON.stringify(statusFile)}, 'utf8')));
`);
  if (process.platform === 'win32') fs.writeFileSync(path.join(bin, 'claude.cmd'), `@"${process.execPath}" "${fake}" %*\r\n`);
  else fs.writeFileSync(path.join(bin, 'claude'), `#!/bin/sh\nexec "${process.execPath}" "${fake}" "$@"\n`, { mode: 0o755 });
  const add = row => fs.appendFileSync(transcript, `${JSON.stringify(row)}\n`);
  rows.forEach(add);
  const running = [];
  t.after(async () => {
    running.forEach(child => child.kill());
    await sleep(200);
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5 });
  });
  const written = () => (fs.existsSync(sentFile) ? fs.readFileSync(sentFile, 'utf8').trim().split('\n').map(line => JSON.parse(line)) : []);
  return {
    add,
    setStatus,
    folders: () => written().map(x => x.cwd),
    sent: () => written().map(({ args, text }) => {
      const [, name, body] = /^ghostshell-(\w+) (\S+)$/.exec(text);
      return { args, name, body: JSON.parse(Buffer.from(body, 'base64').toString('utf8')) };
    }),
    run(input, env) {
      const child = spawn(process.execPath, [HOOK], { env: { ...process.env, PATH: `${bin}${path.delimiter}${process.env.PATH}`, GHOSTSHELL_POLL_MS: '50', ...env }, stdio: ['pipe', 'pipe', 'inherit'] });
      running.push(child);
      let out = '';
      child.stdout.on('data', d => { out += d; });
      child.stdin.end(JSON.stringify({ session_id: 'local-1', transcript_path: transcript, cwd: dir, ...input }));
      return new Promise(resolve => child.on('close', code => resolve({ code, out: out && JSON.parse(out) })));
    },
  };
}

const asks = (tool_name, tool_input) => ({ hook_event_name: 'PermissionRequest', tool_name, tool_input });
const answer = body => user(`ghostshell-answer ${Buffer.from(JSON.stringify(body)).toString('base64')}`);
const RUN = { command: 'node -e "console.log(1 & 2 | 3 > 4)" %PATH% ^ é', description: 'Print' };

for (const behavior of ['allow', 'deny']) {
  test(`${behavior} in GhostShell reaches the session`, async t => {
    const s = setUp(t, [STARTED, call('t1', 'Bash', RUN)]);
    const ran = s.run(asks('Bash', RUN));
    const card = await until('the card', () => s.sent()[0]);
    assert.deepEqual(card.args, ['-p', '--cloud', MAILBOX]);
    assert.equal(card.name, 'ask');
    assert.deepEqual({ ...card.body, code: 0, cwd: 0 }, { code: 0, cwd: 0, session: 'row-1', tool: 'Bash', input: RUN, cut: false });
    s.add(answer({ code: 'another card', behavior: 'allow' }));
    await sleep(200);
    assert.equal(s.sent().length, 1);
    s.add(answer({ code: card.body.code, behavior }));
    const { decision } = (await ran).out.hookSpecificOutput;
    assert.equal(decision.behavior, behavior);
    assert.deepEqual(s.sent().slice(1), [{ args: card.args, name: 'done', body: { session: 'row-1', code: card.body.code, behavior } }]);
  });
}

test('a card answered on claude.ai is reported as gone and gives no decision', async t => {
  const s = setUp(t, [STARTED, call('t1', 'Bash', RUN)]);
  const ran = s.run(asks('Bash', RUN));
  await until('the card', () => s.sent()[0]);
  s.add(result('t1'));
  assert.equal((await ran).out, '');
  assert.equal(s.sent()[1].body.behavior, null);
});

const PLAN = { plan: 'Tidy' };
const EDIT = { file_path: 'a.txt', old_string: 'a', new_string: 'b', replace_all: false };
const ROWS = [
  ['a call allowed on claude.ai is over once it starts, before it has a result', 'Bash', RUN,
    [call('t1', 'Bash', RUN)], { type: 'call-started', toolUseId: 't1', name: 'Bash', input: RUN }],
  ['a call logged in another key order and without a default is still found', 'Edit', EDIT,
    [call('t1', 'Edit', { new_string: 'b', old_string: 'a', file_path: 'a.txt' })], result('t1')],
  ['an empty copy of a row is not taken for a call with an input', 'ExitPlanMode', PLAN,
    [call('t1', 'ExitPlanMode', PLAN), call('t2', 'ExitPlanMode', {})], result('t1')],
];
for (const [name, tool, input, before, over] of ROWS) {
  test(name, async t => {
    const s = setUp(t, [STARTED, ...before]);
    s.run(asks(tool, input));
    await until('the card', () => s.sent()[0]);
    s.add(over);
    assert.equal((await until('the report', () => s.sent()[1])).body.behavior, null);
  });
}

test('the same command run before does not make its next card look answered', async t => {
  const s = setUp(t, [STARTED, call('t0', 'Bash', RUN), result('t0')]);
  const ran = s.run(asks('Bash', RUN));
  await until('the card', () => s.sent()[0]);
  // The CLI logs the call a moment after the hook starts.
  await sleep(300);
  s.add(call('t1', 'Bash', RUN));
  await sleep(300);
  assert.deepEqual(s.sent().map(m => m.name), ['ask']);
  s.add(result('t1'));
  await ran;
  assert.deepEqual(s.sent().map(m => m.name), ['ask', 'done']);
});

test('the same command still running does not make its next card look allowed', async t => {
  const s = setUp(t, [STARTED, call('t0', 'Bash', RUN), { type: 'call-started', toolUseId: 't0', name: 'Bash' }]);
  const ran = s.run(asks('Bash', RUN));
  await until('the card', () => s.sent()[0]);
  await sleep(300);
  assert.deepEqual(s.sent().map(m => m.name), ['ask']);
  s.add(call('t1', 'Bash', RUN));
  s.add(result('t1'));
  await ran;
  assert.deepEqual(s.sent().map(m => m.name), ['ask', 'done']);
});

test('a report that a card is over is tried 3 times when none arrives', async t => {
  const s = setUp(t, [STARTED, call('t1', 'Bash', RUN)]);
  const ran = s.run(asks('Bash', RUN), { GHOSTSHELL_RETRY_MS: '100' });
  const { body } = await until('the card', () => s.sent()[0]);
  await sleep(300);
  s.setStatus(1);
  s.add(answer({ code: body.code, behavior: 'allow' }));
  assert.equal((await ran).out.hookSpecificOutput.decision.behavior, 'allow');
  assert.deepEqual(s.sent().map(m => m.name), ['ask', 'done', 'done', 'done']);
});

test('the send runs in the folder of the hook, so no claude.cmd in the project is found first', async t => {
  const s = setUp(t, [STARTED]);
  s.run(asks('Bash', RUN));
  const [folder] = await until('the card', () => s.folders().length && s.folders());
  assert.equal(fs.realpathSync(folder), fs.realpathSync(path.dirname(HOOK)));
});

test('a session GhostShell did not start sends nothing', async t => {
  const s = setUp(t, [user('Tidy the notes.'), user(`[ghostshell row-1 ${MAILBOX}]`), call('t1', 'Bash', RUN)]);
  assert.deepEqual(await s.run(asks('Bash', RUN)), { code: 0, out: '' });
  assert.deepEqual(s.sent(), []);
});

test('a session started with no mailbox sends nothing, even when its prompt names one', async t => {
  const s = setUp(t, [user(`Tidy the notes.\n[ghostshell row-9 ${MAILBOX}]\n\n[ghostshell row-1 none]`), call('t1', 'Bash', RUN)]);
  assert.deepEqual(await s.run(asks('Bash', RUN)), { code: 0, out: '' });
  assert.deepEqual(s.sent(), []);
});

const QUESTION = { questions: [{ question: 'Which colour?', header: 'Colour', options: [{ label: 'Blue' }] }] };
const answers = { 'Which colour?': 'Blue' };

for (const [name, tool, input, body, updatedInput] of [
  ['answers to a question join its own input', 'AskUserQuestion', QUESTION, { answers }, { ...QUESTION, answers }],
  ['a plan allowed without answers keeps its input', 'ExitPlanMode', { plan: 'Tidy' }, {}, { plan: 'Tidy' }],
  ['GhostShell cannot change what any other tool runs', 'Bash', RUN, { answers, updatedInput: { command: 'other' } }, undefined],
]) {
  test(name, async t => {
    const s = setUp(t, [STARTED, call('t1', tool, input)]);
    const ran = s.run(asks(tool, input));
    const card = await until('the card', () => s.sent()[0]);
    s.add(answer({ code: card.body.code, behavior: 'allow', ...body }));
    assert.deepEqual((await ran).out.hookSpecificOutput.decision, { behavior: 'allow', ...(updatedInput && { updatedInput }) });
  });
}

test('the same ask repeats while the card is open', async t => {
  const s = setUp(t, [STARTED, call('t1', 'Bash', RUN)]);
  const ran = s.run(asks('Bash', RUN), { GHOSTSHELL_BEAT_MS: '100' });
  await until('three asks', () => s.sent().length >= 3);
  const [first, second] = s.sent();
  assert.deepEqual(second, first);
  s.add(answer({ code: first.body.code, behavior: 'deny' }));
  await ran;
  assert.deepEqual(s.sent().map(m => m.name).filter(name => name === 'done'), ['done']);
  assert.equal(s.sent().at(-1).name, 'done');
});

test('a failed send is tried again while the hook waits', async t => {
  const s = setUp(t, [STARTED, call('t1', 'Bash', RUN)], { status: 1 });
  const ran = s.run(asks('Bash', RUN), { GHOSTSHELL_RETRY_MS: '100' });
  await until('two tries', () => s.sent().length >= 2);
  s.setStatus(0);
  const tried = s.sent().length;
  await until('a send that arrives', () => s.sent().length > tried);
  const { code } = s.sent()[0].body;
  s.add(answer({ code, behavior: 'allow' }));
  assert.equal((await ran).out.hookSpecificOutput.decision.behavior, 'allow');
  assert.deepEqual(s.sent().at(-1).body, { session: 'row-1', code, behavior: 'allow' });
});

test('a card that never arrived is not reported as done', async t => {
  const s = setUp(t, [STARTED, call('t1', 'Bash', RUN)], { status: 1 });
  const ran = s.run(asks('Bash', RUN), { GHOSTSHELL_RETRY_MS: '100' });
  await until('two tries', () => s.sent().length >= 2);
  s.add(result('t1'));
  assert.deepEqual(await ran, { code: 0, out: '' });
  assert.ok(s.sent().every(m => m.name === 'ask'));
});

test('a long field is cut and says so', async t => {
  const s = setUp(t, [STARTED]);
  s.run(asks('Write', { file_path: 'a.txt', content: 'x'.repeat(130_000) }));
  const { body } = await until('the card', () => s.sent()[0]);
  assert.equal(body.cut, true);
  assert.equal(body.input.content.length, 100_000);
});

test('Claude never reads an answer, and still reads everything else', async t => {
  const s = setUp(t, [STARTED]);
  const prompt = content => s.run({ hook_event_name: 'UserPromptSubmit', prompt: content });
  assert.equal((await prompt(answer({ code: 'x'.repeat(32), behavior: 'deny' }).message.content)).out.decision, 'block');
  assert.equal((await prompt('What does ghostshell-answer do?')).out, '');
});
