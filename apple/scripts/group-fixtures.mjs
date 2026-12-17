// A stub server for the group screenshots. A group view needs sessions in every part, pull requests in several states, a chat with suggested
// tasks and a reply that is refused, none of which a scratch server can be made to hold on demand. It records every POST for the checks.
// `variant` changes one thing so the default shots keep their data: empty (a group with no sessions), nosub (a server without subStatus), unloaded (the list fails),
// nogroups (a server without group sessions), opening and openfail (a group still to be given its chat), working (the group's chat is working), summariesfail (the
// summaries route fails), replystates (a reply that loads, fails or is empty), sendok (a reply that goes), archivefail (an archive the server refuses),
// edits (a server with groupEdits, so the heading has its menu) and workingedits (edits with the group's chat working).
import http from 'node:http';
import { openEvents } from './sse.mjs';

const HOUR = 3_600_000;
const iso = at => new Date(at).toISOString();

const REPLY = `The build is green again. Two changes fixed it:

- The cache key now includes the lockfile, so a stale cache can no longer be restored.
- The \`prebuild\` step runs before the tests, not after.

\`\`\`sh
npm run build && npm test
\`\`\`

> I did not touch the release workflow.`;

// The archived sessions a server without subStatus lists for the group, newest archived first.
const ARCHIVED = 3;

