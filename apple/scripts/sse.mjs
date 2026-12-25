// Opens a stub's event stream with the keep-alive the real server sends every 20 seconds (server.mjs).
// NOTE: [26 Dec 2026] EK - The apps drop a stream that is silent for 65 seconds and open it again, and a stub then sends its first frames
// again, such as a stopped terminal run as running. See https://github.com/kulesy/ghostshell/issues/164.
export function openEvents(res) {
  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' });
  const beat = setInterval(() => res.destroyed || res.write(': keep-alive\n\n'), 20_000).unref();
  res.on('close', () => clearInterval(beat));
}
