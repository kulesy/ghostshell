// A stub server for the suggested-task cards. Four chats each hold one: a card naming an account, a model and an effort, a card naming a signed out
// account and a model, a card naming nothing, and a card Claude Desktop made, in a long folder. It serves the account list, the home folder,
// the chips and the Start and Dismiss routes, and records every POST.
// With `list`, it also serves what the Chips page reads: GET /api/chips, the chip count and the `chips` feature. Its chips come from four makers' chats,
// one of them gone with two chips, and `mode` says whether the page finds them ('list'), none ('empty') or a failure ('error'). `setMode` changes it while the app runs,
// and so does GET /__mode?to=<mode>, for a UI test.
import http from 'node:http';

const MAIN = { id: 'main', name: 'Main' };
const SECOND = { id: 'second', name: 'Second' };
const THIRD = { id: 'third', name: 'Third' };
const choices = Object.fromEntries([MAIN, SECOND, THIRD].map(a => [a.id, { account: a.id }]));

export async function startChipStub({ list = false, mode: firstMode = 'list' } = {}) {
  let mode = firstMode;
  const now = Date.now();
  const chatIds = ['chip-named', 'chip-out', 'chip-pins', 'chip-desktop'];
  const rows = [
    { id: 'chip-named', title: 'Suggest a task on a named account', state: 'idle', dot: null, sortAt: now - 60_000 },
    { id: 'chip-out', title: 'Suggest a task on a signed out account', state: 'idle', dot: null, sortAt: now - 120_000 },
    { id: 'chip-pins', title: 'Suggest a task with no account', state: 'idle', dot: null, sortAt: now - 180_000 },
    { id: 'chip-desktop', title: 'Suggest a task from Desktop', state: 'idle', dot: null, sortAt: now - 240_000 },
  ];
  const accounts = [
    { id: 'main', name: 'Main', stage: 'idle', signedOut: false, active: true, pinned: {}, chats: [] },
    { id: 'second', name: 'Second', stage: 'idle', signedOut: false, active: false, pinned: {}, chats: [] },
    { id: 'third', name: 'Third', stage: 'idle', signedOut: true, active: false, pinned: {}, chats: [] },
  ];
  const input = { title: 'Add a retry to the upload step', tldr: 'The upload step fails once in five runs.', prompt: 'The upload step fails once in five runs.\n\nStart with the failing test and work outward.', cwd: '/Users/me/Projects/site' };
  const desktopInput = { ...input, cwd: '/Users/me/Projects/site/.claude/worktrees/upload-retry', model: 'claude-opus-5-5', effort: 'xhigh' };
  const itemsOf = chat => [
    { kind: 'user', text: 'What should we do about the upload step?', at: new Date(now - 9 * 60_000).toISOString() },
    { kind: 'assistant', msgId: `${chat}-a`, text: 'I have written it up as a task you can start from here.', at: new Date(now - 8 * 60_000).toISOString() },
    { kind: 'tool', id: `${chat}-tool`, name: chat === 'chip-desktop' ? 'mcp__ccd_session__spawn_task' : 'mcp__capcom__spawn_task', summary: input.title, input: chat === 'chip-desktop' ? desktopInput : input, status: 'pending' },
    { kind: 'result', toolId: `${chat}-tool`, status: 'ok', output: 'Chip shown.' },
  ];
  const chips = {
    'chip-named': { toolUseId: 'chip-named-tool', sessionId: 'chip-named', title: input.title, tldr: input.tldr, status: 'open', prompt: input.prompt, cwd: input.cwd, account: 'second', model: 'claude-opus-5-5', effort: 'high',
      accountCard: { account: 'main', from: 'active', choices } },
    'chip-out': { toolUseId: 'chip-out-tool', sessionId: 'chip-out', title: input.title, tldr: input.tldr, status: 'open', prompt: input.prompt, cwd: input.cwd, account: 'third', model: 'claude-sonnet-5-5',
      accountCard: { account: 'main', from: 'active', choices } },
  };
  // The chips the Chips page lists, newest first by `at`, at ages that sit mid-way in their words so two runs minutes apart read the same.
  const hours = n => now - n * 3_600_000;
  const waiting = [
    { ...chips['chip-named'], opensIn: 'Opens under this session', at: hours(2.5), makerTitle: rows[0].title },
    { toolUseId: 'chip-named-tool-2', sessionId: 'chip-named', title: 'Cover the retry with a test', tldr: 'The retry has no test yet.', status: 'open', prompt: 'Add a test that fails the upload twice and then passes.', cwd: input.cwd,
      opensIn: 'Opens in Release', accountCard: { account: 'main', from: 'active', choices }, at: hours(2.6), makerTitle: rows[0].title },
    { ...chips['chip-out'], opensIn: 'Opens under this session', at: hours(5.5), makerTitle: rows[1].title },
    { toolUseId: 'chip-gone-tool', sessionId: 'chip-gone', title: 'Remove the old upload script', tldr: 'Nothing calls it since the retry landed.', status: 'open', prompt: 'Delete scripts/upload-old.sh and its entry in the README.', cwd: input.cwd,
      accountCard: { account: 'main', from: 'active', choices }, at: hours(84), makerGone: true },
    { toolUseId: 'chip-gone-tool-2', sessionId: 'chip-gone', title: 'Archive the upload logs', tldr: 'They filled the disk twice this month.', status: 'open', prompt: 'Move logs/upload to the archive folder and rotate them weekly.', cwd: input.cwd,
      accountCard: { account: 'main', from: 'active', choices }, at: hours(86), makerGone: true },
  ];
  const pinsDefault = { account: 'second', from: 'group', fromName: 'Release', choices };

  const calls = [];
  const json = (res, body, status = 200) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', chunk => chunks.push(chunk));
    req.on('end', () => {
      const url = new URL(req.url, 'http://stub');
      const body = Buffer.concat(chunks).toString();
      if (req.method === 'POST') calls.push(`${url.pathname} ${body}`);
      const { pathname } = url;
      if (pathname === '/login') return void res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
      if (pathname === '/api/sessions') return json(res, list ? { ungrouped: rows, chipCount: mode === 'empty' ? 0 : waiting.length, features: { chips: true } } : { ungrouped: rows });
      if (list && pathname === '/api/chips') return mode === 'error' ? json(res, { error: 'The stub is down.' }, 500) : json(res, { chips: mode === 'empty' ? [] : waiting });
      if (list && pathname === '/__mode') { mode = url.searchParams.get('to'); return json(res, {}); }
      if (pathname === '/api/accounts') return json(res, { autoSwitch: false, waiting: false, accounts });
      if (pathname === '/api/folders') return json(res, { folders: ['/Users/me'] });
      const chat = /^\/api\/sessions\/([^/]+)\/(chips|messages|events)$/.exec(pathname);
      if (chat && chatIds.includes(chat[1])) {
        if (chat[2] === 'chips') return json(res, { chips: chips[chat[1]] ? [chips[chat[1]]] : [], accountDefault: pinsDefault });
        if (chat[2] === 'messages') {
          const items = itemsOf(chat[1]);
          return json(res, { items, start: 0, end: items.length * 100, hasEarlier: false, reset: false, fileLinks: false, terminal: false,
            session: { id: chat[1], title: 'Release', cwd: input.cwd, branch: 'main', connectors: {} } });
        }
        res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' });
        return void res.write(`event: status\ndata: ${JSON.stringify({ state: 'idle', running: true, model: 'claude-sonnet-5-5', mode: 'default', live: '' })}\n\n`);
      }
      if (pathname === '/api/chips/start' || pathname === '/api/chips/dismiss') {
        const { toolUseId, sessionId } = JSON.parse(body || '{}');
        const started = pathname.endsWith('start');
        const chat = sessionId ?? toolUseId.replace(/-tool$/, '');
        const waits = waiting.findIndex(c => c.toolUseId === toolUseId);
        if (waits >= 0) waiting.splice(waits, 1);
        chips[chat] = { ...chips[chat], toolUseId, sessionId: chat, title: input.title, tldr: '', status: started ? 'started' : 'dismissed', startedId: started ? 'started-1' : undefined, opensIn: started ? 'Opened in Release' : undefined, prompt: '' };
        return json(res, { id: started ? 'started-1' : undefined, chip: chips[chat] });
      }
      return json(res, {}, 404);
    });
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return {
    address: `http://localhost:${server.address().port}`,
    rows,
    calls,
    setMode: next => { mode = next; },
    stop: () => { server.closeAllConnections(); server.close(); },
  };
}