export async function startGroupStub(variant = '') {
  const now = Date.now();
  const working = variant === 'working' || variant === 'workingedits';
  const row = (id, title, extra = {}) => ({ id, title, state: 'idle', cwd: '/Users/me/Projects/site', branch: 'main', lastActivityAt: now - 2 * 60_000, sortAt: now - 2 * 60_000, ...extra });
  const subs = [
    row('s-wait', 'Draft the release notes', { state: 'waiting', dot: 'awaiting' }),
    row('s-pr', 'Add the audit log', { dot: 'ready', lastActivityAt: now - 20 * 60_000 }),
    row('s-work', 'Write the changelog', { state: 'working', dot: 'running', lastActivityAt: now - 30_000 }),
    row('s-merged', 'Fix the flaky build', { lastActivityAt: now - 3 * HOUR }),
    row('s-fam', 'Ship the release', { lastActivityAt: now - 5 * HOUR, children: [row('s-kid', 'Check the build', { parent: 's-fam', lastActivityAt: now - 5 * HOUR, state: 'working', dot: 'running' })] }),
    row('s-idle', 'Old release rehearsal', { lastActivityAt: now - 3 * 24 * HOUR }),
  ];
  const index = {
    station: 'stub', projects: [], pinned: [], routines: [], started: [], other: [],
    features: { groupSessions: variant !== 'nogroups', sectionSessions: true, groupRename: true, subStatus: variant !== 'nosub', pullStatus: true, ...(variant === 'edits' || variant === 'workingedits' ? { groupEdits: true } : {}) },
    sections: [],
    groups: [{ id: 'g1', name: 'Release', project: null, ...(variant === 'nosub' ? { archived: ARCHIVED } : {}), ...(variant === 'opening' || variant === 'openfail' ? {} : { session: { id: 'gchat', state: working ? 'working' : 'idle' } }), sessions: variant === 'empty' ? [] : subs }],
    ungrouped: [row('solo', 'A session outside the group', { lastActivityAt: now - 40 * HOUR })],
  };
  const summaries = {
    's-wait': { line: 'Waiting for approval to run the tests.', ask: '', at: now - 2 * 60_000, pending: [{ tool: 'Bash', summary: 'npm test' }], reply: 'I need to run the tests before I write the notes.' },
    's-pr': { line: 'The audit log is ready for review.', ask: '', at: now - 20 * 60_000, pending: [], reply: 'The audit log is in. Please review the pull request.' },
    's-work': { line: 'Writing the changelog.', ask: '', at: now - 30_000, pending: [], reply: 'Going through the merged changes now.' },
    's-merged': { line: 'The build is green.', ask: '', at: now - 3 * HOUR, pending: [], reply: REPLY },
    's-fam': { line: 'Ship the release.', ask: '', at: now - 5 * HOUR, pending: [], reply: 'The release is cut.' },
    's-kid': { line: 'Checking the build.', ask: '', at: now - 5 * HOUR, pending: [], reply: 'Still checking.' },
    's-idle': { line: 'Rehearsal done.', ask: '', at: now - 3 * 24 * HOUR, pending: [], reply: 'Nothing left to do.' },
  };
  const pull = (n, state, extra = {}) => ({ kind: 'pull', url: `https://github.com/example/site/pull/${n}`, title: `Pull request ${n}`, repo: 'example/site', number: n, state,
    mine: true, asked: false, requested: 0, review: '', checks: 'passing', conflicts: false, clean: true, ...extra });
  const pulls = { 's-pr': [pull(201, 'open', { asked: true })], 's-merged': [pull(198, 'merged', { review: 'approved' })] };

  const chipInput = (title, tldr) => ({ title, tldr, prompt: `${tldr}\n\nStart with the failing test and work outward.`, cwd: '/Users/me/Projects/site' });
  const spawn = (id, input) => [{ kind: 'tool', id, name: 'mcp__capcom__spawn_task', summary: input.title, input, status: 'pending' }, { kind: 'result', toolId: id, status: 'ok', output: 'Chip shown.' }];
  const items = [
    { kind: 'user', text: 'What is left before we can ship the release?', at: iso(now - 9 * 60_000) },
    { kind: 'assistant', msgId: 'g1', text: 'Two things are left. I have split them into tasks you can start from here.', at: iso(now - 8 * 60_000) },
    ...spawn('chip-open', chipInput('Add a retry to the upload step', 'The upload step fails once in five runs.')),
    ...spawn('chip-started', chipInput('Tidy the release scripts', 'Merge the two release scripts into one.')),
  ];
  const chips = {
    'chip-started': { toolUseId: 'chip-started', sessionId: 'gchat', title: 'Tidy the release scripts', tldr: '', status: 'started', startedId: 'started-1', opensIn: 'Opened in Release', prompt: '' },
  };

  const archived = ['Retire the old deploy script', 'Try the new linter', 'Spike the cache layer'].map((title, i) => row(`s-arch${i}`, title, { archived: true, lastActivityAt: now - (2 + i) * 24 * HOUR }));
  const calls = [];
  let startFails = true;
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
      if (pathname === '/api/sessions') return variant === 'unloaded' ? json(res, {}, 500) : json(res, index);
      if (pathname === '/api/archived') return json(res, { archived: variant === 'nosub' && url.searchParams.get('group') === 'g1' ? archived : [] });
      if (pathname === '/api/groups/g1/session') return variant === 'openfail' ? json(res, { error: 'The session folder is missing.' }, 500) : undefined;
      if (pathname === '/api/summaries') {
        const detail = url.searchParams.get('detail');
        if (variant === 'summariesfail' && !detail) return json(res, {}, 500);
        if (variant === 'replystates' && detail) {
          const id = url.searchParams.get('ids');
          if (id === 's-wait') return;
          if (id === 's-pr') return json(res, { error: 'The reply could not be read.' }, 500);
          if (id === 's-fam') return json(res, { summaries: { [id]: { ...summaries[id], reply: '' } } });
        }
      }
      if (pathname === '/api/summaries') return json(res, { summaries: Object.fromEntries(url.searchParams.get('ids').split(',').filter(id => summaries[id]).map(id => [id, summaries[id]])) });
      if (pathname === '/api/pulls') return json(res, { pulls: Object.fromEntries(url.searchParams.get('ids').split(',').filter(id => pulls[id]).map(id => [id, pulls[id]])), settling: false });
      if (pathname === '/api/sessions/gchat/chips') return json(res, { chips: Object.values(chips) });
      if (pathname === '/api/chips/start' || pathname === '/api/chips/dismiss') {
        const { toolUseId, title } = JSON.parse(body || '{}');
        if (pathname.endsWith('start') && startFails) { startFails = false; return json(res, { error: 'This chip has no prompt or folder to start from.' }, 400); }
        const started = pathname.endsWith('start');
        chips[toolUseId] = { toolUseId, sessionId: 'gchat', title, tldr: '', status: started ? 'started' : 'dismissed', startedId: started ? 'started-2' : undefined, opensIn: started ? 'Opened in Release' : undefined, prompt: '' };
        return json(res, { id: started ? 'started-2' : undefined, chip: chips[toolUseId] });
      }
      if (/^\/api\/sessions\/s-[^/]+\/send$/.test(pathname)) return variant === 'sendok' ? json(res, {}) : json(res, { error: 'That session is busy with another reply.' }, 409);
      if (pathname === '/api/layout/archive') return variant === 'archivefail' ? json(res, { error: 'That session could not be archived.' }, 500) : json(res, { id: JSON.parse(body).id, archived: true, stopped: false });
      // s-fam is a plain session with one under it, for the chat head's Sub sessions button.
      const m = /^\/api\/sessions\/(gchat|s-fam)\/(messages|events)$/.exec(pathname);
      if (m?.[2] === 'messages') {
        const shown = m[1] === 'gchat' ? items : items.slice(0, 2);
        return json(res, { items: shown, start: 0, end: shown.length * 100, hasEarlier: false, reset: false, fileLinks: false, terminal: false,
          session: { id: m[1], title: m[1] === 'gchat' ? 'Release' : 'Ship the release', cwd: '/Users/me/Projects/site', branch: 'main', connectors: {} } });
      }
      if (m?.[2] === 'events') {
        openEvents(res);
        return void res.write(`event: status\ndata: ${JSON.stringify({ state: working ? 'working' : 'idle', running: true, model: 'claude-sonnet-5-5', mode: 'default', live: '' })}\n\n`);
      }
      return json(res, {}, 404);
    });
  });
  // Node closes an idle connection after 5 s, and a POST the app sends on it just then fails with no reply, so idle connections stay open longer.
  server.keepAliveTimeout = 60_000;
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return {
    address: `http://localhost:${server.address().port}`,
    calls,
    stop: () => { server.closeAllConnections(); server.close(); },
  };
}
