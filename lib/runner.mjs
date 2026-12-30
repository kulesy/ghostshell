// One headless `claude -p` process per open chat, spoken to in stream-json. The session file stays the
// record of what was said; this layer adds only what the file cannot hold: streaming text, approvals and state.
import { spawn } from 'node:child_process';
import readline from 'node:readline';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import { jobList, label } from './notices.mjs';
import { toolSummary } from './transcripts.mjs';
import { ACCOUNT_WRITE_NAMES, GROUP_READ_NAMES, LAYOUT_READ_NAMES, LAYOUT_WRITE_NAMES, MOVE_NAME, NEST_NAME, SERVER, SUB_READ_NAMES, SEND_NAME, TOOL_NAMES, TREE_WRITE_NAMES, UNNEST_NAME, accountWriteSummary, handleMcp, layoutWriteSummary } from './tools.mjs';
import { nestApproval } from './nest-tool.mjs';
import { inChipFamily, inOwnTree, inReach, sendSummary, sessionMessage } from './subs.mjs';
import { createWork } from './work.mjs';
import { blockedError } from './account-rule.mjs';
import { remember, tidy, tidyModels } from './commands.mjs';
import { wakeIn } from './resume.mjs';

// Every Chrome action asks first, even ones the user's own settings already allow, so each one reaches Capcom. Bypass answers
// them without a card; the rule stays on there so a switch to a stricter mode applies at once, with no restart.
// NOTE: [15 Oct 2026] EK - The rule beats the permission mode, so Chrome asks in Bypass and Auto too. Checked on CLI 2.1.300.
const CHROME_ASK = 'mcp__claude-in-chrome';
// NOTE: [18 Oct 2026] EK - Desktop's Claude_in_Chrome id is left out here, as no chat Capcom runs can load that server (CLI 2.1.302).
// If one ever can, an allow rule or Always allow lets its Chrome actions run unasked. See docs/adr/20261015-claude-in-chrome-on-by-default.md.
const CHROME_TOOL = 'mcp__claude-in-chrome__';
const isChrome = name => typeof name === 'string' && name.startsWith(CHROME_TOOL);

// A group's chat reads its members' transcripts without a card, so text in one could steer it. These ask every time, in Bypass and Auto as well,
// so it cannot start a session, edit a file or message another session until the owner says so.
// NOTE: [16 Nov 2026] EK - Bash and Monitor are left off at the owner's choice, so a group chat runs commands under its permission mode like any chat,
// and in Bypass a member's transcript could steer it into running one with no card. See docs/adr/20261023-a-session-for-each-group.md (amended 2026-11-16).
// NOTE: [23 Oct 2026] EK - An ask rule naming an mcp__capcom__ tool or a built-in one (plain "Bash" and "Bash(*)" both work) still sends a can_use_tool request
// in Bypass and Auto, with no permission_suggestions, and a subagent's call reaches Capcom too. Without the rule each runs unasked in Bypass, and Monitor,
// which runs a shell command, is not covered by the Bash rule (checked on CLI 2.1.309). Read is not asked about.
// What every chat with other sessions to reach asks about: it sends a message to any session or archives, renames or moves one. A message makes another
// session act, possibly one in Bypass, and a chat reads transcripts without asking, so text in one could steer it. The owner chose to let a send, a rename
// or a move within the caller's own tree go without a card, and a send also to the session that made the caller's chip, the one that chip opened under and
// the maker's family root (see inChipFamily in lib/subs.mjs). The owner's setting can widen a send to the caller's project or to any session, up to 10 sends with
// no card until the owner next writes to the sender (see inReach). A send that asks does not block the CLI: it is denied at once and queued, see QUEUED.
// A switch or a pin runs work on a subscription the owner chose, so those ask every time too.
// A nest grants reads and a family's no-card sends, so nest_session asks in every chat and its call writes only with the approval of the card it was shown for.
const SESSION_ASKS = [SEND_NAME, ...LAYOUT_WRITE_NAMES, ...ACCOUNT_WRITE_NAMES];
const GROUP_ASKS = [...SESSION_ASKS, 'Write', 'Edit', 'NotebookEdit', 'SendMessage'];
const askRules = ({ chrome, group, subs }) => [chrome && CHROME_ASK, ...(group ? GROUP_ASKS : subs ? SESSION_ASKS : [])].filter(Boolean);
// Chrome and what a chat asks about before every action: Always allow would keep no rule for them, so the card does not offer it.
const alwaysAsked = (tool, group) => isChrome(tool) || SESSION_ASKS.includes(tool) || (group && GROUP_ASKS.includes(tool));
// A group's or section's chat has no tree, so each of its sends and writes asks. See docs/adr/20261023-roll-sub-session-status-up.md (amended 2026-10-29)
// and docs/adr/20261028-layout-tools-for-sessions.md (amended 2026-10-30).
// A move that would change the session's account or its project asks, since a group's pin picks the subscription it runs on. A context with no answer for it leaves the move be.
// A take out asks on the same grounds, and on any answer but a plain no.
const staysInTree = (chat, r) => {
  if (chat.group || !chat.subs || !(r.tool_name === SEND_NAME || TREE_WRITE_NAMES.includes(r.tool_name))) return false;
  const subs = chat.subs(chat.id);
  const send = r.tool_name === SEND_NAME;
  const groups = chat.groups?.() ?? [];
  const near = inOwnTree(subs, r.input?.session_id, { self: !send }) || (send && inChipFamily(subs, groups, r.input?.session_id));
  // A move into another project asks too, or a chip session could move itself beside its maker and then send to it with no card.
  const moves = r.tool_name === MOVE_NAME && (subs.moveAccount?.(r.input?.session_id, r.input?.group)?.changes || subs.moveProject?.(r.input?.session_id, r.input?.group)?.changes);
  let unnests = false;
  if (r.tool_name === UNNEST_NAME) {
    try { unnests = subs.unnestChange?.(r.input?.session_id)?.changes !== false; } catch { unnests = true; }
  }
  if (send && !near) return reaches(subs, groups, r.input?.session_id);
  return near && !moves && !unnests;
};

// Whether the owner's setting lets a send outside the family go with no card, counted against the sender's limit. The setting and the count live in the server's
// context and no tool sees them. A context without them, or one that throws, leaves the send to ask.
const reaches = (subs, groups, target) => {
  try {
    return inReach(subs, groups, subs.reach?.(), target) && subs.takeSend?.() === true;
  } catch {
    return false;
  }
};

// What the CLI is told when a send asks for a card. The call is denied at once so the turn goes on, and the card holds the message in memory until the owner answers.
const QUEUED = 'Pending approval: this message is queued and NOT delivered yet. Do not send it again. If the owner approves it is delivered, and if they deny it is dropped; '
  + 'a GhostShell note in this chat will say which. It is held in memory only, so a GhostShell restart before they answer drops it with no note.';

