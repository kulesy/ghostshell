// The sidebar banner states the page and the Mac both stage on their own, one banner each, so the shots of the banners together keep their data.
// `/api/banners` answers the object `bannerState(name)` returns. The names are the page sets' and the Mac flow's.
export const BANNER_STATES = {
  signedout: { text: 'Work is signed out' },
  waiting: { text: 'Approve the sign-in page in the browser on the Mac.' },
  failed: { text: 'The sign-in page was closed before it finished.' },
  blocked: { text: 'Waiting for the quiet window to end at 09:45.' },
  updating: { text: 'Updating.' },
};

export function bannerState(name) {
  const login = { visible: true, signedOut: true, stage: 'idle', account: 'Work', accountId: 'work' };
  const changes = [['Add a context meter', 1], ['Fix the sidebar jump', 2]].map(([title, n]) => ({ title, url: `https://github.com/kulesy/ghostshell/pull/${n}` }));
  const update = { show: true, kind: 'update', stage: 'idle', count: 7, restart: true, busy: 0, force: false, blocked: '', changes };
  if (name === 'signedout') return { login };
  if (name === 'waiting') return { login: { ...login, stage: 'waiting' } };
  if (name === 'failed') return { login: { ...login, stage: 'failed', problem: BANNER_STATES.failed.text } };
  if (name === 'blocked') return { update: { ...update, blocked: BANNER_STATES.blocked.text } };
  if (name === 'updating') return { update: { ...update, stage: 'updating' } };
  throw new Error(`No banner state ${name}.`);
}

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
