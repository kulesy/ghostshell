# GhostShell for Mac, iPhone and Watch

This folder holds the native Swift app. The Node server in the repo root stays. The app is a second client of it, and it talks to the same routes the web page does.

This is the base. It has a project, sign-in, a shared client, a plain session list and a test method. Later PBIs add screens on top of it.

## Layout

```
apple/
  GhostShell.xcodeproj/        Hand-written project. Folder-synced, so a new Swift file edits nothing in it.
  GhostShell/                  The thin Mac app target: entry point, assets, Debug-only test hooks.
  GhostShelliPhone/            The thin iPhone app target: entry point, assets, Debug-only test hooks.
  GhostShelliPhoneUITests/     XCUITests that drive the iPhone app in the Simulator.
  GhostShellWatch/             The watch app: screens, the link to the iPhone, Debug-only test hooks. It uses GhostShellKit only.
  GhostShellComplication/      The watch face complication, a widget extension the watch app embeds. It uses GhostShellKit only.
  GhostShellKit/               A local Swift package with two libraries.
    Sources/GhostShellKit/       No screens. Foundation, Security, Network, CoreGraphics, ImageIO and UniformTypeIdentifiers, plus SwiftUI for the one shape in `Mark/`. Builds for macOS, iOS and watchOS. `Watch/` holds the relay between the watch and the iPhone. `Mark/` holds the mark's plates, which the watch targets draw too, because they can't take GhostShellScreens.
    Sources/GhostShellScreens/   SwiftUI. Builds for macOS and iOS.
    Tests/GhostShellKitTests/    Unit, integration and Keychain tests.
  Info.plist                   Only the local-network exception for http://localhost.
  scripts/                     Build, test, screenshot and install. All Node, no dependencies.
```

`GhostShellKit` holds the address check, the token store, the client, the event stream, the polling feed and the models. It has one request function. Every call goes through it, so the rules below hold for all of them.

1. The address is one type, `ServerAddress`. Plain http is allowed only for localhost. Everything else must be https.
2. The token lives in the Keychain and nowhere else. It is sent as a `Cookie` header that the client sets by hand.
3. The client has no cookie store and no cache. It refuses every redirect, so the token cannot follow one to another origin.
4. Every POST carries an `Origin` header, because the server refuses owner routes without one.
5. Nothing logs a token or a password.

## Build, run, test

Xcode 16.4 and Node 20 are enough. Nothing needs signing. The app uses an ad hoc signature.

| Command | What it does |
| --- | --- |
| `npm run apple:build` | Builds Debug into `apple/build`. Add `-- --release` for Release. A Release build is then searched for the Debug hooks and fails if it finds one. |
| `npm run apple:test` | Runs the unit tests, then the integration tests against scratch servers, then one Keychain round trip. `-- --unit` runs the unit tests only. |
| `npm run apple:shot` | Runs the Debug app against scratch servers, drives it, checks the flow and saves screenshots. See below. |
| `npm run apple:install` | Builds Release and copies it to `~/Applications/GhostShell.app`. An old copy moves to `~/junk/ghostshell-builds.noindex`, where Spotlight doesn't list it. `-- --dry-run` only reports. |
| `npm run apple:phone-install` | Builds origin/main's iPhone app and installs it on the owner's phone when one is due. `-- --dry-run` only reports, `-- --now` installs even when up to date, `-- --status` prints the last result, and `-- --ref <commit>` builds that commit instead of main. See Install each new build on the phone below. |
| `npm run apple:ios-build` | Builds the iPhone app for the Simulator (Debug). Add `-- --release` for a Release device build with signing off, which is then searched for the Debug hooks like the Mac one. |
| `npm run apple:watch-build` | Builds the watch app for the Simulator (Debug). Add `-- --release` for a Release device build with signing off, which is then searched for the Debug hooks. The iPhone app embeds the watch app, so `apple:ios-build` builds it too. |
| `npm run apple:ios-shot` | Runs the iPhone UI tests on an iPhone SE (3rd generation) and an iPhone 16 Pro, light and dark, and saves screenshots to `apple/screenshots/iphone`. See below. |
| `npm run apple:parity` | Lays each Mac shot (`--mac`) or iPhone shot (`--iphone`) beside the web shot of the same screen and writes `pairs.md`. See Pair run and iPhone pair run below. |
| `npm run apple:server` | Starts a scratch server and prints its address and the path of its password file. It stops on Ctrl-C. |

To run the app by hand, start `npm run apple:server`, open `apple/GhostShell.xcodeproj` in Xcode and run the GhostShell scheme. Type the printed address and the password from the file. The scratch server never touches port 4310 or your real state.

The first launch of a new build asks the Keychain for access to its own item. The ad hoc signature changes with every build, so macOS asks again after each install. Signing every install with one identity stops that, and a free personal team is enough:

1. In Xcode, open Settings, then Accounts, and add your Apple ID. Under Manage Certificates, add an Apple Development certificate.
2. Run `security find-identity -v -p codesigning` and copy the 40-character hash of that identity.
3. Put it in `apple/Local.xcconfig` (git ignores it) as `GHOSTSHELL_MAC_SIGNING_IDENTITY = <hash>`. The other values in `Local.xcconfig.example` are for the iPhone app and can stay out.

`npm run apple:install` then signs the Release build with it and checks the signature. Without the setting the build stays ad hoc, as on CI and a fresh clone. If an ad hoc build made the Keychain item, delete it once after the first signed install with `security delete-generic-password -s com.kulesy.ghostshell` and sign in again. Always Allow trusts only the build that asked, and a signed build can't delete an item an ad hoc build made, so Sign out leaves it. An item a signed build makes trusts the identity, so later installs signed with it open signed in with no dialog. The token stays in the legacy file keychain.

## GitHub Actions

The `Swift app` workflow (`.github/workflows/swift.yml`) runs the Swift builds, the tests and part of the screenshots on GitHub's Xcode 27 runners. The rest still runs on the Mac, as listed below. It runs on every push that touches `apple/`, `test/speakers.mjs`, `package.json` or the workflow, on a pull request from a fork, and by hand. A push or a fork's pull request runs only `build-and-test`. The other jobs run only when a run is started with their input, by hand, by a Swift batch or by the nightly (see Smoke sets and the nightly). A new push to a branch cancels the run still going on it. Its jobs run side by side:

| Job | What it runs | Artifact |
| --- | --- | --- |
| `build-and-test` | `apple:test`, then the Release builds of the Mac, iPhone and watch apps, each searched for the Debug hooks | none |
| `mac-shots`, with `-f mac=true`, `-f smoke=true` or `-f flows=` | `apple:shot -- --no-chat` for the `main`, `widgets`, `approvals`, `routines`, `files`, `accounts`, `chips`, `search`, `rail`, `find`, `drag`, `linked`, `chats`, `composer` and `terminal` flows, then the `journeys` flow in light in a step of its own. A smoke run takes only its own flows | `mac-screenshots` |
| `web-shots`, beside `mac-shots`, with `-f mac=true` or `-f flows=`, never in a smoke run | The web page at the Mac window sizes and its journeys (see Pair run below) | `web-screenshots` |
| `parity`, on `ubuntu-latest` after `mac-shots` and `web-shots`, whether or not they passed, unless GitHub dropped either | The web shots paired with the Mac shots (see Pair run below) | `parity-pairs` |
| `watch-shots`, only when started by hand with `-f watch=true` | `apple:watch-shot`: the record screens, each state faked by the Debug hooks, and the complication gallery, at the smallest watch and one near 46mm | `watch-screenshots` |
| `iphone-parity`, after `iphone-shots`, whether or not it passed, only when `iphone-shots` runs the full set of tests, so never in a smoke run | The web page at the iPhone sizes (375 and 402 wide) in WebKit, paired with the iPhone shots (see iPhone pair run below) | `iphone-parity-pairs`, `iphone-web-screenshots` |
| `iphone-shots`, four jobs, one per device and appearance, or fewer with `-f device=` or `-f appearance=`, with `-f iphone=true`, or one job with `-f smoke=true` | `apple:ios-shot` on iOS 27.2 | `iphone-screenshots-<device>-<appearance>`, plus `iphone-test-logs-<device>-<appearance>` when one fails |

