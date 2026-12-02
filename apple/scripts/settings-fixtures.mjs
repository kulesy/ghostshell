import http from 'node:http';

// The /api/settings route for the Mac accounts flow and the page's settings sets, so both sides read the same answers.
// `mode` is ok, hold (a save waits for release()), refuse (a save is refused with a message) or loadfail (a load answers 500).
export function settingsFixture({ sendReach = 'family', mode = 'ok' } = {}) {
  const state = { sendReach, mode };
  let release = () => {};
  return {
    state,
    release: () => release(),
    handle(req, body, res) {
      const json = (status, out) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(out));
      if (req.method !== 'POST') return state.mode === 'loadfail' ? json(500, {}) : json(200, { sendReach: state.sendReach });
      if (state.mode === 'refuse') return json(400, { error: 'That choice is not allowed.' });
      const finish = () => { state.sendReach = JSON.parse(body || '{}').sendReach; json(200, { sendReach: state.sendReach }); };
      if (state.mode === 'hold') release = finish;
      else finish();
    },
  };
}

// A server for the page's settings sets: a list with no sessions, and the settings route above.
export async function startSettingsStub(mode, sendReach) {
  const settings = settingsFixture({ mode, sendReach });
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', chunk => chunks.push(chunk));
    req.on('end', () => {
      const { pathname } = new URL(req.url, 'http://stub');
      if (pathname === '/login') return void res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
      if (pathname === '/api/settings') return settings.handle(req, Buffer.concat(chunks).toString(), res);
      res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify({ ungrouped: [] }));
    });
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return { address: `http://localhost:${server.address().port}`, stop: () => { server.closeAllConnections(); server.close(); } };
}
