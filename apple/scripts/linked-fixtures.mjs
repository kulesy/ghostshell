// A stub server for sessions on a linked computer: their rows, their cards, a group's chat with chips and sub sessions, the Chips page, a project's
// Runs on menu and a new session whose computer is offline. Every computer and folder is made up.
// `variant` changes what api/computers answers: none (no computer is online) or fail (the list could not be read).
// GET /__mode?to=cardsoff says the first waiting session's prompts do not reach this server, and ?to=reset puts every card back, for the next run.
import http from 'node:http';

const LAPTOP = { id: 'laptop', name: 'Work laptop', folder: 'C:\\Users\\sam\\Projects\\app' };
const DESKTOP = { id: 'desktop', name: 'Home desktop', folder: 'C:\\Users\\sam\\Projects\\website' };
const OFFICE = { id: 'office', name: 'Office PC', folder: 'C:\\Users\\sam\\Projects\\scripts' };
const HERE = '/Users/me/Projects/site';

export async function startLinkedStub(variant = '') {
  const now = Date.now();
  const at = minutes => now - minutes * 60_000;
  const iso = minutes => new Date(at(minutes)).toISOString();
  const url = id => `https://claude.ai/code/${id}`;
  const card = (id, tool, input, summary, extra = {}) => ({ requestId: `req-${id}`, tool, label: tool, input, summary, description: '', suggestions: [], always: false,
    at: at(1), cwd: LAPTOP.folder, remote: { url: url(id), computer: LAPTOP.name }, ...extra });
  const bash = (id, command, extra) => card(id, 'Bash', { command }, command, extra);
  const cards = () => ({
    'r-wait': [bash('r-wait', 'npm test')],
    'r-cut': [bash('r-cut', `node scripts/migrate.js ${'--table orders '.repeat(12)}`, { cut: true })],
    'r-answering': [bash('r-answering', 'npm update', { answering: true })],
    'r-unreachable': [bash('r-unreachable', 'npm run reindex', { unreachable: true })],
    'r-question': [card('r-question', 'AskUserQuestion', { questions: [{ question: 'Which colour should the logo use?', header: 'Colour', multiSelect: false,
      options: [{ label: 'Blue', description: 'Matches the header.' }, { label: 'Green', description: 'Matches the buttons.' }] }] }, 'Which colour should the logo use?')],
  });
  let pending = cards();
  let cardsOff = false;

  const titles = { 'r-away': 'Fix the login redirect', 'r-wait': 'Add a dark mode', 'r-cut': 'Migrate the database', 'r-answering': 'Update the dependencies',
    'r-unreachable': 'Rebuild the search index', 'r-question': 'Choose a logo colour' };
  const remoteRow = (id, minutes) => {
    const waiting = pending[id] ?? [];
    return { id, title: titles[id], cwd: '', branch: '', archived: false, lastActivityAt: at(minutes), sortAt: at(minutes), createdAt: at(60), routine: null, source: 'capcom',
      state: waiting.some(c => !c.unreachable) ? 'waiting' : 'idle',
      remote: { url: url(id), computer: LAPTOP.name, ...(waiting.length && { waits: `${waiting[0].tool} ${waiting[0].summary}` }), ...(cardsOff && id === 'r-wait' && { cards: false }) } };
  };
  const local = (id, title, minutes, extra = {}) => ({ id, title, state: 'idle', cwd: HERE, branch: 'main', lastActivityAt: at(minutes), sortAt: at(minutes), ...extra });
  const group = (id, name, project, sessions, extra = {}) => ({ id, name, project, sessions, ...extra });
  const index = () => ({
    station: 'stub', pinned: [], routines: [], started: [], other: [], sections: [],
    features: { groupSessions: true, sectionSessions: true, groupEdits: true, projectOrder: true, subStatus: true, chips: true, linkedComputers: true },
    projects: [{ id: 'p1', name: 'Website', runsOn: DESKTOP }, { id: 'p2', name: 'Scripts', runsOn: OFFICE }],
    groups: [
      group('g1', 'Release', null, [local('s-local', 'Write the changelog', 3), remoteRow('r-away', 4), remoteRow('r-wait', 2)], { session: { id: 'gchat', state: 'idle' } }),
      group('g2', 'Launch', 'p1', [local('s-site', 'Draft the landing page', 90)]),
      group('g3', 'Cleanup', 'p2', [local('s-scripts', 'Tidy the build scripts', 120)]),
    ],
    ungrouped: [remoteRow('r-cut', 6), remoteRow('r-answering', 8), remoteRow('r-unreachable', 10), remoteRow('r-question', 12)],
    chipCount: 2,
  });

  const summaries = {
    's-local': { line: 'Writing the changelog.', ask: '', at: at(3), pending: [], reply: 'Going through the merged changes now.' },
    'r-away': { line: 'The redirect is fixed.', ask: '', at: at(4), pending: [], reply: 'The redirect is fixed.' },
    'r-wait': { line: 'Waiting for approval to run the tests.', ask: '', at: at(2), pending: [{ tool: 'Bash', summary: 'npm test' }], reply: 'I need to run the tests first.' },
  };
  const spawn = (id, title, tldr) => [
    { kind: 'tool', id, name: 'mcp__capcom__spawn_task', summary: title, input: { title, tldr, prompt: `${tldr}\n\nStart with a failing test.`, cwd: HERE }, status: 'pending' },
    { kind: 'result', toolId: id, status: 'ok', output: 'Chip shown.' },
  ];
  const groupItems = [
    { kind: 'user', text: 'What is left before the release?', at: iso(9) },
    { kind: 'assistant', msgId: 'g1', text: 'Two tasks are left.', at: iso(8) },
    ...spawn('chip-open', 'Add a retry to the upload step', 'The upload step fails once in five runs.'),
    ...spawn('chip-started', 'Tidy the release scripts', 'Merge the two release scripts.'),
  ];
  const chips = [{ toolUseId: 'chip-started', sessionId: 'gchat', title: 'Tidy the release scripts', tldr: '', status: 'started', startedId: 'started-1', opensIn: 'Opened in Release', prompt: '', computer: LAPTOP.name }];
  const waitingChip = (toolUseId, title, tldr, minutes) => ({ toolUseId, sessionId: 'gchat', title, tldr, status: 'open', prompt: tldr, cwd: HERE, computer: LAPTOP.name,
    opensIn: 'Opens in Release', at: at(minutes), makerTitle: 'Release' });
  const listed = [waitingChip('chip-open', 'Add a retry to the upload step', 'The upload step fails once in five runs.', 150), waitingChip('chip-later', 'Cover the retry with a test', 'The retry has no test yet.', 160)];

  const computers = () => (variant === 'none' ? { computers: [], failed: [] }
    : variant === 'fail' ? { computers: [], failed: [{ account: 'Main', error: 'claude.ai could not be reached.' }] }
      : { computers: [LAPTOP], failed: [] });

  const calls = [];
  const streams = new Map();
  const json = (res, body, status = 200) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  const send = (res, name, data) => res.write(`event: ${name}\ndata: ${JSON.stringify(data)}\n\n`);
  // A session on another computer has no live process here, so its status says only whether it waits and on what.
  const farStatus = id => ({ state: (pending[id] ?? []).some(c => !c.unreachable) ? 'waiting' : 'idle', running: false, live: '', pending: pending[id] ?? [] });
  const statusOf = id => (titles[id] ? farStatus(id) : { state: 'idle', running: true, model: 'claude-sonnet-5-5', shownModel: 'claude-sonnet-5-5', effort: 'high', mode: 'manual', live: '', pending: [] });
  const pageOf = id => {
    const items = id === 'gchat' ? groupItems : titles[id] ? [] : [{ kind: 'user', text: 'How is it going?', at: iso(5) }, { kind: 'assistant', msgId: id, text: 'It is done.', at: iso(4) }];
    const remote = titles[id] ? index().ungrouped.concat(index().groups[0].sessions).find(r => r.id === id).remote : undefined;
    return { items, start: 0, end: items.length * 100, hasEarlier: false, reset: false, fileLinks: false, terminal: false, ...(remote && { pending: pending[id] ?? [] }),
      session: { id, title: titles[id] ?? 'Release', cwd: remote ? '' : HERE, branch: remote ? '' : 'main', connectors: {}, ...(remote && { remote }) } };
  };

  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', chunk => chunks.push(chunk));
    req.on('end', () => {
      const { pathname, searchParams } = new URL(req.url, 'http://stub');
      const raw = Buffer.concat(chunks).toString();
      const body = () => { try { return JSON.parse(raw || '{}'); } catch { return {}; } };
      if (pathname === '/login') return void res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
      if (req.method === 'POST') calls.push(`${pathname} ${raw}`);
      if (pathname === '/__mode') {
        cardsOff = searchParams.get('to') === 'cardsoff';
        if (searchParams.get('to') === 'reset') pending = cards();
        return json(res, {});
      }
      if (pathname === '/api/sessions') return json(res, index());
      if (pathname === '/api/computers') return json(res, computers());
      if (pathname === '/api/summaries') return json(res, { summaries: Object.fromEntries((searchParams.get('ids') || '').split(',').filter(id => summaries[id]).map(id => [id, summaries[id]])) });
      if (pathname === '/api/pulls') return json(res, { pulls: {}, settling: false });
      if (pathname === '/api/chips') return json(res, { chips: listed });
      if (pathname === '/api/folders') return json(res, { folders: ['/Users/me', HERE] });
      if (pathname === '/api/defaults') return json(res, { mode: 'manual', model: 'claude-sonnet-5-5', shownModel: 'claude-sonnet-5-5', effort: 'high' });
      // The name the draft showed picks the refusal, because no client posts the group to a stub without accountPins.
      if (pathname === '/api/new') {
        const computer = body().confirmComputer === OFFICE.name ? OFFICE.name : DESKTOP.name;
        const offline = computer === OFFICE.name ? { computer, folder: OFFICE.folder, cannot: 'That folder does not exist on this Mac.' } : { computer, folder: HERE };
        return json(res, { error: `${computer} is offline.`, offline }, 409);
      }
      // A linked computer takes its time to answer a start, so it is never answered and the card stays on Starting.
      if (pathname === '/api/chips/start') return;
      const chat = /^\/api\/sessions\/([^/]+)\/(chips|messages|events|approve)$/.exec(pathname);
      if (!chat) return json(res, {}, 404);
      const [, id, what] = chat;
      if (what === 'chips') return json(res, id === 'gchat' ? { chips, computerDefault: LAPTOP.name } : { chips: [] });
      if (what === 'messages') return json(res, pageOf(id));
      if (what === 'approve') {
        const { requestId, decision } = body();
        pending[id] = (pending[id] ?? []).filter(c => c.requestId !== requestId);
        for (const open of streams.get(id) ?? []) { send(open, 'approval-resolved', { requestId, decision }); send(open, 'status', statusOf(id)); }
        return json(res, statusOf(id));
      }
      res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' });
      send(res, 'status', statusOf(id));
      streams.set(id, (streams.get(id) ?? new Set()).add(res));
      res.on('close', () => streams.get(id)?.delete(res));
    });
  });
  // Node closes an idle connection after 5 seconds, and a POST the app sends on it as it closes fails with no retry.
  server.keepAliveTimeout = 120_000;
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return {
    address: `http://localhost:${server.address().port}`,
    rows: ['s-local', 'r-away', 'r-wait', 'r-cut', 'r-answering', 'r-unreachable', 'r-question'],
    calls,
    stop: () => { server.closeAllConnections(); server.close(); },
  };
}
