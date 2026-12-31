// The MCP servers the page and the Mac both show in the context popover, so the shots of the section keep their data. A chat in `idle` has no process.
// Reloading `notes` answers after `HOLD_MS`, so its row stays on Reloading long enough to shoot, and reloading `calendar` is refused with the list as it stands.
export const HOLD_MS = 8000;

const SERVERS = [
  { name: 'notes', status: 'connected', scope: 'user', error: null, reloadable: true },
  { name: 'tracker', status: 'failed', scope: 'project', error: 'Could not start the server.', reloadable: true },
  { name: 'docs', status: 'pending', scope: 'user', error: null, reloadable: true },
  { name: 'calendar', status: 'needs-auth', scope: 'user', error: null, reloadable: true },
  { name: 'archive', status: 'disabled', scope: 'project', error: null, reloadable: false },
];

// `{ status, body, after }`, or undefined for a path that is not an MCP route.
export function mcpAnswer(pathname, body, idle = []) {
  const [, id, route] = /^\/api\/sessions\/([^/]+)\/(mcp|mcp-reload)$/.exec(pathname) ?? [];
  if (!route) return undefined;
  if (idle.includes(id)) return { status: 200, body: { running: false, servers: [] } };
  if (route === 'mcp') return { status: 200, body: { running: true, servers: SERVERS } };
  const { name } = JSON.parse(body.toString() || '{}');
  if (name === 'notes') return { status: 200, body: { running: true, servers: SERVERS }, after: HOLD_MS };
  return { status: 502, body: { error: `Could not reload ${name}.`, running: true, servers: SERVERS } };
}

// Sends an answer from `mcpAnswer`, late when it says so.
export const sendMcp = (res, { status, body, after = 0 }) => setTimeout(() => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body)), after);