const chats = new Map();
// Told when a turn begins or ends, as { id, kind: 'start' | 'end' | 'failed', at }. It is a callback and no chat listener, because a
// listener standing on every chat would keep each one past sweep(), which stops the chats nobody listens to.
let hearTurns = null;
export const onTurn = fn => { hearTurns = fn; };
// Told with the account id when a chat's reply says Claude is signed out, so the server can check that login without waiting for its next look.
let hearAuthFailure = null;
export const onAuthFailure = fn => { hearAuthFailure = fn; };
// The account a chat's next process starts under, as { id, env, blocked, prepare }, asked of the chat each time. `blocked` says why it cannot start
// (see lib/account-rule.mjs), and `prepare` brings an added account's folder up to date. The server sets it, and the environment as found is the first account.
// It runs on every retire check, so it reads the stores and no deeper.
let accountsFor = () => ({ id: 'main', env: process.env });
export const useAccounts = fn => { accountsFor = fn; };
// What the chat needs to know of an account's usage: whether it is out, whether it can take work, and its name for the note a chat is told. The server sets it.
let usage = { isOut: () => false, isUsable: () => true, nameOf: id => id };
export const useUsage = facts => { usage = facts; };
// Told when a turn ends out of usage, as (account id, the CLI's words, the chat), and with (account id, null, the chat) when a turn ends without an error.
let hearUsage = null;
export const onUsage = fn => { hearUsage = fn; };
// Told whenever what resumable() lists may have changed.
let hearBusy = null;
export const onBusy = fn => { hearBusy = fn; };
// Keeps messages while a restart waits, see lib/held.mjs. The server sets it.
let kept = { hold: () => false, has: () => false, shown: () => [] };
export const useHeld = store => { kept = store; };
// How long a process of another account must be quiet before it is stopped. Tests shorten it.
let quietMs = 15_000;
export const retireWhenQuietFor = ms => { quietMs = ms; };
// NOTE: [2 Nov 2026] EK - A spent plan limit is an assistant message with error 'rate_limit' whose text opens with one of these. A transient 429 or an overloaded
// reply says rate_limit with other words and must not count (checked on CLI 2.1.316).
const OUT_OF_USAGE = ["You've hit your", "You've reached your", "You're out of usage credits", "You're out of extra usage"];
const outOfUsage = text => OUT_OF_USAGE.some(phrase => text.replace(/\u2019/g, "'").startsWith(phrase));
const RESULT_ERRORS = {
  error_max_turns: 'Claude hit the limit on turns for one request.',
  error_during_execution: 'The turn ended with an error.',
};
const rid = () => crypto.randomUUID();

// What a chat is told when its process was swapped for one of another account that is not out of usage, with its background jobs cut. A job's description is text the
// CLI took from the model, so it is flattened and cut, and sessionMessage keeps it from closing the tag.
const jobName = t => t.description || t.type || 'a background job';
const movedNote = ({ from, to, out, jobs, wake }) => {
  const name = id => label(usage.nameOf(id) || id, 40);
  const cut = jobs.length
    ? ` ${jobs.length === 1 ? 'Its background job was' : 'Its background jobs were'} stopped by the move:\n${jobList(jobs)}\n${jobs.length === 1 ? 'Start it again if it is still needed.' : 'Start again any that are still needed.'}`
    : '';
  return `This session moved from ${name(from)} to ${name(to)}${out ? `, because ${name(from)} is out of usage` : ''}.${cut}`
    + (wake ? `${jobs.length ? '\n' : ' '}The wakeup it scheduled was cancelled by the move. Schedule it again if it is still needed.` : '');
};

class Chat {
  // A group's chat also has `group`, the callbacks its tools reach the group through, `instructions`, its standing instructions as text or a
  // function that gives them, and `fresh`, a function that says whether the CLI has no transcript of this session yet. Every chat may have
  // `subs`, a function that gives the callbacks its tools reach other sessions through for a session id, asked at each call since a new chat's id changes.
  // A group's chat sends with them, and any other chat reads its sub sessions with them as well.
  // Every chat has `groups`, a function that lists the groups as { id, name }, for a chip that names one.
  // `accounts` lists the accounts as { id, name }, so spawn_task can name one. `upfront` is the account a new chat starts on, resolved before it has an id.
  // `remote` is the Remote Control switch and `name` a function that gives the title claude.ai lists the chat under.
  constructor({ id, cwd, mode, model, shownModel, effort, fast, remote = false, name = null, resume, claude, chrome = true, chips, forms, group = null, instructions = null, fresh = null, subs = null, groups = null, accounts = null, upfront = null }) {
    Object.assign(this, { id, cwd, mode, model, shownModel, effort, fast, resume, claude, chrome, chips, forms, group, instructions, fresh, subs, groups, accounts, upfront });
    this.proc = null;
    this.state = 'idle';
    this.pending = new Map();
    // What each nest card was made from, by request id, and the key of each one the owner allowed, by tool use id, until its call spends it. Neither goes to the page.
    this.nestKeys = new Map();
    this.nests = new Map();
    this.holds = new Map();
    // What status() says of Remote Control. `linked` is whether this process has connected, and `asked` tells a reply to an old request from the latest.
    this.remote = !!remote;
    this.name = name;
    this.link = { on: this.remote, state: this.remote ? 'connecting' : 'off', error: '' };
    this.linked = false;
    this.asked = 0;
    this.stopping = null;
    // MCP servers a failed reload switched off. Kept across process restarts, because the off is saved in .claude.json.
    this.leftOff = new Set();
    // The background jobs the CLI holds, as { id, type, description }. `jobs` is how many.
    this.tasks = [];
    // Set when a move cut background jobs or a wakeup still to come, until the next message tells the chat so.
    this.cut = null;
    // When the wakeup this chat scheduled is due, or 0. It dies with the process.
    this.wakeAt = 0;
    this.replies = new Map();
    this.events = [];
    this.seq = 0;
    this.listeners = new Set();
    this.live = '';
    this.work = createWork(cwd);
    this.lastError = '';
    this.interrupted = false;
    this.stderr = '';
    this.lastActive = Date.now();
    this.account = null;
    this.outText = '';
    this.onSession = null;
    this.onFastRefused = null;
    this.turnStartedAt = 0;
    this.fastSaid = null;
    this.commands = null;
    this.models = null;
  }

  emit(type, data = {}) {
    const ev = { seq: ++this.seq, type, data };
    this.events.push(ev);
    if (this.events.length > 2000) this.events.splice(0, 500);
    for (const fn of this.listeners) fn(ev);
  }

  setState(state) {
    if (this.state === state) return;
    const was = this.state;
    this.state = state;
    if (was === 'idle' || state === 'idle') this.busyChanged();
    if (was === 'idle') {
      this.turnStartedAt = Date.now();
      this.outText = '';
      this.turned('start', this.turnStartedAt);
      this.relay(this.work.begin());
    }
    if (state === 'idle') {
      this.work.end();
      this.turned('end');
    }
    this.emit('state', { state });
    // A page that takes this for the end of the turn has cleared its work by now, and then hears that the chat still needs the owner.
    if (state === 'idle' && this.pending.size) this.emit('state', { state: 'waiting' });
  }

  // A list that cannot be kept must not break the chat.
  busyChanged() {
    try {
      hearBusy?.();
    } catch (e) {
      console.error(`Could not record that ${this.id} changed: ${e.message}`);
    }
  }

  // The cards that hold the turn. A queued send holds nothing, as the CLI was answered for it.
  holding() {
    return [...this.pending.values()].filter(p => !p.queued).length;
  }

  // The state the sidebar and the Mac app show: a chat with any card open needs the owner, whether the card holds the turn or is a queued send.
  // The state events carry the real state, which the page's working indicators follow.
  shown() {
    return this.pending.size ? 'waiting' : this.state;
  }

  get jobs() { return this.tasks.length; }

  // The account this chat's next process starts on. A chat still under its temporary id has none to look up, so it uses the one resolved for it.
  wanted() {
    return this.upfront && this.id.startsWith('new-') ? this.upfront : accountsFor(this);
  }

