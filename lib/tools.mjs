// Capcom's own MCP server, served to each chat the way Claude Desktop serves its built-ins: declared in the
// initialize request and spoken over the session's stdio as mcp_message control requests.
// NOTE: [7 Oct 2026] EK - initialize.sdkMcpServers and mcp_message are the Agent SDK's wire format, not a published
// contract; proven on CLI 2.1.292. If chips stop appearing after a CLI update, check this first.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { cleanName } from './layout.mjs';
import { MOST_LINKS } from '../public/ui/link-rules.js';
import { readForm } from './forms.mjs';
import { readSource } from './widget-data.mjs';
import { ELSEWHERE, STARTS_IN, githubStatus, groupReader, listGroupSessions, readGroupSession, startRefusal, workFolder } from './groups.mjs';
import { chipParentRefusal, listSubSessionsWithPulls, readSubSession, sendSession } from './subs.mjs';
import { accountNamed, accountSummary, pinAccount, PIN_NAME, useAccount, USE_NAME } from './account-tools.mjs';
import { archiveSession, CHIP_STATUSES, createGroup, createProject, findSessions, groupNamed, layoutSummary, listChips, moveGroupToProject, moveProject, moveRoutineToProject, moveSession, setSessionTitle, unarchiveSession, unnestSession } from './layout-tools.mjs';
import { nestSession, nestSummary, unnestSummary } from './nest-tool.mjs';
import { remoteSummary, setRemoteControl } from './remote-tool.mjs';

export const SERVER = 'capcom';
// The levels `claude --help` lists for --effort.
export const EFFORTS = ['low', 'medium', 'high', 'xhigh', 'max'];
// Models are checked for shape only, because the CLI knows the current names.
export const MODEL = /^[a-z][\w.-]*(\[1m\])?$/i;

const TOOLS = [
  {
    name: 'spawn_task',
    description: 'Suggest a follow-up task to the user as a chip card in GhostShell. They can start it later as its own session with one tap, or dismiss it. Use it for work that surfaces beside the current task, and set parent to open it under the project\'s main session. The prompt must stand alone: include paths and the context the new session needs.',
    inputSchema: { type: 'object', properties: {
      title: { type: 'string', description: 'Under 60 characters, an imperative phrase.' },
      tldr: { type: 'string', description: 'One or two plain sentences on why, shown on the card.' },
      prompt: { type: 'string', description: 'The first message for the new session.' },
      cwd: { type: 'string', description: 'Absolute folder for the new session. Defaults to this session\'s folder.' },
      model: { type: 'string', description: 'The model the new session runs on. An alias such as opus, sonnet or haiku follows the newest model of that name, and a full model id pins one. Leave it out to keep the app\'s default.' },
      effort: { type: 'string', enum: EFFORTS, description: 'The effort level the new session starts at. Leave it out to keep the app\'s default.' },
      group: { type: 'string', description: 'The name of a group as the sidebar shows it, such as Reviewing, or its id. The new session opens in that group on its own, not nested under this session. Leave it out to nest it under this session, which keeps it in this session\'s group. Not together with parent.' },
      parent: { type: 'string', description: 'The id of a session to open the new session under, in that session\'s group: this session, its parent, a sibling, one of its sub sessions, or the main session of this project (its top level session in one of the project\'s groups). Use it for follow-up work that belongs there, instead of asking that session with send_session to make the chip. An archived session, one in another project, or any other is refused. Leave it out to nest it under this session. Not together with group.' },
    }, required: ['title', 'prompt'] },
  },
  {
    name: 'dismiss_task',
    description: 'Withdraw a chip created with spawn_task that is now stale or superseded.',
    inputSchema: { type: 'object', properties: { task_id: { type: 'string' }, reason: { type: 'string' } }, required: ['task_id'] },
  },
  {
    name: 'mark_chapter',
    description: 'Mark the start of a new chapter in this session. GhostShell shows it as a titled divider in the chat. Use it sparingly, when the work moves to a meaningfully different phase.',
    inputSchema: { type: 'object', properties: { title: { type: 'string', description: 'A short noun phrase.' }, summary: { type: 'string' } }, required: ['title'] },
  },
  {
    name: 'widget_guide',
    description: 'Returns how to write a widget for GhostShell: the size, theme, variables, sandbox and limits that show_widget works within. Call it once per chat, before the first show_widget.',
    inputSchema: { type: 'object', properties: {} },
  },
  {
    name: 'show_widget',
    description: 'Show a chart, diagram or small interactive widget inline in the chat. Call widget_guide once per chat before your first widget. widget_code is an HTML or SVG fragment that runs in a sandboxed frame and loads from cdnjs.cloudflare.com, esm.sh, cdn.jsdelivr.net and unpkg.com only. data_source keeps it fresh from read-only GitHub queries.',
    inputSchema: { type: 'object', properties: {
      loading_messages: { type: 'array', items: { type: 'string' }, description: 'One to four short phrases, a few words each, shown while the widget is written. Put this field first.' },
      title: { type: 'string', description: 'A short snake_case name for the widget.' },
      widget_code: { type: 'string' },
      data_source: { type: 'object', description: 'Read-only GitHub data the widget hears through onData, fetched again while it shows. widget_guide gives the fields of each query.', properties: {
        query: { type: 'string', enum: ['github_status', 'github_pulls', 'github_actions'] },
        urls: { type: 'array', items: { type: 'string' } },
        repo: { type: 'string' },
        labels: { type: 'array', items: { type: 'string' } },
        workflow: { type: 'string' },
        branch: { type: 'string' },
        limit: { type: 'integer' },
        every_seconds: { type: 'number' },
      }, required: ['query'] },
    }, required: ['title', 'widget_code'] },
  },
  {
    name: 'show_form',
    description: 'Ask the owner several questions at once in a form in the chat, then end your turn. Their answers, or a note that they skipped, arrive as their next message. Use it for a choice, a short text, a date or a number on a slider. Call widget_guide for the fields.',
    inputSchema: { type: 'object', properties: {
      title: { type: 'string', description: 'What the form is for, under 120 characters.' },
      questions: { type: 'array', minItems: 1, maxItems: 10, items: { type: 'object', properties: {
        type: { type: 'string', enum: ['choice', 'choices', 'text', 'date', 'slider'] },
        question: { type: 'string' },
        optional: { type: 'boolean', description: 'The owner may leave it unanswered.' },
        options: { type: 'array', minItems: 2, maxItems: 10, items: { type: 'object', properties: { label: { type: 'string' }, description: { type: 'string' } }, required: ['label'] }, description: 'For choice and choices, each with an own-answer box as well.' },
        placeholder: { type: 'string', description: 'For text.' },
        min: { description: 'For date as YYYY-MM-DD, for slider a number (required).' },
        max: { description: 'As min.' },
        step: { type: 'number', description: 'For slider.' },
        start: { type: 'number', description: 'For slider.' },
        unit: { type: 'string', description: 'For slider.' },
      }, required: ['type', 'question'] } },
    }, required: ['title', 'questions'] },
  },
];

