# Session list

The list of sessions and everything you do in it: start, group, pin, nest, search, archive and rename sessions, and move around with the keyboard.

## The list

### Views

The list shows one view at a time, which you pick in the [projects sidebar](#the-projects-sidebar) (see [projects](#projects)).

- Home shows routines first, then pinned sessions, your groups that are in no project, the sessions started here, ungrouped ones and terminal sessions.
- A project's view shows pinned sessions, then that project's groups, with no header for the project, because the sidebar already names it.

A click on a group's header, or on one of Home's built-in sections (Routines, Pinned, Started here, Ungrouped and Terminal and other), opens a chat of its own, which shows the status of its sessions in its [Sub sessions tab](tools.md#group-and-section-sessions). The header carries a lamp while that chat works or waits for you, and a Cmd or Ctrl click opens it in a new tab, as a row does. The chevron at the end of the header folds the section.

The message icon with a + on a header starts a new session there. A group's starts it in the group, Pinned's pins it, and Started here's starts it in no group, which is where such a session shows. Routines, Ungrouped and Terminal and other have no such button, because a session started in GhostShell lands in none of them. Pinned's header shows in every view. A built-in section has no menu, and Routines has the button that manages routines.

### Order

Every section, groups included, lists its sessions A to Z by title, whatever sort you set in Claude Desktop. A family goes by its head's title, and a routine by its title, with its earlier runs newest first under it. Sessions with no title come last.

A group shows when it is empty, so a new group can be found and filled. A project with no groups says so beside a New group button. The other sections show only when they hold a session, so an empty section has no header to open its chat from either.

### Rows and marks

A session's row is one line on a mouse, as in Claude Desktop: the title, and a mark at the right end that says what the session needs from you.

- The mark is amber when the session needs your input.
- It is blue when the session has something you have not read.
- It is grey while a turn runs.
- It is a small warning triangle when the last turn failed.

A row that needs nothing shows none. GhostShell reads Desktop's unread marks, read only, so a session you read only in GhostShell stays unread in Desktop. On a mouse a row's text is grey, and darkens on the open chat's row and under the pointer.

A folded family's head shows the most urgent mark in its family when that is more urgent than its own, so an amber mark on a folded parent means a session under it needs you. The fold arrow's name and tip say so, as "4 nested sessions, 1 waiting on you".

### Running turns

A row whose turn is running also shows how long that turn has run, left of the mark and of any fold arrow, for a chat GhostShell runs and for one Desktop or a terminal runs. The open chat's row keeps time with its status line. Other rows pick up a turn's start and end on the list's next load, up to 15 seconds later.

### Dots and fold arrows

The dots button takes the mark's place only on a mouse in a window at least 48rem wide, while the pointer is over the row or the focus is in it. The arrow that folds a parent's nested sessions or a routine's earlier runs sits to its left, and shows only then or while they are folded. A parent's new session button sits left of the arrow and shows with the dots. Below that width, or with no hover, the mark, the arrow and the dots all show.

### Tooltips and touch

A tooltip with the folder, branch, state and when the session last ran opens on the right of the row 700ms after the pointer reaches it, at once if another tooltip closed in the last 300ms, and at once on keyboard focus. A touch screen has no tooltips, so its rows have a second line with those details, and the mark and the buttons always show.

## New sessions

New sessions start from any of these:

- New session, the first item in the + menu at the top of the list, and New session in Home, the second.
- The new session button on a group's header, or on Pinned's or Started here's.
- The new session button on a parent session's row, which starts the session nested under that parent, in the parent's folder and on its account. A nested session's row, a session with none nested under it and a routine have none.
- The search's New session and New session in Home actions.
- Ctrl+N, and Ctrl+Shift+N for Home.
- Cmd+N in the installed app, and Cmd+Shift+N for Home.

Each opens an empty chat, and the first message starts the session in the home folder, or in the parent's folder when the chat names a parent. New session in the + menu, the search's action, Ctrl+N and Cmd+N start in a project instead, picked from what is on screen and the project the list shows:

- From a session in a project group, the chat opens at `#/new-beside/<id>` and starts in that session's folder and group, so it lists under the project. The same holds when its parent's group is in a project.
- From a group's own chat in a project, the chat starts in that group, in the home folder.
- From any other page, including a pinned session, one in Home and a group in Home, while the list shows a project, the chat starts in the project's first group, in the home folder.
- On a new session page already in a project, or under a parent, the keys and the search keep the draft and put the cursor in its box. On one that would start in Home, they move it to the project's first group and keep the draft. New session in the + menu does the same.
- Where the list shows Home, or a project with no group, and before the list has loaded, it starts in the home folder with no group, beside a session's folder when the chat is a session's.

New session in Home, Ctrl+Shift+N and Cmd+Shift+N always open the plain page at `#/new`, in the home folder with no group, whatever is on screen and whichever view the list shows. On a new session page they keep the draft and move the cursor to its box.

The Mac app's File menu has New Session (Cmd+N), which starts in the first group of the project its sidebar shows, or in Home when it shows Home, and New Session in Home (Cmd+Shift+N).

A chat started under a parent has a chip that names the parent, and its x starts the session outside it. A session started from a group's header joins that group when it starts, so the group's account pin applies to its first turn, and one started under a parent runs on the parent's account from its first turn. The + and the keys work while the list is still loading. The search shows its action once the list has arrived.

### Cmd+N in a tab and in the app

In a browser tab Chrome runs Cmd+N as New Window, and Cmd+Shift+N as New Incognito Window, before the page sees the key, so they still open a window there. In the app's window Chrome gives the page the key first, so there Cmd+N and Cmd+Shift+N start a session instead. GhostShell tells a tab from the app's window with the `(display-mode: standalone)` and `(display-mode: window-controls-overlay)` media queries, and treats a full-screen app window as a tab, because Chrome reports it as full screen.

In the app Cmd+N and Cmd+Shift+N still do not start a session on the sign-in page or while a widget has focus, because GhostShell's page never sees either key there. Cmd+N opens a second GhostShell window there. File > New Window in the menu bar opens one too.

### Which key the page names

New session and New session in Home in the + menu and in the search (the Home one with Shift added, written ⇧⌘N in the app on a Mac, ⌃⇧N in a Mac tab and Ctrl+Shift+N elsewhere), the Find and Projects buttons' tooltips and the line on the empty page name the modifier that works where GhostShell is running: Cmd in the app on a Mac, and Ctrl otherwise. A touch screen shows no key beside New session.

## Groups and pins

Groups and pins are GhostShell's own, kept in `layout.json` in its state folder. The first time GhostShell starts without that file it copies Desktop's groups, their sessions and its pins in, once, and records when. After that it ignores Desktop's groups and pins. If it cannot read Desktop's files at that start, the layout starts empty and it tries again on each later start.

### Moving a session

Drag a row onto a group to move it there, onto Pinned to pin it, or onto Ungrouped, Started here or Terminal and other to take it out of its group. Routines is not a place to drop. A row drops onto a section on screen. A mouse drags after a few pixels of movement, a finger after a long press, and Esc cancels.

Move to in a row's menu makes the same moves without a drag. It opens a second menu of Pinned, the groups (a project's groups sit under the project's name) and the loose list the session came from, with the place the session is already in left out. It lists the groups of every project, so it also moves a session to a view that is not on screen. A routine's run that was moved into a group or pinned can go back to Routines from there.

Its search box takes the focus when a key opens the menu. Type part of a place's name, or the start of a word in its project's name, and the menu becomes one list: a place in a matching project first, then a place with a matching name. The first result is lit, and Enter moves the session there. An empty box shows the menu as it was.

Each result says where it is:

- A place in a project shows that project beside it.
- A place outside projects shows Home, when a project has places.
- Pinned and Routines show nothing.

### A group's menu

The dots at the end of a group's header always open its menu, and so do a right click, the menu key or Shift+F10. On a phone a long press on the header opens it too, but only when the header can be dragged, which a group alone in its view with nowhere to move to cannot be, so use the dots there. It has Rename, New session, Move up, Move down, the moves to a project (Move to) and Delete group, in that order, in parts with a line between them. Move up is left out for the first group of the view and Move down for the last, and a part with nothing in it leaves no line.

- Rename puts a name field in the header's place with the name selected. Enter saves, Esc cancels, clicking away saves, and a name runs to 80 characters at most. The new name shows in the header, the search, the Move to menus and the title of the group's chat. While the field is open the header cannot be dragged.
- Move up and Move down put the group above or below the next one in the view.
- Delete group asks first, with Cancel focused. Its sessions become ungrouped, its chat is hidden with its transcript kept, and no session is deleted.

A group's chat is told the group's name when its session starts, and its system prompt keeps that name after a rename. Its guide says so, and its tools (`list_group_sessions`, `read_group_session`) carry the current name, so it learns the new name when it uses one. See [Give each group a session of its own](adr/20261023-a-session-for-each-group.md).

## Nested sessions

### Nesting a session

Nested sessions show under a parent session in the list, indented, with a line from the parent that turns into the last of them, as Claude Desktop draws them.

Drop a row on the middle of another row to nest it there. A row takes a nest only in the middle half of its height, so a row dropped on the top or bottom quarter lands in the section the row is in, as it did before. While you drag, the row that would take the nest lights up and says "Nest here" left of its mark.

Nest under in any session's menu opens a second menu of the other top level sessions in the same section, so a phone nests without a drag. Its search box finds a session by its title, and works as the one in Move to does.

To nest several sessions under a new one, pick them and choose New parent in the bar or New parent session in a picked row's menu. The bar becomes a box with a title already filled in, and when the sessions are in different places a select asks where the parent goes. The new parent starts with no messages and costs nothing until you write in it, and the note after has an Undo.

Nesting goes one level deep: a session that holds others takes them along when you nest it, and a drop on a nested row nests under that row's parent. A routine's run and an archived session cannot be a parent.

### Where a nested session shows

A nested session shows in its parent's place, with the parent's group or pin, and counts in that section and project.

The arrow on a parent's row folds its nested sessions. Every family starts open, and the browser remembers which are folded. In a list sorted by last turn a family sorts by its most recent session, so a busy nested session keeps its parent near the top.

### Sub session status

A chat with sessions under it has a Sub sessions tab in its side panel, ahead of Terminal and File. The panel opens on that tab by itself in a window with room for it beside the chat, until you open or close the panel yourself. On a phone or in a narrow window, the list button in the chat's header opens it. That button shows an amber mark while any session below the chat needs you.

The tab lists the sessions under the chat at every depth, so a side chat of a side chat shows there although the list nests one level. The ones that need you come first, then the ones working, the recent ones and the idle ones. Archived sessions stay out of the tab. Each session is a card with its title as a link, when it last moved, its state, what to do next about it and a roll-up of the sessions under it, such as "2 sub sessions, 1 waiting on you". Details opens the whole reply in the card, and the sessions under it show below as cards of the same kind. Reply opens a small box in the card, and what you send from it reaches the session as if you had typed it in its own chat, while you stay on the list. If the send fails, your text stays in the box with the reason under it, and if you have left the list a note says the same. Esc closes the box and keeps your text. Archive clears a session from the tab ([below](#archiving-from-a-card)).

The next step comes from the first of these that fits: an approval or question the session waits on ("Approve Bash: npm test"), an error its turn ended on, what its pull request asks of you, "Nothing yet, it's working" while it works, the question or offer its latest reply ends on ("Answer its question: Want me to open the PR?"), and otherwise "Nothing for now" with a pull request open or "Nothing, it's done". A line at the top of the tab rolls up every level.

GhostShell reads each line's latest reply from the session's transcript, for the lines on show alone, and keeps it until the transcript changes. No model is asked, so the tab costs no tokens. A chat's model can read the same status with two tools of its own ([Sub sessions](tools.md#sub-sessions)). [The decision record](adr/20261023-roll-sub-session-status-up.md) has the detail.

#### Pull requests

A card also says what is to be done about its session's main pull request, in one line of words, followed by the pull request's whole address as a link that opens GitHub in a new tab. The line tells you what to do, or who the session is waiting on. A card whose session has no main pull request, or whose pull request GhostShell could not read, looks as it did. A card that waits on an approval shows no pull request line. When the pull request is the next step, the card says it once and shows the link under it.

A session has one main pull request. GhostShell finds it in the transcript, newest message first: the newest message that names a pull request decides. If that message names one pull request, that is the main one. If it names several, the session is a sweep over many pull requests and has no main one, so its card shows none of them. An address in a tool result counts only when it is the last line of the output, as `gh pr create` prints it, so a listing of pull requests does not make the session claim all of them.

The line is the first of these that fits:

- **Merged, nothing to do** and **Closed, nothing to do**.
- **Review the pull request**: GitHub asks you to review it, and you did not write it.
- **Merge the pull request**: you wrote it, and it is open, approved, with nothing in the way and no checks failing or running. It is amber, since it waits on you.
- **Ask the session to deal with** the requested changes, the conflicts, the unresolved comments (review threads nobody resolved) and the failing checks, whichever apply, such as "Ask the session to deal with the conflicts and the failing checks". It is shown in red when checks are failing and in amber otherwise. While the session is working, or active in another app, the line reads **The session is dealing with** the same things, since it is already on them.
- **Waiting on checks to finish**.
- **Approved, but it cannot merge yet**: the pull request is approved but is a draft, is not clean or has failing checks.
- **Approved, nothing asked of you**: someone else's pull request that is approved and ready to merge.
- **Waiting on a reviewer**: a review is requested from someone, or one is required.
- **Still a draft**.
- **Open, no review asked for yet** for your own pull request, and **Open, nothing asked of you** for someone else's.

When GitHub will not say who you are, the line never says what is asked of you or not. It reads **Approved**, **Open**, **Waiting on a reviewer** and the like, and no line asks anything of you.

A line that starts with an instruction to you (review, merge, ask the session) makes its session count as waiting on you. The card gets the Waiting on you pill and moves under Waiting on you, the line at the top of the tab counts it, and so do the number and the amber mark on the header button, which stay right while the panel is closed. The other lines say the session waits on something else, or on nothing, and add no count. A review asked of you on a pull request that is not its session's main one does not count.

The server reads each main pull request by asking `gh`, the GitHub CLI, on the Mac. The page never sees the token and never calls GitHub. GhostShell keeps what `gh` says for 2 minutes (1 minute after a failure), and the page asks again for a session after 60 seconds, so a change on GitHub shows within a few minutes. It makes 2 `gh` calls for each pull request, so the calls follow the number of sessions with a main pull request, and runs at most 4 at once. When the server needs longer than 8 seconds it answers with what it has, a pull request being read again keeping its last line, and the page asks again 4 seconds later. A server that started before this feature, or has no `gh` signed in, shows no pull request lines and counts nothing extra.

This covers the pull requests of the GitHub account `gh` is signed in as, and review threads. It does not cover:

- the sidebar's rows and marks, a folded family's mark, and the counts in a group's header. These count by session state alone.
- the two tools a chat's model reads status with, which count by state alone too.
- comments on a pull request's conversation tab, which are not review threads.
- a review requested from a team you belong to. Only a request that names you counts.
- a pull request in a repository that account cannot see.
- the other pull requests a session mentions. Only the main one is read and shown.

The route is `GET api/pulls?ids=a,b,c`, with 1 to 60 session ids, signed in like the others. It answers `{ pulls: { <id>: [...] }, settling }` with no pull request or one for each session. The one has its address, repository, number, state (`open`, `draft`, `merged` or `closed`), whether you wrote it, whether your review is asked (both `null` when GitHub would not say who you are), the review decision, the state of its checks, whether it has conflicts, and how many review threads are unresolved. `settling` is true while some are still being read. A pull request GitHub could not show is left out. `GET api/sessions` lists `pullStatus` in its `features`. [The decision record](adr/20261026-show-pull-request-status-on-session-cards.md) says why the server asks `gh` and why only the main pull request shows.

#### Archiving from a card

Each card has an Archive button beside Details, so a session can be cleared from the tab without going to the sidebar. It follows the sidebar's rules. An idle session is archived at once, and a note says "Archived" with an Undo button that brings the card back. A running session, or one waiting on an approval, asks first, because archiving stops its turn and denies the approval it waits on, and its button reads "Stop and archive" to assistive technology. If the server says the session is running after all, the card asks too. If the server refuses, a warning note says why and the card stays. Only one archive goes at a time, so a held Enter or Space, or a double click, archives one card and leaves the Undo note reachable. When a card goes, the keyboard focus moves to the title link of a session that was under it, which takes its place, else the card after it, else the one before it, else the line at the top of the tab, else the tab, or the message box when the tab goes too, so it never falls to the page and never lands on another Archive button. Archiving a session does not archive the sessions under it. They show under the session the archived one showed under.

### Subagents

A chat that has started helpers with the Agent tool has a Subagents tab in its side panel, after Sub sessions and ahead of Terminal and File. A helper is not a sub session: it has no chat of its own and cannot be messaged, so it is listed here and not in Sub sessions. A chat that never started one has no tab. The panel does not open by itself for helpers. Open it with the Subagents button in the chat's header, which sits between Archive and Sub sessions and has a dot while a helper is running. It comes in once the chat opens, so it draws on the left, where Sub sessions does not move under a tap.

The tab starts with a line such as "2 running, 5 finished". The helpers still running come first under Running, the newest start first. The finished ones sit in a fold called Finished, which is closed until you open it, the newest end first. Each helper is a card with:

- its type as a badge, such as Explore or general-purpose, and its description as the title.
- its state in words: Running, Done, Stopped or Failed. Stopped means its app quit while it ran.
- its model in short form, such as Sonnet 5.5, and how long it has run, such as 12s, 3m 04s or 1h 02m. A model GhostShell cannot read shows as it came, and a helper with no model yet shows none.
- its latest action in a few words, such as "Read lib/work.mjs", with a lamp that is lit while it runs and red when it failed. A failed helper shows its error there.

A card is a button. It opens in place to the helper's last 40 steps, each with the time it happened, and once the helper has ended, its reply. The reply is read-only. GhostShell asks for the steps when you open a card, and again every 3 seconds while the helper runs and the tab is on show.

The list comes from the folder the CLI writes beside each transcript, so it covers chats that other apps run and survives a restart. The server pushes it on the chat's event stream when a helper starts, ends or moves to a new action. The running time counts on the page's own clock from the time the server reports, so a Mac and a phone with different clocks agree.

It does not cover the full transcript of a helper, helpers started by helpers, helpers a workflow runs, tokens or cost. You cannot stop or message a helper from here. A server that started before this feature offers no tab. [The decision record](adr/20261026-subagents-in-the-side-panel.md) has the detail.

### Taking a session out

Drop a nested session on a section, the indent beside its family included, or move or pin it from its menu, and it leaves its parent and goes there. Move out of in its menu takes it out, and it stays in its parent's group or in Pinned. A parent in neither sends it to the list for where it started: Started here, Ungrouped or Terminal and other.

### Archiving a parent

Archiving a parent archives only the parent. Each session that showed straight under it moves up to its place with the ones under it still under it, and they nest under the parent again when it comes back. Taking a nested session out, moving it, pinning it or archiving it leaves the rest of the family under the parent, even when Desktop links them through that session.

### Links from Desktop

Claude Desktop records which sessions it linked to a parent: side chats, forks and suggested tasks. GhostShell reads those links on every refresh, so it shows the families Desktop shows with no drag, and shows a link Desktop records later on the next refresh.

GhostShell's own choice wins over Desktop's in both directions, as it does for the archive flag. A session you nest stays nested whatever Desktop records, and one you take out stays out although Desktop links it. `layout.json` keeps those choices under `parents`: a parent's id nests a session and a null takes it out. A session with no entry follows the chip it was started from, and then Desktop.

### Sessions started from a chip

The Chips tab sits under the sidebar's header with the number of chips waiting across every session. It hides at zero unless the Chips page is open, and it opens that page ([Chips](tools.md#chips)).

A session you start from a chip nests under the session that made the chip, as Desktop nests the tasks it suggests. GhostShell reads that from `chips.json`, so chips you started earlier nest too. Moving the session, pinning it, taking it out or nesting it elsewhere wins over the chip, as it does over Desktop's links. A chip that names a group is the exception: its session opens in that group on its own, with no parent. [Chips](tools.md#chips) covers the cards themselves.

## Projects

Projects are an optional level above groups, so a project holds groups and a group holds sessions. A group belongs to at most one project, and one that belongs to none stays at the top level, which Home shows.

Every step below is a menu, so a phone can do all of them. A project's or a group's name runs to 80 characters at most, and two projects may share one.

Group headers fold from the chevron at their end, and the browser remembers which are folded. Against a server without group sessions there is no chat to open, so a click on the header folds it. A group's name is bold, and a line separates each group from the one above. The + at the top of the list starts a session, or makes a group in the view you are in: at the top level in Home, and in the project in a project's view.

### A project's menu

A project's menu is on its row in the projects sidebar: New group here, Rename and Delete project. The dots at the end of the row open it, and so do a right click, the menu key or Shift+F10, and on a phone a long press.

- Rename puts a name field in the row's place.
- New group here shows that project's list first, as picking it does, and opens the group form there.
- Delete asks first, then moves the project's groups to Home, and shows Home if the project was on screen. No group or session is deleted.

### Moving a group

Move to in a group's menu moves it into a project, between projects or back to Home, and shows only when there is somewhere to move it. A note then says where the group went, and the list stays on the view it was in. A right click or the menu key on a group's header opens the same menu.

Drag a group's header to move the group with its sessions, folded or open. Only your own groups have a handle: Pinned, Routines, Started here, Ungrouped and Terminal and other do not, and neither does a group with nowhere to go. A mouse drags after a few pixels of movement, so a click still opens the group's chat and the dots still open its menu. A drag never opens the chat. A finger drags after a long press, so a swipe still scrolls the list, and a long press let go without moving opens the group's menu.

- Between the groups of the view, a line shows where the group will land, and a drop saves that order. The group lands after the groups whose headers are above the pointer, so there is no gap in a group that is open. A drop where the group already is does nothing, and so does a drop over a fixed section or outside the list.
- Onto a project or Home moves the group there, as the menu does. With the projects sidebar open its rows are the targets, and the one under the pointer lights up. With it shut, a Move to strip of Home and the projects replaces the header's row while the group is carried, so the list does not move. The view the group is in is left out.
- Esc cancels, and a note says where the group went or why the server refused. After a reorder the focus is on the group's header.

The menu does the same moves for the keyboard and a screen reader: Move up, Move down and the moves to a project. It starts with Rename and then New session, which opens the new session page with the group chosen (`#/new/<group>`), as the new session button on the header does. The page shows the group in a small chip in its header, with a button to start outside it, and the first message starts the session and then places it in the group with `api/layout/move`, before this page reads the list again. If the group will not take it, the session still opens and a note says why. Pinned's button opens `#/new/pinned` instead, where the chip shows a pin and its button reads Start without pinning, and the first message starts the session and pins it with `api/layout/pin`. Where the + menu, the search and the new session keys start is listed under New sessions above.

## The projects sidebar

The projects sidebar picks the view the list shows. Home is first, and each project follows it with the number of sessions in its groups. Pinned sessions show in every view.

### In a wide window

In a window 56rem wide or more, the sidebar is a column on the left, beside the list, and the chat narrows to make room. The Projects button at the left of the list's header opens and closes it, and the browser remembers whether it is open.

Ctrl+B or Cmd+B opens and closes it too, as Cmd+B shows and hides Desktop's sidebar, and closes the search or a menu if one is open. The focus stays where it was, unless it was in the search or in the column as it closed, when it goes to the button.

### In a narrow window

In a narrower window there is no room beside the list, so the sidebar is a sheet that slides in from the left over the page, a chat included. Its top has the same button, pressed, with the title Projects beside it. Ctrl+B or Cmd+B opens and closes the sheet as the button does. A phone always starts with it shut.

These close the sheet:

- Pressing the button.
- Esc.
- A press outside the sheet.
- Picking Home or a project, which also shows that view's list.
- Opening another page.
- A change of view.
- The window growing to 56rem.

With a project's menu open in the sheet, Esc or a press outside closes the menu first.

### The view and the lamps

The browser remembers the view. Opening a chat shows the view that has its row, once for each chat, and a pinned chat leaves the view as it is.

A lamp beside Home and each project is green when a chat in it is working and amber when one needs you. When the sidebar is not showing and a chat in another view needs you, the button has an amber dot.

### New project

New project is the button at the bottom of the sidebar. It asks for a name, shows the reason in the sidebar if GhostShell refuses one, and shows the new project when it takes it.

## Pinning to an account

With more than one account, a session, a group and a project each have an Account item in their menus, and a new chat has the same pick in its model menu. The choices are Active account and each account, with the current one ticked. An account that is signed out shows as signed out and cannot be picked. Two lines under the choices say that a pin takes effect at the next start and that Chrome works only on the account its extension is signed into.

- With one account and nothing pinned, no pick shows. Anything already pinned keeps its pick, so it can be cleared.
- A chat shows the account it runs on as a quiet label in the composer row when there is more than one account. Rows in the list carry no label.
- A pinned account that is signed out or removed puts a notice above the composer in the server's words. Signed out offers Sign in and Change the pin, and removed offers Clear the pin, even with one account. The server names where the pin lives (`blocked.pin`), and the notice names that holder, also for a session that reaches it through a parent. The pin is changed there: the session, its group or its project, and the buttons say "the group's pin" when it is not this session's. For a routine, the notice sends you to the routine's form.
- A send the server refuses for this keeps the text in the box and shows the same notice.

See [Pin work to an account](adr/20261104-pin-work-to-an-account.md).

## Finding a session

Ctrl+K (or Cmd+K), or the search icon at the top of the session list, opens a search laid out like Desktop's. Chips pick what to look through: All, Projects, Groups, Sessions, Routines and Archived, and the left and right arrows move between them from either end of the text.

With nothing typed, All shows recent sessions, then Home and each project, then a New session action. The Groups chip lists every group, Home's first and then each project's in the sidebar's order, or says "No groups yet." when there is none. The Sessions chip lists the newest first.

Typing filters by title, folder, branch or routine, and Home, the projects and the groups by their name. The up and down arrows and Enter open a result, and Esc closes the search.

A pull request number finds the sessions that link that pull request. `7969`, `#7969`, `pull/7969` and a pasted pull request address all work. A bare number still matches titles too. Any pull request a session names counts, not only its main one, so a result shows each matched pull request under the title as its repo and number, such as `acme/web #7969`. A pasted address finds only that repo's pull request. GhostShell reads the links from the transcripts in the background, so after it starts a search for a number can miss older sessions for a while, and says so when it finds nothing. See [the decision](adr/20261104-search-sessions-by-pull-request.md).

A session's result shows its state mark and its title, so the title gets the row's width. The time it last ran, or was archived, shows at the right end only while the whole title fits beside it. Hovering a result shows its full title in a tooltip. A routine's result also counts its runs.

### The order of results

Every search ranks what it finds the same way: a project first, then a group, then a session, then a session nested under another. In a tie the order the list shows wins.

- Under All the sections are Projects, Groups, Sessions, Sub sessions and Archived.
- The Sessions chip gives Sessions and Sub sessions.
- The Projects and Groups chips give their own section.

Move to's search box uses the same order: a place in a matching project, then a place with a matching name.

### Archived results

Archived sessions stay out of the list and turn up here, under their own chip, most recently archived first, and after the live matches in any search, the ones that are not nested before the ones that are. See [unarchiving](#unarchiving).

### Projects and groups as results

Home, the projects and the groups are results too. Each has its lamp. A project has its number of sessions. A group has the project it is in, or Home, and its number of sessions.

Opening a project or a group closes the search and shows that view in the list. The focus goes to the group's header, after unfolding the group if it was folded. For a project it goes to Home's first header, to a project's first group header, or to New group in a project with no groups.

In a window 56rem wide or more an open chat stays open. In a narrower window the list takes the chat's place. With no project, All leaves the Projects section out, and the Projects chip lists Home alone.

## Archiving

### Archive a session

Right-click a session in the list, or press the menu key or Shift+F10 on it, for a menu with Rename, Move to and Archive. On a phone, long-press the row and let go without moving it. Archive works for any session, whichever app started it. A note at the top of the list then offers Undo for 10 seconds.

When the chat is working or waiting for an approval, the item reads Stop and archive: the turn ends, the approval is denied and the chat's process closes. The list can take up to 15 seconds to show that a turn has started, so if Archive finds the chat running, it asks first.

### Archive from the chat

The header of an open session has an Archive button first among its tools. It follows the same rules: an idle session is archived at once with a note that offers Undo, and a working one asks "Stop and archive" first. The window then opens the next session, as [Archiving the session on screen](#archiving-the-session-on-screen) describes. A group's chat, a section's chat and a new session have no button. An archived session you open from the search shows Unarchive in its place, which brings it back as the archived list's Unarchive does, and the chat stays open. The list the page holds has no archived rows, so a chat that is not in it is looked up in the archived list once, and the button shows when that answers.

### Cmd+A

On a Mac, Cmd+A archives too, and the menu shows the key beside the item, except on a touch screen. The key archives the first of these that exists:

1. The session whose menu is open.
2. The row the keyboard moved to, which shows the focus ring. Right after a walk the focus is in the prompt box, so the row the walk is on counts instead.
3. The open chat.

A row you clicked shows no ring, so it doesn't count. For a chat that is working or waiting, Cmd+A asks first with Cancel focused, so Enter or Esc leaves the chat running.

The key does nothing while the ring is on anything in the list or the projects sidebar that is not a session. Text fields and the forms in the list and the projects sidebar keep Cmd+A as Select All. So does the page when no menu is open, no ring is in the list or the projects sidebar, and there is no session to archive. GhostShell leaves Ctrl+A to the browser.

### Where the focus goes

After an archive the focus stays at the same level of the tree.

- After you archive a nested session, the focus goes to the session above it in the family, or the one below when it was the first, and to the parent only when no other is left.
- After you archive a top level row, the focus goes to the row above it in its section, or the row below when it was the first.
- A routine's next run takes the place of its latest.
- When you archive several together, the topmost of them decides where the focus goes.
- Only a section left empty sends the focus to the next row in the list.
- When the session on screen is among those archived, the focus follows the window to the row that opens (see [Archiving the session on screen](#archiving-the-session-on-screen)) and not to the row above.

After the key archives a session the ring moves there too, so pressing the key again archives that one. When no row is left, the ring moves to the first header, or to the Projects button when there is no header.

### Archiving the session on screen

When the session on screen is archived, the window opens the next session in the list. This holds for every way it can happen: the menu, Cmd+A, the header's button, the pick bar, and an archive made from another tab, another device or a tool, which the page notices the next time it refreshes. It does not depend on where the focus went. The next session is the first of these that exists:

1. The row below it in the same section, as the list draws it. A routine's latest run gives way to its next run, which takes the same row.
2. The row above it in the section, when it was the last.
3. The nearest session in another section, those below first, then those above.
4. The list, when none is left.

The archived session's own sub sessions are skipped, as is anything hidden or folded away. Archiving several together counts from the last of them in the list. Opening the next session is a change of address that replaces the archived chat in the browser's history, so Back skips that entry (an older entry for the same session can still be reached), and it writes nothing. Archiving a session that is not on screen leaves the window where it is, and so does an archive the server refuses. Undo opens the archived session again if the page is still where the archive left it. Pressing Cmd+A again before the first archive is answered counts from the session the window is heading to, so the window ends on the one after both. A session an arrow walk is about to open is not opened if that archive takes it. A swipe on a phone starts from the list, where no session is on screen, so it opens nothing.

### Unarchiving

In the search, Shift+Enter unarchives the selected archived result, and the footer shows the key while one is selected. Unarchiving, or sending the session a message, brings it back to the group, pin or routine it had.

Desktop's records are read only, so GhostShell keeps these choices in `layout.json`, and its choice wins over Desktop's archive flag in both directions.

## Renaming

Projects and groups are renamed from their menus (see [A project's menu](#a-projects-menu) and [A group's menu](#a-groups-menu)). Double-click a session's row, or choose Rename in its menu, and a text box takes the row's place with the title selected. Enter saves, Esc cancels, clicking away saves, and a title runs to 120 characters at most. A box left by the emoji picker or another panel taking the focus waits a moment before saving, while a click elsewhere saves at once. On a phone a double tap opens the session, so rename from the menu.

A routine's row is the exception: renaming it renames the routine itself (see [Routine rows](#routine-rows)). GhostShell keeps the title in `layout.json` and shows it in place of every other title, for any session, whichever app started it. It shows in GhostShell only: Desktop's records are read only and a terminal session's title belongs to the CLI, so Desktop and the terminal keep the titles they have. A group lists its sessions by the new title, and the search finds them by it.

The open chat's title can be renamed in place too, which matters on a phone, where the list is hidden while a chat is open. A pencil sits beside the title: always shown on a touch screen, and on desktop shown when the pointer or the focus is on the title. Clicking the title does the same. A box with the title selected replaces it, and Enter saves, Esc cancels and clicking away saves, as in the list, including the wait after the emoji picker or another panel takes the focus. A session's title runs to 120 characters and a group's name to 80. The list, the page title, the Sub sessions tab and the search show the new name at once. A built-in section's chat has no pencil, and neither does a group's chat against a server that cannot rename groups. A chat that is not yet a session, such as a new one, has none either.

### Naming a new session

A session GhostShell starts is named by one of three rules.

- A session started with a title keeps it. A chip's title and a title a group's chat gives when it starts a session are saved in `layout.json` at once, cut to 120 characters, and no model is asked.
- A session you start by typing is named once its first reply finishes. GhostShell asks Haiku 5.5, at low effort, for a title of 3 to 8 words, in the shape "Area - task" when an area such as UI or Server is clear. It gives the model the start of your first message and of the first reply. The list shows the title at its next refresh, within 15 seconds. Until then it shows the first line of your message.
- If the model gives no usable title, GhostShell asks once more, and then uses your first line, cut at a word.

A session started from a chip before GhostShell saved its title is still listed by the chip's title, everywhere a session is listed. A title you set yourself is never replaced, including one set while the first reply is still coming. A routine's run keeps its routine's title, and a group's chat or a section's chat keeps its own name. Set `autoTitle` to `false` ([configuration](configuration.md#autotitle)) to make no model call.

With `desktopHandoff` set to `true`, a session renamed here before it is handed to Desktop takes its GhostShell title with it (see [sessions started here](how-it-works.md#sessions-started-here)).

## Keyboard in the list

### The list

The up and down arrows move through the section headers and the sessions, and Home and End jump to either end. Left and right fold a section, a routine's runs or the sessions nested under a row.

- Right on a row whose nested sessions show moves to the first of them.
- Left on a nested session or an earlier run moves back to the row above it.
- Left on a routine under a heading moves to the heading, and left on a folded heading moves to the Routines header. Right on an open heading moves to its first routine.
- Up and down also open the session they land on, with no tooltip over the chat. On a screen with a fine pointer the prompt box of that session takes the focus (see below), so the owner can type at once. Elsewhere the focus stays on its row. Headers, routines and scheduled sessions only take the focus, and so do Home, End, left and right. A key held down opens the first session at once and the one it rests on after a short pause, not every one between.
- Nothing opens while rows are picked, so up and down can step between a Shift+arrow selection, or in a window under 56rem wide, where an open chat would hide the list.
- Enter opens the focused session.
- The menu key or Shift+F10 opens its menu.
- On a Mac, Cmd+A archives it.

With no chat open, up or down steps into the list. Enter on a header opens its chat. Tab reaches the buttons on a header, and Enter or Space on the dots opens the menu.

Option with the up or down arrow (Alt off a Mac) opens the session below or above the open one, from anywhere, including the message box and the terminal. It starts at the first session when none is open, stops at the ends, and skips sessions nested under a folded row. On a screen with a fine pointer the prompt box of the session it opens takes the focus, unless the focus was in a field outside the list and the box, or a dialog is open. When the focus was in the list and no box takes it, the focus moves to that row, with no tooltip over the chat. It leaves a selection alone, works at any width, and does nothing while a dialog, the search or a name box is open.

### After a walk the box has the focus

When a walk opens a session on a screen with a fine pointer, wide enough to show the list, that session's prompt box takes the focus. Whatever the owner types lands in its draft. Each session's box keeps its own caret.

Until the owner types, clicks or presses another key, the list keeps these keys, acting from the row the walk is on, so the walk goes on from the box:

- Up, down, left, right, Home and End.
- Shift with up or down.
- Cmd+A on a Mac, which archives the session the walk is on.
- Enter, which opens the session the walk is on now. It never sends the draft.

Any other key, typing, a click, or the focus leaving the box ends this, and the box has its own keys back. A key that moves nowhere, such as up on the first row, leaves the walk where it is and the focus in the box. While the box's / menu is open, the menu keeps its own keys and the walk ends. A narrow window and a phone keep the plain arrows with the box. The focus is not taken while a dialog or the search is open, while a name box or another field has it, or on a touch screen.

### Menus

In a menu the up and down arrows, Home and End move between items, Esc closes it, and Tab does nothing, so the focus stays in the menu. In a row's menu the right arrow on Move to or Nest under opens its list with the focus in a search box.

In that box:

- The up and down arrows, Home and End light a result, and Enter picks it.
- The left arrow at the start of the box goes back.
- The letters you type reach the box and no item's key.
- The mouse moving onto the list gives the box the focus.
- A touch leaves the keyboard down until you tap the box.

### The projects sidebar

In the projects sidebar the up and down arrows, Home and End move between the views and the New project button. Tab reaches a project's dots, and the menu key or Shift+F10 on a project opens its menu.

## Routine rows

Routines open their latest run with a click, and the row shows the routine's title. Rename on the row, from its menu or by a double-click, renames the routine itself. The new title shows on the row, on the Routines page and in the header of each run, except a run you renamed from its own chat. A title that shows nothing is refused and the box stays open. A run of a routine that has been deleted keeps the title it started with, and its row renames that run only. The arrow at the end of a routine's row folds its earlier runs out underneath. Each earlier run shows its date and has no Rename in its menu. To give one run a title of its own, use the pencil beside its title in its chat. A routine's right-click and ... menus have Run now, Pause or Resume, Edit and Delete, and the calendar button on the Routines heading opens the [Routines page](routines.md#the-routines-page). A routine's runs list there with the routine's title (see [routines](routines.md)).

A routine with a group (set in its form) shows under a heading inside the Routines section. Routines with no group come first, as they always did, and the headings follow in name order, each with the number of routines in it. A click on a heading folds its routines, and Home remembers the fold, as it does for a section. A heading is not one of your groups: it has no menu and no chat, and it cannot be dragged to or from. A heading goes once no routine uses it. A pinned run, or one you moved into a group, stays where you put it and does not bring its routine's heading with it.

A routine that has no row anywhere in the list gets one at the end of the Routines section, so a routine that has never run is still there. Its row opens the routine, says "Hasn't run yet", "Last run" and how long ago when its runs were archived, "Couldn't start" and how long ago when its last try failed, or "Off" when it is paused, and has the same ... and right-click menus. A routine whose only run is pinned or in a group has that row instead. The section's count includes these rows, and the arrow keys walk onto them like any other. They are not sessions, so they cannot be selected, archived, renamed or dragged.

## Scheduled rows

Home has a Scheduled section above Routines when a scheduled session is waiting or was skipped. A pending row shows the title with "Starts" and the day and time under it. A skipped one shows why in red, and one waiting to retry shows the next try in amber. Its row opens its edit form, or the [Scheduled sessions page](scheduled-sessions.md#the-scheduled-sessions-page) for a skipped one, and the calendar button on the Scheduled heading opens that page. The right-click and ... menus have Start now, Edit, Cancel and Delete for a pending row, and Delete alone for a skipped one. A session that has started leaves the section and is in the list as any other. These rows are not sessions, so they cannot be selected, archived, renamed or dragged, and the arrow keys walk onto them.
