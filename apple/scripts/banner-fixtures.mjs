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
