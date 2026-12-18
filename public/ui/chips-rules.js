// What the Chips page and its tab in the sidebar say and group, as rules that need no page, so node can test them.
// A chip is a task a session suggested and the owner has not started or dismissed.

export const CHIPS_HASH = '#/chips';

// A server that cannot say has no Chips page, so the tab and the page stay out of sight.
export const supportsChips = ix => !!ix?.features?.chips;

export const chipCount = ix => (Number.isInteger(ix?.chipCount) && ix.chipCount > 0 ? ix.chipCount : 0);

export const GONE_WORDS = 'Chat no longer on this Mac';

// Chips of the chats this Mac no longer has stand together in one group, since the chat they came from can no longer be told apart or opened.
const GONE = '\0gone';

// The chips in groups by the session that made them, the group with the newest chip first and each group's chips newest first. A chip with no time sorts last.
export function groupChips(chips) {
  const groups = new Map();
  for (const chip of chips) {
    const key = chip.makerGone ? GONE : chip.sessionId;
    if (!groups.has(key)) groups.set(key, { key, id: chip.makerGone ? null : chip.sessionId, title: chip.makerGone ? GONE_WORDS : chip.makerTitle || 'Untitled', gone: !!chip.makerGone, chips: [] });
    groups.get(key).chips.push(chip);
  }
  const newest = group => group.chips[0].at ?? 0;
  for (const group of groups.values()) group.chips.sort((a, b) => (b.at ?? 0) - (a.at ?? 0));
  return [...groups.values()].sort((a, b) => newest(b) - newest(a));
}

// How long ago a chip was made, in a few words: "just now", "12 min ago", "5 h ago", "55 days ago" and then months. A chip with no time says nothing.
export function ageWords(at, now = Date.now()) {
  if (!Number.isFinite(at)) return '';
  const minutes = Math.max(0, Math.floor((now - at) / 60_000));
  if (minutes < 1) return 'just now';
  if (minutes < 60) return `${minutes} min ago`;
  if (minutes < 1440) return `${Math.floor(minutes / 60)} h ago`;
  const days = Math.floor(minutes / 1440);
  if (days < 100) return days === 1 ? '1 day ago' : `${days} days ago`;
  const months = Math.floor(days / 30);
  return `${months} months ago`;
}

export const countWords = n => (n === 1 ? '1 chip waiting' : `${n} chips waiting`);

// The server words where a chip opens from the chat it was made in, as "this session". On this page that chat is the group's heading, so it is "its chat".
export const opensWords = text => (text || '').replace(/\bthis session\b/g, 'its chat');
