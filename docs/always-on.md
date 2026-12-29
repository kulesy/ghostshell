# Always on

How to keep GhostShell running on macOS with a launchd agent and Capcom.app.

On macOS, a launchd agent starts GhostShell at login and restarts it if it stops. It runs the server through Capcom.app, a small app this folder builds, so that macOS asks about permissions for the app. The app keeps the name Capcom, so macOS lists it as Capcom.

```bash
npm run build-app
open ~/Library/Application\ Support/Capcom/Capcom.app
npm run install-agent
```

## Why the app is there

macOS asks before a process reads the calendar, opens the Desktop, Documents or Downloads folder, or controls another app, and it asks about the app at the root of the process tree. Under launchd alone that root is node, which has no permissions and none of the reason strings macOS shows when it asks, so a session's calendar read fails. The app's executable runs the server as its child and stays its parent, so the server and every session under it count as Capcom.

## Build the app

`npm run build-app` builds the app with Swift, from the Xcode command line tools, into `~/Library/Application Support/Capcom/`. Opening it asks for full calendar access, the three folders, and control of Calendar and Google Chrome if they are open. Click Allow on each.

The answers show under Capcom in System Settings, in Privacy & Security, and a session that later needs something else gets macOS's usual question, naming Capcom.

Use `npm run build-app -- --id com.example.capcom` for a bundle id of your own. The app's signature is ad hoc, so macOS ties the answers to that exact build. After a rebuild, open the app again and restart the agent.

## Install the agent