A run differs from one on the Mac in these ways:

1. The runner has macOS 27.0.1, where the `marks` and `organise` flows fail checks. Until https://github.com/kulesy/ghostshell/issues/133, SwiftUI also crashed the app in the `chats`, `groups`, `terminal` and `composer` flows, on the runner and on 27.2, because a view put an accessibility label straight on selectable text. The `chats`, `composer` and `terminal` flows now run in the `mac-shots` job, and `groups` still waits for a Mac. On 27.2 the terminal flow still crashes at its smallest size with a file open (https://github.com/kulesy/ghostshell/issues/173). A change the `groups`, `marks` or `organise` flows cover is left out of the session's checks and named in the PR as untested locally. A local `npm run apple:shot -- --flow <flow>` waits for the owner's say-so (see Running on the Mac).
2. The Mac shots skip the real Haiku chat, because a runner has no signed-in `claude`. A change to that path is named in the PR as untested locally. A local `npm run apple:shot -- --flow main` waits for the owner's say-so.
3. The runner image has only the iOS 27 Simulators, and Xcode 27 can't download iOS 18.6. So `iphone.mjs` uses iOS 27.2 by default, the runtime the runner has. A few iPhone UI tests still fail at random on iOS 27, so no push runs the iPhone jobs. A Mac needs that runtime too (`xcodebuild -downloadPlatform iOS`), or `GS_IOS_RUNTIME` set to one it has, such as `com.apple.CoreSimulator.SimRuntime.iOS-18-6`. The app still has to pass on iOS 18, its deployment target, so a change to the iPhone app is named in the PR as not run on iOS 18. A local `npm run apple:ios-shot` with `GS_IOS_RUNTIME` set to the iOS 18.6 runtime waits for the owner's say-so.

A session finds the newest run it started by hand on its last commit, waits for it and fetches the screenshots like this. Only a run started with `-f mac=true` has all the Mac screenshots (see Pair run):

```
run=$(gh run list --workflow swift.yml --commit "$(git rev-parse HEAD)" --json databaseId,event -q '[.[] | select(.event == "workflow_dispatch")][0].databaseId')
gh run watch "$run" --exit-status
gh run view "$run" --log-failed
gh run download "$run" --name mac-screenshots --dir <folder>
```

The filter leaves out the run a same-repo pull request starts, whose jobs all skip, and the run a push starts, which takes no screenshots. To follow a push's run, use `push` in the filter. A push that touches none of those paths starts no run, so when the list comes back empty, start one with `gh workflow run swift.yml --ref <branch>` and look again. The iPhone jobs run as set out under iPhone tests below. The iPhone screenshots come down with `gh run download "$run" --pattern 'iphone-screenshots-*' --dir <folder>`. The screenshots then go into the PR body the usual way.

The workflow's token can only read, and no step reads a secret, so a run from a fork cannot write to the repo. Anyone can download the artifacts of a public repo, so the fixtures hold no real names, paths or addresses.

### Where the Mac jobs run

The `Swift app` run's Mac jobs go to the `ghostshell-mac` runner on the owner's Mac when it is on, and to GitHub's `xcode-27` Macs otherwise. The Mac counts as on when `SWIFT_RUNNER` is `mac` and `SWIFT_RUNNER_BEAT` is less than 10 minutes old. A Swift batch's Mac jobs use the `ghostshell-mac-batch` label instead, which a freed Mac worker takes ahead of other jobs. Pull request runs and every rerun go to GitHub. To force GitHub, start the run with `-f runner=github`. When a job waits 15 minutes for a Mac that is running nothing, the `mac-watch` job starts the run again on GitHub, and that start cancels the stalled run. When a newer run waits behind the stalled one, the watcher cancels its own run instead, so the waiting run starts. A run anyone else starts by hand cancels nothing and waits for the branch's run still going. A rerun needs no watcher, because it never waits for the owner's Mac.

GitHub cancels a job on its own Macs when it can't find one for it, sometimes after exactly 15 minutes. No step has run by then, and the job's annotation says "The job was not acquired by Runner of type hosted even after multiple attempts". Rerun it with `gh run rerun <run> --failed`. The Swift batch does that by itself.

### Smoke sets and the nightly

A Swift batch starts its run with `-f smoke=true`. That run has three jobs and takes about 15 to 25 minutes:

| Job | What a smoke run takes |
| --- | --- |
| `build-and-test` | Everything it always runs |
| `mac-shots` | The `main`, `chats` and `composer` flows in light: sign in, the session list in the main window, chats and the composer. The flows take about 7 minutes on the owner's Mac runner |
| `iphone-shots` | `testSignInThenBrowseAChat`, `testWriteAndSendAMessageWithAPhotoAndAFile` and `testStartANewSession` on an iPhone 16 Pro in light, about 15 minutes |

`web-shots`, `parity` and `iphone-parity` don't run. The two lists live in `.github/workflows/swift.yml`. A change to them changes this table too. `smoke` takes over from `mac`, `iphone`, `tests`, `device` and `appearance`. A PR that changes a workflow file can't go in a batch, so it starts its own with `gh workflow run swift.yml --ref <branch> -f smoke=true`.

Everything else runs once a day on main. `.github/workflows/swift-nightly.yml` starts `swift.yml` at 23:17 AEDT with `-f mac=true -f iphone=true -f nightly=true`, which covers the full Mac flows, `web-shots`, `parity`, the full iPhone suite and `iphone-parity`. It takes about six runner hours. Its runs are titled `Swift app nightly`, and a push to main doesn't cancel one. Each step of `bin/swift-batch.mjs auto` looks at the latest one. A nightly that fails gets its failed jobs rerun, on the same rules as a batch. A job GitHub dropped beside one that failed twice still gets another try, one job per attempt, before the run is judged. One that still fails opens an issue labelled `nightly-failed`, titled `🌙 Nightly | Swift run failed on <date>`. While such an issue is open, a later failed run goes on it as a comment. A run whose only failures are the `iphone-parity` page shots of https://github.com/kulesy/ghostshell/issues/311 counts as passed. A run whose jobs GitHub dropped five times opens nothing.

The issue links the run, lists the failed jobs with whether each failed, never ran or ran out of time, and gives the commits since the last passed nightly. To read it, open the run, check `gh run view <id> --log-failed` and fetch its screenshots, then run the `git log` line in the issue to find the merge that broke it. `node bin/swift-batch.mjs nightly` prints where the latest nightly stands and changes nothing.

### iPhone tests

While a PR is changing, run only the iPhone UI tests the change affects, on one device in one appearance. That is one iPhone job and no iPhone pair run:

```
gh workflow run swift.yml --ref <branch> -f iphone=true -f tests=<name>,<name> -f device=16pro -f appearance=light
```

`device` is `se`, `16pro` or `all`, and `appearance` is `light`, `dark` or `all`. Both default to `all`, so a run of named tests without them still takes four jobs. Choose `se` for a layout that could run out of room, and `dark` for a colour change. The test names are the `func test...` names in `GhostShelliPhoneUITests/GhostShelliPhoneUITests.swift`.

No PR needs the full set before it merges, because the nightly runs every test on both devices in both appearances. When a test fails at random, `gh run rerun "$run" --failed` runs the failed job again in the same run.

A branch holds one Swift run at a time, apart from the nightly on main. A push cancels the run still going. A run started by hand waits for it to finish, then runs `build-and-test` again itself. A later push or run started by hand drops one still waiting.

### Pair run

