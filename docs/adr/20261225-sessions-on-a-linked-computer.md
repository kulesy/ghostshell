# Open a linked project's sessions on its computer with `claude --cloud`, run through `script`

- Status: Accepted
- Deciders: Eli
- Date: 2026-12-25
- Tags: remote-control, projects, sessions, child-process, pty, security

Technical Story: https://github.com/kulesy/ghostshell/issues/386

## Context and Problem Statement

Some of a project's work has to run on another computer, such as a work laptop that holds the code. The owner wants Start on a chip, a new session and a spawn from a group's chat to open there, with every tool call still approved on that computer. The computer may allow no admin rights, no tunnel and no bypass permission mode.

A computer running `claude remote-control` shows up as an environment on one claude.ai account. How does GhostShell open a session in that environment, and how does it know that the session opened there?

## Decision Drivers

- The other computer needs Claude Code and nothing else.
- A session meant for that computer must never run somewhere else without the owner being told.
- No dependency and no native module.
- A project with no linked computer works as before.

## Considered Options

1. `claude /remote-env` to list the computers and `claude --cloud` to start a session on one, both run through `script`
2. Run a GhostShell or an agent of its own on the other computer and reach it over a private network
3. Call the claude.ai endpoints the CLI uses, with the account's sign-in

## Decision Outcome

Chosen option: "`claude /remote-env` and `claude --cloud`, through `script`", because the other computer only runs Claude Code and GhostShell never handles the account's token. Anthropic does not document this as a way to start a session on a computer. What follows was measured on CLI 2.1.358 on 25 Dec 2026.

- **Listing.** `claude /remote-env` draws a menu of `label  env_xxx` rows and creates no session. A computer's label is `HOST:folder:abcd`, and Anthropic's cloud environments have plain names, so only the first kind is listed. GhostShell stops the process once the rows are up. Every signed in account is asked, and a start asks only the linked computer's account.
- **Linking.** A project's `runsOn` holds the environment's id, the computer's name, its folder and the account. The server takes all but the id from its own fresh list. The id stayed the same across a restart of `claude remote-control`, while the last part of the label changed.
- **Starting.** `claude --cloud=<prompt> --name=<title>` with `remote.defaultEnvironmentId` in `--settings` and `--permission-mode default`, which prints the session's claude.ai address. The prompt is one argument with its flag, so one starting with `-` stays a prompt. A prompt that is only a session id or a claude.ai address is refused, because `--cloud` attaches to it.
- **Checking.** When the environment is not there, the CLI opens a session in Anthropic's cloud and exits 0. So GhostShell lists first and refuses when the computer is offline, and then reads the CLI's debug log for `created session: environment_kind=bridge environment_id=<id>`. Anything else is an error that carries the link, no row is kept and a chip stays open. The log goes to a private temporary folder and is removed.
- **Folder.** `--cloud` uploads the repo it is run in, so both commands run in `computers/` in the state folder, which is in no repo.
- **Rows.** A started session is a row in `remote-sessions.json` with its address, title, computer and folder. It has no transcript and no chat on this Mac, so every route that would start, message, configure or read a chat for it refuses and gives the address.
- **What stays here.** Routines, scheduled sessions and a group's own chat run on this Mac. When the computer is offline, the page asks before it starts anything here. The server's refusal says which folder a start on this Mac would use, and with more than one account which account, or why this Mac cannot start it. The question names them, the start posts them back, and the server refuses when either has changed, so the page asks again.

### Why `script`, which the terminal panel does without

[The terminal record](20261023-terminal-without-a-pty.md) rejected a PTY, `script` included, because the panel would need a terminal emulator, a shell has no end to a command and a shell that stays open keeps state. None of that applies here. Both commands fail without a terminal, each runs once and ends, nobody sees the screen, and GhostShell reads only the menu rows and the `View:` address from it. `stty` sets the size once. `script`'s flags are macOS's. The tests run claude without it, and one macOS test runs the real `script`.

### Consequences

- ✅ The other computer needs no admin rights, no open port and no change of permission mode.
- ✅ No dependency, and nothing changes for a project that is not linked.
- ❌ GhostShell cannot read, message or tell the state of a session on another computer. The row is a link. Since 29 Dec 2026 its [permission cards can show in GhostShell](20261229-cards-from-a-linked-computer.md).
- ❌ A computer that goes offline between the list and the start still leaves one cloud session behind, which GhostShell reports with its link and cannot prevent.
- ❌ The model, effort, mode and folder chosen on this Mac are not sent, and attachments are refused. GhostShell asks for prompting mode with `--permission-mode default` and leaves the model and effort to the computer. On 29 Dec 2026 a session started this way asked before it ran a command, on a Mac and on a Windows computer.
- ❌ A CLI update can break it, because none of the screen or log text is a promised interface:

| What changes | What the owner sees |
| --- | --- |
| The menu's rows or the computer's label | No computer is listed, the menu says so or names the error, and Start says the computer is offline |
| `--cloud` or the `View:` line | "claude did not open a session" with the CLI's last line |
| The debug log line | "GhostShell could not tell whether the session opened", with the address to check |
| `remote.defaultEnvironmentId` is ignored | The session opens in the cloud, which the log check reports with its address |

## Pros and Cons of the Options

### `claude /remote-env` and `claude --cloud` through `script`

- ✅ Only the CLI talks to claude.ai, with its own sign-in
- ❌ Reads text drawn for people, on a route Anthropic does not document

### A service of our own on the other computer

- ✅ GhostShell could show the chat and its approvals
- ❌ Needs something installed there and a way in, which the computer does not allow

### Call the claude.ai endpoints directly

- ✅ No terminal and no screen text
- ❌ The endpoints are private too, and GhostShell would read and send the account's token itself

## Links

- [Run terminal commands on pipes with no PTY](20261023-terminal-without-a-pty.md)
- [Keep two Claude accounts signed in and switch GhostShell between them](20261102-switch-claude-accounts.md), whose accounts the list asks