// Listed and answered only in a group's or built-in section's own chat, and all of them only read. `kind` words the descriptions.
const groupTools = kind => [
  {
    name: 'list_group_sessions',
    description: `List the sessions in this ${kind} with their title, id, state, folder, branch and last activity, the ones that need the owner first. Archived sessions are counted, and listed only with include_archived.`,
    inputSchema: { type: 'object', properties: {
      include_archived: { type: 'boolean', description: 'Also list the archived sessions. Defaults to false.' },
      limit: { type: 'integer', minimum: 1, maximum: 200, description: 'The most sessions to list. Defaults to 100.' },
    } },
  },
  {
    name: 'read_group_session',
    description: `Read the end of one session in this ${kind}: its latest messages and tool calls, and any approval it is waiting on. Use an id from list_group_sessions. A session outside this ${kind} is refused.`,
    inputSchema: { type: 'object', properties: {
      session_id: { type: 'string', description: `The id of a session in this ${kind}.` },
      items: { type: 'integer', minimum: 1, maximum: 60, description: 'How many of the latest messages and tool calls to read. Defaults to 20.' },
    }, required: ['session_id'] },
  },
  {
    name: 'github_status',
    description: 'Read the status of GitHub pull requests and issues from their addresses (https://github.com/owner/repo/pull/N or https://github.com/owner/repo/issues/N): state, review, checks, merge state, unresolved threads and the owner\'s next step. Use this instead of running gh for the status of a pull request or issue. One still being read says so: ask again shortly.',
    inputSchema: { type: 'object', properties: {
      urls: { type: 'array', items: { type: 'string' }, minItems: 1, maxItems: MOST_LINKS, description: `The addresses of pull requests or issues, at most ${MOST_LINKS}.` },
    }, required: ['urls'] },
  },
];

const GROUP_TOOLS = groupTools('group');

// Listed to every chat that is given `ctx.subs`, and reaches any session in it. It makes another session act, so a send outside the sender's own
// tree asks, unless the owner's setting lets it go (`inReach` in lib/subs.mjs).
const SEND_TOOL = {
  name: 'send_session',
  description: 'Send a message to another session by its id, even an idle one. The owner approves it unless it is to your parent, sub sessions or siblings, or the owner allows it. A busy one reads it before its next step. No reply is awaited: read a sub session\'s later with read_sub_session, and any other\'s shows only in its own chat. find_sessions finds an id. An archived session is refused until unarchive_session brings it back.',
  inputSchema: { type: 'object', properties: {
    session_id: { type: 'string', description: 'The id of the session to message. A sub session\'s id comes from list_sub_sessions.' },
    message: { type: 'string', description: 'What to tell it. It must stand alone.' },
  }, required: ['session_id', 'message'] },
};

