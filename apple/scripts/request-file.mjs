import fs from 'node:fs';

// The Debug app polls the request files, so a write in place can be read cut short. A whole file renamed over the old one never is
// (https://github.com/kulesy/ghostshell/issues/436).
export function writeWhole(file, text) {
  const temp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(temp, text);
  fs.renameSync(temp, file);
}
