// NOTE: [26 Dec 2026] EK - Sends the real server's 20 second keep-alive (server.mjs). The apps reopen a stream silent for 65 seconds,
// and a stub then replays its first frames, such as a stopped terminal run as running. See https://github.com/kulesy/ghostshell/issues/164.
export function openEvents(res) {
  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' });
  const beat = setInterval(() => res.destroyed || res.write(': keep-alive\n\n'), 20_000).unref();
  res.on('close', () => clearInterval(beat));
}