  awaitsAnswer() {
    return [...this.holds.values()].some(h => h.holdId);
  }

  // A process of another account than the one its chat wants is stopped once it has nothing running: no turn, no approval, no background job, no wakeup still to come.
  // NOTE: [2 Nov 2026] EK - It waits until the process has been quiet for quietMs, because the CLI can start a turn of its own just after going idle: the notice
  // of a job that ended, or a message sent mid-turn after the last tool call. Stopping at once would cut that turn.
  // `now` skips the wait, for a chat about to be sent a message. It also cuts a background job when the process's account is out of usage and the wanted one is
  // not, because the job's process answers every message with the same error and would never end by itself.
  retire(now = false) {
    if (!this.proc?.stdin.writable || this.state !== 'idle' || this.holding()) return;
    // Held messages end with the process, so one the owner can still answer keeps it. The owner's own message does not wait for that.
    if (!now && this.awaitsAnswer()) return;
    const want = this.wanted();
    if (this.account === want.id && !want.blocked) return;
    const cut = now && this.jobs && !want.blocked && usage.isOut(this.account) && usage.isUsable(want.id);
    if (this.jobs && !cut) return;
    // A wakeup dies with the process, so a stop no message asked for waits until it has fired. A message moves the chat anyway and tells it the wakeup is gone,
    // and so does a move off a spent account, where the wakeup would fail.
    const wake = this.wakeAt > Date.now();
    const spent = wake && !want.blocked && usage.isOut(this.account) && usage.isUsable(want.id);
    if (wake && !now && !spent) return;
    const wait = this.lastActive + quietMs - Date.now();
    clearTimeout(this.retireTimer);
    if (cut || wake) this.cut = { from: this.account, to: want.id, out: usage.isOut(this.account), jobs: cut ? this.tasks.map(jobName) : [], wake };
    if (now || wait <= 0) {
      // A process holding a wakeup may outlive its input as one holding a job does, so it is signalled at once too.
      this.stop(cut || wake);
      // No message may come to carry the note, so the chat is sent one, as the server does for a chat that spills to another account.
      if (spent && !now) {
        try { this.send('Continue.'); } catch (e) { console.error(`Could not tell ${this.id} its wakeup was cancelled: ${e.message}`); }
      }
      return;
    }
    this.retireTimer = setTimeout(() => this.retire(), wait);
    this.retireTimer.unref();
  }

  // A new chat has no session id until the CLI names it, and startChat reports its first turn then.
  turned(kind, at = Date.now()) {
    if (!this.id.startsWith('new-')) hearTurns?.({ id: this.id, kind, at });
  }

  endTurn(data) {
    this.emit('turn-end', data);
    if (data.error) this.turned('failed');
  }

  relay(events) {
    for (const [type, data] of events) this.emit(type, data);
  }

  // NOTE: [8 Nov 2026] EK - The Swift app decodes this object in apple/GhostShellKit/Sources/GhostShellKit/Endpoints/Chat.swift, which names this method in turn. Decoding is lenient, so a renamed field is dropped there with no error.
  status() {
    return { state: this.shown(), running: !!this.proc, account: this.account, mode: this.mode, model: this.model, shownModel: this.shownModel, effort: this.effort, fast: this.fastSaid ?? !!this.fast, chrome: this.chrome, live: this.live, think: this.work.thought(), work: this.work.snapshot(), lastError: this.lastError, pending: [...this.pending.values()], holds: [...this.holds.values()], remote: this.link, jobs: this.jobs, held: kept.shown(this.id) };
  }

  hearRemote(state, error = '') {
    const { link } = this;
    if (link.on === this.remote && link.state === state && link.error === error) return;
    this.link = { on: this.remote, state, error };
    this.emit('remote', this.link);
  }

  // The reply to remote_control holds links that open the chat on claude.ai, so nothing but an error is read from it, and it is never kept or logged.
  linkRemote() {
    const proc = this.proc;
    const asked = ++this.asked;
    const onReply = reply => {
      if (this.proc !== proc || asked !== this.asked || reply.subtype !== 'error') return;
      // No reply in time says nothing about a chat that has connected since.
      if (reply.unanswered && this.link.state !== 'connecting') return;
      this.hearRemote('failed', String(reply.error || 'Claude refused Remote Control.').slice(0, 300));
    };
    this.request({ subtype: 'remote_control', enabled: true, name: this.name?.() || 'GhostShell' }, undefined, { onReply });
  }

  // Switching on starts a process when none runs, and throws as start() does when it cannot. `name` replaces the one the chat had.
  setRemote(on, name = this.name) {
    const was = this.remote;
    if (!on && !was) return;
    this.name = name;
    if (on && was && this.link.state === 'connected') return;
    this.remote = on;
    this.lastActive = Date.now();
    if (!on) {
      const proc = this.proc;
      const asked = ++this.asked;
      this.hearRemote('off');
      if (!proc?.stdin.writable) return;
      // A process that will not disconnect is stopped, so off always means off.
      const onReply = reply => { if (this.proc === proc && asked === this.asked && reply.subtype === 'error') this.stop(); };
      this.request({ subtype: 'remote_control', enabled: false }, undefined, { onReply });
      return;
    }
    this.hearRemote('connecting');
    if (this.proc?.stdin.writable) return this.linkRemote();
    try {
      this.start();
    } catch (e) {
      this.remote = was;
      this.hearRemote(was ? 'failed' : 'off', was ? e.message : '');
      throw e;
    }
  }

  // Any state the CLI names that is not known to be connected or lost counts as still connecting.
  bridge(m) {
    if (!this.remote) return;
    if (m.state === 'ready' || m.state === 'connected') {
      this.linked = true;
      this.hearRemote('connected');
    } else if (m.state === 'failed' || m.state === 'disconnected') {
      this.hearRemote('failed', typeof m.detail === 'string' && m.detail ? m.detail.slice(0, 300) : `Remote Control ${m.state === 'failed' ? 'failed' : 'disconnected'}.`);
    } else this.hearRemote('connecting');
  }

  // The CLI can report fast mode off while the pick holds, as for a model that cannot take it, so the status shows a report when there is one.
  hearFast(said) {
    const was = this.fastSaid ?? !!this.fast;
    this.fastSaid = said;
    const now = said ?? !!this.fast;
    if (now !== was) this.emit('fast', { fast: now });
  }

  // NOTE: [22 Oct 2026] EK - fast_mode_state is 'on', 'off' or 'cooldown', a pause after a rate limit that ends by itself. An 'off' with the reason 'pending',
  // 'network_error' or 'unknown' can turn on later in the same process, so it settles nothing and the status shows the pick (checked on CLI 2.1.308).
  followFast(state, reason) {
    if (state !== 'on' && state !== 'cooldown' && state !== 'off') return;
    const unsettled = state === 'off' && ['pending', 'network_error', 'unknown'].includes(reason);
    this.hearFast(unsettled ? null : state !== 'off');
  }

  write(obj) {
    if (this.proc?.stdin.writable) this.proc.stdin.write(JSON.stringify(obj) + '\n');
  }