// In a group's or section's chat the ids come from list_group_sessions, and only its members can be read back.
const groupSend = kind => ({
  ...SEND_TOOL,
  description: `Send a message to any other session by its id, even an idle one: one in this ${kind} or any other. The owner approves every send. A busy session is not interrupted and reads it before its next step. This does not wait for a reply: use read_group_session later for one in this ${kind}. Any other session's reply shows only in its own chat. Use find_sessions to look an id up by title. Archived sessions are refused: unarchive one with unarchive_session first.`,
  inputSchema: { ...SEND_TOOL.inputSchema, properties: { ...SEND_TOOL.inputSchema.properties, session_id: { type: 'string', description: `The id of the session to message. One in this ${kind} has its id in list_group_sessions.` } } },
});

// Listed to every chat that is given `ctx.subs`, a group's and a section's included. The six that change another session's place, title or archive
// ask, as send_session does, though a rename, move or take out within an ordinary chat's own tree does not, unless it changes an account or project. The two
// that make a project or group, nest_session, which grants reads, and set_remote_control, which opens a chat to claude.ai, sit outside TREE_WRITE_NAMES and ask every time. The two that read run without a card and give titles, states and chip records, never a transcript.
const IN_TREE_ASKS = 'The owner approves it unless it is this session, your parent, a sibling or a session below this one.';
const LAYOUT_WRITES = [
  {
    name: 'archive_session',
    description: 'Archive a session by its id, with every sub session under it at any depth, which closes their chats and takes them out of the sidebar\'s lists. The owner approves every call. Refused for this session itself, for a group\'s or section\'s own chat, and when the session or one under it is running a turn or waiting for the owner. An archived session is brought back with unarchive_session.',
    inputSchema: { type: 'object', properties: { session_id: { type: 'string', description: 'The id of the session to archive. find_sessions looks one up by title.' } }, required: ['session_id'] },
  },
  {
    name: 'unarchive_session',
    description: 'Bring an archived session back to its place in the sidebar, by its id, with the sub sessions that were archived with it, so send_session can reach it. The owner approves every call. Refused for a group\'s or section\'s own chat.',
    inputSchema: { type: 'object', properties: { session_id: { type: 'string', description: 'The id of the archived session. find_sessions lists archived ones by default.' } }, required: ['session_id'] },
  },
  {
    name: 'set_session_title',
    description: `Set the title GhostShell shows for a session, this one included. ${IN_TREE_ASKS} The title shows in GhostShell only, up to 120 characters. Refused for a group's or section's own chat.`,
    inputSchema: { type: 'object', properties: {
      session_id: { type: 'string', description: 'The id of the session to rename. Its own id renames this session.' },
      title: { type: 'string', description: 'The new title, on one line.' },
    }, required: ['session_id', 'title'] },
  },
  {
    name: 'move_session_to_group',
    description: `Move a session into a group, by the group's name as the sidebar shows it or by its id. ${IN_TREE_ASKS} The session leaves Pinned and any session it was nested under. A name that matches no group, or two, is refused with the names. Refused for a group's or section's own chat.`,
    inputSchema: { type: 'object', properties: {
      session_id: { type: 'string', description: 'The id of the session to move.' },
      group: { type: 'string', description: 'The name of the group, such as Reviewing, matched without regard to case, or its id.' },
    }, required: ['session_id', 'group'] },
  },
  {
    name: 'nest_session',
    description: 'Nest a session under another, by their ids. The owner approves every call, and the card says what it grants: the parent reads it, and the whole family messages, renames, moves and takes out one another with no card. A parent that is nested itself is replaced by its own parent. Refused for a group\'s or section\'s own chat, a routine run, an archived session, itself and its own child.',
    inputSchema: { type: 'object', properties: {
      session_id: { type: 'string', description: 'The id of the session to nest.' },
      parent: { type: 'string', description: 'The id of the session to nest it under.' },
    }, required: ['session_id', 'parent'] },
  },
  {
    name: 'unnest_session',
    description: `Take a session out from under the session it is nested under, by its id. It keeps its group or Pinned place. ${IN_TREE_ASKS} It always asks when that changes the account or project of the session or those linked with it. Refused for a group's or section's own chat and an archived session.`,
    inputSchema: { type: 'object', properties: { session_id: { type: 'string', description: 'The id of the nested session to take out.' } }, required: ['session_id'] },
  },
  {
    name: 'create_project',
    description: 'Create a project, a heading in the sidebar that holds groups, with the name you give. It starts with no groups: create_group adds one. The owner approves every call. A name already used by another project is refused.',
    inputSchema: { type: 'object', properties: { name: { type: 'string', description: 'The project\'s name, on one line, up to 80 characters. The sidebar cuts long names, so keep it short and put the words that set it apart first.' } }, required: ['name'] },
  },
  {
    name: 'create_group',
    description: 'Create a group, by name, on Home or inside a project. The owner approves every call. Tools look a group up by name, so a name already used by any group in any project, or on Home, is refused. move_session_to_group and spawn_task\'s group can use it at once.',
    inputSchema: { type: 'object', properties: {
      name: { type: 'string', description: 'The group\'s name, on one line, up to 80 characters. The sidebar cuts long names, so keep it short and put the words that set it apart first.' },
      project: { type: 'string', description: 'The name or id of the project to put it in, matched without regard to case. Leave it out to put the group on Home.' },
    }, required: ['name'] },
  },
  {
    name: 'move_group_to_project',
    description: 'Move a group into a project, or back to Home when project is left out, by the group\'s name as the sidebar shows it or by its id. The owner approves every call. Names match without regard to case, and a name that matches nothing, or two, is refused with the names. A section such as Pinned or Routines is not a group and cannot be moved. The group\'s sessions go with it.',
    inputSchema: { type: 'object', properties: {
      group: { type: 'string', description: 'The name of the group, such as Reviewing, matched without regard to case, or its id.' },
      project: { type: 'string', description: 'The name or id of the project to move it into, matched without regard to case. Leave it out to move the group to Home.' },
    }, required: ['group'] },
  },
  {
    name: 'move_project',
    description: 'Move a project to a new place in the projects sidebar: before or after another project, each by its name as the sidebar shows it or by its id. Give exactly one of before and after. The owner approves every call. Names match without regard to case, and a name that matches nothing, or two, is refused with the names. Home is not a project and stays first.',
    inputSchema: { type: 'object', properties: {
      project: { type: 'string', description: 'The name or id of the project to move, matched without regard to case.' },
      before: { type: 'string', description: 'The name or id of the project to put it before, matched without regard to case.' },
      after: { type: 'string', description: 'The name or id of the project to put it after, matched without regard to case.' },
    }, required: ['project'] },
  },
  {
    name: 'move_routine_to_project',
    description: 'Move a routine into a project, or back to Home when project is left out, by the routine\'s title as the Routines list shows it or by its id. The routine\'s runs go with it. It changes where the routine shows in the sidebar and nothing about when or how it runs. The owner approves every call. Names match without regard to case, and a name that matches nothing, or two, is refused with the names.',
    inputSchema: { type: 'object', properties: {
      routine: { type: 'string', description: 'The title of the routine, such as Daily digest, matched without regard to case, or its id.' },
      project: { type: 'string', description: 'The name or id of the project to move it into, matched without regard to case. Leave it out to move the routine to Home.' },
    }, required: ['routine'] },
  },
  {
    name: 'set_remote_control',
    description: 'Switch Remote Control on or off for this chat, or another session by its id. While on, anyone signed in to its Claude account can read and message it at claude.ai/code, and ListAgents and SendMessage in that chat can reach the account\'s sessions on other machines. The owner approves every call. The reply says whether it connected.',
    inputSchema: { type: 'object', properties: {
      on: { type: 'boolean', description: 'True to switch it on, false to switch it off.' },
      session_id: { type: 'string', description: 'The id of the session to switch. Leave it out for this chat.' },
    }, required: ['on'] },
  },
];