`npm run install-agent` fills in `launchd/capcom.plist.template` with the app (when it is built), your Node binary, this folder, your home folder and the folder that holds `claude`. It writes `~/Library/LaunchAgents/local.capcom.plist`, creates `~/Library/Logs/capcom/` for the logs, and prints two `launchctl` commands. You run those yourself:

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.capcom.plist
launchctl kickstart -k gui/$(id -u)/local.capcom
```

Use `npm run install-agent -- --label com.example.capcom` for a different label. Run the installer again after you move the folder or change Node versions, because the plist stores both paths.

## Restart the service

A restart is only needed after a change to server-side code. Files under `public/` load from disk on each request, so a reload of the page is enough for those. The sidebar shows a banner when merged changes are waiting on `main` and runs the update for you, as [Update from the sidebar](#update-from-the-sidebar) says.

```bash
npm run restart
```

By default the command waits until no chat is mid-turn, then restarts the service once. New turns are held while it waits, as [While a restart waits](#while-a-restart-waits) says, so chats that keep getting messages do not put it off. Background jobs do not hold it: the restart ends them, and each session is told which ones it lost. It returns at once with exit code 0 and does the work in one background process, so a failure shows only in the log. This is because a chat that runs it is itself ended by the restart. Progress goes to `restart.log` in the state folder (`~/.config/capcom/` unless you changed `stateDir`), and a `restart.lock` file there stops a second restart starting while one is under way.

1. `--now` restarts without waiting, and refuses when a worker is already waiting. `--now --take-over` does not start a second worker: it sends that worker `SIGUSR2`, which makes it stop waiting and restart at once, and exits 0. Only a live process that is a restart worker is signalled, so a stale lock never sends a signal to a process that reused its pid. A `--wait` run, or a plain `--now`, with a worker already waiting still refuses. Only the Force restart button passes `--take-over`.
2. `--wait <minutes>` sets how long to wait, 30 by default. When the time is up and a chat is still mid-turn, the worker restarts nothing, exits with an error and logs which chats were still running. The held messages are then delivered within 30 seconds.
3. `--label <name>` names the launchd job. By default it is the job that is running the server, found with `launchctl list`, and `local.capcom` when none is found.
4. `--foreground` runs in the terminal you are in, without the background process.

No chat is mid-turn when each chat process under the server is idle. A chat is idle when the last user or assistant entry in its transcript is an assistant message that ended its turn. A chat the user stopped, or one that ended on a limit or an API error, is idle too. A chat in the middle of a tool call, one waiting on a tool result, one with a new message, and one whose transcript cannot be read all count as mid-turn. So does a chat that started without a session id on its command line, unless its folder holds exactly one transcript written since it started. An idle chat's process can stay alive for a while, so a process that exists does not make a chat mid-turn. A chat that was sent a message counts as mid-turn from then on, even before Claude Code has written the message to the transcript, because the server says so. The command checks twice, 5 seconds apart, right before it restarts. When some chat still has a background job, it also waits until no chat has been mid-turn for 30 seconds, and a turn that starts begins that wait again. This wait finishes even when `--wait` runs out during it. The log names the chats whose background work the restart will end.

A chat the server has seen idle for a minute is the exception. Its transcript can end mid-turn, after a Force restart or a slash command such as `/model`, and stay that way until its next message, which a waiting restart holds. The server says when a chat has been idle that long, and only its background jobs then count.

A chat that ended its turn can still have a background agent or shell command running, which a restart ends. The transcript does not show that, so each poll also asks the server, on its own port at `/restart-wait`, how many background jobs each chat has. A chat holds the restart when it is mid-turn, or when its count could not be read, because the server did not answer or did not list it. The log names it as `"Title" (mid-turn)` or `"Title" (its background jobs could not be read)`, and a job the restart will end as `"Title" (1 background job)`. A server from before this route answers with its page and gives no count, so the transcript alone decides, and the log names that chat as `pid N (mid-turn)`. A server that answers the route but does not say it holds new turns is older too, and there a background job holds the restart until it ends.

The route answers only a process that can read the state folder, which is yours alone. The worker writes a fresh random token to `restart.token` there, readable by its owner only, before its first poll and sends it in the `x-capcom-restart` header. The server answers any other request with a 403. The worker deletes the file when it exits.

A restart ends every running chat. Chats you resume afterwards come back on the default model and effort.

A restart can cut work off, and so can a crash. So the server keeps `resume.json` in the state folder current while it runs. It lists each session that is mid-turn, has a background job, or has a `ScheduleWakeup` not yet due, with what its background jobs are. On its next start, after any restart or a crash, the server deletes the file and sends each of those sessions one message to carry on, which names the background jobs it lost. A session with a held message gets that note at the front of the message instead. The server skips an archived session and one with a turn open in another app. An idle session with nothing running gets nothing.

### While a restart waits

Each poll asks `/restart-wait?drain=1`, and the server then holds new turns for 30 seconds. The worker polls every 5 seconds, so the hold lasts as long as it waits. A server starts holding nothing.

1. A message to an idle chat is held, whether you sent it, another session did or GhostShell did. The page shows it with "Sends once GhostShell has restarted."
2. A message to a chat that is mid-turn goes to it as usual, and steers that turn. It is held only when the chat already has a held message, so the order is kept.
3. A new session starts as usual, and the restart waits for its first turn.
4. A routine or scheduled session that comes due stays due, and starts after the restart. Run now still starts at once.
5. A turn that Claude Code starts itself cannot be held, so the restart waits for it. That is the notice of a finished background job, a due wakeup and input from Remote Control.

Each held message is a file in the `held` folder of the state folder, readable by its owner only, with its text, pictures, files and permission mode. The server delivers them once it has restarted, or once the 30 seconds run out because the worker gave up or died. They go in the order they were sent, and never in a looser permission mode than the one they were sent in. A message that cannot go yet, because its session is archived or not found, its turn is open in another app, its account is signed out or Claude Code did not start, stays in the folder and is tried again every minute. The log and the chat say why.

The command refuses to restart a server that has been up for less than 60 seconds, even with `--now`, and says how long to wait. This limits repeated restarts to one a minute at most. It slows a loop down and does not stop one.

Do not schedule restarts any other way. `launchctl submit` keeps its program alive and relaunches it each time it exits, so a submitted restart script restarts the service in a loop and ends every chat each time.

## Update from the sidebar

Every 30 minutes the server fetches `origin/main` and compares it with the commit it started from. When there are merged changes, the sidebar lists up to five of them, as links to their pull requests, and offers Update.

1. A change to `public/` files the server does not import, to docs or to tests only needs the checkout pulled, so Update fetches again, runs `git merge --ff-only` to the `origin/main` commit it found, and nothing restarts.
2. A change to `server.mjs`, `lib/`, `package.json`, `config.json` or a `public/` file the server imports also needs a restart. Update pulls, then runs `npm run restart -- --wait <minutes>`, so the restart waits until no chat is mid-turn, holding new turns meanwhile. The banner then reads "Restarting once 2 running chats finish. New messages wait until then."
3. Restarts are refused on weekdays from 07:00 to 09:45, and the button says so. A pull with no restart is allowed then.
4. Update refuses, and changes nothing, when the checkout is not on `main`, has uncommitted changes to tracked files, has commits that are not on `origin/main` while it needs a merge, or a restart is already under way. It also stops when its fresh check needs a merge or a restart the banner did not offer, so the banner can show the new offer.

If the helper gives up because a chat stayed mid-turn, the banner stays and offers Restart.

A change that needs a restart also offers Force restart beside the main button. It asks first, naming how many running chats it will cut, then pulls if anything is waiting and runs `npm run restart -- --now --take-over`. That also works while an Update is waiting for chats: the waiting helper is told to go now. It ignores the quiet window and the wait for chats, and it still refuses when the server started less than 60 seconds ago.

The same place warns when Claude's sign-in is five days from its end or already over, and signs in again on the Mac. [The decision record](adr/20261102-banners-for-sign-in-and-updates.md) has the reasons.

With a second Claude account added on the Accounts page, the sign-in banner covers each account in use (the active one, one with a pin and one with a running chat) and names it, and a banner offers to switch when that account runs out of usage. GhostShell keeps the accounts in `accounts.json` and an `accounts` folder in its state folder. [The decision record](adr/20261102-switch-claude-accounts.md) has the reasons. After a switch, a banner reminds you to move Chrome's Claude extension when the new account reaches no browser, with a button that opens its settings. Every 10 minutes GhostShell also asks each account whether it reaches a browser, so the Account menu can say "No Chrome" when Chrome is on another account ([the decision record](adr/20261104-chrome-follows-the-account.md)).