  start() {
    const account = this.wanted();
    if (account.blocked) throw blockedError(account.blocked);
    account.prepare?.();
    // The CLI refuses a later switch into Bypass unless the process was launched allowing it.
    const args = ['-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose',
      '--include-partial-messages', '--permission-prompt-tool', 'stdio', '--permission-mode', this.mode,
      '--allow-dangerously-skip-permissions'];
    // NOTE: [23 Oct 2026] EK - --session-id names a session and its transcript with the id under -p stream-json, but it exits with "already in use"
    // when the id has a transcript, and --resume of an id with none fails with "No conversation found" (checked on CLI 2.1.309).
    // So the choice is made at each spawn from whether the transcript exists.
    if (this.fresh?.()) args.push('--session-id', this.id);
    else if (this.resume) args.push('--resume', this.id);
    if (this.model) args.push('--model', this.model);
    if (this.effort) args.push('--effort', this.effort);
    if (this.chrome) args.push('--chrome');
    const ask = askRules(this);
    if (ask.length) args.push('--settings', JSON.stringify({ permissions: { ask } }));
    // NOTE: [23 Oct 2026] EK - A group's chat can write to its own folder, so settings files there (hooks, allow rules, a model) are never loaded.
    // --settings and the user's own settings still apply with this: the ask rules hold in Bypass and Auto, and the user's model and plugins load (checked on CLI 2.1.309).
    if (this.group) args.push('--setting-sources', 'user');
    // NOTE: [23 Oct 2026] EK - The CLI saves the system prompt with the session on its first request and reuses it on every resume, whatever
    // --append-system-prompt says then (checked on CLI 2.1.309). An edit to the guide reaches new group sessions only. It is passed on every spawn anyway.
    const instructions = typeof this.instructions === 'function' ? this.instructions() : this.instructions;
    if (instructions) args.push('--append-system-prompt', instructions);
    // A group's folder is Capcom's own, so it is made again if it went, and the chat never falls back to the home folder.
    if (this.group) fs.mkdirSync(this.cwd, { recursive: true, mode: 0o700 });
    const cwd = this.cwd && fs.existsSync(this.cwd) ? this.cwd : os.homedir();
    const proc = spawn(this.claude, args, { cwd, env: account.env, stdio: ['pipe', 'pipe', 'pipe'] });
    this.proc = proc;
    let heard;
    // NOTE: [29 Dec 2026] EK - True once a turn has begun, which system/init says, and false when the process never started or ended first.
    // No other line will do: a resume that fails prints an error result and exits without taking the message (checked on CLI 2.1.358).
    this.begun = new Promise(resolve => { heard = resolve; });
    this.account = account.id;
    this.outText = '';
    this.stderr = '';
    this.lastError = '';
    // The process this replaces never gets to clear its holds, because its exit is ignored once this.proc has moved on.
    this.holds.clear();
    this.tasks = [];
    this.wakeAt = 0;
    this.busyChanged();
    this.emit('process', { running: true, account: this.account, jobs: 0 });
    // A process this one replaced can still be talking, and none of what it says is about this chat now.
    proc.on('error', e => {
      if (!proc.pid) heard(false);
      if (this.proc !== proc) return;
      this.lastError = e.message;
      this.emit('error', { message: e.message });
      if (this.remote) this.hearRemote('failed', e.message);
    });
    // A process that exits before it has read a long message fails the write, which ends the server when nothing hears it. exit reports it.
    proc.stdin.on('error', () => {});
    proc.stderr.on('data', d => { if (this.proc === proc) this.stderr = (this.stderr + d).slice(-4000); });
    readline.createInterface({ input: proc.stdout }).on('line', line => {
      if (this.proc !== proc) return;
      let m;
      try { m = JSON.parse(line); } catch { return; }
      if (!m || typeof m !== 'object') return;
      if (m.type === 'system' && m.subtype === 'init') heard(true);
      this.handle(m);
    });
    proc.on('exit', code => {
      heard(false);
      if (this.proc !== proc) return;
      this.proc = null;
      if (this.state !== 'idle') {
        // A turn the user stopped can end with the process and no result, which is not worth reporting either.
        if (this.interrupted) this.endTurn({ error: false, message: '' });
        else {
          this.lastError = this.stderr.trim().split('\n').pop() || `Claude stopped (exit ${code})`;
          this.endTurn({ error: true, message: this.lastError });
        }
      }
      // The flag is for the turn that was stopped. Left set after its process is gone, it would hide the next turn's error.
      this.interrupted = false;
      // A queued send outlives the process, as the CLI was answered for it already.
      for (const [id, p] of this.pending) if (!p.queued) this.pending.delete(id);
      this.nestKeys.clear();
      this.nests.clear();
      this.holds.clear();
      this.tasks = [];
      this.wakeAt = 0;
      this.busyChanged();
      // A process that ends on its own before it ever connected is a failure, so it is not started again and again. One that was stopped is not.
      if (this.remote && this.link.state !== 'failed') {
        if (this.linked || this.stopping === proc) this.hearRemote('connecting');
        else this.hearRemote('failed', (this.stderr.trim().split('\n').pop() || `Claude stopped (exit ${code}) before Remote Control connected.`).slice(0, 300));
      }
      for (const { done } of this.replies.values()) done({ subtype: 'error', error: 'Claude stopped before it answered.', unanswered: true });
      this.replies.clear();
      this.live = '';
      this.hearFast(null);
      this.setState('idle');
      this.stoppedAt = Date.now();
      this.emit('exit', { code });
      // The page and the Mac app clear their cards on exit, and a queued send outlives the process, so they hear of each one again.
      for (const p of this.pending.values()) this.emit('approval', p);
      if (this.pending.size) this.emit('state', { state: 'waiting' });
    });
    // NOTE: [22 Oct 2026] EK - The reply to initialize also lists the commands the prompt box's / menu shows and the models its model menu
    // offers (checked on CLI 2.1.307). A reply without the commands leaves this chat to the folder probe in lib/commands.mjs, which depends on the same request.
    this.request({ subtype: 'initialize', sdkMcpServers: [SERVER] }).then(reply => {
      const response = reply.subtype === 'success' ? reply.response : null;
      if (!Array.isArray(response?.commands)) return;
      this.commands = tidy(response.commands);
      this.models = tidyModels(response.models);
      remember(cwd, { commands: this.commands, models: this.models });
    });
    // Makes a held message carry a preview and wait for the owner. An older CLI answers with an error, and its holds stay as they were.
    this.request({ subtype: 'set_peer_delivery', shows_held_messages: true });
    this.linked = false;
    this.hearRemote(this.remote ? 'connecting' : 'off');
    if (this.remote) this.linkRemote();
    // NOTE: [22 Oct 2026] EK - fastMode goes in through apply_flag_settings, never --settings: a value given at spawn cannot be turned off
    // later, and without it the CLI reports sdk_opt_in_required (checked on CLI 2.1.307).
    // NOTE: [22 Oct 2026] EK - The reply carries no fast mode state, and a model that cannot take fast mode is accepted. Each turn's system/init and
    // result say fast_mode_state instead, which handle() follows. With no report the status shows off until the request is answered, then the pick (checked on CLI 2.1.307).
    // A new process starts with no report of its own.
    this.hearFast(this.fast ? false : null);
    if (this.fast) {
      // Handled as its line is read, so it falls in order with the reports around it. Only a refusal drops the pick, since no answer leaves it.
      const onReply = reply => {
        if (this.proc !== proc || reply.unanswered) return;
        if (reply.subtype !== 'error') {
          this.hearFast(null);
          return;
        }
        this.fast = false;
        this.fastSaid = null;
        // Always told, as the page may still be showing the pick.
        this.emit('fast', { fast: false });
        this.onFastRefused?.();
      };
      this.request({ subtype: 'apply_flag_settings', settings: { fastMode: true } }, undefined, { onReply });
    }
    // NOTE: [16 Oct 2026] EK - A headless CLI redacts thinking, so thinking_delta has no text. This asks for the summary. It is an
    // Agent SDK control request, not a published contract (checked on CLI 2.1.301). A CLI that ignores it works but shows no thinking.
    this.write({ type: 'control_request', request_id: rid(), request: { subtype: 'set_max_thinking_tokens', thinking_display: 'summarized' } });
  }

