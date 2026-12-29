# What works from a GhostShell session

A GhostShell chat is a headless Claude Code process ([how it works](how-it-works.md#chatting)), so a few things you know from a terminal or Claude Desktop behave differently here. Each section gives the date someone last checked it and the CLI version they used. Check again after a CLI update, because most of this is not in Claude Code's published docs.

| What | From a GhostShell session | Last checked |
| --- | --- | --- |
| Remote Control | Works, from the model menu or with `set_remote_control` | 24 Dec 2026, CLI 2.1.358 |
| Messages to your sessions on other machines | Works while Remote Control is on | 22 Dec 2026, CLI 2.1.354 |
| Starting a session on another computer | Works for a project linked to it | 25 Dec 2026, CLI 2.1.358 |
| Approving a held message | Works, one message at a time | 22 Dec 2026, CLI 2.1.354 |
| Slash commands | Most work, a few need a terminal | 22 Dec 2026, CLI 2.1.354 |
| Desktop-only tools | Not available | 22 Dec 2026, CLI 2.1.354 |

## Remote Control

Open the model menu in a chat and switch on Remote Control. The chat connects to the claude.ai account it runs on, which does two things:

- Claude in that chat can find and message your sessions on other machines ([below](#messages-to-another-machine)).
- The chat is listed at claude.ai/code and in the Claude app. Anyone signed in to that account can read it and send it messages from there.

Claude can also switch it, for its own chat or another session by id, with [`set_remote_control`](tools.md#finding-and-changing-sessions). You answer a card each time, in every permission mode. The call waits up to 30 seconds and tells Claude whether the chat connected.

On 24 Dec 2026, with CLI 2.1.358, a chat on a test server switched itself on with the tool, and `ListAgents` later in the same turn listed 6 sessions on another machine, all offline. Nobody has tried sending one of them a message that way.

The switch is off until you turn it on, and GhostShell remembers it for each chat. The menu shows whether the chat is connecting, connected or failed, with the CLI's reason for a failure. While the switch is on:

- The 30 minute idle stop leaves the chat running, so a message from another machine can reach it.
- After a restart, an account switch or a crash, GhostShell starts the chat and connects it again. That takes up to three minutes when the chat was in use just before, because GhostShell first waits two minutes to be sure no other app has it open. A message from you connects it sooner.
- After a failure it waits for you. Switch it off and on, or ask Claude to switch it on again.

Archiving the chat switches it off.

### When it will not connect

Remote Control needs a claude.ai sign-in on a Pro, Max, Team or Enterprise plan. An API key does not work. On Team and Enterprise an admin can switch it off for the organisation. It also stays off with Bedrock, Vertex or Foundry, with a custom `ANTHROPIC_BASE_URL`, and with `disableRemoteControl`, `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` or `CLAUDE_CODE_DISABLE_FEATURE_FLAGS` set. This list comes from Claude Code's docs, and nobody has tried each case in GhostShell.

## Messages to another machine

To message a session on another computer:

1. On the other computer, run `/remote-control` in the Claude Code session. It must be signed in to the same claude.ai account as your GhostShell chat. Claude Code's docs ask for version 2.1.224 or later on macOS, Linux and WSL 2, and 2.1.234 or later on Windows.
2. In GhostShell, switch on Remote Control in the chat you want to use, or ask Claude there to do it and allow the card.
3. Ask Claude in that chat to list your other sessions, then to message the one you want. The other computer shows as a Remote Control session.

Ask for the answer in the message itself, for example "reply with the SendMessage tool, to the address in this message's `from` attribute". A session told only to "reply" can answer in its own chat, where you will not see it from here.

The CLI does not report whether a session on another machine read your message. A reply is the only sign that it did.

### Replies to a chat in Bypass permissions

The CLI holds a message when one chat bypasses permission prompts and the other asks for them. A GhostShell chat in Bypass permissions therefore holds most replies from another machine. The reply shows as a card with Allow and Deny, and Claude sees it once you press Allow ([held messages](chat.md#held-messages)).

## Sessions on another computer

A project can be linked to a computer, so its new sessions run there. Start on a chip, a new session and a spawn from a group's chat all open on that computer, in the folder it was started in. Each tool call still asks first, on claude.ai or [in GhostShell](#approve-its-cards-in-ghostshell).

1. On the other computer, run `claude remote-control` in the folder the work is in, signed in to one of the claude.ai accounts GhostShell has. Leave it running.
2. In GhostShell, open the project's menu and pick the computer under Runs on.

The session's row opens claude.ai, and that is where you read it and reply. GhostShell cannot read it, message it or tell whether it is working. A chat here can still message it by name while Remote Control is on ([above](#messages-to-another-machine)). When the computer is offline, nothing starts until you choose to start on this Mac. Routines, scheduled sessions and a group's own chat always run on this Mac.

Anthropic does not document this route, so a CLI update can break it ([the record](adr/20261225-sessions-on-a-linked-computer.md) says what you would see).

### Approve its cards in GhostShell

A hook on the other computer sends each permission card to GhostShell, where you press Allow or Deny as you do for a chat on this Mac. The session's row then says it waits on you and opens in GhostShell, with the card in its panel. claude.ai shows the same card, and the first answer counts. The computer needs Node, and no admin rights.

1. On the other computer, copy `laptop/ghostshell-ask.mjs` from this repo to `.claude/ghostshell/ghostshell-ask.mjs` in your home folder.
2. Add the hook to `.claude/settings.json` in your home folder, with the file's full path. On Windows write the path with forward slashes.

```json
{
  "hooks": {
    "PermissionRequest": [
      { "hooks": [{ "type": "command", "command": "node", "args": ["/full/path/to/.claude/ghostshell/ghostshell-ask.mjs"], "timeout": 86400 }] }
    ],
    "UserPromptSubmit": [
      { "hooks": [{ "type": "command", "command": "node", "args": ["/full/path/to/.claude/ghostshell/ghostshell-ask.mjs"] }] }
    ]
  }
}
```

3. Start a new session from GhostShell. The hook does nothing in a session you started any other way.

The text of a card, such as a command or a changed file, is kept on this Mac too. There is no Always allow, and a card too long to show in full can only be allowed on claude.ai. When GhostShell cannot reach the session, the card says so and links to it. The row then stops saying it waits on you, but it still opens the card. A card you allow on claude.ai goes once the call starts, or once it finishes for a subagent's call. While GhostShell's card mailbox for the account is not connected, the session's panel says to answer prompts on claude.ai. [The record](adr/20261229-cards-from-a-linked-computer.md) says how it works.

## Slash commands

Type / for the commands a chat can run ([the list](chat.md#skills-and-slash-commands)). The list is the CLI's own, so a command missing from it does not run here.

- **`/context`, `/model`, `/compact` and your skills** are in the list. `/context` and `/model` were run on the date above.
- **`/remote-control` and `/resume`** answer "isn't available in this environment". Use the Remote Control switch or ask Claude to turn it on, and open the session from GhostShell's own list.
- **`/clear`** is left out on purpose ([why](chat.md#where-the-list-comes-from)).

## Desktop-only tools

The CLI gives a headless chat none of these, so they stay in Claude Desktop:

- The in-app browser. [Claude in Chrome](tools.md#claude-in-chrome) works here instead.
- The iOS Simulator panel.
- Computer use.