const LAYOUT_READS = [
  {
    name: 'list_chips',
    description: 'List the chips made with spawn_task, newest first: each with its task id, title, status (open, started or dismissed), the session it started, the session that made it and when. Use it to find which session a chip started.',
    inputSchema: { type: 'object', properties: {
      query: { type: 'string', description: 'Part of the chip\'s title, matched without regard to case.' },
      status: { type: 'string', enum: CHIP_STATUSES, description: 'Only chips with this status.' },
      session_id: { type: 'string', description: 'Only chips made by this session.' },
      limit: { type: 'integer', minimum: 1, maximum: 200, description: 'The most chips to list. Defaults to 50.' },
    } },
  },
  {
    name: 'find_sessions',
    description: 'Find any session on this Mac by part of its title (any case) or by a pull request it links (7969, #7969 or an address), the latest first. Each line has its title, id, state, folder, branch, last activity and group, and says if it is archived, a group\'s or section\'s own chat, or the pull request matched. It gives no transcript. Use the id with send_session or the tools that archive, rename, move or nest a session.',
    inputSchema: { type: 'object', properties: {
      query: { type: 'string', description: 'Part of the title, or a pull request number or address to find the sessions that link it.' },
      include_archived: { type: 'boolean', description: 'Defaults to true, since the session you want is often archived. Pass false to leave archived sessions out.' },
      limit: { type: 'integer', minimum: 1, maximum: 200, description: 'The most sessions to list. Defaults to 100.' },
    }, required: ['query'] },
  },
];

// Listed only with more than one account, and the owner approves every call. See docs/adr/20261104-pin-work-to-an-account.md.
const ACCOUNT_WRITES = [
  {
    name: USE_NAME,
    description: 'Switch the active Claude account, as Use on the Accounts page does. Anything with no pin starts on it from now. A turn that is running keeps its account, and idle chats on another account stop. The owner approves every call. A signed-out account is refused, and so is a name that matches no account.',
    inputSchema: { type: 'object', properties: { account: { type: 'string', description: 'The account to switch to, by the name or id the Accounts page lists, matched without regard to case.' } }, required: ['account'] },
  },
  {
    name: PIN_NAME,
    description: 'Pin a session, group, project or routine to a Claude account, or clear its pin, as the pin menu does. Give exactly one of session_id, group, project and routine, with account (null clears the pin and its overflow). Or give from and to to move every pin on one account to another, or to clear them all when to is null. The owner approves every call. A signed-out account is refused. A turn that is running keeps its account.',
    inputSchema: { type: 'object', properties: {
      session_id: { type: 'string', description: 'The id of the session to pin.' },
      group: { type: 'string', description: 'The name of the group to pin, matched without regard to case, or its id.' },
      project: { type: 'string', description: 'The name of the project to pin, matched without regard to case, or its id.' },
      routine: { type: 'string', description: 'The title of the routine to pin, matched without regard to case, or its id.' },
      account: { type: ['string', 'null'], description: 'The account to pin it to, by name or id, or null to clear its pin. Give it with one item.' },
      from: { type: 'string', description: 'The account whose pins all move, by name or id. Give it with to, and no item.' },
      to: { type: ['string', 'null'], description: 'The account the pins move to, or null to clear them all. An overflow on that account is cleared, since a pin cannot overflow onto itself.' },
    } },
  },
];