  respond(requestId, response) {
    this.write({ type: 'control_response', response: { subtype: 'success', request_id: requestId, response } });
  }

  // The reply to a call of Capcom's own tools, which can be a promise when the call waits on something. Once the process that asked is gone
  // nothing is written, as the next one knows no such request.
  answerMcp(requestId, reply) {
    if (!(reply instanceof Promise)) return this.respond(requestId, { mcp_response: reply });
    const proc = this.proc;
    reply.then(mcp_response => { if (this.proc === proc) this.respond(requestId, { mcp_response }); }, () => {});
  }

  // Resolves with the CLI's reply to a control request of ours, or an error reply marked `unanswered` if none comes.
  // `onReply` runs as the reply's line is read. A `.then` on the promise runs after the other lines of the same chunk.
  // The reply to a passive request is a look at the chat, so it leaves the idle clock alone.
  request(request, timeoutMs = 15_000, { passive = false, onReply } = {}) {
    return new Promise(resolve => {
      const id = rid();
      const settle = reply => { onReply?.(reply); resolve(reply); };
      const timer = setTimeout(() => { this.replies.delete(id); settle({ subtype: 'error', error: 'Claude did not answer in time.', unanswered: true }); }, timeoutMs);
      this.replies.set(id, { passive, done: reply => { clearTimeout(timer); settle(reply); } });
      this.write({ type: 'control_request', request_id: id, request });
    });
  }

  // The one line a card shows. A send or a change to the layout names the session it reaches by its title.
  summaryOf(r) {
    if (this.subs && r.tool_name === SEND_NAME) return sendSummary(r.input, this.subs(this.id));
    if (this.subs && LAYOUT_WRITE_NAMES.includes(r.tool_name)) return layoutWriteSummary(r.tool_name, r.input, this.subs(this.id), this.groups?.() ?? [], this.group?.id, this.id);
    if (this.subs && ACCOUNT_WRITE_NAMES.includes(r.tool_name)) return accountWriteSummary(r.tool_name, r.input, this.subs(this.id), this.groups?.() ?? [], this.accounts?.() ?? []);
    return toolSummary(r.tool_name, r.input, this.cwd);
  }

  mcpContext() {
    const takeNest = toolUseId => {
      const key = this.nests.get(toolUseId);
      this.nests.delete(toolUseId);
      return key;
    };
    return { chips: this.chips, forms: this.forms, sessionId: this.id, cwd: this.cwd, group: this.group, groups: this.groups, accounts: this.accounts, subs: this.subs?.(this.id), takeNest };
  }

  handle(m) {
    const waiting = m.type === 'control_response' ? this.replies.get(m.response?.request_id) : null;
    if (!waiting?.passive) this.lastActive = Date.now();
    if (m.type === 'control_response') {
      if (waiting) { this.replies.delete(m.response.request_id); waiting.done(m.response); }
      return;
    }
    if (m.type === 'control_cancel_request') { this.cancelled(m.request_id); return; }
    if (m.type === 'control_request') {
      const r = m.request || {};
      if (r.subtype === 'mcp_message' && r.server_name === SERVER) {
        this.answerMcp(m.request_id, handleMcp(r.message || {}, this.mcpContext()));
        return;
      }
      // Capcom's own tools only draw in the page, so they never need the user's say-so. Chrome is allowed the same way in Bypass.
      // The tools that read a group are allowed only in that group's own chat, and those that read sub sessions only in a chat that is no group's.
      // The tools that find sessions and list chips are allowed in any chat that has sessions to reach.
      // A send, a rename or a move gets a card unless it stays in the caller's own tree, or a send is one the owner's setting lets go.
      const bypassChrome = this.mode === 'bypassPermissions' && isChrome(r.tool_name);
      const readsGroup = !!this.group && GROUP_READ_NAMES.includes(r.tool_name);
      const readsSubs = !this.group && !!this.subs && SUB_READ_NAMES.includes(r.tool_name);
      const readsLayout = !!this.subs && LAYOUT_READ_NAMES.includes(r.tool_name);
      if (r.subtype === 'can_use_tool' && (TOOL_NAMES.includes(r.tool_name) || bypassChrome || readsGroup || readsSubs || readsLayout || staysInTree(this, r))) {
        this.respond(m.request_id, { behavior: 'allow', updatedInput: r.input || {} });
        return;
      }
      if (r.subtype !== 'can_use_tool') {
        this.write({ type: 'control_response', response: { subtype: 'error', request_id: m.request_id, error: `GhostShell does not handle ${r.subtype}` } });
        return;
      }
      // A nest with a refusal or nothing to change asks no one: its call says why and has no approval to write with. One that cannot be worked out shows the usual card and keeps no key.
      let nest = {};
      if (this.subs && r.tool_name === NEST_NAME) {
        try {
          nest = nestApproval(r.input, this.subs(this.id), this.groups?.() ?? []);
        } catch (e) {
          console.error(`Could not work out the nest card for ${this.id}: ${e.stack || e}`);
        }
        if (nest.quiet) {
          this.respond(m.request_id, { behavior: 'allow', updatedInput: r.input || {} });
          return;
        }
      }
      const suggestions = r.permission_suggestions || [];
      // The card offers Always allow only where answer() keeps it, so never for what a chat asks about before every action.
      // A send with no sessions to reach has no way to deliver later, so it blocks like any other card.
      const queued = r.tool_name === SEND_NAME && !!this.subs;
      const p = { requestId: m.request_id, tool: r.tool_name, label: r.display_name || r.tool_name, input: r.input || {},
        summary: nest.summary ?? this.summaryOf(r), description: r.description || '', suggestions,
        always: suggestions.length > 0 && !alwaysAsked(r.tool_name, this.group), at: Date.now(), ...(queued && { queued: true }) };
      this.pending.set(p.requestId, p);
      if (nest.key && typeof r.tool_use_id === 'string' && r.tool_use_id) this.nestKeys.set(p.requestId, { toolUseId: r.tool_use_id, key: nest.key });
      // A queued send is no part of the turn, so only the shown state changes, and a page hears it when the chat is idle.
      if (!queued) this.setState('waiting');
      else if (this.state === 'idle') this.emit('state', { state: 'waiting' });
      this.emit('approval', p);
      if (queued) this.respond(m.request_id, { behavior: 'deny', message: QUEUED });
      return;
    }
    if (m.type === 'system' && m.subtype === 'init') {
      if (m.session_id && m.session_id !== this.id) this.onSession?.(m.session_id);
      this.followFast(m.fast_mode_state, m.fast_mode_disabled_reason);
      this.emit('init', { sessionId: m.session_id, model: m.model });
      return;
    }
    if (m.type === 'system' && m.subtype === 'peer_message_hold') { this.hold(m); return; }
    if (m.type === 'system' && m.subtype === 'bridge_state') { this.bridge(m); return; }
    // NOTE: [1 Nov 2026] EK - background_tasks_changed lists the background tasks the CLI is running, and sends an empty list once the last one ends (checked with a background Bash job on CLI 2.1.316).
    // If the CLI stops sending it, sweep() goes back to stopping a chat whose background job is still running.
    if (m.type === 'system' && m.subtype === 'background_tasks_changed') { this.holdTasks(m.tasks); this.retire(); return; }
    if (m.type === 'system' && m.subtype === 'status' && m.status === 'requesting') { this.setState(this.holding() ? 'waiting' : 'working'); return; }
    this.relay(this.work.feed(m));
    if (m.type === 'stream_event') {
      const e = m.event || {};
      if (e.type === 'message_start') this.live = '';
      if (e.type === 'content_block_delta' && e.delta?.type === 'text_delta') {
        this.live += e.delta.text;
        this.emit('delta', { text: e.delta.text });
      }
      return;
    }
    if (m.type === 'assistant' || m.type === 'user') {
      if (m.type === 'assistant' && m.error === 'authentication_failed') hearAuthFailure?.(this.account);
      if (m.type === 'assistant' && m.error === 'rate_limit') {
        const said = m.message?.content?.find?.(b => b?.type === 'text')?.text;
        if (typeof said === 'string' && outOfUsage(said)) this.outText = said.slice(0, 300);
      }
      if (m.type === 'assistant' && Array.isArray(m.message?.content) && m.message.content.some(b => b?.type === 'text')) this.live = '';
      if (m.type === 'assistant') this.holdWake(m.message?.content);
      this.emit('changed');
      return;
    }
    if (m.type === 'result') {
      // A turn the user stopped also ends as an error, which is not worth reporting.
      const error = !!m.is_error && !this.interrupted;
      this.interrupted = false;
      if (error) this.lastError = typeof m.result === 'string' && m.result ? m.result : RESULT_ERRORS[m.subtype] || 'The turn ended with an error.';
      this.live = '';
      this.followFast(m.fast_mode_state, m.fast_mode_disabled_reason);
      this.setState(this.holding() ? 'waiting' : 'idle');
      const out = this.outText;
      this.outText = '';
      this.endTurn({ error, message: error ? this.lastError : '', cost: m.total_cost_usd, ...(out && { usageOut: true }) });
      if (out) hearUsage?.(this.account, out, this);
      // A turn the user stopped says nothing about the limit, so it leaves the mark as it is.
      else if (!m.is_error) hearUsage?.(this.account, null, this);
      this.emit('changed');
      this.retire();
    }
  }

