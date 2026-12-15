import http from 'node:http';

// The Accounts and Passkeys states the Mac flow and the page's account sets both stage, one variant each so the other account shots keep their data.
// Variants: rows (no plan bars, so all four rows fit: out of usage, same account, failed and signed out), chrome (Chrome closed), rename (a rename the server refuses),
// loading (the list never answers), loadfail (it answers 500), passkeys (two passkeys and a remove that works), and listloading and listfail (the same two for the session list).
export const ACCOUNT_ROWS = ['Fix the flaky upload test', 'Write the release notes', 'Tidy the sidebar'].map((title, i) => ({ id: `account-state-${i}`, title, state: 'idle', sortAt: Date.now() - i * 60_000 }));
export const CHROME_CLOSED = 'Check Chrome is on Personal';
export const RENAME_REFUSED = 'That name is already used.';
export const LIST_FAILED = 'The session index is being rebuilt.';

export function accountsFor(variant, now = Date.now()) {
  const day = 86_400_000;
  const work = { id: 'work', name: 'Work' };
  const personal = { id: 'personal', name: 'Personal' };
  const limits = [{ kind: 'session', percent: 62, resetsAt: new Date(now + 95 * 60_000).toISOString(), severity: 'normal' }];
  const signedIn = (account, active, email, planType) => ({ ...account, stage: 'idle', signedOut: false, endsAt: now + 20 * day, email, planType, active, plan: { limits, at: now }, pinned: {}, chats: [] });
  const base = [signedIn(work, true, 'me@example.com', 'Max'), signedIn(personal, false, 'me@home.example', 'Pro')];
  if (variant === 'rows') {
    return { autoSwitch: true, waiting: false, accounts: [
      { ...base[0], out: { text: 'Resets at 3:00 pm' }, plan: undefined },
      { ...base[1], sameAs: 'work', endsAt: now + 3 * day, plan: undefined },
      { id: 'spare', name: 'Spare', stage: 'failed', problem: 'The sign-in page was closed before it finished.', signedOut: true, active: false, pinned: {}, chats: [] },
      { id: 'old', name: 'Old', stage: 'idle', signedOut: true, active: false, pinned: {}, chats: [] },
    ] };
  }
  if (variant === 'chrome') return { autoSwitch: true, waiting: false, chrome: { state: 'closed', to: personal }, accounts: base };
  return { autoSwitch: true, waiting: false, accounts: base };
}

// A server that serves the variant: the list, the plan, banners that carry the Chrome card, the passkeys and the routes a press reaches.
export async function startAccountsStub(variant) {
  const accounts = accountsFor(variant);
  let passkeys = [
    { id: 'pk-1', device: 'MacBook Pro, Safari', rpId: 'localhost', created: new Date(Date.now() - 40 * 86_400_000).toISOString(), used: new Date(Date.now() - 2 * 86_400_000).toISOString() },
    { id: 'pk-2', device: 'iPhone, Safari', rpId: 'localhost', created: new Date(Date.now() - 9 * 86_400_000).toISOString() },
  ];
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', chunk => chunks.push(chunk));
    req.on('end', () => {
      const { pathname } = new URL(req.url, 'http://stub');
      const send = (status, body) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
      if (pathname === '/login') return void res.writeHead(303, { Location: '/', 'Set-Cookie': 'capcom=stub; HttpOnly' }).end();
      if (pathname === '/api/accounts' || pathname === '/api/accounts/plan') {
        if (variant === 'loading') return;
        return send(variant === 'loadfail' ? 500 : 200, variant === 'loadfail' ? {} : accounts);
      }
      if (pathname === '/api/sessions' && variant === 'listloading') return;
      if (pathname === '/api/sessions' && variant === 'listfail') return send(500, { error: LIST_FAILED });
      if (pathname.endsWith('/rename')) return send(400, { error: RENAME_REFUSED });
      if (pathname === '/api/banners') return send(200, accounts.chrome ? { chrome: accounts.chrome } : {});
      if (pathname === '/api/passkeys') return send(200, { available: true, passkeys });
      if (pathname === '/api/passkeys/remove') {
        const { id } = JSON.parse(Buffer.concat(chunks).toString() || '{}');
        passkeys = passkeys.filter(p => p.id !== id);
        return send(200, { available: true, passkeys });
      }
      send(200, { ungrouped: ACCOUNT_ROWS, features: { sendReach: true, accountPins: true, accounts: true } });
    });
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return { address: `http://localhost:${server.address().port}`, rows: ACCOUNT_ROWS, stop: () => { server.closeAllConnections(); server.close(); } };
}