const LAYOUT_TOOLS = [...LAYOUT_READS, ...LAYOUT_WRITES];
// A group's or section's chat has no tree, so each of its writes asks.
const GROUP_LAYOUT_TOOLS = [...LAYOUT_READS, ...LAYOUT_WRITES.map(t => ({ ...t, description: t.description.replace(IN_TREE_ASKS, 'The owner approves every call.') }))];

// Listed to an ordinary chat that is given `ctx.subs`, never to a group's, and answered there alone. The two that read are allowed without asking and reach
// sub sessions alone.
const SUB_TOOLS = [
  {
    name: 'list_sub_sessions',
    description: 'List the sub sessions under this session, at every level, as a tree. A sub session is one nested under this one. Sessions your chips started beside it follow. Each line has its title, id, state, folder, branch, last activity, the status of its main pull request (minutes old) and the first sentence of its latest reply, the ones that need the owner first. Archived only with include_archived.',
    inputSchema: { type: 'object', properties: {
      include_archived: { type: 'boolean', description: 'Also list the archived sub sessions. Defaults to false.' },
      limit: { type: 'integer', minimum: 1, maximum: 200, description: 'The most sub sessions to list. Defaults to 100.' },
    } },
  },
  {
    name: 'read_sub_session',
    description: 'Read the end of one sub session of this session, at any depth, or of one its chips started beside it: its latest messages and tool calls, and any approval it is waiting on. Use an id from list_sub_sessions. Any other session is refused.',
    inputSchema: { type: 'object', properties: {
      session_id: { type: 'string', description: 'The id of a sub session of this session, or of a session its chips started beside it.' },
      items: { type: 'integer', minimum: 1, maximum: 60, description: 'How many of the latest messages and tool calls to read. Defaults to 20.' },
    }, required: ['session_id'] },
  },
  SEND_TOOL,
];

// Where Start places the session when spawn_task names no group, as this chat's kind says it.
const placedWhenUnnamed = section => (!section ? 'Start starts the session in this group' : section.place ? `Start starts the session ${STARTS_IN[section.place]}` : 'the chip is refused');

// In a group chat spawn_task names its folder, for the same reason. In the chat of a section that cannot hold a new session it is refused.
// `section` is the built-in section the chat belongs to, or null for a group's chat.
const forGroup = (tools, section) => tools.map(t => (t.name !== 'spawn_task' ? t : {
  ...t,
  description: !section || section.place ? t.description.replace(', and set parent to open it under the project\'s main session', '') : `Refused in this chat: this section cannot hold a new session, so no chip can start one. Tell the owner, and suggest starting the work ${ELSEWHERE}.`,
  inputSchema: {
    ...t.inputSchema,
    // A group's or section's chat has no family to open a session under.
    properties: {
      ...Object.fromEntries(Object.entries(t.inputSchema.properties).filter(([key]) => key !== 'parent')),
      cwd: { type: 'string', description: 'Absolute folder for the new session. Required here, as this session has no folder of its own to default to.' },
      group: { type: 'string', description: `The name of a group as the sidebar shows it, such as Reviewing, or its id. The new session opens in that group. Leave it out and ${placedWhenUnnamed(section)}.` },
    },
    required: [...t.inputSchema.required, 'cwd'],
  },
}));

const FOR_GROUP = forGroup(TOOLS, null);

// With more than one account listed, spawn_task may suggest which one the new session starts on. The owner confirms it on the card.
const ACCOUNT_FIELD = { type: 'string', description: 'The Claude account the new session starts on, by the name or id the Accounts page lists. The owner sees it on the chip and confirms it by pressing Start. Leave it out to follow the pins of the place it opens in.' };
const withAccount = tools => tools.map(t => (t.name !== 'spawn_task' ? t : { ...t, inputSchema: { ...t.inputSchema, properties: { ...t.inputSchema.properties, account: ACCOUNT_FIELD } } }));
const ACCOUNT_REFUSAL = 'spawn_task account must be one name or id from the Accounts page. Leave it out to follow the pins.';

