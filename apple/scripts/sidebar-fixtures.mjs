// The sidebar list the Mac marks flow and the page's marks set both draw: a pinned row, a family, a routine with earlier runs, two groups (one in a project),
// every status mark and an index problem. `marksData()` returns fresh objects each call, because the Mac flow edits them as it runs.
import http from 'node:http';

export function marksData(now = Date.now()) {
  const row = (id, title, extra = {}) => ({ id, title, state: 'idle', cwd: '/Users/me/Projects/site', branch: 'main', lastActivityAt: now - 600_000, sortAt: now - 600_000, ...extra });
  const rows = [['Waiting on an approval', 'awaiting'], ['This turn failed', 'error'], ['Finished and unread', 'ready'], ['Still working', 'running'], ['Nothing to look at'],
    ['Work out why the nightly build of the shared design system fails on the third Tuesday of every month, but only on the runner with the older toolchain']]
    .map(([title, dot], i) => row(`mark-${i}`, title, { dot, sortAt: now - i * 60_000 }));
  const index = {
    station: 'stub', problem: 'Could not read the Desktop list', projects: [{ id: 'p1', name: 'Website' }, { id: 'p2', name: 'Empty' }],
    pinned: [row('pin-1', 'Pinned checklist')],
    groups: [
      { id: 'g1', name: 'Release', project: null, sessions: [
        row('fam', 'Ship the release', { dot: 'ready', children: [row('kid-2', 'Check the build', { parent: 'fam' }), row('kid-1', 'Draft the notes', { parent: 'fam', dot: 'awaiting', state: 'waiting' })] }),
        row('rel-2', 'Write the changelog', { state: 'working', dot: 'running', turnMs: 125_000 })] },
      { id: 'g2', name: 'Site', project: 'p1', sessions: [row('site-1', 'Redo the landing page', { cwd: '/Users/me/Projects/web' })] },
    ],
    routines: [{ name: 'nightly', title: 'Nightly check', latest: row('run-3', 'Run', { routine: 'nightly' }), earlier: [row('run-2', 'Run', { lastActivityAt: now - 86_400_000 }), row('run-1', 'Run', { lastActivityAt: now - 172_800_000 })] }],
    ungrouped: rows,
  };
  const archived = [row('arch-1', 'Old release rehearsal', { archived: true, archivedAt: now - 3 * 86_400_000, cwd: '/Users/me/Projects/old' })];
  return { index, archived, rows };
}

// The marks index with four projects for the projects rail: Website (idle chat), Docs (a chat waiting on you), Build (a chat working) and Empty (no groups).
// Home keeps its own rows, so a chat in another view needs you whenever Home or Website is on screen.
export function railData(now = Date.now()) {
  const data = marksData(now);
  const row = (id, title, extra = {}) => ({ id, title, state: 'idle', cwd: '/Users/me/Projects/site', branch: 'main', lastActivityAt: now - 600_000, sortAt: now - 600_000, ...extra });
  data.index.projects.push({ id: 'p3', name: 'Docs' }, { id: 'p4', name: 'Build' });
  data.index.groups.push(
    { id: 'g3', name: 'Handbook', project: 'p3', sessions: [row('doc-1', 'Review the handbook', { state: 'waiting', dot: 'awaiting' })] },
    { id: 'g4', name: 'Pipeline', project: 'p4', sessions: [row('build-1', 'Speed up the build', { state: 'working', dot: 'running', turnMs: 60_000 })] },
  );
  return data;
}

// The rail data with a second group in Home, so a carried group has a slot to land in, and the features that make rows, groups and projects draggable.
export function dragData(now = Date.now()) {
  const data = railData(now);
  const row = (id, title, extra = {}) => ({ id, title, state: 'idle', cwd: '/Users/me/Projects/site', branch: 'main', lastActivityAt: now - 600_000, sortAt: now - 600_000, ...extra });
  data.index.groups.push({ id: 'g5', name: 'Support', project: null, sessions: [row('sup-1', 'Answer the open tickets')] });
  data.index.features = { many: true, groupEdits: true, groupRename: true, projectOrder: true };
  return data;
}