  // The CLI withdraws an approval that was answered elsewhere, as on claude.ai, so its card goes. A queued send was answered already.
  cancelled(requestId) {
    const p = this.pending.get(requestId);
    if (!p || p.queued) return;
    this.pending.delete(requestId);
    this.nestKeys.delete(requestId);
    if (this.state !== 'idle') this.setState(this.holding() ? 'waiting' : 'working');
    this.emit('approval-resolved', { requestId, decision: 'cancelled' });
  }

  // NOTE: [22 Dec 2026] EK - set_peer_delivery and decide_held_peer_message are Agent SDK control requests, not a published contract; checked on
  // CLI 2.1.354. A CLI without them holds a message with no hold_id or preview, and nothing can answer it. See docs/adr/20261016-peer-messages-between-chats.md.
  hold(m) {
    // The sender chose its own name and the message id, so both are cut to size.
    const id = String(m.message_uuid || '').slice(0, 100);
    // A frame's own uuid is new on every frame, so only message_uuid can tie a hold to the frame that ends it.
    if (!id) return;
    const from = label(m.from_name || m.from, 60);
    if (m.state === 'held') {
      const held = { id, from, cause: String(m.cause || '').slice(0, 40), at: Date.now() };
      if (typeof m.hold_id === 'string' && m.hold_id) {
        // `holdId` is ours and new on every hold, so a press can only answer the hold it was shown, whether or not the CLI reuses `hold_id`.
        Object.assign(held, { holdId: crypto.randomUUID(), cliHold: m.hold_id.slice(0, 200), canDeliver: m.can_deliver === true, sessionClass: String(m.session_class || '').slice(0, 40) });
      }
      // The preview is text another machine or session wrote. `partial` says some of the message is not in it.
      const { preview } = m;
      if (typeof preview?.text === 'string') {
        held.preview = { text: preview.text.slice(0, 2000), partial: preview.is_whole === false || preview.text.length > 2000 || !!preview.other_blocks };
      }
      this.holds.set(id, held);
      this.emit('hold', held);
    } else if (m.state === 'released' || m.state === 'dropped') {
      this.holds.delete(id);
      this.emit('hold-ended', { id, from, state: m.state, outcome: String(m.outcome || '').slice(0, 40) });
      this.retire();
    }
  }

  // Delivers or drops a held message, and answers 'delivered', 'denied', 'gone' or 'changed'. Any other answer from the CLI is an error.
  // The sender picks the message id and can hold another message under it, so `holdId` must name the one the owner was shown.
  // NOTE: [22 Dec 2026] EK - Only the owner's own press may reach this, because the CLI takes session_class as what a person was shown
  // ("Send it only for a person's own press"). No tool, rule or timer may call it.
  async decideHold(id, decision, holdId) {
    if (decision !== 'deliver' && decision !== 'drop') throw new Error('Deliver or drop?');
    const held = this.holds.get(id);
    if (!held?.holdId || !this.proc?.stdin.writable) return 'gone';
    if (held.holdId !== holdId) return 'changed';
    if (decision === 'deliver' && !held.canDeliver) throw new Error('Claude cannot deliver this message.');
    const reply = await this.request({ subtype: 'decide_held_peer_message', hold_id: held.cliHold, decision, session_class: held.sessionClass });
    if (reply.subtype === 'error') throw new Error(reply.error || 'Claude refused that.');
    const outcome = reply.response?.outcome;
    if (outcome === 'gone') {
      if (this.holds.delete(id)) this.emit('hold-ended', { id, from: held.from, state: 'gone', outcome });
      this.retire();
      return outcome;
    }
    if (outcome !== (decision === 'deliver' ? 'delivered' : 'denied')) {
      throw new Error(`Claude did not ${decision} the message${typeof outcome === 'string' ? ` (it answered ${outcome.slice(0, 40)})` : ''}.`);
    }
    return outcome;
  }

  holdWake(content) {
    const at = wakeIn(content);
    if (at === null) return;
    this.wakeAt = at;
    this.busyChanged();
  }

  // Only the fields the chat uses are kept, as text, since they reach the page and the note a resumed chat is told.
  holdTasks(tasks) {
    const was = this.jobs;
    const listed = JSON.stringify(this.tasks);
    this.tasks = (Array.isArray(tasks) ? tasks : []).map(t => ({ id: String(t?.task_id ?? ''), type: String(t?.task_type ?? ''), description: String(t?.description ?? '') }));
    if (this.jobs !== was) this.emit('process', { running: !!this.proc, account: this.account, jobs: this.jobs });
    if (JSON.stringify(this.tasks) !== listed) this.busyChanged();
  }

  // Returns 'held' for a message kept until GhostShell has restarted, which starts and stops nothing.
  send(text, images = [], documents = []) {
    // A new chat has no session id to keep a message under, so it starts, and the restart waits for it.
    if (!this.id.startsWith('new-') && kept.hold(this, { text, images, documents })) return 'held';
    this.deliver(text, images, documents);
  }