// The tools of a group's chat, or of the chat of one of the built-in sections, whose `section` says whether it can hold a new session. `sessions` adds
// send_session and the tools that find, archive, rename and move sessions.
function toolsInGroup({ section }, sessions) {
  const tools = section ? [...forGroup(TOOLS, section), ...groupTools('section')] : [...FOR_GROUP, ...GROUP_TOOLS];
  return sessions ? [...tools, groupSend(section ? 'section' : 'group'), ...GROUP_LAYOUT_TOOLS] : tools;
}

const toolName = name => `mcp__${SERVER}__${name}`;
export const TOOL_NAMES = TOOLS.map(t => toolName(t.name));
export const GROUP_READ_NAMES = GROUP_TOOLS.map(t => toolName(t.name));
export const SEND_NAME = toolName('send_session');
export const SUB_READ_NAMES = SUB_TOOLS.map(t => toolName(t.name)).filter(name => name !== SEND_NAME);
export const LAYOUT_WRITE_NAMES = LAYOUT_WRITES.map(t => toolName(t.name));
// The writes that go without a card when the target is in the caller's own tree. Archiving and unarchiving ask for every target.
export const MOVE_NAME = toolName('move_session_to_group');
export const NEST_NAME = toolName('nest_session');
export const UNNEST_NAME = toolName('unnest_session');
export const TREE_WRITE_NAMES = [toolName('set_session_title'), MOVE_NAME, UNNEST_NAME];
// Asked about in every permission mode like the layout writes, with or without more than one account listed.
export const ACCOUNT_WRITE_NAMES = ACCOUNT_WRITES.map(t => toolName(t.name));
export const LAYOUT_READ_NAMES = LAYOUT_READS.map(t => toolName(t.name));
// The card's one line for a write of the layout, from the tool's full name.
export const layoutWriteSummary = (tool, input, subs, groups, own, sessionId) => {
  const name = tool.slice(toolName('').length);
  if (name === 'nest_session') return nestSummary(input, subs);
  if (name === 'set_remote_control') return remoteSummary(input, subs, sessionId);
  return name === 'unnest_session' ? unnestSummary(input, subs, groups) : layoutSummary(name, input, subs, groups, own);
};
export const accountWriteSummary = (tool, input, subs, groups, accounts) => accountSummary(tool.slice(toolName('').length), input, subs, groups, accounts);

export function makeChips(stateDir) {
  const file = path.join(stateDir, 'chips.json');
  let chips = {};
  try { chips = JSON.parse(fs.readFileSync(file, 'utf8')); } catch {}
  // chips.json decides where sessions nest, and a cut-off write would load as no chips and be written over on the next put.
  const save = () => {
    const temp = `${file}.${process.pid}.tmp`;
    fs.writeFileSync(temp, JSON.stringify(chips));
    fs.renameSync(temp, file);
  };
  return {
    list: () => Object.values(chips),
    // Keyed by the tool_use id, so a chip in any transcript, Desktop's included, can be looked up from the chat.
    forSession: sessionId => Object.values(chips).filter(c => c.sessionId === sessionId),
    get: toolUseId => chips[toolUseId] || null,
    put(chip) { chips[chip.toolUseId] = { ...chips[chip.toolUseId], ...chip }; save(); return chips[chip.toolUseId]; },
    byTaskId: taskId => Object.values(chips).find(c => c.id === taskId) || null,
    // Each session a chip started, mapped to where it nests: the maker's parent when the chip recorded one, else the maker.
    links: () => new Map(Object.values(chips).filter(c => c.status === 'started' && c.startedId && c.sessionId).map(c => [c.startedId, c.nestUnder || c.sessionId])),
    // The maker of each session a chip started, so a maker still reaches one that shows beside it. An old chip's session links to its maker,
    // and shows beside it when the maker is nested itself.
    startedBy: () => new Map(Object.values(chips).filter(c => c.status === 'started' && c.startedId && c.sessionId).map(c => [c.startedId, c.sessionId])),
    // The title the parent gave each started session in spawn_task.
    titles: () => new Map(Object.values(chips).filter(c => c.status === 'started' && c.startedId && typeof c.title === 'string' && c.title.trim()).map(c => [c.startedId, c.title])),
  };
}

const text = (t, isError = false) => ({ content: [{ type: 'text', text: t }], ...(isError ? { isError: true } : {}) });

// Read when asked for, so an edit to the guide shows in the next chat without a restart.
const GUIDE = new URL('./widget-guide.md', import.meta.url);

function widgetGuide() {
  try {
    return text(fs.readFileSync(GUIDE, 'utf8'));
  } catch (err) {
    return text(`The widget guide could not be read (${err.code || 'error'}). Write the widget from the show_widget description, and keep it a small fragment.`, true);
  }
}

const GROUP_CALLS = { list_group_sessions: listGroupSessions, read_group_session: readGroupSession, github_status: githubStatus };

const SUB_CALLS = { list_sub_sessions: listSubSessionsWithPulls, read_sub_session: readSubSession };

// Every chat given `ctx.subs` sends the same way. A group's or section's reply points at the members it can read back.
const SEND_CALLS = { send_session: (args, { subs, group }) => sendSession(args, subs, group ? groupReader(group) : null) };