// The page's marks set reads the same data from this server. It accepts an archive and nothing else, and records it.
// `variant` changes one thing so the default shots keep their data: drag (the rail's data with a second Home group and the features that make groups and projects draggable) and rail (the projects rail's data, with a project add, rename and remove that stick) and layoutfail (every layout change but an archive is refused) and projectroutine (a routine sits in a project) and routinemenu (the routines list answers, so a routine's row menu has its own items).
export async function startSidebarStub({ pinned = true, variant = '', anyIndex = false } = {}) {
  const { index, archived } = variant === 'drag' ? dragData() : variant === 'rail' ? railData() : marksData();
  if (!pinned) index.pinned = [];
  if (variant === 'projectroutine') index.routineProjects = { nightly: 'p1' };
  const calls = [];
  const json = (res, body, status = 200) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', chunk => chunks.push(chunk));
    req.on('end', () => {
      const { pathname } = new URL(req.url, 'http://stub');
      const body = Buffer.concat(chunks).toString();
      if (req.method === 'POST') calls.push(`${pathname} ${body}`);
      if (pathname === '/login') return void res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
      if (pathname === '/api/sessions') return json(res, index);
      if (pathname === '/__calls') return json(res, calls);
      if (variant === 'routinemenu' && pathname === '/api/routines') {
        return json(res, { routines: [{ id: 'nightly', title: 'Nightly check', cron: '30 7 * * 1-5', jitterSeconds: 0, file: '/Users/me/.ghostshell/routines/nightly.md', cwd: '/Users/me/Projects/site',
          enabled: true, lastRunAt: null, lastSessionId: 'run-3', lastError: null, running: false, next: new Date(Date.now() + 86_400_000).toISOString() }] });
      }
      if (pathname === '/api/archived') return json(res, { archived });
      if (pathname === '/api/layout/archive') return json(res, { id: JSON.parse(body || '{}').id, archived: true, stopped: false });
      // The rail variant keeps what a project change does, so a new name shows in the next list.
      if (variant === 'rail' && pathname === '/api/layout/project/add') {
        const made = { id: `p${index.projects.length + 10}`, name: JSON.parse(body || '{}').name };
        index.projects.push(made);
        return json(res, made);
      }
      if (variant === 'rail' && pathname === '/api/layout/project/rename') {
        const { id, name } = JSON.parse(body || '{}');
        const project = index.projects.find(p => p.id === id);
        if (project) project.name = name;
        return json(res, {});
      }
      if (variant === 'rail' && pathname === '/api/layout/project/remove') {
        const { id } = JSON.parse(body || '{}');
        index.projects = index.projects.filter(p => p.id !== id);
        index.groups.forEach(g => { if (g.project === id) g.project = null; });
        return json(res, {});
      }
      // The drag variant keeps a project's new place, so its row shows there in the next list.
      if (variant === 'drag' && pathname === '/api/layout/project/order') {
        const { id, before, after } = JSON.parse(body || '{}');
        const moved = index.projects.find(p => p.id === id);
        const rest = index.projects.filter(p => p !== moved);
        rest.splice(rest.findIndex(p => p.id === (before ?? after)) + (after == null ? 0 : 1), 0, moved);
        index.projects = rest;
        return json(res, {});
      }
      if (variant === 'layoutfail' && pathname.startsWith('/api/layout/')) return json(res, { error: 'That change could not be saved.' }, 500);
      // The Mac app asks for more than the page does, and the marks flow answers all of it with the list.
      return anyIndex ? json(res, index) : json(res, {}, 404);
    });
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return { address: `http://localhost:${server.address().port}`, calls, stop: () => { server.closeAllConnections(); server.close(); } };
}