  // Sends now, with `lead` a note that goes ahead of everything else.
  deliver(text, images = [], documents = [], lead = '') {
    // An idle process of the account switched away from is not kept for a message the owner sends, which starts on the new account.
    this.retire(true);
    // A process told to stop still exists until it exits, but can no longer take a message, so start a fresh one.
    if (!this.proc?.stdin.writable) this.start();
    this.lastActive = Date.now();
    // The note of a move that cut background jobs or a wakeup goes in this same message, before everything else, so the owner's text stays last and a slash command still works.
    // It is kept until here so a start that is refused loses nothing.
    const note = [lead, this.cut && sessionMessage('ghostshell', 'GhostShell', movedNote(this.cut))].filter(Boolean).map(text => ({ type: 'text', text }));
    this.cut = null;
    // With images, documents or a note the content is a list of blocks: the note first, then the images, then the documents, then the text if there is any.
    const block = type => ({ mediaType, data }) => ({ type, source: { type: 'base64', media_type: mediaType, data } });
    const content = note.length || images.length || documents.length
      ? [...note, ...images.map(block('image')), ...documents.map(block('document')), ...(text.trim() ? [{ type: 'text', text }] : [])]
      : text;
    // Sent mid-turn, the CLI holds the message until the running tool finishes, then Claude reads it before its next step.
    this.write({ type: 'user', message: { role: 'user', content }, parent_tool_use_id: null, session_id: '' });
    this.setState(this.holding() ? 'waiting' : 'working');
    this.emit('sent', { text });
  }

  // A question is answered by allowing the call with the answers added to its input; allowing it unchanged
  // tells Claude the user did not answer.
  answer(requestId, decision, answers) {
    const p = this.pending.get(requestId);
    if (!p) return false;
    if (p.queued) {
      this.pending.delete(requestId);
      this.lastActive = Date.now();
      if (this.state === 'idle' && !this.pending.size) this.emit('state', { state: 'idle' });
      this.emit('approval-resolved', { requestId, decision });
      this.settleQueued(p, decision);
      return true;
    }
    const response = decision === 'deny'
      ? { behavior: 'deny', message: p.tool === 'AskUserQuestion' ? 'The user skipped these questions in GhostShell.' : 'The user denied this from GhostShell.' }
      : decision === 'answer' && p.tool !== NEST_NAME
        ? { behavior: 'allow', updatedInput: { ...p.input, answers } }
        : { behavior: 'allow', updatedInput: p.input, ...(decision === 'always' && p.always ? { updatedPermissions: p.suggestions } : {}) };
    const nest = this.nestKeys.get(requestId);
    this.nestKeys.delete(requestId);
    if (nest && response.behavior === 'allow') this.nests.set(nest.toolUseId, nest.key);
    this.respond(requestId, response);
    this.pending.delete(requestId);
    this.lastActive = Date.now();
    this.setState(this.holding() ? 'waiting' : 'working');
    this.emit('approval-resolved', { requestId, decision });
    return true;
  }

  // A queued send was denied to the CLI when it asked, so nothing goes back to it. The owner's answer reaches the sender as a note in its own chat, and
  // allowing runs the send_session call the sender made, so each check in it applies as it is now.
  async settleQueued(p, decision) {
    try {
      // The note is fixed words and the target's id. A title or a tool's reply is text another session can write, and this note is trusted.
      const id = typeof p.input?.session_id === 'string' && /^[\w-]{1,64}$/.test(p.input.session_id) ? `session ${p.input.session_id}` : 'session';
      let note = `The owner denied your queued message to ${id}. It was dropped and not delivered.`;
      if (decision !== 'deny') {
        const { result } = await handleMcp({ jsonrpc: '2.0', id: 0, method: 'tools/call', params: { name: 'send_session', arguments: p.input } }, this.mcpContext());
        const sent = kept.has(p.input?.session_id) ? 'It is queued, and delivered once GhostShell has restarted.' : 'It was delivered.';
        note = `The owner approved your queued message to ${id}. ${result?.isError ? 'It was not delivered.' : sent}`;
      }
      // A note would start this chat's process, which an archived session or one another app is running must not have.
      if (this.proc || this.subs(this.id).canWake?.(this.id) !== false) this.send(sessionMessage('ghostshell', 'GhostShell', note));
    } catch (e) {
      console.error(`Could not tell ${this.id} about its queued send: ${e.message}`);
    }
  }

  interrupt() {
    if (!this.proc) return;
    // With no turn running there is no result to excuse, and a flag left set would hide the error of the next turn.
    if (this.state !== 'idle') this.interrupted = true;
    // A queued send is no part of the turn, so stopping the turn leaves it for the owner.
    for (const [id, p] of [...this.pending]) if (!p.queued) this.answer(id, 'deny');
    this.write({ type: 'control_request', request_id: rid(), request: { subtype: 'interrupt' } });
  }

  // The mode changes only once the CLI accepts it, because Bypass decides here whether Chrome is allowed without a card.
  async setMode(mode) {
    await this.change('set_permission_mode', { mode });
    this.mode = mode;
    this.emit('mode', { mode });
  }

  // NOTE: [14 Oct 2026] EK - set_model and apply_flag_settings are the Agent SDK's control requests, not a published
  // contract; proven on CLI 2.1.299. apply_flag_settings accepts any effortLevel, so server.mjs checks the level first.
  // They apply from the next request, even mid-turn. A process told to stop picks the new value up when it restarts.
  async setModel(model) {
    await this.change('set_model', { model });
    Object.assign(this, { model, shownModel: model });
    this.emit('model', { model });
    // What the CLI said about fast mode was about the model before.
    this.hearFast(null);
  }

  async setEffort(effort) {
    await this.change('apply_flag_settings', { settings: { effortLevel: effort } });
    this.effort = effort;
    this.emit('effort', { effort });
  }

  async setFast(on) {
    await this.change('apply_flag_settings', { settings: { fastMode: on } });
    this.fast = on;
    this.fastSaid = null;
    this.emit('fast', { fast: on });
  }

  async change(subtype, body) {
    if (!this.proc?.stdin.writable) return;
    const reply = await this.request({ subtype, ...body });
    if (reply.subtype === 'error') throw new Error(reply.error || 'Claude refused that change.');
  }

  // NOTE: [22 Oct 2026] EK - get_context_usage is an Agent SDK control request, not a published contract; checked on CLI 2.1.307.
  // It runs no model turn, so nothing reaches the transcript. `summary` is quick but its split is rough, `full` counts each part.
  async contextUsage(detail) {
    if (!this.proc?.stdin.writable) return null;
    const reply = await this.request({ subtype: 'get_context_usage', detail }, detail === 'full' ? 30_000 : 5_000, { passive: true });
    return reply.subtype === 'success' && reply.response && typeof reply.response === 'object' ? reply.response : null;
  }

  // NOTE: [31 Oct 2026] EK - get_usage is an Agent SDK control request, not a published contract (the SDK calls it EXPERIMENTAL); checked on CLI 2.1.316.
  // skip_behaviors spares a scan of the last 7 days of transcripts. If the reply moves, the plan section of the context popover hides.
  // See docs/adr/20261031-plan-usage-from-the-cli.md.
  async planUsage() {
    if (!this.proc?.stdin.writable) return null;
    const reply = await this.request({ subtype: 'get_usage', skip_behaviors: true }, 10_000, { passive: true });
    const limits = reply.subtype === 'success' ? reply.response?.rate_limits?.limits : null;
    return Array.isArray(limits) ? limits : null;
  }

