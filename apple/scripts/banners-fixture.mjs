// What the Mac's accounts flow serves at first: the login, update, out-of-usage, auto-switch and Chrome banners together.
export function bannersFixture() {
  const now = Date.now();
  const work = { id: 'work', name: 'Work' };
  const personal = { id: 'personal', name: 'Personal' };
  const changes = [['Add a context meter', 1], ['Fix the sidebar jump', 2], ['Show the plan bars', 3]].map(([title, n]) => ({ title, url: `https://github.com/kulesy/ghostshell/pull/${n}` }));
  return {
    login: { visible: true, signedOut: false, endsAt: now + 3 * 86_400_000, stage: 'idle', account: 'Personal', accountId: 'personal' },
    update: { show: true, kind: 'update', stage: 'idle', count: 7, restart: true, busy: 2, force: true, blocked: '', changes },
    accounts: { out: { name: 'Work', text: 'Resets at 3:00 pm', at: now, to: personal }, auto: { at: now, from: work, to: personal } },
    chrome: { state: 'elsewhere', to: personal, on: work, email: 'me@example.com' },
  };
}