// Every chat given `ctx.subs` finds sessions and chips and changes the layout the same way. The writes are held for the owner's card by the runner.
const LAYOUT_CALLS = {
  list_chips: (args, { chips }) => listChips(args, chips),
  find_sessions: (args, { subs, groups }) => findSessions(args, subs, groups?.() ?? []),
  archive_session: (args, { subs }) => archiveSession(args, subs),
  unarchive_session: (args, { subs }) => unarchiveSession(args, subs),
  set_session_title: (args, { subs }) => setSessionTitle(args, subs),
  move_session_to_group: (args, { subs, groups, group }) => moveSession(args, subs, groups?.() ?? [], group?.id),
  nest_session: (args, ctx) => nestSession(args, ctx),
  unnest_session: (args, { subs, groups }) => unnestSession(args, subs, groups?.() ?? []),
  create_project: (args, { subs }) => createProject(args, subs),
  create_group: (args, { subs, groups }) => createGroup(args, subs, groups?.() ?? []),
  move_group_to_project: (args, { subs, groups }) => moveGroupToProject(args, subs, groups?.() ?? []),
  move_project: (args, { subs }) => moveProject(args, subs),
  move_routine_to_project: (args, { subs }) => moveRoutineToProject(args, subs),
  set_remote_control: (args, ctx) => setRemoteControl(args, ctx),
};

// Every chat given `ctx.subs` and more than one account switches and pins the same way. The owner's card is raised by the runner.
const ACCOUNT_CALLS = {
  [USE_NAME]: (args, { subs, accounts }) => useAccount(args, subs, accounts?.() ?? []),
  [PIN_NAME]: (args, { subs, groups, accounts }) => pinAccount(args, subs, groups?.() ?? [], accounts?.() ?? []),
};
// A refusal is worded for the model. Anything else is logged here and told as a bare failure, so no path or stack reaches the chat.
function toolFailed(name, err) {
  if (err.refusal) return text(err.message, true);
  console.error(`${name} failed: ${err.stack || err}`);
  return text(`${name} could not finish (${err.code || 'error'}).`, true);
}

// Starting a session waits on the CLI to name it, so a call can answer with a promise.
function callWith(calls, name, args, context) {
  try {
    const done = calls[name](args, context);
    return done instanceof Promise ? done.then(text, err => toolFailed(name, err)) : text(done);
  } catch (err) {
    return toolFailed(name, err);
  }
}