  // NOTE: [11 Nov 2026] EK - mcp_status, mcp_reconnect and mcp_toggle are Agent SDK control requests, not a published contract; checked on CLI 2.1.322.
  // mcp_status lists each server's name, status, scope and config without its env. mcp_reconnect respawns a server from the config it cached at start, so an
  // edited env is ignored. mcp_toggle off then on respawns it from the config on disk, and the on leaves .claude.json as it was. See docs/adr/20261111-reload-an-mcp-server-with-toggle.md.
  async mcpServers() {
    if (!this.proc?.stdin.writable) return null;
    const reply = await this.request({ subtype: 'mcp_status' }, 10_000, { passive: true });
    const servers = reply.subtype === 'success' ? reply.response?.mcpServers : null;
    return Array.isArray(servers) ? servers : null;
  }

  async reloadMcp(name) {
    if (!this.proc?.stdin.writable) throw new Error('This chat is not running.');
    const toggle = enabled => this.request({ subtype: 'mcp_toggle', serverName: name, enabled }, 30_000);
    const off = await toggle(false);
    if (off.subtype !== 'success') throw new Error(off.error || `Claude would not switch ${name} off.`);
    // The off is saved in .claude.json, so a server a reload left off stays reloadable here until an on goes through.
    this.leftOff.add(name);
    const on = await toggle(true);
    if (on.subtype !== 'success') throw new Error(`${name} was switched off and did not come back on${on.error ? `: ${on.error.replace(/\.$/, '')}` : ''}. Reload it again to switch it back on.`);
    this.leftOff.delete(name);
  }

  // NOTE: [21 Dec 2026] EK - A CLI holding a background job does not exit when its stdin ends, so a `cut` stop signals it at once. Without it the process
  // would stay, holding the job, until the 5 second signal below, and a message sent in that time would find no process to take it.
  stop(cut = false) {
    const proc = this.proc;
    if (!proc) return;
    this.stopping = proc;
    proc.stdin.end();
    if (cut) {
      proc.kill('SIGTERM');
      return;
    }
    setTimeout(() => { if (proc.exitCode === null) proc.kill('SIGTERM'); }, 5000).unref();
  }
}

export const getChat = id => chats.get(id) || null;
export const runningChats = () => [...chats.values()].filter(c => c.proc?.stdin.writable);

// After a switch: every chat process of another account that has nothing running stops now. The rest stop as they go idle, see Chat.retire.
export function retireOtherAccounts() {
  for (const chat of chats.values()) chat.retire();
}

export function chatFor(id, { cwd, mode, model, shownModel, effort, fast, remote, name, claude, chrome, chips, forms, group, instructions, fresh, subs, groups, accounts }) {
  let chat = chats.get(id);
  if (!chat) {
    chat = new Chat({ id, cwd, mode, model, shownModel, effort, fast, remote, name, resume: true, claude, chrome, chips, forms, group, instructions, fresh, subs, groups, accounts });
    chats.set(id, chat);
  }
  return chat;
}

// A new session has no id until the CLI's init message names it, so it waits under a temporary key.
export function startChat({ cwd, mode, model, shownModel, effort, fast, text, images, documents, claude, chrome, chips, forms, subs, groups, accounts, account = null, timeoutMs = 60_000 }) {
  const chat = new Chat({ id: `new-${rid()}`, cwd, mode, model, shownModel, effort, fast, resume: false, claude, chrome, chips, forms, subs, groups, accounts, upfront: account });
  chats.set(chat.id, chat);
  return new Promise((resolve, reject) => {
    // A start that times out is stopped and forgotten, so a slow CLI cannot become a session that nothing knows about.
    const timer = setTimeout(() => {
      chat.onSession = null;
      chats.delete(chat.id);
      chat.stop();
      reject(new Error(chat.lastError || `Claude did not start within ${timeoutMs / 1000} seconds`));
    }, timeoutMs);
    chat.onSession = sessionId => {
      clearTimeout(timer);
      chats.delete(chat.id);
      chat.id = sessionId;
      chat.resume = true;
      chat.onSession = null;
      chats.set(sessionId, chat);
      chat.busyChanged();
      chat.turned('start', chat.turnStartedAt);
      resolve(chat);
    };
    try {
      chat.send(text, images, documents);
    } catch (e) {
      clearTimeout(timer);
      chats.delete(chat.id);
      reject(e);
    }
  });
}

// A chat with a background job is left alone, because stopping its CLI kills the job and the notice that would wake the chat when it ends.
// So is one with a wakeup still to come or a held message to answer, because both end with the CLI.
// One with Remote Control on keeps its process, to be reached from other machines, until the connection fails. The chat is kept either way, as it holds the failure.
// The CLI fires a wakeup up to about a minute after it is due, so the sweep waits a little longer.
const WAKE_LATE = 2 * 60_000;
export function sweep(idleMinutes) {
  const limit = idleMinutes * 60_000;
  for (const [id, chat] of chats) {
    const idle = Date.now() - chat.lastActive > limit && chat.state === 'idle' && !chat.listeners.size && !chat.jobs && !(chat.wakeAt + WAKE_LATE > Date.now()) && !chat.awaitsAnswer();
    if (idle && chat.proc) {
      if (chat.remote && chat.link.state !== 'failed') continue;
      // A process told to stop is still here until it exits, so it is logged once.
      if (chat.proc.stdin.writable) console.log(`The idle sweep stopped the process of ${id}, idle for ${Math.round((Date.now() - chat.lastActive) / 60_000)} minutes.`);
      chat.stop();
    }
    // A queued send lives only in its chat, so the chat is kept.
    else if (idle && !chat.pending.size && !chat.remote) chats.delete(id);
  }
}

// Whether a transcript was written by another app: after the chat's process stopped, with a little slack for its own last write, and in the last two minutes.
export const wroteSince = (chat, wrote, now = Date.now()) => !!chat.stoppedAt && wrote > chat.stoppedAt + 2000 && now - wrote < 120_000;

// The chats a restart waits for: those mid-turn or holding a card that holds the turn, and idle ones with a background job, which a restart would end. A queued send is no part of it, as a restart does not wait for an answer.
export const busyCount = () => [...chats.values()].filter(c => c.state !== 'idle' || c.jobs > 0).length;

// The chats a restart that holds new turns waits for.
export const turnCount = () => [...chats.values()].filter(c => c.state !== 'idle').length;

// The idle chats busyCount counts for their jobs.
export const jobChats = () => [...chats.values()].filter(c => c.state === 'idle' && c.jobs > 0);

// A chat with no turn for a minute. Its transcript can end on a turn an earlier process never finished, or on a slash command such as /model,
// which reads as mid-turn to a restart until the chat's next message, and a waiting restart holds that message.
export const atRest = chat => chat.state === 'idle' && Date.now() - chat.lastActive > 60_000;

// The sessions that would lose a turn, a background job or a wakeup still to come if their processes ended now.
export const resumable = (now = Date.now()) => [...chats.values()]
  .filter(c => c.proc && !c.id.startsWith('new-') && (c.state !== 'idle' || c.jobs > 0 || c.wakeAt > now))
  .sort((a, b) => (a.id < b.id ? -1 : 1))
  .map(c => ({ id: c.id, jobs: c.tasks.map(jobName) }));

// Every chat with a process, one that is stopping too, because a restart ends them all.
export const processChats = () => [...chats.values()].filter(c => c.proc?.pid);

export const activeStates = () => Object.fromEntries([...chats.values()].map(c => [c.id, c.shown()]));
