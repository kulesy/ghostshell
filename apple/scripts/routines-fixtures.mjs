// The routine and scheduled screens' stub, with fixed data: a heading with only idle routines, a loose idle routine, a routine with a run,
// a pending and a skipped scheduled session, and a Website project that holds a group, a routine with a run and a pinned row on every view. Every write is recorded. By default each is refused; with `accept` it is applied to this stub's own lists
// and nothing else, so no real routine is made, changed, started or deleted. Never point the app at a real server for this: a Run now there starts a real session.
import http from 'node:http';
import { JITTER_PROBLEM, upcoming, validJitter } from '../../lib/routines.mjs';

// Returns the server without listening, so the caller picks the port. `writes` holds each write, and GET /__writes returns them to a test.
// `empty` serves no routines and no scheduled sessions, for the empty states.
// `variant` serves one other state and leaves the default data alone: `notes` has only routines and scheduled sessions that carry a retry, a skip, a failed start, a running mark or a problem, `long` has one routine with a very long title,
// `problem` makes both lists carry the server's own problem line, `failing` answers both lists with a 500, `loading` holds both lists for 45 seconds, `readonly` is a server without routineEdits and no routines.
export function routinesStub({ accept = false, empty = false, variant = '' } = {}) {
  const now = Date.now();
  const day = 86_400_000;
  const iso = ms => {
    const offset = -new Date(ms).getTimezoneOffset();
    const pad = n => String(Math.abs(n)).padStart(2, '0');
    return `${new Date(ms + offset * 60_000).toISOString().slice(0, 19)}${offset >= 0 ? '+' : '-'}${pad(Math.trunc(offset / 60))}:${pad(offset % 60)}`;
  };
  const at = (days, hour, minute = 0) => { const d = new Date(now + days * day); d.setHours(hour, minute, 0, 0); return d.getTime(); };
  // Days to the next Monday, so the weekly routine's `0 9 * * 1` and its next times agree.
  const monday = (8 - new Date(now).getDay()) % 7 || 7;
  const row = (id, title, extra = {}) => ({ id, title, state: 'idle', cwd: '/Users/me/Projects/site', branch: 'main', lastActivityAt: now - 600_000, sortAt: now - 600_000, ...extra });
  const index = {
    station: 'stub', projects: [{ id: 'web', name: 'Website' }],
    features: { routineEdits: true, routineFiles: true, routineHeadings: true, scheduled: true, accountPins: true, routineProjects: true },
    pinned: [row('pin-1', 'Check the dashboard', { pinned: true })],
    groups: [
      { id: 'g1', name: 'Release', project: null, sessions: [row('rel-1', 'Write the changelog')] },
      { id: 'g2', name: 'Launch', project: 'web', sessions: [row('web-1', 'Redo the landing page')] },
    ],
    routines: [
      { name: 'nightly', title: 'Nightly check', latest: row('run-3', 'Run', { routine: 'nightly' }), earlier: [row('run-2', 'Run', { lastActivityAt: now - day })] },
      { name: 'deploy', title: 'Site deploy', latest: row('run-5', 'Run', { routine: 'deploy' }), earlier: [row('run-4', 'Run', { routine: 'deploy', lastActivityAt: now - day })] },
    ],
    routineProjects: { deploy: 'web' },
    ungrouped: [row('u-1', 'Look at the failing build')],
  };
  const routine = (id, title, extra = {}) => ({
    id, title, cron: '0 9 * * 1', jitterSeconds: 0, file: `/Users/me/.ghostshell/routines/${id}.md`, cwd: '/Users/me/Projects/site', enabled: true,
    lastRunAt: null, lastSessionId: null, lastError: null, running: false, next: iso(at(1, 9)), ...extra,
  });
  // Reports has only idle routines, Old backup is idle and loose, nightly has runs on Home and deploy has runs in the Website project.
  const routineList = { routines: [
    routine('nightly', 'Nightly check', { cron: '30 7 * * 1-5', lastRunAt: iso(now - 600_000), lastSessionId: 'run-3', next: iso(at(1, 7, 30)) }),
    routine('deploy', 'Site deploy', { cron: '0 16 * * 1-5', lastRunAt: iso(now - 600_000), lastSessionId: 'run-5', next: iso(at(1, 16)) }),
    routine('weekly', 'Weekly report', { heading: 'Reports', next: iso(at(monday, 9)) }),
    routine('sync', 'Sync the docs', { heading: 'Reports', cron: '15 */4 * * *', next: iso(now + 3_600_000) }),
    routine('backup', 'Old backup', { cron: '0 2 * * *', enabled: false, next: null }),
  ] };
  const scheduled = (id, title, extra = {}) => ({
    id, title, at: iso(at(1, 9)), cwd: '/Users/me/Projects/site', prompt: 'Draft the release notes from the merged pull requests.', status: 'pending', running: false, ...extra,
  });
  const scheduledList = { scheduled: [
    scheduled('notes', 'Draft the release notes', { group: 'g1', groupName: 'Release' }),
    scheduled('review', 'Quarterly review', { at: iso(at(3, 14, 30)), cwd: '/Users/me/Projects/web' }),
    scheduled('keys', 'Rotate the keys', { at: iso(at(-1, 8)), status: 'skipped', lastError: 'The folder /srv/gone is not there.' }),
    scheduled('done', 'Archive the old logs', { at: iso(at(-2, 18)), status: 'started', sessionId: 'u-1', startedAt: iso(at(-2, 18)) }),
  ] };
  if (empty || variant === 'readonly') { routineList.routines = []; scheduledList.scheduled = []; }
  if (variant === 'readonly') index.features.routineEdits = false;
  if (variant === 'notes') {
    const gone = 'The folder /srv/gone is not there.';
    routineList.routines = [
      routine('retrying', 'Index the docs', { cron: '30 7 * * 1-5', lastRunAt: iso(now - 300_000), lastError: gone, retry: { nextAt: iso(now + 25 * 60_000) }, next: iso(at(1, 7, 30)) }),
      routine('stuck', 'Send the digest', { cron: '0 8 * * 1-5', lastRunAt: iso(now - 7_200_000), lastError: gone, next: iso(at(1, 8)) }),
      routine('skipper', 'Prune the branches', { cron: '0 3 * * *', skipped: { fireAt: iso(now - 3_600_000), reason: 'the last run was still going' }, next: iso(at(1, 3)) }),
      routine('busy', 'Rebuild the search index', { cron: '0 * * * *', running: true, lastRunAt: iso(now - 60_000), lastSessionId: 'run-3', next: iso(now + 3_600_000) }),
    ];
    scheduledList.scheduled = [
      scheduled('retry', 'Send the invoices', { at: iso(at(1, 10)), lastError: gone, retry: { nextAt: iso(now + 20 * 60_000) } }),
      scheduled('blank', 'Post the notes', { at: iso(at(2, 10)), problem: 'The prompt is empty.' }),
      scheduled('lost', 'Close the sprint', { at: iso(at(-1, 10)), status: 'started', sessionId: null, startedAt: iso(at(-1, 10)) }),
    ];
  }
  if (variant === 'long') routineList.routines = [routine('long', 'Collect every merged pull request from the last week, group them by area, and write the summary for the release notes', { cron: '0 17 * * 5', next: iso(at(monday, 17)) })];
  if (variant === 'problem') { routineList.problem = 'routines.json could not be read.'; scheduledList.problem = 'scheduled.json could not be read.'; }
  const writes = [];
  const send = (res, status, body) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  // Accept mode: the same lists the GET routes serve, changed the way the real server changes them.
  let made = 0;
  const kept = ['title', 'heading', 'cron', 'jitterSeconds', 'cwd', 'model', 'effort', 'mode', 'account', 'enabled'];
  const apply = (method, pathname, body, res) => {
    const [, , kind, id, action] = pathname.split('/');
    // Only these two lists change. Any other write (a chat's own POST, say) used to land here as a title-less scheduled row.
    if (kind !== 'routines' && kind !== 'scheduled') return send(res, 200, {});
    const list = kind === 'routines' ? routineList.routines : scheduledList.scheduled;
    const key = kind === 'routines' ? 'routine' : 'scheduled';
    const entry = list.find(e => e.id === id);
    if (method === 'POST' && !id) {
      const fresh = kind === 'routines'
        ? routine(`made-${++made}`, body.title, { enabled: true, ...pick(body, kept) })
        : scheduled(`made-${++made}`, body.title, { ...pick(body, ['at', 'cwd', 'model', 'effort', 'mode', 'group']), groupName: body.group === 'g1' ? 'Release' : undefined });
      list.push(fresh);
      return send(res, 200, { [key]: fresh });
    }
    if (!entry) return send(res, 404, { error: 'That is not here.' });
    if (method === 'DELETE') { list.splice(list.indexOf(entry), 1); return send(res, 200, { ok: true }); }
    if (method === 'PATCH') { Object.assign(entry, pick(body, [...kept, 'at', 'group'])); return send(res, 200, { [key]: entry }); }
    if (action === 'enabled') entry.enabled = body.enabled;
    if (action === 'run') Object.assign(entry, { lastRunAt: iso(now), lastSessionId: 'u-1' });
    if (action === 'cancel') entry.status = 'cancelled';
    if (action === 'start') Object.assign(entry, { status: 'started', sessionId: 'u-1', startedAt: iso(now) });
    return send(res, 200, action === 'run' || action === 'start' ? { sessionId: 'u-1', [key]: entry } : { [key]: entry });
  };
  const pick = (from, keys) => Object.fromEntries(keys.filter(k => k in from).map(k => [k, from[k]]));
  const stub = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', chunk => chunks.push(chunk));
    req.on('end', () => {
      const { pathname } = new URL(req.url, 'http://stub');
      if (pathname === '/login') return res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
      if (req.method !== 'GET') {
        let body = {};
        try { body = JSON.parse(Buffer.concat(chunks).toString() || '{}'); } catch { /* not JSON */ }
        writes.push({ method: req.method, pathname, body });
        // A refusal with a message and no `problems`, which both forms show as a notice after the last field.
        if (variant === 'notice') return send(res, 400, { error: 'The server could not save that right now.' });
        if (accept) return apply(req.method, pathname, body, res);
        return send(res, 400, { error: 'That could not be saved.', problems: pathname.includes('scheduled')
          ? { title: 'Give it a title.', cwd: 'That folder is not there.' } : { cron: 'Use five fields, such as 30 7 * * 1-5.', cwd: 'That folder is not there.' } });
      }
      if (pathname === '/__writes') return send(res, 200, writes);
      if (variant === 'failing' && (pathname === '/api/routines' || pathname === '/api/scheduled')) return send(res, 500, { error: 'boom' });
      if (variant === 'loading' && (pathname === '/api/routines' || pathname === '/api/scheduled')) {
        return void setTimeout(() => { if (!res.destroyed) send(res, 200, pathname === '/api/routines' ? routineList : scheduledList); }, 45_000).unref();
      }
      if (pathname === '/api/routines') return send(res, 200, routineList);
      if (/^\/api\/routines\/[\w-]+\/prompt$/.test(pathname)) return send(res, 200, { file: '/Users/me/.ghostshell/routines/weekly.md', text: 'Write the weekly report from the merged pull requests.\n', ours: true });
      if (pathname === '/api/scheduled') return send(res, 200, scheduledList);
      // The server's own scheduler, so the times under a typed schedule are the hours it names, as the real server gives them.
      if (pathname === '/api/schedule') {
        const q = new URL(req.url, 'http://stub').searchParams;
        const jitter = Number(q.get('jitter') || 0);
        try {
          if (!validJitter(jitter)) throw new Error(JITTER_PROBLEM);
          return send(res, 200, { next: upcoming(q.get('cron') ?? '', jitter, Date.now()), problem: null });
        } catch (e) { return send(res, 200, { next: [], problem: e.message }); }
      }
      if (pathname === '/api/folders') return send(res, 200, { folders: ['/Users/me', '/Users/me/Projects/site', '/Users/me/Projects/web'] });
      if (pathname === '/api/accounts') return send(res, 200, { accounts: [{ id: 'work', name: 'Work', active: true }, { id: 'home', name: 'Home' }] });
      if (pathname === '/api/pull-links') return send(res, 200, { links: {}, reading: false });
      return send(res, 200, pathname.startsWith('/api/archived') ? { archived: [] } : index);
    });
  });
  return { server: stub, writes };
}