function callTool(name, args, ctx) {
  if (Object.hasOwn(GROUP_CALLS, name) && ctx.group) return callWith(GROUP_CALLS, name, args, ctx.group);
  if (Object.hasOwn(SUB_CALLS, name) && ctx.subs && !ctx.group) return callWith(SUB_CALLS, name, args, ctx.subs);
  if (Object.hasOwn(SEND_CALLS, name) && ctx.subs) return callWith(SEND_CALLS, name, args, ctx);
  if (Object.hasOwn(LAYOUT_CALLS, name) && ctx.subs) return callWith(LAYOUT_CALLS, name, args, ctx);
  if (Object.hasOwn(ACCOUNT_CALLS, name) && ctx.subs) return callWith(ACCOUNT_CALLS, name, args, ctx);
  if (name === 'spawn_task') {
    if (!args.title || !args.prompt) return text('spawn_task needs a title and a prompt.', true);
    if (args.model && (typeof args.model !== 'string' || !MODEL.test(args.model))) return text('spawn_task model must be an alias such as opus, sonnet or haiku, or a full model id.', true);
    if (args.effort && !EFFORTS.includes(args.effort)) return text(`spawn_task effort must be one of ${EFFORTS.join(', ')}.`, true);
    // A section that cannot hold a new session cannot hold a chip's either, which would be started in its place.
    if (ctx.group?.section && !ctx.group.section.place) return text(startRefusal(ctx.group.section), true);
    let group;
    if (args.group != null && !(typeof args.group === 'string' && !cleanName(args.group))) {
      if (typeof args.group !== 'string') return text('spawn_task group must be the name of a group or its id.', true);
      const picked = groupNamed(args.group, ctx.groups?.() ?? [], 'spawn_task');
      if (picked.refusal) return text(picked.refusal, true);
      ({ group } = picked);
    }
    // A station with one account lists none to name, so the field is ignored there as any unknown one is.
    let account;
    const listed = ctx.accounts?.() ?? [];
    if (listed.length > 1 && args.account != null && !(typeof args.account === 'string' && !args.account.trim())) {
      account = typeof args.account === 'string' ? accountNamed(args.account, listed) : null;
      if (!account) return text(ACCOUNT_REFUSAL, true);
    }
    let parent;
    if (args.parent != null && !(typeof args.parent === 'string' && !args.parent.trim())) {
      if (typeof args.parent !== 'string') return text('spawn_task parent must be the id of a session.', true);
      if (ctx.group) return text(`spawn_task parent is not available in a ${ctx.group.section ? 'section' : 'group'} session, which has no family. Use group to place the chip.`, true);
      if (group) return text('spawn_task takes parent or group, not both. parent opens the session under that session, in its group; group opens it in a group on its own.', true);
      if (!ctx.subs) return text('spawn_task parent is not available in this chat.', true);
      const refused = chipParentRefusal(ctx.subs, ctx.groups?.() ?? [], args.parent.trim());
      if (refused) return text(refused, true);
      parent = args.parent.trim();
    }
    // A group's session works in a private folder under the state folder, so a chip never defaults to it or names anything in the state folder.
    if (ctx.group && !args.cwd) return text(`spawn_task needs a cwd in a ${ctx.group.section ? 'section' : 'group'} session. Use the folder the work belongs in.`, true);
    if (ctx.group) {
      try { workFolder(args.cwd, ctx.group.stateDir); } catch (err) { return toolFailed('spawn_task', err); }
    }
    const chip = ctx.chips.put({
      id: `task_${crypto.randomBytes(4).toString('hex')}`, toolUseId: ctx.toolUseId || `chip-${crypto.randomUUID()}`, sessionId: ctx.sessionId,
      title: String(args.title).slice(0, 120), tldr: args.tldr || '', prompt: args.prompt, cwd: args.cwd || ctx.cwd, ...(args.model && { model: args.model }), ...(args.effort && { effort: args.effort }), ...(group && { group: group.id }), ...(parent && { parent }), ...(account && { account: account.id }), status: 'open', at: Date.now(),
    });
    return text(`Chip created (task_id: ${chip.id})${group ? `, to open in the group "${group.name}"` : ''}${parent ? `, to open under the session ${parent}` : ''}${account ? `, to suggest the account "${cleanName(args.account)}"` : ''}. The user sees a card with Start and Dismiss in GhostShell. Carry on with the current task.`);
  }
  if (name === 'dismiss_task') {
    const chip = ctx.chips.byTaskId(args.task_id);
    if (!chip) return text(`No chip with task_id ${args.task_id}.`, true);
    if (chip.status !== 'open') return text(`That chip was already ${chip.status}, so it was left alone.`);
    ctx.chips.put({ ...chip, status: 'dismissed', reason: args.reason || '' });
    return text('Chip withdrawn.');
  }
  if (name === 'mark_chapter') return text('Chapter marked.');
  if (name === 'widget_guide') return widgetGuide();
  if (name === 'show_widget') {
    if (args.data_source === undefined) return text('The widget is showing in the chat.');
    const { error } = readSource(args.data_source);
    if (error) return text(`The widget is showing in the chat, but it will get no data. ${error} Fix data_source and call show_widget again.`, true);
    return text('The widget is showing in the chat. Its data will follow through onData.');
  }
  if (name === 'show_form') {
    if (!ctx.toolUseId) return text('show_form could not be shown, because this call carries no tool use id. Ask the owner in your reply instead.', true);
    const form = readForm(args);
    if (form.error) return text(`${form.error} Fix it and call show_form again.`, true);
    // A call delivered twice never reopens a form the owner has settled.
    if (!ctx.forms.get(ctx.toolUseId)) ctx.forms.put({ toolUseId: ctx.toolUseId, sessionId: ctx.sessionId, ...form, status: 'open', at: Date.now() });
    return text('The form is showing in the chat. End your turn now. The owner\'s answers, or a note that they skipped it, arrive as their next message. They may also reply in their own words.');
  }
  return text(`GhostShell has no tool called ${name}.`, true);
}

// One JSON-RPC message from the CLI in, one reply out, or a promise of one for a call that has to wait. Notifications get the empty
// acknowledgement the CLI expects. `ctx.group` is set for the chat of a group or a built-in section alone, and is what gives it the group tools. `ctx.subs` gives
// every chat send_session, and the other chats the tools for their sub sessions too.
export function handleMcp(message, ctx) {
  const reply = result => ({ jsonrpc: '2.0', id: message.id ?? 0, result });
  if (!message.method || message.method.startsWith('notifications/')) return { jsonrpc: '2.0', result: {}, id: 0 };
  if (message.method === 'initialize') {
    return reply({ protocolVersion: message.params?.protocolVersion || '2025-06-18', capabilities: { tools: {} }, serverInfo: { name: SERVER, version: '0.1.0' } });
  }
  if (message.method === 'tools/list') {
    const tools = ctx.group ? toolsInGroup(ctx.group, !!ctx.subs) : ctx.subs ? [...TOOLS, ...SUB_TOOLS, ...LAYOUT_TOOLS] : TOOLS;
    // Switching and pinning need an account to choose between, so with one listed they are not offered.
    if ((ctx.accounts?.().length ?? 0) < 2) return reply({ tools });
    return reply({ tools: withAccount(ctx.subs ? [...tools, ...ACCOUNT_WRITES] : tools) });
  }
  if (message.method === 'tools/call') {
    const toolUseId = message.params?._meta?.['claudecode/toolUseId'];
    const done = callTool(message.params?.name, message.params?.arguments || {}, { ...ctx, toolUseId });
    return done instanceof Promise ? done.then(reply) : reply(done);
  }
  return { jsonrpc: '2.0', id: message.id ?? 0, error: { code: -32601, message: `Method not found: ${message.method}` } };
}
