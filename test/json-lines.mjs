import fs from 'node:fs';

// The entries in a log a stub writes one JSON line at a time. A read can land while a line is half written,
// so text after the last newline is left for the next read. https://github.com/kulesy/ghostshell/issues/406
export const jsonLines = file => fs.readFileSync(file, 'utf8').split('\n').slice(0, -1).filter(Boolean).map(line => JSON.parse(line));
