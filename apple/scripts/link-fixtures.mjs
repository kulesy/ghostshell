// The pull request and issue links of one reply, and what the server says of each, so the page and the Mac draw the same badges.
// The last link is one the server knows nothing of: it is left out of the answer, as the real server leaves out an address gh cannot show.
const REPO = 'kulesy/ghostshell';
const pull = (number, title, state, extra = {}) => ({ kind: 'pull', url: `https://github.com/${REPO}/pull/${number}`, title, repo: REPO, number, state, mine: true, asked: false,
  requested: 0, review: 'none', checks: 'none', conflicts: false, clean: false, threads: 0, ...extra });
const issue = (number, title, state, reason = null) => ({ kind: 'issue', url: `https://github.com/${REPO}/issues/${number}`, title, repo: REPO, number, state, reason });

export const LINKS = [
  pull(101, 'Retry the upload', 'merged', { review: 'approved', checks: 'passing' }),
  pull(102, 'Wait for the server', 'open', { review: 'required', checks: 'running' }),
  pull(103, 'Draft the release notes', 'draft'),
  pull(104, 'Drop the old reader', 'closed', { review: 'changes', checks: 'failing' }),
  issue(105, 'Upload times out on a slow network', 'open'),
  issue(106, 'Long chats open slowly', 'closed', 'completed'),
];
const UNKNOWN = `https://github.com/${REPO}/pull/107`;

const link = (title, url) => `[${title}](${url})`;
const [merged, open, draft, closed, issueOpen, issueDone] = LINKS.map(l => link(l.title, l.url));

export const LINK_REPLY = `Here is where each one stands:

- ${merged} is merged.
- ${open} is open.
- ${draft} is still a draft.
- ${closed} was closed.
- ${issueOpen} is open.
- ${issueDone} was fixed.
- ${link('Rename the shell', UNKNOWN)} is one the server cannot read.

${merged} is the one that fixes the retry, so look at it before the others.`;

// `{ links, settling }` for GET /api/links?url=a&url=b, or undefined for another path.
export function linksAnswer(pathname, searchParams) {
  if (pathname !== '/api/links') return undefined;
  const asked = searchParams.getAll('url');
  return { links: Object.fromEntries(LINKS.filter(l => asked.includes(l.url)).map(l => [l.url, l])), settling: false };
}