The `web-shots` job renders the web page at the Mac window's default (960 by 640) and minimum (640 by 420) size, in light and dark, on a Mac like `mac-shots`, so the page draws in the Mac's fonts. It needs nothing from the Mac shots, so it starts with the run. The `parity` job then pairs each web shot with the Mac shot of the same screen and state. It makes one side-by-side image per pair, with the Mac on the left and the web page on the right, and a `pairs.md` that lists the pairs, the pairs with one side missing and the shots no pair names. `apple/scripts/parity-pairs.json` says which Mac shot goes with which web screen. A new shot on either side shows up in `pairs.md` as unpaired until it has a line there. `docs/parity.md` is the ledger this run feeds.

The nightly runs it on main. A PR that changes Mac screens or the web page starts its own with `gh workflow run swift.yml --ref <branch> -f mac=true`, for the visual lane's screenshots and pairs. It takes about as long as `mac-shots` plus a few minutes of pairing. `parity` runs after both shots jobs even when one of their steps failed, and a missing or partial shot folder shows as not run in `pairs.md`. When GitHub dropped either shots job, there is nothing to pair and `parity` is skipped. Fetch the images with:

```
gh run download "$run" --name parity-pairs --dir <folder>
```

`web-screenshots` holds the web shots alone. To run it locally, render the page at both sizes and then pair the shots. This needs a playwright-core folder and a Chromium headless shell (`CAPCOM_BROWSER` or Playwright's cache), and it opens no window:

```
export PLAYWRIGHT_CORE=<playwright-core folder>
for width in 960 640; do node apple/scripts/page-shots.mjs --set all --size "$width" --out <web folder>; done
npm run apple:parity -- --mac <folder of Mac shots> --page <web folder> --out <pairs folder>
```

#### iPhone pair run

The `iphone-parity` job does the same for the iPhone. It renders the page at 375 (iPhone SE) and 402 (iPhone 16 Pro) wide, in light and dark, with `--browser webkit`, and pairs each web shot with the iPhone shot of the same screen, size and appearance. The side-by-side images, `pairs.md` and the unpaired lists are as in the Pair run, with "iPhone" and "Web" for the two sides. `pairs.md` also lists a shot name that some device or appearance lacks as lost, which never fails the run (https://github.com/kulesy/ghostshell/issues/164). `apple/scripts/parity-iphone-pairs.json` says which iPhone shot goes with which web screen. `docs/parity-iphone.md` is the ledger this run feeds.

Safari has no CSS `corner-shape`, so an iPhone uses the rounded fallback under `@supports not (corner-shape: bevel)` in `public/ghost.css`, and Chromium draws bevels an iPhone never shows. The web shots for an iPhone are therefore WebKit, and the side-by-side images stay on Chromium.

A few screens exist only at phone width (the keyboard, the quote bar, the sub sessions panel, the file viewer's Next button). `page-shots.mjs` stages them on the same stubs and skips them at the other widths. A screen it can't stage shows in `pairs.md` as an unpaired iPhone shot. Two more kinds are tied to the Mac pairs: a `desktop` screen runs only at the two Mac widths, and a `wide` one only at 960, in a 1010 wide window where the side panel sits beside the chat.

The nightly runs it on main, so take the pairs from the newest nightly. `run=$(gh run list --workflow swift.yml --branch main --json databaseId,displayTitle -L 100 -q '[.[] | select(.displayTitle == "Swift app nightly")][0].databaseId')` finds it, and `gh run download "$run" --name iphone-parity-pairs --dir <folder>` fetches the images. To run it locally on a run's iPhone shots, render at both widths and pair. WebKit needs a playwright-core that matches it, and `WEBKIT_EXECUTABLE` names the WebKit when playwright-core does not know the one installed:

```
gh run download "$run" --pattern 'iphone-screenshots-*' --dir <iPhone folder>
export PLAYWRIGHT_CORE=<playwright-core folder>
for width in 375 402; do node apple/scripts/page-shots.mjs --set all --size "$width" --browser webkit --out <web folder>; done
npm run apple:parity -- --iphone <iPhone folder> --page <web folder> --out <pairs folder>
```

#### Journeys

A journey is a task a person does, played on the Mac app and on the web page in the same steps, with a shot after each step. A step that opens a menu has no Mac shot, because the window can't draw itself with a native menu open. `apple/scripts/journeys.mjs` is the one list both runners read. A journey is `{ id, stub, steps }` and a step is `{ id, do, expect }`. `do` is one verb with the argument a person would give it (`open` a chat, `type`, press a `key`, `press` a button, `pick` options on a question card, follow a `link`, `search`, `choose` a result, go to a `route`, `fill` a field, open a button's `menu` and choose an `item` of it). `expect` is the text both apps should show afterwards, or a `gone` text, or how many `results` a search lists. `stub` names the throwaway server: `chat`, `archive` (the chat stub with the archive chats in `archiveChats`, one of them refusing each write), `files`, `routines` or `chip` (`apple/scripts/chip-fixtures.mjs`, four chats with one suggested-task card each and the accounts Main, Second and Third, Third signed out). The journeys are `chat` (open, type, send), `approvals-question`, `approvals-bash`, `files` (open a file at a line and close it), `routines` (open the page, fill the new routine form, save it and see the Added note, then Run now and see the Started note), `chip-account` (a card naming Second, its Change account menu, a pick of Main and Start, then a card naming the signed out Third and a card naming none), `search`, and the archive journeys from the chat header (`archive-running`, `archive-undo`, `archive-failed`, `unarchive` and `unarchive-failed`).

A shot is named `j-<journey>-<n>-<step>`, with n counted from 1. The Mac saves it as `j-<journey>-<n>-<step>-light-default.png` and the web page as `page/960/light/j-<journey>-<n>-<step>.png`. Both play at 960 by 640 in light only. `parity.mjs` pairs every step from the list, so a step needs no line in `parity-pairs.json`.

A step that fails (the verb can't do it, or its `expect` doesn't show within the timeout) is recorded, and a journey whose setup fails (the stub, the launch or the page load) fails its first step with the reason, still shot, and the rest of its journey is marked skipped. The next journey still runs, and a failed step does not change either run's exit code, so the pairing still runs. Each runner prints `JOURNEY <mac|web> <journey>/<step>: <reason>` for a failure and writes `journeys-mac.json` beside the Mac shots and `journeys-web.json` in the web folder, as `[{ journey, step, n, status: 'ok' | 'failed' | 'skipped', reason }]`. `pairs.md` ends with a Journeys section that tables each step's status on both sides and its side-by-side file and lists each failure's reason, and the `parity` job copies that section to the run's summary.

The web side runs on its own against the stubs, with real clicks and keys in headless Chromium:

```
PLAYWRIGHT_CORE=<playwright-core folder> node apple/scripts/page-shots.mjs --journeys [--journey <id>] --out <web folder>
```

The Mac side runs only in the workflow (`apple:shot -- --no-chat --only light --flow journeys`), under the rule below. The files journey closes the file with its Close file button, opens it again and presses Esc on both sides. The Mac panel takes focus when it opens and handles Esc, because a real Esc the Mac does not handle makes the system beep, which fails the run's sound check. The chat stub takes approvals and ends the turn after a send only when started with `decisions` (`startChatStub({ decisions: true })`), as the journeys do. Without it the approve route stays missing, which the approvals flow relies on to show a failed decision. The routines stub accepts writes for a journey, as on the iPhone run.

### Running on the Mac

A session runs nothing on the Mac that opens a window, takes focus or makes a sound. That covers `xcodebuild`, `apple:shot`, `apple:ios-shot`, `iphone.mjs`, the Simulator, Xcode and the built apps. Builds, tests and screenshots go through the `Swift app` workflow above. `npm run apple:install` at Live is the one exception.

A flow the workflow can't run is left out. The PR names it as untested locally. A local run of it waits for the owner's say-so.

When the owner does say so, several sessions share the Mac, so take turns. Make `/tmp/ghostshell-xcode.lock` with `mkdir`, put your session title in a file inside it, and remove it when the run ends, pass or fail. Boot one Simulator at a time and shut it down after the run. `iphone.mjs` takes `/tmp/ghostshell-simulator.lock` itself from before its first boot until after its shutdown, and a full `npm test` takes `/tmp/ghostshell-node-test.lock` itself, so a second run of either waits and says who holds it.

## The iPhone app

`GhostShelliPhone` is an iPhone-only target for iOS 18.0 and later (bundle id `com.kulesy.ghostshell.iphone`). It shows the same `RootView` as the Mac. The split view collapses to a stack, the navigator drives it and Back clears the navigator. The session list follows the page at phone width: a top bar with the sidebar toggle, the wordmark, New and Search, and a footer with the Routines and Scheduled links and the Account menu (Accounts, Passkeys, Settings when the server has it, the notification switch and Sign out). The routine, scheduled, Accounts and Passkeys screens and the routine and scheduled forms are laid out for a phone, in the page's Geist type, palette and flat 1px-ruled rows (`Shell/FlatColumn.swift`) under an inline title: 44pt controls, Cancel and Save in the bar, a Delete at the foot of an edit form, and the folder of a new routine set from the server's home, never the phone's. "Select" in a session's menu starts edit mode, where a tap chooses a row and a select bar above the footer holds Done, the count and the Mac's selection menu for a bulk Move, Nest or Archive. A group heading's long press shows its menu. Renaming a session or a group and making a group turn the row into an inline name field, as the page does, and the footer steps aside while it is open. Renaming or making a project still uses a titled phone sheet. Sign-in takes the address and a password. The page's order follows: Sign in, then "Sign in with a passkey" where the server has a passkey for the typed address, then a muted line saying why when it has none or when the build has no passkey support (see below). The Passkeys screen always shows "Add a passkey" and disables it with the reason under it when the build or address cannot make one, and a password sign-in makes a one-time passkey offer in the banner stack. The Keychain, the client and the sign-in rules are the Mac's. The composer, New Session and the terminal are laid out for a phone. The composer's field takes focus only when tapped, the thread puts the keyboard away as it scrolls, and photos come in through the Photos picker, the camera takes photos, and videos too in a chat that takes files, and files come in through the Files sheet. New Session is a toolbar button and a form with an inline title. The terminal is a full-screen overlay with a Back control and no resize handle, Return adds a line and the Run button sends it, and a key row above the keyboard holds Ctrl-C, Ctrl-D, Tab and the Up and Down recall keys. It has no notifications yet, and no entitlements unless the owner sets up passkeys below.

The stream reconnects at once when the app becomes active and when the network path changes to a usable one or to another interface (`ReconnectSignal` and `PathWatcher` in the Kit). A path report that changes nothing does nothing.

`npm run apple:ios-shot` boots the Simulators with `simctl boot` and never opens the Simulator window. A session runs it through the `Swift app` workflow (see iPhone tests), not on the Mac. It starts the chat stub behind a small proxy that adds the Accounts, banner and passkey routes and records every widget send and approval, then runs `GhostShelliPhoneUITests` through `xcodebuild`. The tests sign in, open a chat, scroll, go Back, tap the button in a widget (the stub must then have recorded exactly one send, which proves the owner click is counted on iOS), answer an approval, and open Accounts, Passkeys, Settings and Sign out. The Settings step reads `GET /__settings`, which holds the bodies the proxy took on `POST /api/settings`, and checks one choice wrote the value tapped and the first look wrote nothing. Tests for the files viewer and the group chats run against the files stub (`files-fixtures.mjs`) and the groups stub (`group-fixtures.mjs`) instead, each started the same way. They open each kind of file, edit and save one, open the picture viewer, open a group chat from the heading's icon, and reply from a card. Three tests sign in to the chip stub (`chip-fixtures.mjs`), read a suggested task's account, model and effort, pick another account from its menu, check that a signed out account keeps Start off, and check that a card Claude Desktop made says so. Tests for routines and scheduled sessions run against the routines stub (`routines-fixtures.mjs`), which on the iPhone run accepts writes and records them (`GET /__writes`) so the tests assert the call each tap made; the Mac's `shots.mjs` run still has it refuse them. They make, run, edit and delete a routine, make, edit and delete a scheduled session, and rename, move, nest, pin and archive a session, make, rename, move and delete a group and choose several sessions in edit mode against the scratch server, which holds what each test did. The empty list, empty project and problem line tests run against the blank fixture (`startFixtures(stub, { blank: true })`), which serves a session list with nothing in it, takes `/__project` to add an empty project and `/__problem` to turn the problem line on. They also check that the controls they touch are at least 44pt, except a routine's on and off switch, which stays UIKit's 31pt control because a frame or content shape on it stops it taking taps. A text field reports only its 22pt text, so the tests tap 18pt below its middle and check that it takes focus. `--device se|16pro`, `--only light|dark` and `--test <name>[,<name>...]` narrow a run. Each worktree drives its own simulators, named after the device and a short hash of the repo path (such as `iPhone SE (3rd generation) (1a2b3c)`), and creates them when they are missing, so two worktrees never share one. The composer, quote, New Session and terminal tests send a message with a picture and a file (the stub records the message and the upload, read from `GET /__calls`), quote a message into the composer, start a session, and run, stop (Ctrl-C), recall (Up) and leave a terminal command (the stub's terminal routes are read from `GET /__terminal`). The passkey tests launch with `-GSPasskeyStub`, which swaps the system sheet for a fake one with fixed answers and skips the domain check, and the proxy records the four passkey calls (`GET /__passkeys`) so the tests assert the route, the origin sent and the credential fields. The real sheet needs a paid team and a phone, so nothing here runs it. A Simulator has no camera, so `-GSCameraStub <granted|denied>` shows the camera item, answers the permission and swaps the camera for a fake one with Use Photo and Cancel, plus Use Video in a chat that takes files, which hands over a small `.mov`. The images-only stub (`GS_ADDRESS_IMAGESONLY`) answers 404 to `GET /api/uploads`, so a chat on it takes pictures alone and the item stays Take Photo. The real camera and its permission sheet need a phone. The picture goes through the real Photos picker, with a generated PNG added to the Simulator by `simctl addmedia`. A test cannot put a file into the Files sheet, so the file goes through a Debug hook: with `-GSAttachDir <folder>` the app reads `attach.txt` there, holding `<number> <file path>`, and attaches that file as if the sheet had returned it. A Release build holds none of it, and the build checks that. A test cannot hold a drag over a row either, so with the same argument the app reads `drag.txt`, holding `<number> <state>`, and puts the list into that state of a drag, on the drag stub's sidebar (`sidebar-fixtures.mjs`). A test cannot make the keyboard offer a word, so the app also reads `mark.txt`, holding `<number> prediction <words>` or `<number> composing <words>`, and puts the words in the message box as marked text, as the keyboard's inline prediction or an input method would. Every simulator the run booted is shut down at the end.

A phone needs no paid account to run the app, but installing it is a signing step done once in Xcode. Open `apple/GhostShell.xcodeproj`, pick the GhostShelliPhone target, choose a free personal team under Signing, and run it on the phone. The project holds no team, so nothing in the repo changes.

### Install each new build on the phone

`apple/scripts/phone.mjs` installs main's newest iPhone app from the Mac, with nothing to click. A scheduler runs it every hour. It builds in its own checkout under `~/.config/ghostshell-phone`, so the live checkout stays as it is. It stays off until `apple/Local.xcconfig` in the main checkout names a team and a phone.

1. Sign an Apple ID into Xcode under Settings, Accounts, once. Under Manage Certificates, add an Apple Development certificate if there is none.
2. Pair the phone with the Mac and turn on Developer Mode on the phone. After the first install, the phone blocks the app as from an untrusted developer until you trust it once, under Settings, General, VPN & Device Management.
3. In `apple/Local.xcconfig`, set `DEVELOPMENT_TEAM` to the team id. That is the certificate's Organisational Unit (OU), not the id in brackets in the identity's name.
4. Set `GHOSTSHELL_PHONE_DEVICE` to the phone's id from `xcrun devicectl list devices`.
5. For a free team, leave `GHOSTSHELL_IPHONE_ENTITLEMENTS` blank, because a free team can't sign the passkey entitlement.
6. Run `npm run apple:phone-install -- --dry-run`. Then let the scheduler run `npm run apple:phone-install` every hour.

It installs when a new commit on main touches `apple/`. A free team signs for 7 days, so it also reinstalls 2 days before the signing profile runs out, first moving the app's cached profiles to `~/.config/ghostshell-phone/old-profiles/` so Xcode fetches new ones, and reports a profile that didn't renew. The build takes its turn in the Mac's build queue, so a Swift batch can run on one VM instead of two while it builds. When the profile's date can't be read, the 5th day after the install stands in for those 2 days. A phone out of reach is tried again on the next run. The last failure is in `~/.config/ghostshell-phone/state.json`, and the build output is in `~/Library/Logs/ghostshell-phone/phone.log`. Settings in the app shows the installed build's commit.

### Passkeys on the iPhone

The app ships with passkeys off. A passkey needs the Associated Domains entitlement, and Apple gives that to a team that has paid for the Developer Program. The pieces below are in the repo and do nothing until the owner adds local files that git ignores. Nothing here names a host or a team.

1. Copy `apple/Local.xcconfig.example` to `apple/Local.xcconfig` and set `DEVELOPMENT_TEAM`, `GHOSTSHELL_PASSKEY_DOMAIN` (the tailnet host the phone signs in at, such as `your-mac.your-tailnet.ts.net`) and `GHOSTSHELL_IPHONE_ENTITLEMENTS` (leave the example's value). `GhostShelliPhone/Signing.xcconfig` is the base configuration of the iPhone, watch and complication targets and includes it, so all three take the team. Only the iPhone target maps `GHOSTSHELL_IPHONE_ENTITLEMENTS` into `CODE_SIGN_ENTITLEMENTS`, so the watch and its complication never get the iPhone's entitlements. `GhostShelliPhone/Passkeys.entitlements` adds `webcredentials:<domain>?mode=developer`, and `GhostShelliPhone/Info.plist` carries the domain as `GSPasskeyDomain`. Without the file, no target has a team or entitlements, and the app has no domain and offers no passkey.
2. Set `appleTeamId` in `config.local.json` to the same team ID (10 uppercase letters or digits) and restart. The server then answers `GET /.well-known/apple-app-site-association` with `{"webcredentials":{"apps":["<teamId>.com.kulesy.ghostshell.iphone"]}}` as `application/json`, before sign-in and with no redirect. With the key unset or malformed it answers as it does for any unknown path.
3. Apple fetches that file at the root of the host, so the host's root path must reach the server. The owner adds that route to his own setup. Nothing in this repo runs a `tailscale` command.
4. On the phone, turn on Settings, Developer, Associated Domains Development. The `?mode=developer` entitlement makes the phone fetch the file from the host itself and not Apple's cache.
5. Sign in at `https://<domain>` exactly. The system signs `https://<rpId>` as the origin with no port, so the app refuses any other address, and a server whose passkeys belong to another host, before the sheet opens. Backing out of the sheet does nothing. The sign-in screen also lists the passkey in the keyboard's AutoFill suggestions, which only a real phone with the paid team can show.

## The test method

1. **Unit tests** run with `swift test` in `apple/GhostShellKit`. They use a stub `URLProtocol`, so they never open a socket.
2. **Integration tests** talk to a real scratch server. They cover sign-in, a wrong password, the lockout, an `Origin` check on a POST, sign-out revoking the token, the session index, the `status` event and a 401 after revoke. They also cover the composer routes: an upload, the folders and defaults, a new session, and stop.
3. **The app run** (`apple/scripts/shots.mjs`) launches the Debug app in the background and drives it through accessibility, because XCUITest is not available here. It signs in, checks the list, starts a real Haiku chat and checks that the row appears with no action in the window. It relaunches to check that the sign-in stays, then signs out. A last pass signs in to a small stub that answers sign-in, the list and the archive, because a chat waiting on an approval or a failed turn can't be had on demand, and it shows all four status marks. The first pass also checks the notification switch in the Account menu, the Settings pane and a finished-chat alert, and the stub pass checks a needs-you alert and the Dock count. A third pass signs in to the chat stub in `apple/scripts/chat-fixtures.mjs`, which serves a rich chat, a reply that streams in, a 600-pair chat to scroll up through, an empty chat, a chat of widgets and a widget that asks before it sends, because those can't be had on demand either. Widgets are Claude's HTML in a web view, and `GhostShellKit/Sources/GhostShellKit/Widgets/WidgetPage.generated.swift` is generated from the web page by `apple/scripts/widget-frame.mjs`. Regenerate it with `node apple/scripts/widget-frame.mjs`, never edit it by hand. `--check` reports whether it is stale. A fourth pass runs the Accounts, Passkeys, Settings, banner and context meter screens against a stub server that answers only those routes and records every call, so no real account, restart or browser is touched. A fifth pass shows a permission, a question and a plan waiting on the chat stub, picks one option and then two of a many-choice question, and shows a failed Deny. A sixth pass organises sessions on the scratch server. A search pass (`search`, tag 14) signs in to the sidebar stub, opens the search dialog over the whole window and shoots it empty, with results, with no match and on the Archived chip with an archived hit selected, then sends real keys: Cmd+F, Return on a project, a group and an archived session, Shift+Return to unarchive and Esc. A seventh opens the Routines and Scheduled screens against a stub that records and refuses every write, so no real routine is made, run or deleted. An eighth signs in to the files stub in `apple/scripts/files-fixtures.mjs`, which serves one chat that links a markdown file, a text file, a PDF, two audio clips, a binary file and a missing file and carries pictures, with every fixture byte built in code. It opens each through its link and then the picture viewer. A second chat, `pictures`, holds a reply with an inline picture, a refused one and an https one, and the pass presses the inline picture to open the viewer. The find pass (tag 15) signs in to the sidebar stub and opens Move to and Nest under from a row's menu, where a Mac menu cannot hold a search field and so opens the page's search list in a popover. It shoots the list open, with a query that finds something, with one that finds nothing and for sessions, then checks that choosing a result, by a press and by Return, sends the move. The drag pass (tag 16) signs in to the same stub with its `drag` variant, which adds a second Home group and the server features that make groups and projects draggable. A held pointer can't be driven in the background, so the Debug build reads `drag.txt` (`<number> <state>`) and puts the sidebar into that drag: a group over the slot after Support with the Move strip over the header, a group over the Docs row of the open rail, a project over the slot before Website, a row under Nest here and a selection under Can’t nest. The page's `drag` set holds a real pointer drag over the same data. What the shots can't show is the lifted copy of the dragged row, which the Mac draws as its own drag image. A ninth, the groups pass, signs in to the stub in `apple/scripts/group-fixtures.mjs`, which serves a group of sessions in every part, pull requests in two states, a chat with suggested tasks, a first chip Start that fails and a reply the server refuses, and records every call. A terminal pass (tag 12) signs in to a `term` chat on the chat stub, which serves a reply with runnable, console and hidden-character blocks and a snapshot of three runs, and records every terminal request. It checks the Run buttons and the Terminal toggle, opens the panel, runs a block, types a line and sends it, stops the running command, opens a linked file beside the panel and checks that a chat with no terminal has no toggle. This run covers the terminal on the Mac, and the iPhone tests cover it on the phone. `ax.swift` drops a non-finite number from the tree, because a view with unbounded content reports one and JSON cannot hold it. The composer pass (`composer`) drives the composer against the chat stub, which also answers send, stop, commands, models, defaults, folders, uploads and new and records what it was sent. It also checks that the box, the pickers, Send and a whole picture chip stay on screen under a stack of approval cards at the smallest window, that the stack is at least 150pt tall, and that scrolling the stack brings the first card's Allow and Deny whole into it. The Haiku pass in `main` sends a short message with a picture through the composer and checks that a draft survives a switch of session and a relaunch. The linked pass (tag 17) signs in to the stub in `apple/scripts/linked-fixtures.mjs`, which serves sessions on a made-up linked computer with their cards, a group's chips and sub sessions, the Chips page and a new session whose computer is offline, and lists the items of a project's Runs on menu. `--flow main`, `marks`, `chats`, `widgets`, `accounts`, `approvals`, `organise`, `routines`, `files`, `groups`, `terminal`, `composer`, `chips`, `search`, `rail`, `find`, `drag`, `linked` or `journeys` runs one pass alone (a comma list runs several; `journeys` runs only when named, see Journeys under Pair run), `--chats-only` runs the chats and widgets passes, `--widgets-only` is `--flow widgets`, `--approvals-only` is `--flow approvals` and `--files-only` is `--flow files`. `--no-files` skips the files pass. The finished Haiku chat is copied into the scratch server as a plain file (`copyTranscript` in `test-server.mjs`), because the server's transcript index skips a symlinked folder.

The server for these runs is `node server.mjs` with its own state folder, home folder and port. The password is written to a file with the server's own `writePassword`. `CAPCOM_CLAUDE` points at a wrapper that restores the real home folder, so the Haiku chat is real. It runs in `/private/tmp/claude-501/capcom-test-cwd/swift-app`.

### Screenshots

Screen capture permission is off for scripted runs. A Debug build therefore draws its own window into a PNG when a script writes `request.txt` into the folder named by `-GSShotDir`. `shots.mjs` does this for each state, in light and dark, at the default window size (960 by 640) and the minimum (640 by 420). It writes each request file whole under a temporary name and renames it in, because the app polls the file and could read one cut short. A picture missing after the app said ok fails that one shot, with the folder's files in the log, and the run carries on.

A session takes these shots from the `Swift app` workflow's artifacts and does not run this method on the Mac. The rest of this section describes the run itself.

The app is launched with `open -g -n`, so it never comes to the front, and with `-NSAppSleepDisabled YES`, so App Nap does not slow it down. Its window can sit under others. The shots show the inactive look (grey traffic lights, no focus ring). A run drives the app through `apple/scripts/ax.swift`, a small helper that `shots.mjs` compiles into `apple/build/ax`. The helper talks to the app by its pid through the accessibility API. It reads the window's tree and presses, sets and confirms elements. It never uses System Events, which finds a process by name and could pick another GhostShell. Four commands send real input. `ax keys` posts keys to the app's pid, for the composer (its text view reads Shift+Enter off the key event and takes Tab and Escape for the slash list) and for the sidebar's keys, such as the arrows, Cmd+A and Alt+Down, with modifiers written as a prefix (`command-a`, `option-down`). `ax click` and `ax hover` move the real pointer to a point from the accessibility tree and, for a click, press the button there with any modifiers held, for the sidebar's hover buttons and Cmd and Shift clicks. Each one activates the app and hands the focus back, so it takes the owner's focus and pointer for about a second. They hold `apple/build/shots-keys.lock` while they do, a lock folder of the same kind as the build lock, so two runs never send input at once. `ax park` moves the pointer to the main display's bottom right corner before each launch, because a hover leaves it resting where the next app's window opens. The check for the app coming to the front is paused for that step. A check every half second fails the run if a test app is ever the front app. Because the window may be covered, a Debug build with `-GSShotDir` keeps polling the server (`AppModel.ignoresOcclusion`). A widget only counts a real owner click, which an accessibility press is not, so the same build has a second watcher: the script writes `click.txt` (`<number> <x> <y>`, a screen point from the accessibility tree) and the app sends a mouse down and up there to its own window. It runs only under `#if DEBUG` with `-GSShotDir`, so a Release build has no such path. That build is also an accessory app (`setActivationPolicy(.accessory)`), because macOS puts a regular test app in front when a sibling test app quits, which would break runs that go at once.

The default folder is `apple/screenshots`, which git ignores. Pass `--out <folder>` to save elsewhere.

A picture or file is attached through the Debug hook `attach.txt` in the shot folder (`<number> <path>`), because the file panel and the pasteboard can't be driven in the background. The sidebar's width is set the same way through `sidebar.txt` (`<number> <width>`, anything else restores the rule), because the runner's screen caps the window near 992pt and the chat pane needs 704pt to show the terminal beside the thread. The sidebar's drag state is set through `drag.txt` (`<number> <state>`, anything else ends the drag), because a held pointer can't be driven in the background. Marked text goes into the message box through `mark.txt` (`<number> prediction <words>` or `<number> composing <words>`), and the `composer` flow uses it to check that a send never takes an inline prediction and empties the box.

The Debug hooks are launch arguments: `-GSKeychainService`, `-GSAddress`, `-GSDefaultsSuite`, `-GSAppearance`, `-GSShotDir`, `-GSNotify on` and `-GSAlertLog <file>`. A run with `-GSDefaultsSuite` starts with notifications off, so it never raises the system permission dialog, unless it passes `-GSNotify on`. A run with `-GSDefaultsSuite` also keeps its unsaved file drafts in a temporary folder of its own, never the real one. `-GSAlertLog` swaps the notification centre for a file that gets one line per alert. `-GSShotDir` also holds live motion still, so a spinner is drawn as three dots, clocks stop and a sidebar row can't be dragged. They sit behind `#if DEBUG` in `apple/GhostShell/DebugHooks.swift`. Every run uses a new Keychain service name, so a run never reads an item that an older build made.

## Add a screen

1. Make a folder `GhostShellKit/Sources/GhostShellScreens/<Area>/` and put a SwiftUI view in a new file. SwiftPM picks it up. Nothing else changes.
2. If it needs the server, add `GhostShellKit/Sources/GhostShellKit/Endpoints/<Area>.swift` as an extension of `GhostShellClient`. Call `get`, `post` or `send` for JSON. Call `data(method, path, query:, body:, contentType:, headers:)` for DELETE, PATCH, a raw byte upload (`?path=` goes in `query`, and a file name goes in a header: uploads use `x-file-name`) or a raw byte read. Do not build a `URLRequest` anywhere else. The client sets Cookie and Origin itself and refuses a `contentType` with a control character.
3. Show the screen with `navigator.show { MyScreen() }` from wherever the person reaches it, such as a sidebar row, a button or a menu command. The `Navigator` keeps the detail pane as a type-erased view, so there is no central list of destinations.
4. Read `AppModel` from the environment (`@Environment(AppModel.self)`). It exposes `client` for calls, `index` for the whole session index, `rows`, the connection state and sign-out. None of that needs an edit to `AppModel.swift`. State that several slots share, such as the routines the sidebar and the Routines screen both show, lives in a store on `AppModel` (`RoutinesStore`) with `start`, `stop` and `setVisible`, which `AppModel` calls on sign-in, sign-out and window visibility. That one line in `AppModel.swift` is the edit.
5. Add a unit test in `Tests/GhostShellKitTests`. Add an integration test if you add an endpoint.

Opening a session's `events` stream marks that session read. Open it only for the session the person is looking at, never for each row.

## The watch app

`GhostShellWatch` is a watchOS 11.0 app (bundle id `com.kulesy.ghostshell.iphone.watchkitapp`) that the iPhone app embeds. It opens on a recording screen, with the sessions waiting on the owner one swipe below it. A session opens to show its question or Claude's latest message, to answer a question card, and to send a typed or dictated reply.

The watch talks only to the iPhone app, over WatchConnectivity. The iPhone makes each server call with its own token through `AppModel.client`, so the watch holds no token, no address and no `GhostShellClient`. The watch has no Tailscale, and watchOS limits what an app may open for itself, so a request from the watch would fail on the road the owner uses. WatchConnectivity needs no entitlement, so a free personal team signs it.

1. `GhostShellKit/Watch/WatchRelay.swift` is the wire protocol: a versioned request (waiting, one session, reply, answer) and response, as JSON under the key `gs`.
2. `WatchRelayHandler` runs on the iPhone. It checks every field and maps each request onto the client's existing calls (`sessionIndex`, `messages`, the first `status` frame of `eventStream`, `sendPrompt`, `decide`). It turns errors into the watch's three unreachable states: "Can't reach your iPhone", "Your iPhone can't reach GhostShell" and "Sign in on your iPhone".
3. `WatchOutbox` keeps a typed reply on the watch before it is sent and removes it only when the iPhone says the server took it. A reply or answer survives a relaunch and has Send again and Discard. Each carries an id, and the iPhone remembers the last 50 it delivered, so asking twice sends one message.
4. `GhostShelliPhone/WatchLink.swift` is the iPhone's side of WatchConnectivity. It starts in the app's `init`, because a message from the watch can launch the iPhone app in the background with no scene.

5. Recording is the watch's other road, and it carries audio where the first four carry text. `RecordingFlow` (in the Kit, with a fake microphone and link in its tests) records when the app opens, with no tap after the first microphone approval, and again each time the app returns from the background unless a recording or a countdown is running. Done starts a 4 second countdown with Undo. When it ends, or the app leaves the screen, `PhoneLink` queues the file with `transferFile`, whose metadata is only the recording's id as a UUID. Cancel and Undo delete the file, so nothing has left the watch before then. A recording stops at 3 minutes. `WatchRecordingBox` keeps each committed recording, file and entry, in Application Support, out of backups, until the iPhone says it is done with it. The list page shows these as "Recordings" with Discard until the file has reached the iPhone.
6. The iPhone takes the file in `WatchLink`, which moves it at once to `Recordings/<id>.m4a` under `RecordingQueue` (at most 5 MB, 30 queued, a UUID name and nothing else from the watch). `RecordingProcessor` then turns each into one message in the inbox session: it transcribes with `SpeechTranscriber` (on the device only, never a server), checks that the inbox has no pending card, sends the words with `sendPrompt` and remembers the id (the last 50), deletes the audio and tells the watch with `transferUserInfo`. It holds, with the audio kept, when there is no inbox, speech is not allowed, the device cannot recognise speech itself, the phone is signed out or cannot reach the server, or the inbox waits on a card. It never answers a card and never queues behind one. It runs when a file arrives, when the app comes to the front, when the inbox is chosen and after a reply from the watch lands. A recording with no words is deleted and the watch says so.
7. The inbox is one session, chosen once on the iPhone from "Watch inbox" in a session row's menu (`WatchInboxChoice`, iPhone only), and the watch never names a session. The iPhone pushes the inbox and whether speech works to the watch as an application context. The watch says plainly when there is no inbox, when speech is off on the iPhone, when the microphone is refused, and when the inbox waits on a question ("<inbox> needs you. Answer it first.", with a link to it).

A question card is answered with `decide`, never as a message. `/send` does not look at a pending card, and the CLI holds a message sent mid-turn until the tool finishes, so a reply typed into a session that waits on a question would queue behind the card and leave it open. The watch shows a question with one single-choice part as tappable options (44pt) with a field for the owner's own answer, and sends the same `answers` dictionary the Mac's Approvals screen builds (`Approvals.answers`, keyed by the question's text). A multi-select or multi-part question says "Answer this one on your iPhone or Mac". A permission or a plan is read-only on the watch with a line saying where to answer, and a session waiting on one has no reply box. The reply box also waits until the session has loaded with a known state, so a status frame that missed the iPhone's 6 second wait shows "Couldn't check for a question. Try again." in its place. A 410 shows "Already answered elsewhere", drops the kept answer and refreshes.

The app polls the list through the iPhone every 5 seconds (on both pages, since the record page needs to know when the inbox waits on a question) and a session every 8, only while the watch app is active. Opening a session's `events` stream marks it read, so the iPhone opens it only for the session the watch is showing.

Debug builds read launch arguments to drive the app in the Simulator: `-GSWatchFixture` (`list`, `phone`, `server` or `signedout`) serves canned answers with no iPhone, `-GSWatchOpen <session id>` with `-GSWatchOpenTitle`, `-GSWatchDraft <text>`, `-GSWatchSend 1`, `-GSWatchTap <option>` (answers the open question as its button does) and `-GSDefaultsSuite`. `-GSWatchRecord` (`recording`, `countdown`, `sent`, `kept`, `noinbox`, `speechoff`, `micrefused` or `question`) puts the record screen in that state with a fake microphone and link and a frozen clock, and `-GSWatchPage list` opens the list page. `npm run apple:watch-shot` launches each state at two watch sizes and saves the screenshots. A Release build has none of them, and `apple:watch-build -- --release` checks that. The same build checks the built Info.plist for the microphone reason and the `audio` background mode, and that the complication is inside the app as a WidgetKit extension.

The watch face complication is the `GhostShellComplication` target (bundle id `com.kulesy.ghostshell.iphone.watchkitapp.complication`). It fills a circular, corner, rectangular or inline slot: the mark in the first two, the mark with "GhostShell" and "Record" in the rectangular one, and the name in the inline one. A tap opens the watch app on its record screen, and the face's tint colours the mark. It shows no live data yet, so it shares nothing with the app and needs no App Group. The extension rides inside the watch app, so any install of the watch app carries it. `-GSWatchComplication 1` shows a Debug gallery of the four slots in full colour and tinted, and the `complications` shot of `apple:watch-shot` saves it. The gallery draws the same views, not a real watch face.

To check the whole road in the Simulator, pair a watch and an iPhone simulator with `xcrun simctl pair`, boot both with `simctl boot`, sign the iPhone Debug app in to a scratch server with `-GSKeychainService`, `-GSDefaultsSuite` and `-GSAddress`, install `GhostShellWatch.app` on the watch with `simctl install` and launch it with the arguments above. The Simulator cannot dictate, so type the reply by launch argument. It also cannot say whether a real watch reaches the server through the iPhone's Tailscale, so that needs the real devices.

A watch needs no paid account either. Open `apple/GhostShell.xcodeproj`, choose a free personal team under Signing for the GhostShelliPhone, GhostShellWatch and GhostShellComplication targets, and run GhostShelliPhone on the phone with the watch paired. A free team signs for 7 days, so the app stops opening after a week and running it from Xcode again installs it afresh.

## Files that are still shared

A new Swift file edits none of these. Edit one only when the work needs it, and keep the change small.

1. `GhostShell.xcodeproj/project.pbxproj`: new targets (iPhone, Watch, complication) and build settings.
2. `GhostShellKit/Package.swift`: a new target or dependency.
3. `GhostShellKit/Sources/GhostShellScreens/Shell/AppModel.swift`, `RootView.swift` and `Navigator.swift`.
4. `GhostShellKit/Sources/GhostShellScreens/Sidebar/SidebarScreen.swift`: the entry point for most screens.
5. `GhostShellKit/Sources/GhostShellKit/Client/GhostShellClient.swift`: the one request function.
6. `GhostShellKit/Sources/GhostShellKit/Models/SessionIndex.swift`: add new fields as optional so old servers still decode.
7. `GhostShell/GhostShellApp.swift`: scenes and menu commands.
8. `package.json`: the `apple:*` scripts.
9. `GhostShellKit/Sources/GhostShellScreens/Chat/ChatSlots.swift`: where the later chat PBIs plug in. Each one replaces only its own slot bodies, so two PBIs merge cleanly.
10. `apple/scripts/shots.mjs`: the app run. Its real keys, clicks and hovers go one run at a time, so the rest of each run can go at once. Two steps share `apple/build`, building the app and compiling the helper, so each run waits for a small lock folder there (`shots-build.lock`, holding the owner pid) and releases it right after. Each step that sends real keys, clicks or hovers waits the same way for `shots-keys.lock`. A lock whose owner is dead is cleared.

    Some chat controls need help to be driven through accessibility, so the driver works around them:
    - The chat's contents come through twice, a stale copy with old frames and a live copy. The driver takes the last match, which is the live one.
    - An AXPress on a text link hands the URL to macOS and skips the app's own handler. `MarkdownView` gives each link line an accessibility action named "Open <text>" that calls the app's `OpenURLAction`, and `clickLink` runs that action. `ax act` picks an app-given action by its name.
    - A picture tile's name is an attributed description, so `clickTile` matches the "View image N of M" labels and orders them by position.
    - An icon-only button gives its name only as help text, so the driver reads `desc` and falls back to `help`.
    - The viewer's buttons (Previous image, Next image, Close), alert buttons and Save are pressed by name. The file editor is the text area named "File text"; the driver sets its focus and types into it.

## Folder map for later PBIs

Each row is a suggested home. Folders sit under `GhostShellScreens` and files under `GhostShellKit/Endpoints`, unless the row says otherwise.

| PBI | Screens folder | Kit file |
| --- | --- | --- |
| [https://github.com/kulesy/ghostshell/issues/83](https://github.com/kulesy/ghostshell/issues/83) Chat | `Chat/` (built) | `Chat.swift` |
| [https://github.com/kulesy/ghostshell/issues/84](https://github.com/kulesy/ghostshell/issues/84) Composer | `Composer/` (built) | `Composer.swift` |
| [https://github.com/kulesy/ghostshell/issues/85](https://github.com/kulesy/ghostshell/issues/85) Approvals | `Approvals/` (built) | `Approvals.swift`, `Rules/ApprovalRules.swift` |
| [https://github.com/kulesy/ghostshell/issues/86](https://github.com/kulesy/ghostshell/issues/86) Sidebar | `Sidebar/` | `Sessions.swift` |
| [https://github.com/kulesy/ghostshell/issues/87](https://github.com/kulesy/ghostshell/issues/87) Organise | `Organise/` (built) | `Layout.swift` |
| [https://github.com/kulesy/ghostshell/issues/88](https://github.com/kulesy/ghostshell/issues/88) Groups | `Groups/` (built) | `Groups.swift` |
| [https://github.com/kulesy/ghostshell/issues/89](https://github.com/kulesy/ghostshell/issues/89) Files | `Files/` (built) | `Files.swift` |
| [https://github.com/kulesy/ghostshell/issues/90](https://github.com/kulesy/ghostshell/issues/90) Widgets | `Widgets/` (built) | `Widgets.swift` |
| [https://github.com/kulesy/ghostshell/issues/91](https://github.com/kulesy/ghostshell/issues/91) Terminal | `Terminal/` (built, Mac and iPhone) | `Terminal.swift` |
| [https://github.com/kulesy/ghostshell/issues/92](https://github.com/kulesy/ghostshell/issues/92) Routines | `Routines/` (built) | `Routines.swift` |
| [https://github.com/kulesy/ghostshell/issues/93](https://github.com/kulesy/ghostshell/issues/93) Accounts | `Accounts/` (built) | `Accounts.swift` |
| [https://github.com/kulesy/ghostshell/issues/94](https://github.com/kulesy/ghostshell/issues/94) Notifications | `Notifications/`, plus app-level code in `apple/GhostShell/` | `GhostShellKit/Notifications/SessionAlerts.swift` |
| [https://github.com/kulesy/ghostshell/issues/81](https://github.com/kulesy/ghostshell/issues/81) iPhone target | A new `apple/GhostShelliPhone/` folder next to `GhostShell/`. It edits the project file. | none |
| [https://github.com/kulesy/ghostshell/issues/95](https://github.com/kulesy/ghostshell/issues/95) Push | App-level code in the iPhone and Mac targets | `Push.swift` |
| [https://github.com/kulesy/ghostshell/issues/82](https://github.com/kulesy/ghostshell/issues/82) Watch | `GhostShellWatch/` (built) | `Watch/WatchRelay.swift`, `Watch/WatchRelayHandler.swift`, `Watch/WatchOutbox.swift` |

86 and 87 split the sidebar work: 86 is in `Sidebar/` and 87 is in `Organise/`.

## Sidebar slots

The Mac and the iPhone draw the same sidebar, as the page does: the top bar (`SidebarHeader.swift`: the Projects button, the wordmark, New and Search), the rows and headings (`SidebarRow.swift`, `SidebarHeadingRow.swift`), the empty list (`SidebarNotices.swift`) and the footer (`SidebarFooter.swift`: Routines, Scheduled and the Account menu with Settings, the notification switch and Sign out). `SidebarTheme.swift` holds the palette extras and `GhostMetrics`, which gives a pointer the page's `pointer: fine` sizes and a finger the touch sizes. A Mac window narrower than 840pt keeps both columns with a 270pt sidebar, the page's drawer width. The Projects button (and View, Projects, Cmd+B) opens the projects rail (`ProjectsPanel.swift`, `ProjectsRailHost.swift`, state in `ProjectsRail.swift`). From 896pt the rail is a column of 14rem docked beside the list, and whether it is open is kept. Narrower it is a sheet of 18rem over the window with a scrim, which is never kept, and a pick, a view change, the scrim, Esc or a wider window closes it. A project is made and renamed in a field in the rail, so the Mac opens no sheet to name one. The Debug build's self-render (`apple/GhostShell/DebugHooks.swift`) draws each list row and the list's background itself, because `cacheDisplay` leaves a SwiftUI list's rows out.

`Sidebar/SidebarSlots.swift` holds the places later features plug into the sidebar. The sidebar already draws each one, and each is empty. A feature writes its view or modifier in its own folder and adds one line to the slot's body. Slots read `SidebarState` (the view, folds, selection and search text) from the environment.

| Slot | What it is | Who fills it |
| --- | --- | --- |
| `SessionRowMenuSlot` | A session row's right-click menu | 87 (rename, move, nest, archive), 92 (routine items) |
| `SessionRowSlot` | Modifiers on each session row | 87 (drag and drop) |
| `HeadingMenuSlot` | A heading's right-click menu on the Mac and its long-press menu on the phone | 87 (rename, move, delete a group), 88 |
| `HeadingSlot` | Modifiers on each heading | 87 (drop target) |
| `HomeTopSectionsSlot` | Whole sections at the top of Home | 92 (Scheduled) |
| `IdleRoutineRowSlot` | The row for a routine that has never run, drawn in its routine bucket | 92 (idle routines) |
| `SidebarWatchSlot` | Modifiers on the whole sidebar, for work that watches the index or the chosen session | 92 (routines). 94 (notifications) does not use it, because `SessionNotifier` is owned by the app and keeps working with the sidebar collapsed |

Idle routines reach the sidebar through `SidebarState.idleRoutines`, because the index never carries a routine that has not run. 92 shares one store, `AppModel.routines` (`RoutinesStore`), between its Routines and Scheduled screens and its slots. The store polls `/api/routines` while the window is visible, with `start`, `stop` and `setVisible` called from `AppModel`, and the `SidebarWatchSlot` modifier copies its idle routines into `idleRoutines`. A routine made or deleted in a screen updates every slot through the same store, so neither edits the outline or the sections.

`SessionIndexFeed` pauses while the window is hidden, so notifications (94) keep it running through `AppModel.watchesWhileHidden`.

Selection is a set. One chosen row opens its session, and several stay chosen for 87's bulk actions.

A slot view of 87 reads `OrganiseModel` from the environment. `OrganiseHost`, applied in `SidebarScreen.swift`, provides it and shows its alerts and name sheets, so a slot view built outside the sidebar needs the model as an optional. After any write, a feature calls `AppModel.refreshIndex()` so the sidebar does not wait for the next poll.

## What the base does not do

1. The watch app has been run only in the Simulator, paired with an iPhone Simulator, and not on a real watch. Recording has not met a real microphone, a real wrist drop or a locked iPhone, so whether a recording started in the foreground goes on in the background, whether the iPhone is woken to take the file, and how well the on-device recogniser reads speech are all unchecked. It cannot dictate in the Simulator, and the Simulator cannot show whether a watch reaches the server through the iPhone's Tailscale. The iPhone app has no notifications.
2. The session list polls every 3 seconds while the window is visible, and keeps polling while hidden when notifications are on, so alerts arrive within a few seconds. The server has no push for the index. A push would replace `SessionIndexFeed` without touching its callers.
