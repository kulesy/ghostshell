// The sessions that would lose something if the server went now, kept in a file so that the next start, after a restart or a crash,
// can tell each one to carry on. See docs/always-on.md "Restart the service".
import fs from 'node:fs';
import { jobList } from './notices.mjs';

export const RESUME_FILE = 'resume.json';
export const RESUME_NOTE = 'GhostShell restarted, which ended this session\'s process. Its background jobs (watchers, background shells and agents) and scheduled wakeups are gone. '
  + 'Check where you were and carry on, and start again any of them you still need.';
export const restartNote = jobs => (jobs.length ? `${RESUME_NOTE}\nThe background job${jobs.length === 1 ? ' it lost was' : 's it lost were'}:\n${jobList(jobs)}` : RESUME_NOTE);

const MAX_LISTED = 500;
const MAX_JOBS = 100;
const isId = id => typeof id === 'string' && id.length <= 200 && /^[\w-]+$/.test(id);

// When the ScheduleWakeup call among an assistant message's blocks is due, 0 when it ends the loop, or null when there is none to go by.
// NOTE: [29 Dec 2026] EK - ScheduleWakeup, its input and its 60 to 3600 second clamp are the CLI's own. If they change, a session waiting on a wakeup is missed.
export function wakeIn(content, now = Date.now()) {
  let at = null;
  for (const block of Array.isArray(content) ? content : []) {
    if (block?.type !== 'tool_use' || block.name !== 'ScheduleWakeup') continue;
    const delay = Number(block.input?.delaySeconds);
    if (block.input?.stop === true) at = 0;
    else if (Number.isFinite(delay)) at = now + Math.min(3600, Math.max(60, delay)) * 1000;
  }
  return at;
}

// Writes the list, each session with what its background jobs are, whenever it changes. A list that cannot be written is logged, as
// the chats matter more than the file.
export function keepList(file) {
  let last = null;
  return sessions => {
    const next = JSON.stringify(sessions);
    if (next === last) return;
    try {
      const temp = `${file}.${process.pid}.tmp`;
      fs.writeFileSync(temp, next, { mode: 0o600 });
      fs.renameSync(temp, file);
      last = next;
    } catch (e) {
      console.error(`Could not write ${file}: ${e.message}`);
    }
  };
}

// An entry written before jobs were listed is the session's id alone.
const entryOf = e => (typeof e === 'string' ? { id: e, jobs: [] } : { id: e?.id, jobs: Array.isArray(e?.jobs) ? e.jobs.filter(j => typeof j === 'string').slice(0, MAX_JOBS) : [] });

// The list the last process left, which is removed so that each session is told once.
export function takeList(file) {
  let list;
  try {
    const text = fs.readFileSync(file, 'utf8');
    fs.unlinkSync(file);
    list = JSON.parse(text);
  } catch (e) {
    if (e.code !== 'ENOENT') console.error(`Could not read ${file}: ${e.message}`);
    return [];
  }
  return Array.isArray(list) ? list.map(entryOf).filter(e => isId(e.id)).slice(0, MAX_LISTED) : [];
}
