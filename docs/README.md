# GhostShell docs

The detail behind GhostShell, the browser chat client for Claude Code sessions on a Mac, one page for each part.

- [How it works](how-it-works.md): where sessions come from, how a chat runs, approvals, settings, reading long sessions and the look.
- [Chat](chat.md): the prompt box, quotes, the model menu, slash commands, the context ring, live work, tool calls, notices and messages between chats.
- [What works](what-works.md): Remote Control, messages to other machines, slash commands and Desktop-only tools from a GhostShell session, each with the date it was last checked.
- [Attachments](attachments.md): images, files and the image viewer.
- [Session list](session-list.md): views, rows, new sessions, groups, pins, nesting, sub session status, subagents, projects, search, archiving, renaming and keys.
- [Tools](tools.md): the `capcom` MCP server (chips, chapters, sub sessions, group and section sessions, widgets, forms, questions) and Claude in Chrome.
- [Terminal](terminal.md): the terminal panel and `!` commands.
- [Routines](routines.md): how GhostShell runs your routines, and the Routines page that adds, edits and deletes them.
- [Scheduled sessions](scheduled-sessions.md): a session that starts once at a date and time, and the Scheduled sessions page.
- [Setup](setup.md): the password, starting the server, tests, sign-in, passkeys and installing the app.
- [Configuration](configuration.md): `config.json`, `config.local.json` and the environment variables.
- [Always on](always-on.md): the launchd agent and Capcom.app.
- [Remote access](remote-access.md): reverse proxies, https, cookies, passkeys and request sizes.
- [The page](front-end.md): Preact, htm, the vendored libraries and the main files.
- [The Swift app](../apple/README.md): the native Mac app that will replace the page.
- [The parity ledger](parity.md): how closely the Mac app matches the web page, row by row.

The reasons behind the design are in [the decision records](adr/README.md), one record per decision.
