# Answer a linked computer's permission cards through a hook there and messages between sessions

- Status: Accepted
- Deciders: Eli
- Date: 2026-12-29
- Tags: remote-control, approvals, hooks, sessions, security

Technical Story: https://github.com/kulesy/ghostshell/issues/386

## Context and Problem Statement

GhostShell [opens a linked project's sessions on its computer](20261225-sessions-on-a-linked-computer.md), where each one asks before a tool call. Those cards show on claude.ai only, so the owner has to leave GhostShell to answer them. How does a card get from that computer to GhostShell, and how does the answer get back, when the computer allows no admin rights, no open port, no tunnel and no bypass permission mode?

## Decision Drivers

- The session stays in prompting mode, and the owner answers each card.
- The card's text goes through claude.ai, which already shows it, and through no other service.
- If our part fails, the card on claude.ai still works.
- GhostShell never reads or sends the account's token.

## Considered Options

1. A Claude Code hook on the computer, with cards and answers sent as messages between sessions by `claude -p --cloud`
2. Attach to the session from this Mac with `claude --cloud=<session id>`
3. Relay the cards through a channel, Claude Code's plugin for chat apps
4. Call the claude.ai endpoints the web page uses, with the account's sign-in

## Decision Outcome

Chosen option: "A Claude Code hook on the computer", because it is the only one that works on this account with documented commands. Attaching answers "not enabled for your account", `claude remote-control` refuses `--channels`, and the endpoints are private. What follows was measured on CLI 2.1.358 on 29 Dec 2026.

- **Hook.** `laptop/ghostshell-ask.mjs` is one file with no dependencies that the owner copies to the computer and names in that user's own Claude Code settings. It runs on `PermissionRequest`, sends the card and waits for the answer. claude.ai shows the same card all along, and the first answer wins. It also runs on `UserPromptSubmit`, to stop an answer from reaching Claude as a message.
- **Mailbox.** A message needs a session to go to, so GhostShell keeps one process per linked account with Remote Control on. It has no tools, and a hook blocks each prompt it gets, so a card starts no turn and costs nothing. GhostShell reads the card from the row the CLI prints about the blocked prompt. The process is not a chat, so a restart does not wait for it and no list shows it.
- **Which sessions.** GhostShell ends the first message of a session it starts with a line naming the row and the mailbox. The hook reads that line from the first message only, so it stays quiet in a session GhostShell did not start, and a file or web page the session reads later cannot name another mailbox. GhostShell takes any line of that shape out of the prompt and always adds its own last, which is the one the hook trusts. With no mailbox connected, that line says `none` and the cards stay on claude.ai.
- **Answer.** The hook makes a one-time code of 16 random bytes for each card and accepts an answer only with that code. GhostShell answers with allow, deny or the picked answers. The hook runs the call it was asked about and takes no command text from the answer.
- **Check.** The hook reports back once it has acted, or once the card was answered on claude.ai, and tries the report up to 3 times. Without it within 20 seconds of an answer here, the card says GhostShell could not reach the session and links to it on claude.ai.
- **Answered on claude.ai.** The hook watches the transcript for the call to start or finish. An allowed call is logged as started at once. A subagent's call gets no such row in any file, so its card here clears only when the call has its result.
- **Lost messages.** A message sent while the mailbox was stopped normally fails, and one sent after it was killed is accepted and lost. So the hook sends an open card again, 10 seconds after a failure and 3 minutes after a success. A card not heard from in 7 minutes shows as unreachable, also while the mailbox stays down, and one older than 25 hours is dropped, because the hook stops after 24. A row whose only cards are unreachable does not count as waiting on the owner. While the mailbox is not connected, the row's panel says to answer prompts on claude.ai.
- **Long cards.** A field over 100,000 characters is cut. GhostShell then refuses Allow and links to claude.ai, because the owner has not seen all of it.

### Why a code and no signature

Any session on the same claude.ai account can message the mailbox or the session on the computer. It could show a made-up card here, but the answer to it would carry a code no hook is waiting for. To answer a real card it would need that card's code, which goes from the hook to the mailbox and into no chat. Someone who can read the mailbox's messages is signed in to the account, and can already press Allow on claude.ai. A signature would need a key on both computers and would stop nobody else.

Claude Code tells a session never to take another session's message as approval, and that still holds. Claude does not see these answers. The owner installs the hook, and the hook decides on the code.

### Consequences

- ✅ The computer needs Claude Code, Node and one file in the user's own folder.
- ✅ A session whose hook is missing or fails works as it did before, with its cards on claude.ai.
- ❌ The computer needs Node. Without it the cards stay on claude.ai.
- ❌ The text of each card, such as a command or a changed file, is kept on this Mac, in the mailbox's transcript and while the card is open in the state folder.
- ❌ There is no Always allow, because a rule belongs in the computer's own settings.
- ❌ A CLI update can break it. The row that carries a card and the shape of a transcript are not promised interfaces. The cards then stay on claude.ai.

## Pros and Cons of the Options

### A hook on the computer and messages between sessions

- ✅ `claude -p --cloud` and both hooks are documented
- ✅ Nothing on the computer listens for a connection
- ❌ Each message takes about a second, and the hook has to poll the transcript for the answer

### Attach from this Mac

- ✅ GhostShell could show the whole chat, with nothing to install on the computer
- ❌ Not enabled for the account

### A channel

- ✅ Has its own way to relay a card
- ❌ `claude remote-control` does not take `--channels`

### Call the claude.ai endpoints directly

- ✅ Nothing to install on the computer
- ❌ The endpoints are private, and GhostShell would send the account's token itself

## Links

- Adds to [Open a linked project's sessions on its computer](20261225-sessions-on-a-linked-computer.md)
