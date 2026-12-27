// How often a widget's data_source is fetched, as rules that need no page, so node can test them. The server reads the interval from here too.
export const EVERY_SECONDS = { fallback: 60, min: 30, max: 3600 };
// An answer that is an error, or says it is settling, is asked again this soon. The server keeps such an answer no longer.
export const RETRY_SECONDS = 10;

export function everySeconds(source) {
  const asked = source?.every_seconds;
  if (!Number.isFinite(asked)) return EVERY_SECONDS.fallback;
  return Math.min(EVERY_SECONDS.max, Math.max(EVERY_SECONDS.min, Math.round(asked)));
}

// Asks at once, and again `everyMs` after each answer, sooner after an error or a settling one, while the document shows. `ask` answers { data, at } or { error } and may
// reject, and `send` takes what it said. Returns the function that stops it.
export function startFeed({ ask, send, everyMs, doc = document, wait = setTimeout, clear = clearTimeout }) {
  let timer = null;
  let busy = false;
  let stopped = false;
  const hidden = () => doc.visibilityState === 'hidden';
  const poll = async () => {
    clear(timer);
    if (stopped || busy || hidden()) return;
    busy = true;
    let got;
    try { got = await ask(); } catch (err) { got = { error: err.message }; }
    busy = false;
    if (stopped) return;
    send(got);
    if (!hidden()) timer = wait(poll, got.error || got.settling ? RETRY_SECONDS * 1000 : everyMs);
  };
  const turned = () => { if (hidden()) clear(timer); else poll(); };
  doc.addEventListener('visibilitychange', turned);
  poll();
  return () => {
    stopped = true;
    clear(timer);
    doc.removeEventListener('visibilitychange', turned);
  };
}
