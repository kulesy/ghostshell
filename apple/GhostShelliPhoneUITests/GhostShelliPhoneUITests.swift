import XCTest

/// Drives the iPhone app in the Simulator against the stubs `apple/scripts/iphone.mjs` starts. The script passes the stub's address, where
/// screenshots go and which device and appearance this run is, as TEST_RUNNER_GS_* variables.
@MainActor
final class GhostShelliPhoneUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var address: String { env["GS_ADDRESS"] ?? "" }
    private var appearance: String { env["GS_APPEARANCE"] ?? "light" }
    private var device: String { env["GS_DEVICE"] ?? "device" }

    override func setUp() async throws {
        continueAfterFailure = false
        XCTAssertFalse(address.isEmpty, "Run these through apple/scripts/iphone.mjs, which starts the stub and passes its address.")
    }

    // MARK: Helpers

    /// A new Keychain service and defaults suite for every launch, so no test sees another's token or address.
    /// `stub` names one of the other stubs the script starts (files or groups). Nil is the chat stub.
    /// `attachDir` turns on the Debug hook that attaches the file named in `attach.txt` there, standing in for the Files sheet, which is empty in a Simulator.
    /// `passkeys` turns on the Debug hook that swaps the system passkey sheet for a fake one with fixed answers and lets any address through the domain check.
    /// `camera`, `granted` or `denied`, turns on the Debug hook that stands in for the camera, which a Simulator does not have.
    /// `textSize` is a content size category, such as `UICTContentSizeCategoryAccessibilityXXXL`.
    private func launch(prefillAddress: Bool = true, stub: String? = nil, attachDir: String? = nil, passkeys: Bool = false, camera: String? = nil, textSize: String? = nil, liveDrags: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        let tag = UUID().uuidString
        app.launchArguments = ["-GSKeychainService", "gs.iphone.test.\(tag)", "-GSDefaultsSuite", "gs.iphone.test.\(tag)", "-GSAppearance", appearance]
        if prefillAddress { app.launchArguments += ["-GSAddress", stub.flatMap { env["GS_ADDRESS_\($0.uppercased())"] } ?? address] }
        if let attachDir { app.launchArguments += ["-GSAttachDir", attachDir] }
        if passkeys { app.launchArguments += ["-GSPasskeyStub"] }
        if let camera { app.launchArguments += ["-GSCameraStub", camera] }
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        if liveDrags { app.launchArguments += ["-GSLiveDrags"] }
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let folder = env["GS_SHOTDIR"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(device)-\(appearance).png"))
    }

    /// The phone's sign-in opens with no field focused, as Safari does, and a tap while the screen settles can miss, so it taps until the field has the keyboard.
    private func focusField(_ field: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let focused = NSPredicate { object, _ in (object as? XCUIElement)?.value(forKey: "hasKeyboardFocus") as? Bool == true }
        for _ in 0..<3 {
            field.tap()
            if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 5) == .completed { return }
        }
        // One read of the field can take most of the wait on a slow runner, so the last tap gets a read of its own.
        if focused.evaluate(with: field) { return }
        XCTFail("The field never took the keyboard\n\(app.debugDescription)", file: file, line: line)
    }

    /// `expecting` is a label the stub's list shows once signed in.
    private func signIn(_ app: XCUIApplication, stub: String? = nil, expecting: String? = "Fix the flaky upload test") {
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 15), app.debugDescription)
        focusField(password, in: app)
        password.typeText(stub?.hasPrefix("organise") == true ? env["GS_PASSWORD_ORGANISE"] ?? "" : "any-password")
        app.buttons["Sign in"].tap()
        if let expecting { awaitList(app, expecting: expecting) }
    }

    private func awaitList(_ app: XCUIApplication, expecting: String = "Fix the flaky upload test") {
        // The list only draws the rows on screen, and a small phone shows few of them.
        let label = app.staticTexts[expecting]
        for _ in 0..<4 {
            if label.waitForExistence(timeout: 6) { return }
            app.swipeUp()
        }
        // A row that draws late, after the swipes have started, is left above the screen.
        for _ in 0..<4 where !label.exists { app.swipeDown() }
        XCTAssertTrue(label.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// The passkey calls a fixtures server recorded, each `{ route, body }`. Nil is the chat stub's fixtures. Sign-in screens also ask for options on their own, so tests look at the routes they care about.
    private func passkeyCalls(stub: String? = nil, excluding skipped: [String] = []) async throws -> [[String: Any]] {
        try await get("/__passkeys", stub: stub).filter { !skipped.contains($0["route"] as? String ?? "") }
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
    }

    private func open(_ app: XCUIApplication, _ title: String, expecting text: String) {
        // The list only draws the rows on screen, and sign-in can leave a small phone scrolled past a row near the top.
        let line = reveal(app, row(app, title))
        clearOfTheBars(app, line)
        line.tap()
        XCTAssertTrue(app.staticTexts[text].firstMatch.waitForExistence(timeout: 20), "The chat \(title) did not show \(text)\n\(app.debugDescription)")
    }

    /// The content scrolls under the bars: a chat's header and composer, and the list's header and footer.
    /// The test runner still counts an element under one as hittable and the tap is lost, so the element is dragged into the open area between them.
    private func clearOfTheBars(_ app: XCUIApplication, _ element: XCUIElement) {
        let height = app.windows.firstMatch.frame.height
        let bar = app.navigationBars.firstMatch
        let header = app.buttons["New session or group"].firstMatch
        // A chat's own header ends a padding below its line of mono.
        let meta = app.staticTexts["chat-meta"].firstMatch
        // So does a page's, a padding below its title.
        let page = headerBottom(app) ?? 0
        // The list's problem line sits over the first rows under the header, so it counts as a bar too.
        let problem = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Desktop groups unavailable'")).firstMatch
        let top = max(bar.exists ? bar.frame.maxY : 0, meta.exists ? meta.frame.maxY + 10 : 0, page, header.exists ? header.frame.maxY : 0, problem.exists ? problem.frame.maxY : 0) + 8
        // A chat's thread ends where the composer starts, and the list's footer takes about the last 110pt.
        let thread = app.scrollViews["Messages"].firstMatch
        let bottom = min(height * 0.8, thread.exists ? thread.frame.maxY - 8 : height)
        // The drag runs down the margin, since one on a code block scrolls only the code sideways.
        func drag(_ from: CGFloat, _ to: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: from)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: to)))
        }
        for _ in 0..<3 {
            let frame = element.frame
            if frame.minY < top { drag(0.35, 0.6) } else if frame.maxY > bottom { drag(0.6, 0.35) } else { break }
        }
    }

    /// Taps an element once it is clear of the bars. The tap goes left of centre, where the thread's floating "Scroll to end" button never sits, since that button
    /// takes a centred tap and the test runner still counts the element beneath it as hittable.
    private func tapClearOfTheBars(_ app: XCUIApplication, _ element: XCUIElement) {
        clearOfTheBars(app, element)
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
    }

    /// Where a page's own head ends, such as Routines or Accounts, which covers the top of the screen in place of the system bar. Nil without one.
    private func headerBottom(_ app: XCUIApplication) -> CGFloat? {
        let title = app.staticTexts["page-title"].firstMatch
        return title.exists ? title.frame.maxY + 11 : nil
    }

    /// A chat and a page have their own Back, in place of the system bar.
    private func back(_ app: XCUIApplication) {
        let own = app.buttons["Back to sessions"].firstMatch
        if own.exists { own.tap() } else { app.navigationBars.firstMatch.buttons.firstMatch.tap() }
    }

    /// Whether the chat header's Back can be pressed, which it cannot while something fills the screen over the chat.
    private func canGoBack(_ app: XCUIApplication) -> Bool {
        let own = app.buttons["Back to sessions"].firstMatch
        return own.exists && own.isHittable
    }

    private func swipeFromTheLeftEdge(_ app: XCUIApplication) {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
    }

    private func chatTitle(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'chat-title' AND label == %@", text)).firstMatch
    }

    /// The chat header's Sub sessions button, whose name goes on to count them.
    private func subSessions(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sub sessions:'")).firstMatch
    }

    /// Controls are at least 44pt tall and wide enough to hit. Checked on the controls the app draws, not on a widget's own web buttons.
    /// A text field reports only its 22pt text as its frame, so the 44pt row is checked by tapping 18pt below the middle, where only the row can take the tap.
    private func focusByEdge(_ field: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 18)).tap()
        let focused = NSPredicate { object, _ in (object as? XCUIElement)?.value(forKey: "hasKeyboardFocus") as? Bool == true }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 10), .completed, "The edge of the \(name) row focuses the field: \(field.debugDescription)", file: file, line: line)
    }

    /// From iOS 26 a bar button sits inside a 44pt glass capsule and reports the 36pt inside it, so a bar button needs 34pt there.
    /// `bar` is for the bottom bar, whose own frame iOS 27 reports as the whole screen.
    private func assertTouchable(_ element: XCUIElement, _ name: String, bar: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let frame = element.frame
        var least: CGFloat = 43.5
        if #available(iOS 26, *), bar || XCUIApplication().navigationBars.allElementsBoundByIndex.contains(where: { $0.frame.contains(frame) }) { least = 34 }
        XCTAssertGreaterThanOrEqual(frame.height, least, "\(name) is \(frame.height)pt tall", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.width, least, "\(name) is \(frame.width)pt wide", file: file, line: line)
    }

    /// A tap a tenth of the way in from the left edge of the element's frame, which is where a thumb that misses the glyph lands.
    private func tapBesideGlyph(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
    }

    /// `isHittable` can say no for a button in the panel's scroll view that is plainly on screen, so the block's tools are tapped to prove them instead.
    private func assertFrame(_ element: XCUIElement, _ name: String, least: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        let frame = element.frame
        XCTAssertGreaterThanOrEqual(frame.width, least.width - 0.5, "\(name) is \(frame.width) by \(frame.height)pt", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.height, least.height - 0.5, "\(name) is \(frame.width) by \(frame.height)pt", file: file, line: line)
    }

    /// A card's button is reachable when it is on screen, or the prompt stack scrolls it there. A card has no inner scroll, so a short chat leaves its buttons below the fold.
    private func assertReachable(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.buttons[name].firstMatch
        assertTouchable(element, name, file: file, line: line)
        let dock = app.descendants(matching: .any)["Waiting for your answer"].firstMatch
        for _ in 0..<4 where !element.isHittable { (dock.exists ? dock : app).swipeUp() }
        XCTAssertTrue(element.isHittable, "\(name) is reachable by scrolling the prompt stack: \(element.frame)", file: file, line: line)
    }

    private func get(_ path: String, stub: String? = nil) async throws -> [[String: Any]] {
        let base = stub.flatMap { env["GS_ADDRESS_\($0.uppercased())"] } ?? address
        let (data, _) = try await URLSession.shared.data(from: URL(string: base + path)!)
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    /// What the chat stub recorded under `key` (send, stop, pick, upload, created or hold).
    private func calls(_ key: String, stub: String? = nil) async throws -> [Any] {
        let base = stub.flatMap { env["GS_ADDRESS_\($0.uppercased())"] } ?? address
        let (data, _) = try await URLSession.shared.data(from: URL(string: base + "/__calls")!)
        return ((try JSONSerialization.jsonObject(with: data) as? [String: Any])?[key] as? [Any]) ?? []
    }

    /// The terminal requests the chat stub recorded, each `{ route, body }`.
    private func terminalRequests() async throws -> [[String: Any]] { try await get("/__terminal") }

    // MARK: Tests

    func testSignInThenBrowseAChat() throws {
        let app = launch(prefillAddress: false)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(field.placeholderValue, "https://mac.tailnet.ts.net", "A new install shows a generic placeholder and no host.")
        shot("01-sign-in")
        focusField(field, in: app)
        field.typeText(address)
        signIn(app)
        shot("02-sidebar")
        assertTouchable(app.buttons["Account"], "Account")
        assertTouchable(row(app, "Fix the flaky upload test"), "A session row")

        open(app, "Fix the flaky upload test", expecting: "Thanks. Can you add a note to the changelog?")
        shot("03-chat-rich")
        assertTouchable(app.buttons["Back to sessions"].firstMatch, "Back to sessions")
        for _ in 0..<3 { app.swipeDown() }
        shot("04-chat-scrolled")
        back(app)
        XCTAssertTrue(app.buttons["Account"].waitForExistence(timeout: 10), "Back returns to the list")

        // The same session opens again, which only works when Back cleared the navigator.
        open(app, "Fix the flaky upload test", expecting: "Thanks. Can you add a note to the changelog?")
    }

    /// A tap on the status bar scrolls in an animation the reader didn't drag, so the thread must neither stop it early nor go back to the end.
    func testAStatusBarTapGoesToTheTopOfALongChat() throws {
        let app = launch()
        signIn(app)
        open(app, "Walk through the migration", expecting: "Question 600: what does step 600 of the migration do?")
        sleep(1)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 10)).tap()
        let top = app.buttons["Load earlier"]
        XCTAssertTrue(top.waitForExistence(timeout: 10), "The thread goes to its top\n\(app.debugDescription)")
        sleep(3)
        shot("04-chat-long-top")
        assertTouchable(top, "Load earlier")
        app.buttons["Scroll to end"].tap()
        XCTAssertTrue(contains(app, "Question 600: what does step 600 of the migration do?").waitForExistence(timeout: 10), "The button goes back to the end")
        sleep(2)
        XCTAssertFalse(app.buttons["Scroll to end"].exists, "The button hides at the end")
    }

    /// A long chat with tall rows draws its end with no touch, on its first open and its second.
    /// See https://github.com/kulesy/ghostshell/issues/567.
    func testALongChatDrawsItsEndWithNoTouch() {
        continueAfterFailure = true
        let app = launch(stub: "tall")
        signIn(app, stub: "tall", expecting: "Long replies only")
        for (name, title, end) in [("group-tall", "Long replies only", "End of the group chat."), ("tall-end", "Tall replies at the end", "End of the tall-end chat."), ("mixed", "Rows of mixed height", "End of the mixed chat.")] {
            for pass in 1...2 {
                let line = reveal(app, row(app, title))
                clearOfTheBars(app, line)
                line.tap()
                sleep(2)
                // Before any query of the chat, since reading its tree could make the thread lay its rows out.
                shot("long-\(name)-open\(pass)-a")
                let thread = app.scrollViews["Messages"].firstMatch
                // An exact match, as a substring search over these replies once hung the runner's accessibility queue.
                let last = thread.descendants(matching: .any).matching(NSPredicate(format: "label == %@", end)).firstMatch
                let meta = app.staticTexts["chat-meta"].firstMatch
                let found = last.waitForExistence(timeout: 5)
                let inside = found && last.frame.minY >= meta.frame.maxY && last.frame.maxY <= thread.frame.maxY && app.windows.firstMatch.frame.contains(last.frame)
                let result = "\(name) open \(pass) final line exists=\(found) frame=\(found ? "\(last.frame)" : "-") header ends=\(meta.frame.maxY) thread=\(thread.frame) arrow=\(app.buttons["Scroll to end"].exists)"
                XCTAssertTrue(inside, result)
                back(app)
                XCTAssertTrue(app.buttons["Account"].waitForExistence(timeout: 10), "Back returns to the list")
            }
        }
    }

    // MARK: The chat's header

    /// The chat draws the page's head in place of the system bar: its own Back, and the swipe from the left edge still goes back.
    func testChatHeaderGoesBackByItsLinkAndByTheEdgeSwipe() throws {
        let app = launch()
        signIn(app)
        open(app, "Fix the flaky upload test", expecting: "Thanks. Can you add a note to the changelog?")
        XCTAssertTrue(chatTitle(app, "Fix the flaky upload test").exists, "The header names the chat\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["chat-meta"].firstMatch.exists, "The header has its line of mono\n\(app.debugDescription)")
        app.buttons["Back to sessions"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Account"].waitForExistence(timeout: 10), "Back returns to the list")

        open(app, "Check the build output", expecting: "And this one is not a command:")
        app.buttons["Terminal"].firstMatch.tap()
        let close = app.buttons["Close panel"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 15), app.debugDescription)
        swipeFromTheLeftEdge(app)
        XCTAssertFalse(app.buttons["Account"].waitForExistence(timeout: 3), "The swipe is off while the terminal covers the chat\n\(app.debugDescription)")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), app.debugDescription)
        swipeFromTheLeftEdge(app)
        XCTAssertTrue(app.buttons["Account"].waitForExistence(timeout: 10), "A swipe from the left edge returns to the list\n\(app.debugDescription)")
    }

    func testChatHeaderShowsATerminalButtonOnlyForAChatWithATerminal() throws {
        let app = launch()
        signIn(app)
        open(app, "Rename the export helper", expecting: "I renamed it in 4 files and updated the two tests that imported it.")
        XCTAssertFalse(app.buttons["Terminal"].exists, "A chat with no terminal has no button for one\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Subagents,'")).firstMatch.exists, "A chat with no subagents has no robot")
        back(app)
        open(app, "Check the build output", expecting: "And this one is not a command:")
        XCTAssertTrue(app.buttons["Terminal"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// The pencil renames in place, and the archive button archives with an Undo, as the page's head does. Both are put back, so later tests see the seeded list.
    func testChatHeaderRenamesAndArchives() throws {
        let app = organiseApp()
        let title = "Check the nightly build"
        let renamed = "Nightly build, renamed"
        func openRow(_ name: String) {
            let line = reveal(app, rowStarting(app, name))
            clearOfTheBars(app, line)
            line.tap()
            XCTAssertTrue(chatTitle(app, name).waitForExistence(timeout: 20), "The chat \(name) did not open\n\(app.debugDescription)")
        }
        func rename(to name: String, shooting: Bool = false) {
            let pencil = app.buttons["Rename session"].firstMatch
            assertTouchable(pencil, "Rename session")
            pencil.tap()
            let field = app.textFields["Session name"]
            XCTAssertTrue(field.waitForExistence(timeout: 5), "The title becomes a field\n\(app.debugDescription)")
            // The old name is selected a beat after the field takes focus, so typing replaces it.
            sleep(1)
            if shooting { shot("chat-rename-field") }
            field.typeText(name + "\n")
            XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Return saves\n\(app.debugDescription)")
            XCTAssertTrue(chatTitle(app, name).waitForExistence(timeout: 10), "The header has the new name\n\(app.debugDescription)")
        }
        openRow(title)
        rename(to: renamed, shooting: true)
        back(app)
        openRow(renamed)
        rename(to: title)

        let archive = app.buttons["Archive"].firstMatch
        assertTouchable(archive, "Archive")
        archive.tap()
        // As on the page, the chat gives way to the next one and the note offers Undo.
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "An archive offers Undo\n\(app.debugDescription)")
        XCTAssertTrue(chatTitle(app, title).waitForNonExistence(timeout: 10), "The archived chat closes\n\(app.debugDescription)")
        undo.tap()
        if app.buttons["Back to sessions"].firstMatch.waitForExistence(timeout: 5) { back(app) }
        XCTAssertTrue(reveal(app, rowStarting(app, title)).exists, "Undo puts the session back\n\(app.debugDescription)")
    }

    /// A session with sessions under it has the list-tree button, which opens the page's panel over the chat.
    func testChatHeaderOpensTheSubSessionsUnderAPlainSession() throws {
        let app = launch(stub: "groups")
        signIn(app, expecting: "A session outside the group")
        let line = reveal(app, rowStarting(app, "Ship the release"))
        clearOfTheBars(app, line)
        line.tap()
        let button = subSessions(app)
        XCTAssertTrue(button.waitForExistence(timeout: 20), "The head offers Sub sessions\n\(app.debugDescription)")
        assertTouchable(button, "Sub sessions")
        button.tap()
        XCTAssertTrue(app.buttons["Details of Check the build"].firstMatch.waitForExistence(timeout: 10), "The panel lists the session under this one\n\(app.debugDescription)")
        XCTAssertFalse(canGoBack(app), "The panel covers the chat's header")
        app.buttons["Close panel"].firstMatch.tap()
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Closing the panel returns to the chat\n\(app.debugDescription)")
    }

    /// The page leaves Sign in live with nothing typed and the browser sends the person to the password field. The app does the same and sends nothing.
    func testSignInWithNoPasswordFocusesTheField() throws {
        let app = launch()
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 15), app.debugDescription)
        let field = app.textFields.firstMatch
        field.tap()
        let signIn = app.buttons["Sign in"]
        XCTAssertTrue(signIn.isEnabled, "Sign in is live with nothing typed")
        signIn.tap()
        let focused = NSPredicate { object, _ in (object as? XCUIElement)?.value(forKey: "hasKeyboardFocus") as? Bool == true }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: focused, object: password)], timeout: 5), .completed, "Sign in moves the focus to the password\n\(app.debugDescription)")
        XCTAssertFalse(contains(app, "That password did not match.").exists, "Nothing was sent, so nothing was refused")
        XCTAssertTrue(signIn.exists, "The person is still on the sign-in screen")
    }

    /// On the SE the keyboard covers the foot of the card, so Sign in has to be reached with the keyboard still up, as a person would tap it.
    func testSignInIsReachableAboveTheKeyboard() throws {
        let app = launch()
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 15), app.debugDescription)
        focusField(password, in: app)
        password.typeText("any-password")
        let keyboard = app.keyboards.firstMatch
        let signIn = app.buttons["Sign in"].firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), app.debugDescription)
        // The card scrolls once the keyboard has finished rising.
        let above = NSPredicate { _, _ in signIn.frame.maxY <= keyboard.frame.minY }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: above, object: signIn)], timeout: 5), .completed,
                       "Sign in sits above the keyboard: \(signIn.frame), keyboard \(keyboard.frame)")
        shot("01b-sign-in-keyboard")
        // A tap on the spot, so the test tool does not scroll it into view first.
        signIn.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        awaitList(app)
    }

    /// The chat stub refuses the password "wrong-password" with a 401, as the server does.
    func testAWrongPasswordIsShownUnderTheField() throws {
        let app = launch()
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 15), app.debugDescription)
        focusField(password, in: app)
        password.typeText("wrong-password")
        assertTouchable(app.buttons["Sign in"], "Sign in")
        app.buttons["Sign in"].tap()
        let message = contains(app, "That password did not match.")
        XCTAssertTrue(message.waitForExistence(timeout: 15), "A wrong password is said under the field\n\(app.debugDescription)")
        XCTAssertEqual(app.alerts.count, 0, "The message is on the screen, not in an alert")
        sleep(1)
        shot("01b-sign-in-wrong")
    }

    /// The page keeps a blank thread with the composer at the bottom, so the shot shares its name with the page's `chat-empty`.
    func testAnEmptyChatKeepsItsComposer() throws {
        let app = launch()
        signIn(app)
        let line = reveal(app, row(app, "A chat with nothing in it yet"))
        clearOfTheBars(app, line)
        line.tap()
        XCTAssertTrue(message(app).waitForExistence(timeout: 20), "The empty chat shows its composer\n\(app.debugDescription)")
        XCTAssertFalse(app.staticTexts["Nothing here yet"].exists, "No empty-state card sits in the thread")
        sleep(1)
        shot("chat-empty")
    }

    /// The page shows a turn that ran out of usage as a plain notice under the thread, with a button that switches account and sends "Continue.". The shots share the page's names.
    func testAUsageLimitNoticeOffersTheSwitchAndContinues() async throws {
        let app = launch()
        signIn(app)
        let notice = "You have hit your usage limit. It resets at 5:00 pm."
        open(app, "Rebuild the search index", expecting: notice)
        let button = app.buttons["Switch to Personal and continue"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "The notice offers the switch\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Dismiss"].exists, "The notice has no Dismiss button")
        sleep(1)
        shot("chat-notice-usage")
        let before = try await calls("use").count
        button.tap()
        XCTAssertTrue(app.staticTexts[notice].firstMatch.waitForNonExistence(timeout: 20), "The notice goes once the switch is made\n\(app.debugDescription)")
        let used = try await calls("use")
        XCTAssertEqual(used.count, before + 1, "One switch is asked for")
        let call = used.last as? [String: Any]
        XCTAssertEqual(call?["account"] as? String, "personal")
        XCTAssertEqual(call?["continue"] as? String, "usage", "The chat that ran out is the one told to continue")
    }

    func testABlockedChatSaysWhyAndOffersTheFix() throws {
        let app = launch()
        signIn(app)
        open(app, "Tidy the old branches", expecting: "This session is pinned to Personal, which is signed out. Sign it in first.")
        XCTAssertTrue(app.buttons["Sign in to Personal"].firstMatch.waitForExistence(timeout: 20), "The notice offers the sign in\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Change the pin"].firstMatch.exists, "The notice offers a new pin")
        sleep(1)
        shot("chat-notice-blocked")
    }

    func testAChatOnItsOverflowAccountSaysSo() throws {
        let app = launch()
        signIn(app)
        open(app, "Update the changelog", expecting: "Work is out of usage, so this session runs on Personal until Work resets.")
        sleep(1)
        shot("chat-notice-spill")
    }

    func testHeldMessagesShowTheirCardsAndAnUndeliveredOneDismisses() async throws {
        let app = launch(stub: "answers")
        signIn(app, stub: "answers")
        open(app, "Review the open pull requests", expecting: "2 messages from Release notes are held")
        let ended = app.staticTexts["Message from Build agent was not delivered"].firstMatch
        XCTAssertTrue(ended.waitForExistence(timeout: 20), "A dropped hold stays as a card\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Claude has seen none of it. GhostShell cannot approve these, as the CLI offers no way to."].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["The build passed. 212 tests ran and none failed."].firstMatch.exists, "The one that can be answered shows its message\n\(app.debugDescription)")
        sleep(1)
        shot("chat-notice-holds")
        app.buttons["Dismiss"].firstMatch.tap()
        XCTAssertTrue(ended.waitForNonExistence(timeout: 10), "Dismiss takes the undelivered card away")
        sleep(1)
        shot("chat-notice-holds-answer")
        XCTAssertTrue(app.staticTexts["2 messages from Release notes are held"].firstMatch.exists, "A held message has no Dismiss and stays")
        let allow = app.buttons["Allow message from Build laptop"].firstMatch
        assertTouchable(allow, "Allow")
        assertTouchable(app.buttons["Deny message from Build laptop"].firstMatch, "Deny")
        allow.tap()
        XCTAssertTrue(app.staticTexts["Message from Build laptop is held"].firstMatch.waitForNonExistence(timeout: 10), "An answered message leaves\n\(app.debugDescription)")
        let sent = try await calls("hold", stub: "answers") as? [[String: String]]
        XCTAssertEqual(sent, [["id": "holds", "hold": "h4", "holdId": "hold-4", "decision": "deliver"]], "The card's id and hold id are sent, once")
    }

    func testACutHeldMessageWithHiddenCharactersWarns() throws {
        let app = launch(stub: "answers")
        signIn(app, stub: "answers")
        open(app, "Ship the upload hotfix", expecting: "Message from Build laptop is held")
        XCTAssertTrue(app.staticTexts["This message has hidden characters, so it may say more than it shows."].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Allow message from Build laptop"].firstMatch.exists, app.debugDescription)
        sleep(1)
        shot("chat-notice-holds-cut")
    }

    func testAMessageHeldForARestartShowsWithItsNote() throws {
        let app = launch(stub: "held")
        signIn(app, stub: "held", expecting: "Cut the release")
        XCTAssertTrue(app.staticTexts["Restarting once 1 running chat finishes. New messages wait until then."].firstMatch.waitForExistence(timeout: 20),
                      "The banner says new messages wait\n\(app.debugDescription)")
        shot("held-banner")
        open(app, "Cut the release", expecting: "Tag the release once the checks pass.")
        XCTAssertTrue(app.staticTexts["Sends once GhostShell has restarted."].firstMatch.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["With 2 pictures. Not sent yet: its turn is open in another app. GhostShell tries again every minute."].firstMatch.exists, app.debugDescription)
        sleep(1)
        shot("chat-held")
        back(app)
        open(app, "Cut the release", expecting: "Tag the release once the checks pass.")
        XCTAssertTrue(app.staticTexts["Sends once GhostShell has restarted."].firstMatch.waitForExistence(timeout: 10), "The held message is still there after leaving the chat\n\(app.debugDescription)")
    }

    func testTheModelMenuSwitchesRemoteControlOff() async throws {
        let app = launch(stub: "answers")
        signIn(app, stub: "answers")
        open(app, "Ask the build laptop", expecting: "I sent it the question. Its answer will arrive here.")
        let model = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sonnet 5.6, '")).firstMatch
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sonnet 5.6, ' AND label ENDSWITH 'Remote Control connected'")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        model.tap()
        let toggle = app.buttons["Remote Control"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
        shot("composer-4-model-menu-remote")
        toggle.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sonnet 5.6, ' AND NOT label CONTAINS 'Remote Control'")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        let picks = try await calls("pick", stub: "answers") as? [[String: Any]]
        XCTAssertEqual(picks?.compactMap { $0["remote"] as? Bool }, [false])
    }

    /// The head's robot opens the page's subagent cards in a sheet on the phone. A running card opens to its steps and a finished one to its reply.
    func testSubagentCardsOpenToTheirStepsAndReply() throws {
        let app = launch()
        signIn(app)
        open(app, "Check the release steps", expecting: "I started three helpers. One is still running.")
        let robot = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Subagents,'")).firstMatch
        XCTAssertTrue(robot.waitForExistence(timeout: 20), "The head shows the robot\n\(app.debugDescription)")
        assertTouchable(robot, "Subagents")
        robot.tap()
        func card(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier == 'agent-card' AND label CONTAINS %@", title)).firstMatch
        }
        XCTAssertTrue(app.navigationBars["Subagents"].waitForExistence(timeout: 10), "The robot opens the Subagents sheet\n\(app.debugDescription)")
        // A card below the sheet's fold is dragged up by the left margin, which belongs to the sheet's own scroll and not to a card's step list.
        func revealInSheet(_ element: XCUIElement) {
            for _ in 0..<4 where !element.isHittable {
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.7))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -240)))
            }
        }
        let running = card("Compare the changelog")
        XCTAssertTrue(running.waitForExistence(timeout: 10), "The running helper has a card\n\(app.debugDescription)")
        running.tap()
        XCTAssertTrue(app.staticTexts["Read CHANGELOG.md"].firstMatch.waitForExistence(timeout: 10), "An open card lists the helper's steps\n\(app.debugDescription)")
        sleep(1)
        shot("chat-subagents")
        running.tap()
        let fold = app.buttons["agents-finished"].firstMatch
        XCTAssertTrue(fold.waitForExistence(timeout: 5), "The finished helpers sit in a fold")
        fold.tap()
        let done = card("List the files the release touches")
        revealInSheet(done)
        done.tap()
        let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'None of them is generated'")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10), "A finished card shows the helper's reply\n\(app.debugDescription)")
        sleep(1)
        shot("chat-subagents-finished")
    }

    /// The form card asks the page's four kinds of question and sends the answers as a normal message that names the form.
    func testTheFormCardSendsItsAnswers() async throws {
        let app = launch()
        signIn(app)
        open(app, "Plan the rollout of 4.2", expecting: "I have four questions before I can write the plan.")
        let card = app.descendants(matching: .any)["form-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "The chat draws the form\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["form-skip"].firstMatch.exists, "The form offers Skip")
        // The thread opens scrolled to its end, so the card's header sits above the screen. It is dragged down the margin, clear of the chat's header, for the shot.
        let header = app.staticTexts["Form from Claude"].firstMatch
        let top = app.staticTexts["chat-meta"].firstMatch.frame.maxY + 18
        for _ in 0..<8 where !header.exists || header.frame.minY < top {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.3)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.8)))
        }
        XCTAssertTrue(header.exists && header.frame.minY >= top, "The shot shows the card's header\n\(app.debugDescription)")
        sleep(1)
        shot("chat-form")
        let who = reveal(app, app.textFields["Who should be told when it ships?"].firstMatch)
        tapClearOfTheBars(app, who)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "Tapping the text question raises the keyboard\n\(app.debugDescription)")
        who.typeText("The platform team")
        endEditing(app)
        XCTAssertEqual(who.value as? String, "The platform team", "The typed name stays in its field")
        let staging = reveal(app, app.buttons["Staging"].firstMatch)
        tapClearOfTheBars(app, staging)
        XCTAssertTrue(waitForValue(staging, "selected"), "Tapping Staging picks it\n\(app.debugDescription)")
        tapClearOfTheBars(app, reveal(app, app.buttons["When should it go out?"].firstMatch))
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5), "Tapping the date field fills today and shows the picker\n\(app.debugDescription)")
        let send = reveal(app, app.buttons["form-send"].firstMatch)
        XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: send)], timeout: 10) == .completed,
                      "Send answers is ready once the questions are answered\n\(app.debugDescription)")
        let before = try await calls("send").count
        tapClearOfTheBars(app, send)
        let settled = app.staticTexts["form-settled"].firstMatch
        XCTAssertTrue(settled.waitForExistence(timeout: 20), "The card shows it was answered\n\(app.debugDescription)")
        XCTAssertEqual(settled.label, "Answered")
        let sent = try await calls("send")
        XCTAssertEqual(sent.count, before + 1, "One send")
        let last = sent.last as? [String: Any]
        let form = last?["form"] as? [String: Any]
        XCTAssertEqual(form?["id"] as? String, "fm1", "The send names the form: \(String(describing: last))")
        XCTAssertEqual(form?["skipped"] as? Bool, false)
        let text = last?["text"] as? String ?? ""
        XCTAssertTrue(text.hasPrefix("Answers to the form \"Plan the rollout\":"), text)
        XCTAssertTrue(text.contains("The platform team"), "The typed answer goes in the message: \(text)")
        XCTAssertTrue(text.contains("Staging"), "The chosen option goes in the message: \(text)")
        XCTAssertFalse(text.contains("No answer"), "Every question had an answer: \(text)")
        sleep(1)
        shot("chat-form-answered")
    }

    func testAWidgetButtonTapSendsOneMessage() async throws {
        let app = launch()
        signIn(app)
        let before = try await get("/__sends").count
        open(app, "Revenue by region", expecting: "Say the word and I will go further on any region.")
        let button = app.buttons["Show Q4 by region"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), app.debugDescription)
        // The widgets' web views paint after the thread, so the shot waits for the chart's title or its icon is missing.
        _ = app.staticTexts["Q4 revenue by region"].firstMatch.waitForExistence(timeout: 10)
        shot("05-chat-widgets")
        let untouched = try await get("/__sends").count
        XCTAssertEqual(untouched, before, "Nothing is sent before a tap.")
        button.tap()
        try await Task.sleep(for: .seconds(3))
        let sends = try await get("/__sends")
        XCTAssertEqual(sends.count, before + 1, "One tap on the widget's button sends exactly one message.")
        XCTAssertEqual(sends.last?["text"] as? String, "Break Q4 down by region")
        XCTAssertEqual(sends.last?["id"] as? String, "widgets")
    }

    func testApprovalsAreAnswered() async throws {
        let app = launch()
        signIn(app)
        open(app, "Choose the test setup", expecting: "Claude is asking")
        shot("06-approval-question")
        for name in ["Send answers", "Skip"] { assertTouchable(app.buttons[name].firstMatch, name) }
        back(app)
        open(app, "Approve the retry plan", expecting: "ExitPlanMode wants to run")
        shot("07-approval-plan")
        // The page draws a plan as its generic card, so its three buttons must be reachable.
        for name in ["Allow", "Always allow", "Deny"] { assertReachable(app, name) }
        shot("07b-approval-plan-buttons")
        back(app)
        open(app, "Push the upload fix", expecting: "Bash wants to run a command")
        shot("08-approval-bash")
        for name in ["Allow", "Always allow", "Deny"] { assertReachable(app, name) }
        app.buttons["Allow"].firstMatch.tap()
        try await Task.sleep(for: .seconds(2))
        let decisions = try await get("/__decisions")
        XCTAssertEqual(decisions.last?["decision"] as? String, "allow")
        XCTAssertEqual(decisions.last?["requestId"] as? String, "req-bash")
    }

    /// The thread keeps its margin on both sides. Text starts one inset in from the left, and the user's bubble ends one inset in from the right,
    /// whose 13pt padding sits between the bubble's edge and its text. 16 and 13 are `ChatStyle.threadInset` and `bubblePadding` on the phone.
    private func assertThreadMargin(_ app: XCUIApplication, reply: String, user: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let width = app.windows.firstMatch.frame.width
        let words = app.staticTexts[reply].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 20), "The reply \(reply) is drawn\n\(app.debugDescription)", file: file, line: line)
        XCTAssertEqual(words.frame.minX, 16, accuracy: 1, "The thread's text starts one inset from the left edge: \(words.frame)", file: file, line: line)
        guard let user else { return }
        let sent = app.staticTexts[user].firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 5), "The message \(user) is drawn", file: file, line: line)
        XCTAssertEqual(width - sent.frame.maxX, 16 + 13, accuracy: 1, "The user's bubble ends one inset from the right edge: \(sent.frame) in \(width)pt", file: file, line: line)
    }

    /// The first chat opened after sign-in looks right and a later one sat a whole inset to the left, so the chats are opened one after another.
    func testTheThreadKeepsItsMarginInEveryChatItOpens() throws {
        let app = launch()
        signIn(app)
        open(app, "Fix the flaky upload test", expecting: "Thanks. Can you add a note to the changelog?")
        back(app)
        open(app, "Push the upload fix", expecting: "Bash wants to run a command")
        assertThreadMargin(app, reply: "I need your go-ahead before I go on.", user: "Go ahead and fix it.")
        shot("margin-1-approval-bash")
        back(app)
        open(app, "Choose the test setup", expecting: "Claude is asking")
        assertThreadMargin(app, reply: "I need your go-ahead before I go on.", user: "Go ahead and fix it.")
        shot("margin-2-question")
        back(app)
        open(app, "Approve the retry plan", expecting: "ExitPlanMode wants to run")
        assertThreadMargin(app, reply: "I need your go-ahead before I go on.", user: "Go ahead and fix it.")
        back(app)
        open(app, "Revenue by region", expecting: "Say the word and I will go further on any region.")
        assertThreadMargin(app, reply: "Say the word and I will go further on any region.")
        // The widgets' web views paint after the thread, so the shot waits for both or the chart is blank.
        XCTAssertTrue(app.buttons["Show Q4 by region"].firstMatch.waitForExistence(timeout: 20))
        _ = app.staticTexts["Q4 revenue by region"].firstMatch.waitForExistence(timeout: 10)
        shot("margin-3-widgets")
        back(app)
        open(app, "Edit the upload helper", expecting: "I need your go-ahead before I go on.")
        assertThreadMargin(app, reply: "I need your go-ahead before I go on.", user: "Go ahead and fix it.")
    }

    // MARK: Composer

    private func openComposerChat(_ app: XCUIApplication) {
        open(app, "Rename the export helper", expecting: "I renamed it in 4 files and updated the two tests that imported it.")
    }

    /// The box is a text view, so a long line wraps in it as on the page.
    private func message(_ app: XCUIApplication) -> XCUIElement { app.textViews["Message"].firstMatch }

    func testWriteAndSendAMessageWithAPhotoAndAFile() async throws {
        let attachDir = "/tmp/gs-iphone-attach-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: attachDir, withIntermediateDirectories: true)
        let notes = attachDir + "/notes.txt"
        try "Remember the export helper.\n".write(toFile: notes, atomically: true, encoding: .utf8)
        let app = launch(attachDir: attachDir)
        signIn(app)
        let sends = try await calls("send").count
        let uploads = try await calls("upload").count
        openComposerChat(app)

        // No keyboard on opening a chat, and the controls are in reach.
        XCTAssertTrue(message(app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "A phone does not raise the keyboard when a chat opens.")
        assertTouchable(app.buttons["Attach files"].firstMatch, "Attach files")
        assertTouchable(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Permission mode: '")).firstMatch, "Permission mode")
        assertTouchable(app.buttons["Send"].firstMatch, "Send")
        XCTAssertFalse(app.buttons["Send"].firstMatch.isEnabled, "Send waits for something to send.")
        shot("composer-1-chat")

        focusByEdge(message(app), "Message")
        message(app).typeText("/")
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '/compact'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        // A chat has its own header in place of the system bar, and it ends at its line of mono.
        XCTAssertGreaterThanOrEqual(first.frame.minY, app.staticTexts["chat-meta"].firstMatch.frame.maxY, "The list keeps under the chat's header\n\(app.debugDescription)")
        shot("composer-8-slash-menu")
        message(app).typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(first.waitForNonExistence(timeout: 5), "The list goes with the slash")
        message(app).typeText("Please check the helper too")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))

        // The real photo picker: the newest photo in the Simulator's library is the one script put there.
        app.buttons["Attach files"].firstMatch.tap()
        app.buttons["Photo Library"].firstMatch.tap()
        let photo = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        // The picker runs outside the app, and on iOS 27 in CI it can still say Loading after 15 seconds.
        XCTAssertTrue(photo.waitForExistence(timeout: 45), app.debugDescription)
        photo.tap()
        let add = app.buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), app.debugDescription)
        add.tap()
        let picture = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Image Photo 1'")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 20), "The photo becomes a chip\n\(app.debugDescription)")

        // The real Files sheet opens and cancels. It lists nothing in a Simulator, so the file comes in through the Debug hook.
        app.buttons["Attach files"].firstMatch.tap()
        app.buttons["Choose Files"].firstMatch.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        // The Files sheet runs outside the app, and on iOS 27 in CI it can take 20 seconds to show.
        XCTAssertTrue(cancel.waitForExistence(timeout: 45), app.debugDescription)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
        try "1 \(notes)".write(toFile: attachDir + "/attach.txt", atomically: true, encoding: .utf8)
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'File notes.txt'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 20), "The file becomes a chip\n\(app.debugDescription)")
        for name in ["Remove notes.txt"] { assertTouchable(app.buttons[name].firstMatch, name) }
        shot("composer-2-keyboard-attached")

        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.isHittable, "Send is reachable with the keyboard up\n\(app.debugDescription)")
        send.tap()
        try await Task.sleep(for: .seconds(3))
        let sent = try await calls("send")
        XCTAssertEqual(sent.count, sends + 1, "One send")
        let last = sent.last as? [String: Any]
        XCTAssertEqual(last?["id"] as? String, "composer")
        XCTAssertEqual(last?["text"] as? String, "Please check the helper too")
        // A picture goes inside the message and a file is uploaded first, then named in it.
        XCTAssertEqual((last?["images"] as? [Any])?.count, 1, "The photo goes with the message: \(String(describing: last))")
        XCTAssertEqual((last?["files"] as? [Any])?.count, 1, "The file goes with the message: \(String(describing: last))")
        let uploaded = try await calls("upload")
        XCTAssertEqual(uploaded.count, uploads + 1, "The file was uploaded")
        let upload = uploaded.last as? [String: Any]
        XCTAssertEqual(upload?["name"] as? String, "notes.txt")
        XCTAssertEqual(upload?["size"] as? Int, "Remember the export helper.\n".utf8.count)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'File notes.txt'")).firstMatch.waitForNonExistence(timeout: 10), "The chips clear after a send")
    }

    func testTakeAPhotoFromTheAttachMenu() async throws {
        var app = launch(camera: "granted")
        signIn(app)
        let sends = try await calls("send").count
        openComposerChat(app)
        XCTAssertTrue(message(app).waitForExistence(timeout: 10), app.debugDescription)
        focusByEdge(message(app), "Message")
        message(app).typeText("Look at this")

        func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
        button("Attach files").tap()
        XCTAssertTrue(button("Take Photo or Video").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(button("Photo Library").exists, "Photo Library is in the menu")
        XCTAssertTrue(button("Choose Files").exists, "Choose Files is in the menu")
        XCTAssertLessThan(button("Photo Library").frame.minY, button("Take Photo or Video").frame.minY, "The camera is under Photo Library")
        XCTAssertLessThan(button("Take Photo or Video").frame.minY, button("Choose Files").frame.minY, "The camera is above Choose Files")
        sleep(1)
        shot("composer-9-attach-menu")

        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Image Photo'")).firstMatch
        button("Take Photo or Video").tap()
        XCTAssertTrue(button("Use Photo").waitForExistence(timeout: 10), app.debugDescription)
        button("Cancel").tap()
        XCTAssertTrue(button("Use Photo").waitForNonExistence(timeout: 10), "Cancel closes the camera")
        XCTAssertFalse(chip.waitForExistence(timeout: 2), "Cancel attaches nothing")
        XCTAssertEqual(message(app).value as? String, "Look at this", "Cancel keeps the typed words")

        button("Attach files").tap()
        button("Take Photo or Video").tap()
        XCTAssertTrue(button("Use Photo").waitForExistence(timeout: 10), app.debugDescription)
        button("Use Photo").tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "The photo becomes a chip\n\(app.debugDescription)")
        XCTAssertEqual(chip.label, "Image Photo 1.jpg")
        shot("composer-9-camera-photo")

        button("Send").tap()
        try await Task.sleep(for: .seconds(3))
        let sent = try await calls("send")
        XCTAssertEqual(sent.count, sends + 1, "One send")
        let last = sent.last as? [String: Any]
        XCTAssertEqual(last?["text"] as? String, "Look at this")
        // A picture goes inside the message, with no upload of its own.
        XCTAssertEqual((last?["images"] as? [Any])?.count, 1, "The photo goes with the message: \(String(describing: last))")

        button("Attach files").tap()
        button("Take Photo or Video").tap()
        XCTAssertTrue(button("Use Video").waitForExistence(timeout: 10), app.debugDescription)
        button("Use Video").tap()
        let video = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'File Video 1.mov'")).firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 20), "The video becomes a chip\n\(app.debugDescription)")
        shot("composer-9-camera-video")

        // The chip shows before its upload lands, and Send waits for it.
        XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: button("Send"))], timeout: 20) == .completed, "The upload lands")
        button("Send").tap()
        try await Task.sleep(for: .seconds(3))
        let after = try await calls("send")
        XCTAssertEqual(after.count, sends + 2, "One more send")
        XCTAssertEqual(((after.last as? [String: Any])?["files"] as? [Any])?.count, 1, "The video goes with the message: \(String(describing: after.last))")
        let uploaded = try await calls("upload")
        XCTAssertEqual((uploaded.last as? [String: Any])?["name"] as? String, "Video 1.mov")

        app = launch(camera: "denied")
        signIn(app)
        openComposerChat(app)
        XCTAssertTrue(button("Attach files").waitForExistence(timeout: 10), app.debugDescription)
        button("Attach files").tap()
        XCTAssertTrue(button("Take Photo or Video").waitForExistence(timeout: 10), app.debugDescription)
        button("Take Photo or Video").tap()
        let notice = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "GhostShell can't use the camera.")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "The notice says the camera is off\n\(app.debugDescription)")
        XCTAssertFalse(button("Use Photo").exists, "No camera opens")

        button("Attach files").tap()
        XCTAssertTrue(button("Photo Library").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(button("Photo Library").isEnabled, "Photo Library still works")
        XCTAssertTrue(button("Choose Files").isEnabled, "Choose Files still works")
        button("Choose Files").tap()
        // The Files sheet runs outside the app, and on iOS 27 in CI it can take 20 seconds to show.
        XCTAssertTrue(button("Cancel").waitForExistence(timeout: 45), app.debugDescription)
        button("Cancel").tap()
        XCTAssertTrue(button("Cancel").waitForNonExistence(timeout: 10), "The Files sheet closes")
    }

    func testTheCameraTakesPhotosOnlyWhenTheServerTakesPicturesAlone() throws {
        let app = launch(stub: "imagesonly", camera: "granted")
        signIn(app, stub: "imagesonly")
        openComposerChat(app)
        func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
        XCTAssertTrue(button("Attach files").waitForExistence(timeout: 10), app.debugDescription)
        // Take Photo is also the label before the server answers, so the 404 gets time to land first.
        sleep(2)
        button("Attach files").tap()
        XCTAssertTrue(button("Take Photo").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(button("Take Photo or Video").exists, "No video is offered")
        XCTAssertTrue(button("Choose Files").exists, "Choose Files is in the menu")
        sleep(1)
        shot("composer-9-attach-menu-images")

        button("Take Photo").tap()
        XCTAssertTrue(button("Use Photo").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(button("Use Video").exists, "The camera takes no video")
        button("Cancel").tap()
    }

    /// The keyboard's inline prediction is marked text in the box, so a send took it with the typed words and the clear put them back (https://github.com/kulesy/ghostshell/issues/575).
    func testASendTakesOnlyTheTypedWordsAndEmptiesTheBox() async throws {
        let attachDir = "/tmp/gs-iphone-mark-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: attachDir, withIntermediateDirectories: true)
        let app = launch(attachDir: attachDir)
        signIn(app)
        let sends = try await calls("send").count
        openComposerChat(app)
        XCTAssertTrue(message(app).waitForExistence(timeout: 10), app.debugDescription)
        focusByEdge(message(app), "Message")
        let empty = NSPredicate { object, _ in ((object as? XCUIElement)?.value as? String ?? "").isEmpty }

        // The box takes no inline prediction, and the words in the suggestion bar are not part of it.
        message(app).typeText("Go ahead")
        try "1 prediction  and".write(toFile: attachDir + "/mark.txt", atomically: true, encoding: .utf8)
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(message(app).value as? String, "Go ahead", "No suggestion in the box")
        app.buttons["Send"].firstMatch.tap()
        try await Task.sleep(for: .seconds(3))
        var sent = try await calls("send")
        XCTAssertEqual(sent.count, sends + 1, "One send")
        XCTAssertEqual((sent.last as? [String: Any])?["text"] as? String, "Go ahead", "Only the typed words go")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: empty, object: message(app))], timeout: 10), .completed, "The box is empty after a send: \(message(app).debugDescription)")

        // Text an input method is still composing goes as the box shows it, and leaves nothing marked behind.
        message(app).typeText("Yes")
        try "2 composing  please".write(toFile: attachDir + "/mark.txt", atomically: true, encoding: .utf8)
        let composing = NSPredicate(format: "value == 'Yes please'")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: composing, object: message(app))], timeout: 10), .completed, "The marked words show: \(message(app).debugDescription)")
        app.buttons["Send"].firstMatch.tap()
        try await Task.sleep(for: .seconds(3))
        sent = try await calls("send")
        XCTAssertEqual(sent.count, sends + 2, "A second send")
        XCTAssertEqual((sent.last as? [String: Any])?["text"] as? String, "Yes please")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: empty, object: message(app))], timeout: 10), .completed, "The box is empty after a send: \(message(app).debugDescription)")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(message(app).value as? String ?? "", "", "Nothing comes back into the box")
        shot("composer-sent-empty")
    }

    func testAMessageIsQuotedIntoTheComposer() async throws {
        let app = launch()
        signIn(app)
        openComposerChat(app)
        let text = app.staticTexts["I renamed it in 4 files and updated the two tests that imported it."].firstMatch
        text.press(forDuration: 1.2)
        let quote = app.buttons["Quote"].firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 10), app.debugDescription)
        // A menu row is the system's own size, which iOS 27 makes 42pt on the smaller phones.
        if #unavailable(iOS 27) { assertTouchable(quote, "Quote") }
        quote.tap()
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Quote: '")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "The quote chip appears in the composer\n\(app.debugDescription)")
        XCTAssertTrue(chip.label.contains("I renamed it in 4 files"), chip.label)
        assertTouchable(app.buttons["Remove quote"].firstMatch, "Remove quote")
        shot("composer-3-quote")
        let sends = try await calls("send").count
        app.buttons["Send"].firstMatch.tap()
        try await Task.sleep(for: .seconds(3))
        let sent = try await calls("send")
        XCTAssertEqual(sent.count, sends + 1)
        XCTAssertTrue(((sent.last as? [String: Any])?["text"] as? String ?? "").contains("I renamed it in 4 files"), "The quote goes in the message: \(String(describing: sent.last))")
    }

    func testSelectTextInAMessageOffersTheQuoteButton() async throws {
        let app = launch()
        signIn(app)
        openComposerChat(app)
        let reply = "I renamed it in 4 files and updated the two tests that imported it."
        app.staticTexts[reply].firstMatch.press(forDuration: 1.2)
        let select = app.buttons["Select text"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 10), app.debugDescription)
        select.tap()
        let quote = app.buttons["quote-selection"].firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 10), "The Quote button shows while text is selected\n\(app.debugDescription)")
        assertTouchable(quote, "Quote button")
        shot("composer-4-quote-button")
        quote.tap()
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Quote: '")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "The quote chip appears in the composer\n\(app.debugDescription)")
        XCTAssertTrue(chip.label.contains("I renamed it in 4 files"), chip.label)
        XCTAssertTrue(quote.waitForNonExistence(timeout: 10), "The button goes once the selection is quoted")

        // A tap elsewhere in the thread ends a selection without quoting it.
        app.buttons["Remove quote"].firstMatch.tap()
        app.staticTexts[reply].firstMatch.press(forDuration: 1.2)
        XCTAssertTrue(select.waitForExistence(timeout: 10), app.debugDescription)
        select.tap()
        XCTAssertTrue(quote.waitForExistence(timeout: 10), app.debugDescription)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(quote.waitForNonExistence(timeout: 10), "A tap elsewhere ends the selection\n\(app.debugDescription)")
    }

    func testABangRunsACommandInAChatWithATerminal() async throws {
        let app = launch()
        signIn(app)
        open(app, "Check the build output", expecting: "And this one is not a command:")
        XCTAssertTrue(message(app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["/ for commands, ! for shell"].firstMatch.exists, "The placeholder offers the ! command\n\(app.debugDescription)")
        XCTAssertFalse(app.staticTexts["bang-hint"].exists, "The hint waits for a !")
        focusByEdge(message(app), "Message")
        message(app).typeText("!ls")
        let hint = app.staticTexts["bang-hint"].firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(hint.label, "Runs in /work/example. Claude sees the result.")
        let run = app.buttons["Run command"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 5), "The send button reads Run command\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Send"].firstMatch.exists)
        shot("composer-5-bang")
        let requests = try await terminalRequests().count
        run.tap()
        try await Task.sleep(for: .seconds(2))
        let ran = try await terminalRequests()
        XCTAssertEqual(ran.count, requests + 1, "One request: \(ran)")
        XCTAssertEqual(ran.last?["route"] as? String, "run")
        XCTAssertEqual((ran.last?["body"] as? [String: Any])?["command"] as? String, "ls")
        XCTAssertEqual((ran.last?["body"] as? [String: Any])?["source"] as? String, "bang")
    }

    func testTheSlashListSaysItIsLoadingTheCommands() async throws {
        let app = launch()
        signIn(app)
        open(app, "Plan the release notes", expecting: "The release has three headline changes: faster startup, a quieter sidebar and the new composer.")
        focusByEdge(message(app), "Message")
        message(app).typeText("/")
        let status = app.descendants(matching: .any).matching(identifier: "slash-status").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 10), "The stub never answers this chat's commands\n\(app.debugDescription)")
        XCTAssertTrue(status.label.contains("Loading commands"), status.label)
        XCTAssertLessThanOrEqual(status.frame.maxY, message(app).frame.minY, "The list hangs above the box, as on the page, and leaves the field clear")
        shot("composer-6-slash-loading")
    }

    func testTheContextPopoverListsTheMcpServers() async throws {
        let app = launch()
        signIn(app)
        open(app, "Plan the release notes", expecting: "The release has three headline changes: faster startup, a quieter sidebar and the new composer.")
        let ring = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Context'")).firstMatch
        XCTAssertTrue(ring.waitForExistence(timeout: 15), "The context ring shows for a chat the server counts\n\(app.debugDescription)")
        ring.tap()
        XCTAssertTrue(app.staticTexts["MCP servers"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["docs"].firstMatch.exists, "A server is listed by name")
        XCTAssertTrue(app.staticTexts["Could not reach the server."].firstMatch.waitForExistence(timeout: 5), "A failed server says why")
        XCTAssertTrue(app.buttons["Reload docs"].firstMatch.exists, "Each server has a Reload button")
        let plan = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Plan usage'")).firstMatch
        if plan.exists { XCTAssertLessThan(app.staticTexts["MCP servers"].firstMatch.frame.minY, plan.frame.minY, "The page lists the servers before the plan") }
        shot("composer-7-context-mcp")
    }

    func testStartANewSession() async throws {
        let app = launch()
        signIn(app)
        let before = try await calls("created").count
        // The header's New menu holds New session and New group.
        let plus = app.buttons["New session or group"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), app.debugDescription)
        assertTouchable(plus, "New session or group")
        plus.tap()
        let button = app.buttons["New session"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), app.debugDescription)
        button.tap()
        // The page has no folder field: a meta line says where the session starts, and a hint says what to type.
        let meta = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Starts Claude Code in'")).firstMatch
        XCTAssertTrue(meta.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Say what Claude should do. Your first message starts the session."].firstMatch.exists, "The page's hint shows\n\(app.debugDescription)")
        XCTAssertTrue(chatTitle(app, "New session").exists, "The draft has the chat's header\n\(app.debugDescription)")
        assertTouchable(app.buttons["Back to sessions"].firstMatch, "Back to sessions")
        XCTAssertFalse(app.textFields["Folder"].exists, "There is no folder field")
        XCTAssertFalse(app.buttons["Recent folders"].exists, "There is no Recent folders menu")
        XCTAssertLessThanOrEqual(meta.frame.maxX, XCUIScreen.main.screenshot().image.size.width, "The meta line fits the screen")
        // The page focuses the box of a new session, so the keyboard comes up with it.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "A new session's box has the focus\n\(app.debugDescription)")
        shot("new-session-1")
        message(app).typeText("Start from the phone")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        shot("new-session-2-keyboard")
        let start = app.buttons["Send"].firstMatch
        assertTouchable(start, "Send")
        XCTAssertTrue(start.isHittable, "Start is reachable with the keyboard up\n\(app.debugDescription)")
        start.tap()
        try await Task.sleep(for: .seconds(3))
        let made = try await calls("created")
        XCTAssertEqual(made.count, before + 1)
        let sent = made.last as? [String: Any]
        XCTAssertEqual(sent?["text"] as? String, "Start from the phone")
        XCTAssertEqual(sent?["cwd"] as? String, "/Users/example")
        XCTAssertTrue(app.staticTexts["Start from the phone"].firstMatch.waitForExistence(timeout: 20), "The new session opens\n\(app.debugDescription)")
    }

    func testALongDraftKeepsSendAndThePickersAboveTheKeyboard() throws {
        let app = launch()
        signIn(app)
        let plus = app.buttons["New session or group"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), app.debugDescription)
        plus.tap()
        app.buttons["New session"].firstMatch.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 15), "A new session's box has the focus\n\(app.debugDescription)")
        message(app).typeText((1...20).map { "Line \($0)" }.joined(separator: "\n"))
        shot("new-session-5-long-draft")
        let mode = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Permission mode: '")).firstMatch
        for (name, button) in [("Send", app.buttons["Send"].firstMatch), ("Permission mode", mode)] {
            XCTAssertTrue(button.isHittable, "\(name) is reachable with a long draft\n\(app.debugDescription)")
            XCTAssertLessThanOrEqual(button.frame.maxY, keyboard.frame.minY, "\(name) stays above the keyboard\n\(app.debugDescription)")
        }
    }

    // MARK: Terminal

    func testTerminalBlockStopStopsTheRunningCommand() async throws {
        let app = launch()
        signIn(app)
        open(app, "Check the build output", expecting: "And this one is not a command:")
        let toggle = app.buttons["Terminal"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
        toggle.tap()
        let stop = app.buttons["Stop command"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 15), "Stop command is on the running block\n\(app.debugDescription)")
        let requests = try await terminalRequests().count
        tapBesideGlyph(stop)
        try await Task.sleep(for: .seconds(2))
        let stopped = try await terminalRequests()
        XCTAssertEqual(stopped.count, requests + 1, "One request: \(stopped)")
        XCTAssertEqual(stopped.last?["route"] as? String, "stop")
        XCTAssertEqual((stopped.last?["body"] as? [String: Any])?["run"] as? String, "r3")
    }

    func testTerminalRunsStopsAndRecalls() async throws {
        let app = launch()
        signIn(app)
        open(app, "Check the build output", expecting: "And this one is not a command:")
        let toggle = app.buttons["Terminal"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
        assertTouchable(toggle, "Terminal toggle")
        // The page's panel takes the focus from the message box on a touch screen and leaves its own box unfocused (public/ui/panel.js:142), so the keyboard goes.
        focusByEdge(message(app), "Message")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "The message box has the keyboard before the terminal opens")
        toggle.tap()
        let input = app.textFields.matching(NSPredicate(format: "label BEGINSWITH 'Send to '")).firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 15), "The terminal opens full screen with npm run dev running\n\(app.debugDescription)")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Opening the terminal puts the keyboard away until its box is tapped")
        let requests = try await terminalRequests().count
        for name in ["Ctrl+C", "Ctrl+D", "Tab", "Previous command", "Next command", "Clear finished commands", "Close panel"] {
            let element = app.buttons[name].firstMatch
            XCTAssertTrue(element.exists, "\(name) is in the terminal\n\(app.debugDescription)")
            assertTouchable(element, name)
        }
        let send = app.buttons["Send line"].firstMatch
        XCTAssertTrue(send.exists, "Send line is in the terminal\n\(app.debugDescription)")
        assertFrame(send, "Send line", least: CGSize(width: 32, height: 32))
        XCTAssertTrue(send.isHittable, "Send line is hittable")
        let stop = app.buttons["Stop command"].firstMatch
        XCTAssertTrue(stop.exists, "Stop command is on the running block\n\(app.debugDescription)")
        assertFrame(stop, "Stop command", least: CGSize(width: 44, height: 24))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Stop command'")).count, 1, "Stop is on the run's block only")
        XCTAssertFalse(canGoBack(app), "The panel's own head covers the chat's, so there is no Back")
        XCTAssertFalse(app.buttons["Escape"].exists, "Esc is left out of the key row")
        shot("terminal-1-running")
        let lastLine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'done: 2500 modules'")).firstMatch
        let exit = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Exit 0'")).firstMatch
        XCTAssertTrue(lastLine.exists && exit.exists, "The long run shows its last line and how it ended\n\(app.debugDescription)")
        XCTAssertLessThanOrEqual(lastLine.frame.maxY, exit.frame.minY, "The long run's last line is inside its block")

        // Copy output on the running block, tapped beside its glyph, toasts for two seconds.
        let copies = app.buttons.matching(NSPredicate(format: "label == 'Copy output'"))
        let copy = copies.element(boundBy: copies.count - 1)
        assertFrame(copy, "Copy output", least: CGSize(width: 44, height: 24))
        tapBesideGlyph(copy)
        XCTAssertTrue(app.staticTexts["Output copied"].firstMatch.waitForExistence(timeout: 3), "Copy toasts\n\(app.debugDescription)")
        shot("terminal-1c-copied")

        // Ctrl-D ends the running command's input while the box is empty.
        app.buttons["Ctrl+D"].firstMatch.tap()
        try await Task.sleep(for: .seconds(2))
        let ended = try await terminalRequests()
        XCTAssertEqual(ended.count, requests + 1, "One request: \(ended)")
        XCTAssertEqual(ended.last?["route"] as? String, "input")
        XCTAssertEqual((ended.last?["body"] as? [String: Any])?["eof"] as? Bool, true)

        // Ctrl-C stops the running command. The block's own Stop is proved in testTerminalBlockStopStopsTheRunningCommand.
        app.buttons["Ctrl+C"].firstMatch.tap()
        try await Task.sleep(for: .seconds(2))
        let stopped = try await terminalRequests()
        XCTAssertEqual(stopped.count, requests + 2, "One more request: \(stopped)")
        XCTAssertEqual(stopped.last?["route"] as? String, "stop")
        XCTAssertEqual((stopped.last?["body"] as? [String: Any])?["run"] as? String, "r3")

        // A command runs with the button, and a touch keyboard's Return adds a line instead of running it.
        let box = app.textFields.matching(NSPredicate(format: "label BEGINSWITH 'Command in '")).firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 15), "The box takes a command once the running one stopped\n\(app.debugDescription)")
        shot("terminal-1b-stopped")
        focusByEdge(box, "Terminal box")
        box.typeText("echo hi")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        shot("terminal-2-keyboard")
        // Ctrl-C clears the box when nothing is running.
        app.buttons["Ctrl+C"].firstMatch.tap()
        XCTAssertTrue(waitForValue(box, "Run a command"), "Ctrl+C clears the box: \(box.value ?? "")")
        focusByEdge(box, "Terminal box")
        box.typeText("echo hi")
        for name in ["Ctrl+C", "Tab", "Previous command", "Run command"] { XCTAssertTrue(app.buttons[name].firstMatch.isHittable, "\(name) is reachable with the keyboard up\n\(app.debugDescription)") }
        app.buttons["Run command"].firstMatch.tap()
        try await Task.sleep(for: .seconds(2))
        let ran = try await terminalRequests()
        XCTAssertEqual(ran.last?["route"] as? String, "run")
        XCTAssertEqual((ran.last?["body"] as? [String: Any])?["command"] as? String, "echo hi")

        // Up recalls it.
        let again = app.textFields.matching(NSPredicate(format: "label BEGINSWITH 'Command in '")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(again.value as? String ?? "", "Run a command", "The box is empty after a run")
        app.buttons["Previous command"].firstMatch.tap()
        XCTAssertTrue(waitForValue(again, "echo hi"), "Up recalls the last command: \(again.value ?? "")\n\(app.debugDescription)")
        app.buttons["Tab"].firstMatch.tap()
        XCTAssertTrue((again.value as? String ?? "").contains("\t"), "Tab puts a tab in the box: \(again.value ?? "")")

        // Close panel closes the terminal and shows the chat.
        app.buttons["Close panel"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["And this one is not a command:"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Ctrl+C"].exists, "The terminal is closed")
    }

    func testACodeBlocksRunButtonOpensTheTerminalAndRuns() async throws {
        let app = launch()
        signIn(app)
        open(app, "Check the build output", expecting: "And this one is not a command:")
        let run = app.buttons["Run in terminal"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 15), app.debugDescription)
        assertTouchable(run, "Run in terminal")
        shot("terminal-0-chat")
        // The block is above the visible part of the thread, which opens at the bottom. Tapping it unseen makes the test tool scroll to it, and the app stops answering while it does.
        for _ in 0..<6 where !run.isHittable { app.swipeDown() }
        XCTAssertTrue(run.isHittable, "Run is on screen: \(run.frame)")
        let before = try await terminalRequests().count
        run.tap()
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "label BEGINSWITH 'Send to ' OR label BEGINSWITH 'Command in '")).firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        try await Task.sleep(for: .seconds(2))
        let after = try await terminalRequests()
        XCTAssertEqual(after.count, before + 1, "The Run button runs the block once: \(after)")
        XCTAssertEqual(after.last?["route"] as? String, "run")
        XCTAssertEqual((after.last?["body"] as? [String: Any])?["source"] as? String, "block")
    }

    /// The parts of the thread that 03 and 04 do not show: a notice, a divider, a tool group opened to its rows and a tool's input, and the approval cards in their other states.
    func testThreadPartsAreDrawnLikeThePage() throws {
        let app = launch()
        signIn(app)
        open(app, "Fix the flaky upload test", expecting: "Thanks. Can you add a note to the changelog?")
        // The thread may open above or below a part, depending on how much room the composer leaves.
        // The drag runs down the thread's margin, since a swipe on the code block scrolls only the code sideways.
        let messages = app.scrollViews["Messages"].firstMatch
        func reveal(_ element: XCUIElement) {
            for _ in 0..<10 where !element.isHittable {
                let up = element.frame.minY > messages.frame.midY
                let from = messages.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: up ? 0.8 : 0.2))
                from.press(forDuration: 0.05, thenDragTo: messages.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: up ? 0.2 : 0.8)))
            }
        }
        let notice = app.staticTexts["Conversation compacted"].firstMatch
        reveal(notice)
        XCTAssertTrue(notice.isHittable, app.debugDescription)
        shot("11-chat-notice-divider")
        let group = app.buttons.matching(NSPredicate(format: "label CONTAINS '+1'")).firstMatch
        reveal(group)
        XCTAssertTrue(group.waitForExistence(timeout: 5), "The group that edited a file\n\(app.debugDescription)")
        group.tap()
        shot("12-chat-group-open")
        let tool = app.buttons.matching(NSPredicate(format: "value == 'collapsed' AND label CONTAINS 'helpers.js'")).firstMatch
        XCTAssertTrue(tool.waitForExistence(timeout: 5), app.debugDescription)
        tool.tap()
        shot("13-chat-tool-input")
        back(app)
        open(app, "Choose the test setup", expecting: "Claude is asking")
        app.buttons["node:test"].firstMatch.tap()
        // The chosen border fades in, and a shot straight after the tap caught it half drawn.
        sleep(1)
        shot("14-question-picked")
        back(app)
        open(app, "Edit the upload helper", expecting: "I need your go-ahead before I go on.")
        shot("15-approval-edit")
        app.buttons["All input"].firstMatch.tap()
        shot("16-approval-all-input")
        // Opening All input scrolls the card's body to the fold, so the buttons stay on screen with no swipe.
        for name in ["Allow", "Always allow", "Deny"] {
            let button = app.buttons[name].firstMatch
            assertTouchable(button, name)
            XCTAssertTrue(button.isHittable, "\(name) stays in view with All input open\n\(app.debugDescription)")
        }
    }


    func testAccountsPasskeysAndSignOut() async throws {
        let app = launch()
        signIn(app)
        app.buttons["Account"].tap()
        XCTAssertTrue(app.buttons["Accounts"].waitForExistence(timeout: 5), app.debugDescription)
        // The page's Account menu: Accounts, Passkeys, Settings, a separator and Sign out, with Sign out plain.
        let order = ["Accounts", "Passkeys", "Settings", "Sign out"].map { app.buttons[$0] }
        for item in order { XCTAssertTrue(item.exists, "Account offers \(item.label)\n\(app.debugDescription)") }
        XCTAssertEqual(order.map(\.frame.minY), order.map(\.frame.minY).sorted(), "Account lists its items in the page's order")
        XCTAssertFalse(app.buttons["Sign Out"].exists, "The page says Sign out")
        shot("11-more-menu")
        app.buttons["Accounts"].tap()
        XCTAssertTrue(app.staticTexts["Work"].waitForExistence(timeout: 15), app.debugDescription)
        // The Chrome banner's two buttons sit side by side, as the page has them.
        let open = app.buttons["Open in Chrome on the Mac"], dismiss = app.buttons["Dismiss"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
        for (name, element) in [("Open in Chrome on the Mac", open), ("Dismiss", dismiss)] { assertTouchable(element, name) }
        XCTAssertEqual(open.frame.midY, dismiss.frame.midY, accuracy: 2, "The banner's buttons share a row")
        XCTAssertTrue(app.staticTexts["Plan usage"].exists, app.debugDescription)
        shot("09-accounts")
        app.swipeUp()
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Personal"].waitForExistence(timeout: 5), app.debugDescription)
        shot("09b-accounts-scrolled")
        for name in ["Switch to this", "Sign in", "Rename Personal"] { assertTouchable(app.buttons[name].firstMatch, name) }
        back(app)
        app.buttons["Account"].tap()
        app.buttons["Passkeys"].tap()
        XCTAssertTrue(app.staticTexts["MacBook Pro, Safari"].waitForExistence(timeout: 15), app.debugDescription)
        shot("10-passkeys")
        let remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove the passkey'")).firstMatch
        assertTouchable(remove, "Remove passkey")
        remove.tap()
        XCTAssertTrue(app.staticTexts["Remove this passkey?"].waitForExistence(timeout: 5), app.debugDescription)
        for name in ["Keep", "Remove"] { assertTouchable(app.buttons[name].firstMatch, name) }
        app.buttons["Keep"].tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "Keep puts the Remove button back")
        back(app)
        // Settings writes only the fixtures server, because the choice decides which sessions can message each other with no card.
        app.buttons["Account"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Messages between sessions"].waitForExistence(timeout: 15), app.debugDescription)
        let family = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Its own family'")).firstMatch
        let project = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Its own project'")).firstMatch
        XCTAssertTrue(family.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(family.isSelected, "The server's choice is the selected row\n\(app.debugDescription)")
        for (name, element) in [("Its own family", family), ("Its own project", project)] { assertTouchable(element, name) }
        let posted = try await get("/__settings")
        XCTAssertEqual(posted.count, 0, "Opening Settings posts nothing")
        shot("10c-settings")
        project.tap()
        XCTAssertTrue(app.staticTexts["Saved."].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(project.isSelected, "The chosen row is the selected one")
        let written = try await get("/__settings")
        XCTAssertEqual(written.map { $0["sendReach"] as? String }, ["project"])
        shot("10d-settings-saved")
        back(app)
        app.buttons["Account"].tap()
        app.buttons["Sign out"].tap()
        XCTAssertTrue(app.buttons["Sign in"].waitForExistence(timeout: 15), app.debugDescription)
    }

    func testAccountsAndPasskeysEmptyStates() throws {
        let app = launch(stub: "accountsEmpty")
        signIn(app)
        app.buttons["Account"].tap()
        app.buttons["Accounts"].tap()
        XCTAssertTrue(app.buttons["Add and sign in"].waitForExistence(timeout: 15), app.debugDescription)
        assertTouchable(app.buttons["Add and sign in"], "Add and sign in")
        XCTAssertTrue(app.switches["Switch accounts by itself"].exists, app.debugDescription)
        shot("09c-accounts-empty")
        back(app)
        app.buttons["Account"].tap()
        app.buttons["Passkeys"].tap()
        let none = app.staticTexts["No passkeys added yet."]
        XCTAssertTrue(none.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertLessThan(none.frame.minX, 40, "The empty line is flat on the left, not centred")
        shot("10b-passkeys-empty")
    }

    func testTheBannerStackSitsAboveTheListAndScrolls() throws {
        let app = launch(stub: "banners")
        // The stack fills the middle of the screen, so sign-in waits on the list's first heading and never swipes the stack.
        signIn(app, expecting: "Ungrouped")
        XCTAssertTrue(app.buttons["Sign in on the Mac"].waitForExistence(timeout: 15), "The sign-in card is first in the stack\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Ungrouped"].firstMatch.isHittable, "The list keeps its share under the stack\n\(app.debugDescription)")
        shot("12-banners")
        // The stack scrolls inside itself, so the last card comes into view and the list stays put.
        let update = app.buttons["Update and restart"]
        for _ in 0..<4 where !update.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(update.isHittable, app.debugDescription)
        XCTAssertTrue(app.staticTexts["Ungrouped"].firstMatch.isHittable, "The list stays put while the stack scrolls\n\(app.debugDescription)")
        shot("12b-banners-scrolled")
    }

    // MARK: Passkeys

    func testSignInWithAPasskey() async throws {
        // A build with no passkey support never draws the button, and says why under Sign in as the page does.
        let plain = launch()
        XCTAssertTrue(plain.secureTextFields.firstMatch.waitForExistence(timeout: 15), plain.debugDescription)
        XCTAssertTrue(plain.staticTexts["This app cannot use passkeys."].waitForExistence(timeout: 10), plain.debugDescription)
        XCTAssertFalse(plain.buttons["Sign in with a passkey"].exists, "A build with no passkey support offers none\n\(plain.debugDescription)")
        shot("17-signin-no-passkey")
        plain.terminate()

        let app = launch(passkeys: true)
        let button = app.buttons["Sign in with a passkey"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), app.debugDescription)
        assertTouchable(button, "Sign in with a passkey")
        // The page's order: the password, Sign in, then the outline passkey button.
        let password = app.secureTextFields.firstMatch
        let signIn = app.buttons["Sign in"]
        XCTAssertGreaterThanOrEqual(signIn.frame.minY, password.frame.maxY, "Sign in sits under the password field")
        XCTAssertGreaterThanOrEqual(button.frame.minY, signIn.frame.maxY, "The passkey button comes after Sign in")
        XCTAssertLessThan(button.frame.minY - signIn.frame.maxY, 24, "The passkey button follows Sign in directly")
        XCTAssertFalse(app.staticTexts["This app cannot use passkeys."].exists, "There is a passkey to use, so no reason is given")
        shot("17b-signin-passkey")
        let before = try await passkeyCalls().count
        button.tap()
        awaitList(app)
        let made = Array(try await passkeyCalls().dropFirst(before))
        XCTAssertEqual(made.compactMap { $0["route"] as? String }.last(where: { $0 != "passkey-options" }), "passkey-login", "\(made)")
        let options = made.last(where: { $0["route"] as? String == "passkey-options" })
        XCTAssertEqual((options?["body"] as? [String: Any])?["origin"] as? String, address, "The options request names the address it was made at: \(made)")
        let login = made.first(where: { $0["route"] as? String == "passkey-login" })?["body"] as? [String: Any]
        XCTAssertEqual(login?["id"] as? String, "c3R1Yi1jcmVkZW50aWFs")
        let response = login?["response"] as? [String: Any]
        XCTAssertEqual(response?["clientDataJSON"] as? String, "c3R1Yi1jbGllbnQtZGF0YQ")
        XCTAssertEqual(response?["authenticatorData"] as? String, "c3R1Yi1hdXRoZW50aWNhdG9y")
        XCTAssertEqual(response?["signature"] as? String, "c3R1Yi1zaWduYXR1cmU")
        XCTAssertEqual(response?["userHandle"] as? String, "c3R1Yi11c2Vy")
    }

    func testNoPasskeyButtonWhenTheServerHasNone() async throws {
        let before = try await passkeyCalls(stub: "accountsEmpty").count
        let app = launch(stub: "accountsEmpty", passkeys: true)
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        // The button would appear only after the screen has asked the server, so wait for that question.
        var asked = before
        for _ in 0..<15 {
            asked = try await passkeyCalls(stub: "accountsEmpty").count
            if asked > before { break }
            sleep(1)
        }
        XCTAssertGreaterThan(asked, before, "The sign-in screen asks the server for passkey options")
        sleep(1)
        XCTAssertFalse(app.buttons["Sign in with a passkey"].exists, "The server has no passkey, so none is offered\n\(app.debugDescription)")
        // The server's own words go under the buttons, as the page puts them.
        let hint = app.staticTexts["No passkeys are added yet."]
        XCTAssertTrue(hint.exists, app.debugDescription)
        XCTAssertGreaterThan(hint.frame.minY, app.buttons["Sign in"].frame.maxY, "The reason sits under Sign in")
        shot("17c-signin-server-has-none")
    }

    func testAddAPasskey() async throws {
        let app = launch(passkeys: true)
        signIn(app)
        // The offer a password sign-in earns has its own test, and its button shares the label of the one on this screen.
        if app.buttons["Not now"].waitForExistence(timeout: 5) { app.buttons["Not now"].tap() }
        app.buttons["Account"].tap()
        app.buttons["Passkeys"].tap()
        XCTAssertTrue(app.staticTexts["MacBook Pro, Safari"].waitForExistence(timeout: 15), app.debugDescription)
        let add = app.buttons["Add a passkey"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.links.matching(NSPredicate(format: "label CONTAINS '#/passkeys'")).firstMatch.exists, "The page link gives way to the button")
        assertTouchable(add, "Add a passkey")
        shot("10c-passkeys-add")
        let before = try await passkeyCalls(excluding: ["passkey-options"]).count
        add.tap()
        // The reply's list replaces the one on screen, so the new row is the proof that the list was refreshed from it.
        XCTAssertTrue(app.staticTexts["iPhone, GhostShell"].waitForExistence(timeout: 10), app.debugDescription)
        let status = app.staticTexts["Passkey added."]
        XCTAssertTrue(status.exists, app.debugDescription)
        XCTAssertGreaterThan(status.frame.minY, add.frame.maxY, "The status line sits under the Add button")
        shot("10d-passkeys-added")
        let made = Array(try await passkeyCalls(excluding: ["passkey-options"]).dropFirst(before))
        XCTAssertEqual(made.compactMap { $0["route"] as? String }, ["api/passkeys/options", "api/passkeys"], "\(made)")
        XCTAssertEqual((made.first?["body"] as? [String: Any])?["origin"] as? String, address, "The options request names the address it was made at")
        let credential = made.last?["body"] as? [String: Any]
        XCTAssertEqual(credential?["id"] as? String, "c3R1Yi1uZXctY3JlZGVudGlhbA")
        let response = credential?["response"] as? [String: Any]
        XCTAssertEqual(response?["clientDataJSON"] as? String, "c3R1Yi1uZXctY2xpZW50LWRhdGE")
        XCTAssertEqual(response?["attestationObject"] as? String, "c3R1Yi1hdHRlc3RhdGlvbg")
    }

    /// The page always draws Add a passkey, and says under it why it cannot be used.
    func testAddAPasskeyIsOffWithAReasonWithoutPasskeySupport() throws {
        let app = launch()
        signIn(app)
        app.buttons["Account"].tap()
        app.buttons["Passkeys"].tap()
        XCTAssertTrue(app.staticTexts["MacBook Pro, Safari"].waitForExistence(timeout: 15), app.debugDescription)
        let add = app.buttons["Add a passkey"]
        XCTAssertTrue(add.exists, app.debugDescription)
        XCTAssertFalse(add.isEnabled, "A build with no passkey support cannot add one")
        let why = app.staticTexts["This app cannot use passkeys."]
        XCTAssertTrue(why.exists, app.debugDescription)
        XCTAssertGreaterThan(why.frame.minY, add.frame.maxY, "The reason sits under the button")
        XCTAssertFalse(app.staticTexts["Add a passkey from the page in a browser."].exists, "The page link is gone")
    }

    func testRemovingAPasskeyShowsThePagesStatus() throws {
        let app = launch()
        signIn(app)
        app.buttons["Account"].tap()
        app.buttons["Passkeys"].tap()
        XCTAssertTrue(app.staticTexts["MacBook Pro, Safari"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove the passkey'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Remove this passkey?"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Passkey removed."].waitForExistence(timeout: 10), app.debugDescription)
        shot("10e-passkeys-removed")
    }

    /// After a password sign-in the page offers a passkey once. The banner holds the offer, then a line saying it was added.
    func testThePasskeyOfferAfterAPasswordSignIn() async throws {
        let app = launch(passkeys: true)
        signIn(app)
        XCTAssertTrue(contains(app, "Skip the password next time.").waitForExistence(timeout: 10), "A password sign-in offers a passkey\n\(app.debugDescription)")
        let add = app.buttons["Add a passkey"], later = app.buttons["Not now"]
        for (name, element) in [("Add a passkey", add), ("Not now", later)] { assertTouchable(element, name) }
        shot("17d-passkey-offer")
        let before = try await passkeyCalls(excluding: ["passkey-options"]).count
        add.tap()
        XCTAssertTrue(contains(app, "Passkey added. It is listed under Passkeys.").waitForExistence(timeout: 10), app.debugDescription)
        shot("17e-passkey-offer-added")
        let made = Array(try await passkeyCalls(excluding: ["passkey-options"]).dropFirst(before))
        XCTAssertEqual(made.compactMap { $0["route"] as? String }, ["api/passkeys/options", "api/passkeys"], "\(made)")
        // The line goes by itself after a few seconds, and the offer does not come back this install.
        XCTAssertTrue(contains(app, "Passkey added. It is listed under Passkeys.").waitForNonExistence(timeout: 12), "The line goes by itself\n\(app.debugDescription)")
        XCTAssertFalse(add.exists, "The offer is made once")
    }

    func testNotNowPutsAwayThePasskeyOffer() throws {
        let app = launch(passkeys: true)
        signIn(app)
        XCTAssertTrue(contains(app, "Skip the password next time.").waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Not now"].tap()
        XCTAssertTrue(contains(app, "Skip the password next time.").waitForNonExistence(timeout: 5), "Not now puts the offer away")
    }

    // MARK: Files

    /// The last match is the live copy of a chat's contents, because a stale copy with old frames comes first.
    private func live(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label))
        return all.element(boundBy: max(all.count - 1, 0))
    }

    /// A link is a run inside a line of text. iOS 27 pads the line's frame by 16pt a side, so the end of the line is no longer on the link and the tap goes to the link itself.
    private func tapLink(_ app: XCUIApplication, line: String) {
        let text = live(app, line)
        clearOfTheBars(app, text)
        let link = text.links.firstMatch
        (link.exists ? link : text).coordinate(withNormalizedOffset: link.exists ? CGVector(dx: 0.5, dy: 0.5) : CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    private func contains(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func openFilesChat() -> XCUIApplication {
        let app = launch(stub: "files")
        signIn(app, expecting: "Read the notes against the screenshots")
        open(app, "Read the notes against the screenshots", expecting: "Here are two screenshots and the spec. Can you read them against the notes?")
        return app
    }

    /// Taps a file link once and waits for the panel, which is the one place with a Close file button.
    private func openFile(_ app: XCUIApplication, line: String, header: String, file: StaticString = #filePath, at: UInt = #line) {
        tapLink(app, line: line)
        XCTAssertTrue(app.buttons["Close file"].firstMatch.waitForExistence(timeout: 10), "\(line) did not open the panel\n\(app.debugDescription)", file: file, line: at)
        XCTAssertTrue(app.staticTexts[header].firstMatch.waitForExistence(timeout: 10), "The panel for \(line) does not name \(header)", file: file, line: at)
    }

    func testEachKindOfFileOpensFromItsLink() throws {
        let app = openFilesChat()
        shot("files-1-chat")

        openFile(app, line: "Notes: NOTES.md:14", header: "NOTES.md")
        XCTAssertTrue(contains(app, "The upload test fails about one run in five").waitForExistence(timeout: 10), "The markdown is rendered\n\(app.debugDescription)")
        for name in ["Edit file", "Show rendered", "Open in new tab", "Download", "Close file"] { assertTouchable(app.buttons[name].firstMatch, name) }
        XCTAssertFalse(canGoBack(app), "The panel draws its own strip over the chat's header, so there is no Back\n\(app.debugDescription)")
        shot("files-2-markdown")
        // The strip's X puts the panel away for the chat and Show file brings it back.
        app.buttons["Close panel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Show file"].firstMatch.waitForExistence(timeout: 5), "The strip's X leaves the panel for the chat\n\(app.debugDescription)")
        app.buttons["Show file"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Close file"].firstMatch.waitForExistence(timeout: 5), "Show file brings the panel back")
        app.buttons["Close file"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Show file"].firstMatch.waitForExistence(timeout: 5), "The head can bring the file back")

        openFile(app, line: "The server: server.js:42", header: "server.js")
        XCTAssertTrue(contains(app, "const RETRIES = 5;").waitForExistence(timeout: 10), "The text file shows its linked line\n\(app.debugDescription)")
        shot("files-3-text-line")
        app.buttons["Close file"].firstMatch.tap()

        openFile(app, line: "The checklist: report.pdf", header: "report.pdf")
        sleep(2)
        shot("files-4-pdf")
        app.buttons["Close file"].firstMatch.tap()

        openFile(app, line: "A short intro: intro.wav", header: "intro.wav")
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Pause'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "The clip has a play control")
        assertTouchable(play, "Play")
        XCTAssertTrue(contains(app, "1 of 2").waitForExistence(timeout: 10), "The clips are counted between Previous and Next\n\(app.debugDescription)")
        for name in ["Previous", "Next"] { assertTouchable(app.buttons[name].firstMatch, name) }
        shot("files-5-audio")
        app.buttons["Close file"].firstMatch.tap()

        openFile(app, line: "The bundle: archive.zip", header: "archive.zip")
        shot("files-6-binary")
        // A file the panel cannot show has Close file in its header and Download on its card.
        _ = app.buttons["Download"].firstMatch.waitForExistence(timeout: 10)
        let saves = app.buttons.matching(NSPredicate(format: "label == 'Download'")).allElementsBoundByIndex
        XCTAssertFalse(saves.isEmpty, "A file with no preview can be downloaded to Files")
        XCTAssertEqual(saves.count, 1, "Only the card offers Download for a file the panel cannot show")
        for save in saves { assertTouchable(save, "Download") }
        saves.last?.tap()
        // The panel's own header also says archive.zip, so the wait is for the system's Files sheet itself.
        let picker = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        XCTAssertTrue(picker.waitForExistence(timeout: 45), "Download opens the Files sheet\n\(app.debugDescription)")
        XCTAssertTrue(contains(app, "archive.zip").waitForExistence(timeout: 10), "The save sheet offers the file's own name\n\(app.debugDescription)")
        sleep(1)
        shot("files-6b-save-to-files")
        // The Files sheet has Cancel on iOS 27. Where it has none, a drag down from its top edge puts it away.
        if picker.buttons["Cancel"].exists {
            picker.buttons["Cancel"].tap()
        } else {
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
            top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        }
        XCTAssertTrue(picker.waitForNonExistence(timeout: 10), "The Files sheet goes away\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Close file"].firstMatch.waitForExistence(timeout: 10), "The panel is back under the sheet\n\(app.debugDescription)")
        app.buttons["Close file"].firstMatch.tap()

        tapLink(app, line: "An old log: gone.txt")
        XCTAssertTrue(app.staticTexts["There is no file at that path."].firstMatch.waitForExistence(timeout: 10), "A missing file says so\n\(app.debugDescription)")
        sleep(1)
        XCTAssertEqual(app.alerts.count, 0, "A missing file is a note in the panel, not an alert\n\(app.debugDescription)")
        shot("files-7-missing")
    }

    func testAFileCanBeEditedAndSaved() throws {
        let app = openFilesChat()
        openFile(app, line: "Notes: NOTES.md:14", header: "NOTES.md")
        app.buttons["Edit file"].firstMatch.tap()
        let editor = app.textViews["Edit NOTES.md"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Save"].firstMatch.isEnabled, "Save waits for a change")
        shot("files-8a-editor-unchanged")
        editor.tap()
        editor.typeText("Typed on the phone. ")
        XCTAssertTrue(app.buttons["Save"].firstMatch.isEnabled, "Save is on once the text changes")
        shot("files-8-editor")
        for name in ["Save", "Cancel"] { assertTouchable(app.buttons[name].firstMatch, name) }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard is up while typing")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Saved NOTES.md"].waitForExistence(timeout: 10), "Saving says so\n\(app.debugDescription)")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Saving puts the keyboard away")
        shot("files-9-saved")
    }

    func testPicturesOpenInTheViewer() throws {
        let app = openFilesChat()
        let tile = live(app, "View image 1 of 5, from browser")
        XCTAssertTrue(tile.waitForExistence(timeout: 10), app.debugDescription)
        tile.tap()
        XCTAssertTrue(app.buttons["Next image"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        shot("files-10-viewer")
        for name in ["Previous image", "Next image", "Open in new tab", "Close"] { assertTouchable(app.buttons[name].firstMatch, name) }
        XCTAssertFalse(canGoBack(app), "The viewer covers the chat's header, so it fills the screen")
        app.buttons["Next image"].firstMatch.tap()
        sleep(1)
        shot("files-11-viewer-next")
        // A swipe on a fitted picture steps to the next or the previous one, as the page's does.
        let count = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ of [0-9]+")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5), app.debugDescription)
        let place = count.label.split(separator: " ")
        let (at, total) = (Int(place[0]) ?? 0, place[2])
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["\(at + 1) of \(total)"].waitForExistence(timeout: 5), "A swipe left steps to the next picture\n\(app.debugDescription)")
        sleep(1)
        shot("files-12-viewer-swiped")
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["\(at) of \(total)"].waitForExistence(timeout: 5), "A swipe right steps back\n\(app.debugDescription)")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Next image"].firstMatch.exists, "Close puts the viewer away")
    }

    func testInlinePicturesDrawAndOpenInTheViewer() throws {
        let app = launch(stub: "files")
        signIn(app, expecting: "Show the upload flow")
        open(app, "Show the upload flow", expecting: "That is the whole flow.")
        let picture = app.buttons["Upload flow diagram"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 15), app.debugDescription)
        // A refused path falls back to a link once its load fails, and an https image is a link from the start.
        let refused = app.buttons["The old chart"]
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: refused)
        waitForExpectations(timeout: 15)
        XCTAssertFalse(app.buttons["Build badge"].exists, "An https image is never a picture button")
        XCTAssertTrue(contains(app, "The old chart").exists, "The refused picture stays as its text")
        XCTAssertTrue(contains(app, "Build badge").exists, "The https image stays as its text")
        assertThreadMargin(app, reply: "That is the whole flow.", user: "Can you show me the upload flow?")
        shot("files-13-inline-pictures")
        picture.tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Next image"].firstMatch.exists, "The viewer leaves out the refused picture")
        sleep(1)
        shot("files-14-inline-picture-viewer")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Close"].firstMatch.exists, "Close puts the viewer away")
    }

    // MARK: Widgets

    func testAWidgetsLongPressAndAskBar() throws {
        let app = launch()
        signIn(app)
        open(app, "Revenue by region", expecting: "Say the word and I will go further on any region.")
        XCTAssertTrue(app.buttons["Show Q4 by region"].firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        shot("widgets-1-chart")
        XCTAssertGreaterThan(app.webViews.count, 0, "The widget draws in a web view")
        // A long press on a word in the widget selects it and offers the system's callout with Copy. The press goes on the text, because a fixed point lands beside the heading on the wider phones.
        // The composer takes the foot of the screen, and an earlier test's send can push the widget above the bar, so bring the text into the open area first.
        let words = app.webViews.staticTexts["Pick one and I will carry on from there."].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 20), "The widget draws its text\n\(app.debugDescription)")
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Copy")).firstMatch
        // On iOS 27 in CI the first press sometimes selects nothing, so a press that brings no menu is made again.
        for _ in 0..<3 {
            for _ in 0..<6 {
                let y = words.frame.midY
                if y < app.frame.height * 0.2 { app.swipeDown() } else if y > app.frame.height * 0.7 { app.swipeUp() } else { break }
            }
            words.press(forDuration: 1.3)
            if copy.waitForExistence(timeout: 4) { break }
        }
        XCTAssertTrue(copy.exists, "A long press in a widget offers Copy\n\(app.debugDescription)")
        sleep(1)
        shot("widgets-2-long-press")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        back(app)

        open(app, "A widget that asks first", expecting: "Show me a widget that tries to send a message on its own.")
        let bar = app.descendants(matching: .any)["Request from the widget"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15), app.debugDescription)
        sleep(2)
        shot("widgets-3-ask")
        for name in ["Send", "Open link", "Cancel"] where app.buttons[name].firstMatch.exists { assertTouchable(app.buttons[name].firstMatch, name) }
        XCTAssertTrue(app.buttons["Send"].firstMatch.exists || app.buttons["Open link"].firstMatch.exists, "The ask bar has a confirm button")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(bar.waitForExistence(timeout: 2), "Cancel puts the ask bar away")
        shot("widgets-4-asked-and-cancelled")
    }

    // MARK: Groups

    private func rowStarting(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// The icon is named in capitals on a phone, so the name is matched without case.
    private func headingIcon(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Open the Release chat")).firstMatch
    }

    private func openGroupChat(_ app: XCUIApplication) {
        let icon = headingIcon(app)
        XCTAssertTrue(icon.waitForExistence(timeout: 5), "The heading's chat icon is a button\n\(app.debugDescription)")
        icon.tap()
        XCTAssertTrue(subSessions(app).waitForExistence(timeout: 15), "The group chat opens\n\(app.debugDescription)")
    }

    func testAGroupHeadingOpensItsChatFromTheIcon() throws {
        let app = launch(stub: "groups")
        signIn(app, expecting: "A session outside the group")
        assertTouchable(headingIcon(app), "The heading's chat icon")
        openGroupChat(app)
    }

    func testAGroupChatShowsItsChipsAndSubSessions() throws {
        let app = launch(stub: "groups")
        signIn(app, expecting: "A session outside the group")
        shot("groups-1-sidebar")
        openGroupChat(app)
        XCTAssertTrue(chatTitle(app, "Release").exists, "The head names the group\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["chat-meta"].firstMatch.label.hasPrefix("Group session"), app.debugDescription)
        sleep(2)
        // A long chat opens scrolled to its end, which once left it 16pt left. 16 and 17 are the thread inset and the card's padding.
        let title = app.staticTexts["Tidy the release scripts"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        shot("groups-2-group-chat")
        XCTAssertEqual(title.frame.minX, 16 + 17, accuracy: 1, "The card keeps the thread's margin: \(title.frame)\n\(app.debugDescription)")

        // The first Start is refused by the stub, which says so under the chip.
        XCTAssertTrue(app.buttons["Start session"].firstMatch.waitForExistence(timeout: 5), "A suggested task has Start session\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Dismiss"].firstMatch.exists)
        for name in ["Start session", "Dismiss"] { assertTouchable(app.buttons[name].firstMatch, name) }
        app.buttons["Start session"].firstMatch.tap()
        sleep(2)
        shot("groups-3-chip-start")

        subSessions(app).tap()
        let reply = app.buttons["Reply to Draft the release notes"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        shot("groups-4-sub-sessions")
        // The panel covers the chat, so the swipe from the left edge must not leave the whole group.
        swipeFromTheLeftEdge(app)
        sleep(1)
        XCTAssertTrue(reply.exists, "The swipe left the panel up\n\(app.debugDescription)")
        let details = app.buttons["Details of Draft the release notes"].firstMatch
        assertTouchable(reply, "Reply")
        assertTouchable(details, "Details")
        reply.tap()
        let box = app.textViews["Message to Draft the release notes"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Cancel"].firstMatch.exists, "The reply box has no Cancel, as on the page")
        assertTouchable(app.buttons["Send"].firstMatch, "Send")
        reply.tap()
        XCTAssertFalse(box.waitForExistence(timeout: 2), "Reply puts the reply box away")
        reply.tap()
        XCTAssertTrue(box.waitForExistence(timeout: 5), app.debugDescription)
        box.tap()
        box.typeText("Hello from the phone")
        shot("groups-5-reply-box")
        app.keyboards.buttons["return"].firstMatch.tap()
        XCTAssertTrue((box.value as? String)?.contains("\n") == true, "Return adds a newline\n\(box.value ?? "")")
        XCTAssertTrue(app.buttons["Send"].firstMatch.exists, "Send is the send route")
        shot("groups-6-after-return")
        app.buttons["Send"].firstMatch.tap()
        sleep(2)
        shot("groups-7-after-send")

        XCTAssertTrue(details.exists)
        details.tap()
        sleep(1)
        shot("groups-8-details")
    }

    // MARK: The account on a suggested task

    private func openChipChat(_ title: String) -> XCUIApplication {
        let app = launch(stub: "chip")
        signIn(app, expecting: title)
        open(app, title, expecting: "I have written it up as a task you can start from here.")
        return app
    }

    func testASuggestedTaskNamesItsAccountAndTakesAPick() throws {
        let app = openChipChat("Suggest a task on a named account")
        XCTAssertTrue(contains(app, "Starts on Second, chosen by this chip.").waitForExistence(timeout: 15), "The card names the account\n\(app.debugDescription)")
        XCTAssertTrue(contains(app, "Starts in ~/Projects/site on Opus 5.5 at High effort").waitForExistence(timeout: 5), "The card names the model and the effort\n\(app.debugDescription)")
        XCTAssertFalse(contains(app, "Suggested task from Desktop").exists, "A GhostShell chip does not say it is from Desktop")
        sleep(1)
        shot("chip-account-1-named")
        let change = app.buttons["Change account"].firstMatch
        for name in ["Start session", "Change account", "Dismiss"] { assertTouchable(app.buttons[name].firstMatch, name) }
        change.tap()
        let main = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Main'")).firstMatch
        XCTAssertTrue(main.waitForExistence(timeout: 5), "The menu lists the accounts\n\(app.debugDescription)")
        shot("chip-account-2-menu")
        main.tap()
        XCTAssertTrue(contains(app, "Starts on Main, picked here.").waitForExistence(timeout: 5), "The pick wins over the chip\n\(app.debugDescription)")
        sleep(1)
        shot("chip-account-3-picked")
    }

    func testASuggestedTaskOnASignedOutAccountCannotStart() throws {
        let app = openChipChat("Suggest a task on a signed out account")
        XCTAssertTrue(contains(app, "Third, chosen by this chip, is signed out.").waitForExistence(timeout: 15), "The card says the account is signed out\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Start session"].firstMatch.isEnabled, "Start session stays off")
        assertTouchable(app.buttons["Sign in to Third"].firstMatch, "Sign in to Third")
        sleep(1)
        shot("chip-account-4-signed-out")
    }

    func testASuggestedTaskFromDesktopSaysSo() throws {
        let app = openChipChat("Suggest a task from Desktop")
        XCTAssertTrue(contains(app, "Suggested task from Desktop").waitForExistence(timeout: 15), "The card says it is from Desktop\n\(app.debugDescription)")
        XCTAssertTrue(contains(app, "Starts in ~/Projects/site/.claude/worktrees/upload-retry on Opus 5.5 at Extra effort").waitForExistence(timeout: 5), "The long line is whole\n\(app.debugDescription)")
        sleep(1)
        shot("chip-desktop")
    }

    // MARK: The Chips page

    // `chipslist` holds five chips and is only read, and `chipserror` cannot list them. `chipsact` and `chipsempty` are changed, each by its one test.

    private func chipsApp(_ stub: String) -> XCUIApplication {
        let app = launch(stub: stub)
        signIn(app, expecting: "Suggest a task on a named account")
        return app
    }

    /// The tab is on screen and says how many chips wait.
    private func awaitChipsTab(_ app: XCUIApplication, waiting count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let says = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value == %@", "\(count) waiting"), object: app.buttons["Chips"])
        XCTAssertEqual(XCTWaiter().wait(for: [says], timeout: 20), .completed, "The Chips tab says \(count) waiting\n\(app.debugDescription)", file: file, line: line)
    }

    private func openChipsPage(_ app: XCUIApplication, waiting count: Int, file: StaticString = #filePath, line: UInt = #line) {
        awaitChipsTab(app, waiting: count, file: file, line: line)
        app.buttons["Chips"].tap()
    }

    /// The first button named `label` under the chip titled `title`, which is that chip's own, since every row has the same buttons.
    private func chipButton(_ app: XCUIApplication, _ label: String, under title: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let top = app.staticTexts[title].firstMatch.frame.maxY
        let buttons = app.buttons.matching(identifier: label)
        let index = (0..<buttons.count).first { buttons.element(boundBy: $0).frame.minY > top }
        XCTAssertNotNil(index, "\(title) has a \(label) button\n\(app.debugDescription)", file: file, line: line)
        return buttons.element(boundBy: index ?? 0)
    }

    func testTheChipsTabOpensThePageWithEveryChip() throws {
        let app = chipsApp("chipslist")
        awaitChipsTab(app, waiting: 5)
        assertTouchable(app.buttons["Chips"], "The Chips tab")
        sleep(1)
        shot("chips-1-tab")
        app.buttons["Chips"].tap()
        XCTAssertTrue(contains(app, "5 chips waiting").waitForExistence(timeout: 15), "The page says how many wait\n\(app.debugDescription)")
        XCTAssertTrue(contains(app, "Starts on Second, chosen by this chip.").waitForExistence(timeout: 15), "A row names its account\n\(app.debugDescription)")
        XCTAssertTrue(contains(app, "Third, chosen by this chip, is signed out.").exists, "A signed out account is said\n\(app.debugDescription)")
        XCTAssertTrue(contains(app, "Starts in ~/Projects/site").exists, "A row names its folder\n\(app.debugDescription)")
        for name in ["Start session", "Change account", "Dismiss", "Suggest a task on a named account"] { assertTouchable(app.buttons[name].firstMatch, name) }
        sleep(1)
        shot("chips-2-page")
        for _ in 0..<5 { app.swipeUp() }
        XCTAssertTrue(contains(app, "Chat no longer on this Mac").exists, "Chips whose chat is gone have a group\n\(app.debugDescription)")
        XCTAssertTrue(chipButton(app, "Start session", under: "Archive the upload logs").isHittable, "The last chip's buttons are reachable\n\(app.debugDescription)")
        sleep(1)
        shot("chips-3-gone")
        let heading = reveal(app, app.buttons["Suggest a task on a named account"])
        clearOfTheBars(app, heading)
        heading.tap()
        XCTAssertTrue(app.staticTexts["I have written it up as a task you can start from here."].firstMatch.waitForExistence(timeout: 20), "The group's heading opens its chat\n\(app.debugDescription)")
    }

    func testAChipWhoseChatIsGoneStartsAndDismissesAndTheCountFollows() throws {
        let app = chipsApp("chipsact")
        openChipsPage(app, waiting: 5)
        XCTAssertTrue(contains(app, "Starts on Second, chosen by this chip.").waitForExistence(timeout: 15), app.debugDescription)
        for (label, title, done, left) in [("Start session", "Remove the old upload script", "Started", 4), ("Dismiss", "Archive the upload logs", "Dismissed", 3)] {
            _ = reveal(app, app.staticTexts[title].firstMatch)
            let button = reveal(app, chipButton(app, label, under: title))
            clearOfTheBars(app, button)
            button.tap()
            XCTAssertTrue(contains(app, "\(done) “\(title)”.").waitForExistence(timeout: 10), "\(label) is said\n\(app.debugDescription)")
            XCTAssertTrue(app.staticTexts[title].firstMatch.waitForNonExistence(timeout: 10), "The settled chip leaves the page\n\(app.debugDescription)")
            XCTAssertTrue(contains(app, "\(left) chips waiting").waitForExistence(timeout: 10), "The page's count follows\n\(app.debugDescription)")
            // The toast sits over the last row's buttons, so the next press waits for it to go.
            XCTAssertTrue(contains(app, "\(done) “\(title)”.").waitForNonExistence(timeout: 20), "The toast goes by itself\n\(app.debugDescription)")
        }
        back(app)
        awaitChipsTab(app, waiting: 3)
    }

    func testTheChipsTabAndPageFollowTheCountWithoutReopening() async throws {
        let app = chipsApp("chipsempty")
        XCTAssertFalse(app.buttons["Chips"].waitForExistence(timeout: 4), "No tab while nothing waits\n\(app.debugDescription)")
        _ = try await get("/__mode?to=list", stub: "chipsempty")
        openChipsPage(app, waiting: 5)
        XCTAssertTrue(contains(app, "5 chips waiting").waitForExistence(timeout: 15), app.debugDescription)
        _ = try await get("/__mode?to=empty", stub: "chipsempty")
        XCTAssertTrue(contains(app, "No chips waiting.").waitForExistence(timeout: 20), "The open page empties\n\(app.debugDescription)")
        sleep(1)
        shot("chips-5-empty")
        back(app)
        XCTAssertTrue(app.buttons["Chips"].waitForNonExistence(timeout: 10), "The tab goes with the last chip\n\(app.debugDescription)")
    }

    func testTheChipsPageSaysWhenItCannotLoad() throws {
        let app = chipsApp("chipserror")
        openChipsPage(app, waiting: 5)
        XCTAssertTrue(contains(app, "Could not load chips: The stub is down.").waitForExistence(timeout: 15), "The page says why\n\(app.debugDescription)")
        assertTouchable(app.buttons["Try again"], "Try again")
        sleep(1)
        shot("chips-4-error")
    }

    // MARK: Routines and scheduled sessions

    // These sign in to the routines stub, which records each write and applies it to its own lists, so nothing real is made, run or deleted.

    private func routinesApp() -> XCUIApplication {
        let app = launch(stub: "routines")
        signIn(app, stub: "routines", expecting: "Draft the release notes")
        return app
    }

    /// The stub's record of every write, oldest first. A test reads the ones it made by method and path.
    private func writes(_ method: String, _ prefix: String) async throws -> [[String: Any]] {
        try await get("/__writes", stub: "routines").filter { $0["method"] as? String == method && ($0["pathname"] as? String)?.hasPrefix(prefix) == true }
    }

    private func body(_ write: [String: Any]?) -> [String: Any] { write?["body"] as? [String: Any] ?? [:] }

    /// Opens a screen from the list's footer, which is how a phone reaches Routines and Scheduled sessions.
    private func openFromFooter(_ app: XCUIApplication, _ item: String) {
        let link = app.buttons[item]
        XCTAssertTrue(link.waitForExistence(timeout: 10), "The footer has \(item)\n\(app.debugDescription)")
        assertTouchable(link, item)
        link.tap()
    }

    /// Clears a field and types a new value, because a phone has no select-all key.
    private func replace(_ field: XCUIElement, with text: String) {
        field.tap()
        let old = (field.value as? String) ?? ""
        if !old.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        field.typeText(text)
    }

    /// Scrolls down and then up until the element is on screen, for a list or form longer than the phone, whose off-screen rows are not in the tree.
    @discardableResult
    private func reveal(_ app: XCUIApplication, _ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        _ = element.waitForExistence(timeout: 3)
        var swiped = false
        // In a chat the header covers the top of the screen down to the thread, and a drag that starts on it scrolls nothing.
        func high() -> CGFloat {
            let thread = app.scrollViews["Messages"].firstMatch
            let top = thread.exists && thread.isHittable ? thread.frame.minY : headerBottom(app)
            return top.map { max(0.15, ($0 + 20) / app.frame.height) } ?? 0.15
        }
        // On a small phone the form's last buttons stay behind the keyboard at the bottom of the scroll, so drag the keyboard away first as a person would.
        let keys = app.keyboards.firstMatch
        if keys.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: high())).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.95)))
            _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keys)], timeout: 3)
            swiped = true
        }
        for down in [true, false] {
            for _ in 0..<8 {
                // The keyboard covers the bottom of the screen while a field is being typed in.
                let keyboard = app.keyboards.firstMatch
                var seen = app.frame
                if keyboard.exists { seen.size.height = keyboard.frame.minY - seen.minY }
                // In a chat the header and composer cover the screen above and below the thread.
                let thread = app.scrollViews["Messages"].firstMatch
                if thread.exists, thread.isHittable { seen = CGRect(x: seen.minX, y: thread.frame.minY, width: seen.width, height: min(seen.maxY, thread.frame.maxY) - thread.frame.minY) }
                // Whole frame in view: a tall text box showing only its top edge counts as hittable, and a tap at its centre misses.
                if element.exists, element.isHittable, seen.contains(element.frame) || element.frame.height > seen.height {
                    // A tap while the list still coasts from a swipe only stops the scroll, so wait for the frame to hold still.
                    for _ in 0..<10 where swiped {
                        let was = element.frame
                        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                        if element.frame == was { break }
                    }
                    return element
                }
                // Drag in the left margin and above the keyboard: a swipe at the centre lands on the prompt box on a small phone, and the box takes the scroll.
                let low = min(0.8, seen.maxY / app.frame.height - 0.05)
                let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: high())), bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: low))
                if down { bottom.press(forDuration: 0.05, thenDragTo: top) } else { top.press(forDuration: 0.05, thenDragTo: bottom) }
                swiped = true
            }
        }
        XCTFail("\(element) is not on screen\n\(app.debugDescription)", file: file, line: line)
        return element
    }

    /// Ends a single-line field's entry with its return key, which a form's own buttons do not need but the fields below the keyboard do.
    private func endEditing(_ app: XCUIApplication) {
        let key = app.keyboards.buttons["return"].firstMatch
        if key.exists { key.tap() }
    }

    private func waitForValue(_ element: XCUIElement, _ value: String) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)], timeout: 10) == .completed
    }

    private func pickMenu(_ app: XCUIApplication, _ button: XCUIElement, _ item: String) {
        reveal(app, button).tap()
        let entry = app.buttons[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "No \(item)\n\(app.debugDescription)")
        entry.tap()
    }

    func testRoutines() async throws {
        let app = routinesApp()
        shot("routines-1-sidebar")
        openFromFooter(app, "Routines")
        XCTAssertTrue(app.staticTexts["Nightly check"].waitForExistence(timeout: 10), app.debugDescription)
        shot("routines-2-list")
        for name in ["Run Nightly check now", "Actions for Nightly check", "New routine"] {
            assertTouchable(app.descendants(matching: .any)[name].firstMatch, name)
        }

        // The form's link goes back to the list, not to the sessions.
        app.buttons["New routine"].tap()
        app.buttons["Back to routines"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Nightly check"].waitForExistence(timeout: 10), app.debugDescription)

        // Make one. The folder starts as the server's home, not the phone's sandbox.
        app.buttons["New routine"].tap()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        let zoneHint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Five fields' AND label CONTAINS %@", "in the GhostShell server's time zone")).firstMatch
        XCTAssertTrue(zoneHint.exists, "The schedule hint names the server's time zone\n\(app.debugDescription)")
        focusByEdge(title, "Title")
        title.typeText("Phone check")
        endEditing(app)
        let cron = app.textFields["30 7 * * 1-5"]
        focusByEdge(reveal(app, cron), "Schedule")
        app.typeText("0 8 * * 1-5")
        endEditing(app)
        // The large title and the scroll settle after the keyboard goes; a shot taken at once caught them mid-move.
        try await Task.sleep(for: .milliseconds(1500))
        shot("routines-3-form-top")
        let folder = reveal(app, app.textFields["Folder"])
        XCTAssertTrue(waitForValue(folder, "/Users/me"), "The folder is the server's home, not the phone's: \(folder.value ?? "")\n\(app.debugDescription)")
        focusByEdge(folder, "Folder")
        endEditing(app)
        for (name, element) in [("Cancel", app.buttons["Cancel"]), ("Save", app.buttons["Save"])] { assertTouchable(element, name) }
        let own = reveal(app, app.buttons["GhostShell's own text"].firstMatch)
        shot("routines-4-form-bottom")
        XCTAssertTrue(own.isSelected, "A new routine starts on GhostShell's own text")
        assertTouchable(own, "Prompt kind: GhostShell's own text")
        assertTouchable(app.buttons["A prompt file"].firstMatch, "Prompt kind: A prompt file")
        for name in ["Model", "Effort", "Permission mode"] { assertTouchable(reveal(app, app.buttons[name].firstMatch), name) }
        // With prompt files on, the box sits under the Prompt heading and its radios, so it is named for its text.
        let prompt = app.textViews["Prompt text"]
        XCTAssertGreaterThanOrEqual(reveal(app, prompt).frame.height, 255, "The prompt box is at least 256pt tall, as the page has it")
        reveal(app, prompt).tap()
        prompt.typeText("Check the build")
        reveal(app, app.buttons["Save"]).tap()
        try await Task.sleep(for: .seconds(2))
        let made = try await writes("POST", "/api/routines").last
        XCTAssertNotNil(made, "Save posts the routine\n\(app.debugDescription)")
        reveal(app, app.staticTexts["Phone check"])
        shot("routines-5-after-save")
        XCTAssertEqual(body(made)["title"] as? String, "Phone check")
        XCTAssertEqual(body(made)["cron"] as? String, "0 8 * * 1-5")
        XCTAssertEqual(body(made)["cwd"] as? String, "/Users/me")
        XCTAssertEqual(body(made)["prompt"] as? String, "Check the build")

        // Run now, on the stub only. It goes before the switch, because scrolling down to that one takes the first routine's Run now off screen.
        reveal(app, app.buttons["Run Nightly check now"].firstMatch).tap()
        try await Task.sleep(for: .seconds(2))
        let ran = try await writes("POST", "/api/routines/").filter { ($0["pathname"] as? String)?.hasSuffix("/run") == true }
        XCTAssertEqual(ran.count, 1, "One tap runs one routine")
        XCTAssertEqual(ran.first?["pathname"] as? String, "/api/routines/nightly/run")
        shot("routines-6-after-run")

        // The switch.
        let sync = app.switches["Run Sync the docs on its schedule"]
        reveal(app, sync)
        // The switch is UIKit's own control, 31pt before iOS 26 and 28pt from it; a frame or content shape on it either leaves it that size or stops it taking taps.
        if #available(iOS 26, *) { XCTAssertGreaterThanOrEqual(sync.frame.height, 28) } else { XCTAssertGreaterThanOrEqual(sync.frame.height, 31) }
        sync.tap()
        try await Task.sleep(for: .seconds(1))
        let toggled = try await writes("POST", "/api/routines/sync/enabled").last
        XCTAssertEqual(body(toggled)["enabled"] as? Bool, false, "The switch pauses the routine")

        // Edit it. A slow runner can open the form after the Started note's 10 seconds, so only check Save sits above it when it is up; testScheduledSessions checks it for certain.
        pickMenu(app, app.buttons["Actions for Phone check"], "Edit")
        shot("routines-7-actions-menu-edit")
        let editTitle = app.textFields["Title"]
        XCTAssertTrue(editTitle.waitForExistence(timeout: 10), app.debugDescription)
        let ranNote = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Started \u{201C}")).firstMatch
        if ranNote.exists { shot("routines-7b-form-with-note") }
        replace(editTitle, with: "Phone check 2")
        endEditing(app)
        let formSave = reveal(app, app.buttons["Save"])
        if ranNote.exists { XCTAssertLessThanOrEqual(formSave.frame.maxY, ranNote.frame.minY, "Save sits above the note, not under it") }
        formSave.tap()
        XCTAssertTrue(app.staticTexts["Phone check 2"].waitForExistence(timeout: 10), app.debugDescription)
        let edited = try await writes("PATCH", "/api/routines/made-").last
        XCTAssertEqual(Set(body(edited).keys), ["title"], "An edit sends only what changed")
        XCTAssertEqual(body(edited)["title"] as? String, "Phone check 2")

        // Delete it from the edit form's own Delete, then another from the actions menu.
        pickMenu(app, app.buttons["Actions for Phone check 2"], "Edit")
        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 10))
        let remove = app.buttons["Delete"]
        reveal(app, remove)
        shot("routines-8-form-delete")
        assertTouchable(remove, "Delete")
        remove.tap()
        let confirm = app.buttons["Delete routine"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        shot("routines-9-delete-question")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Phone check 2"].waitForNonExistence(timeout: 10), "The deleted routine is gone")
        let deleted = try await writes("DELETE", "/api/routines/made-")
        XCTAssertEqual(deleted.count, 1)
    }

    func testARoutineShowsInItsProjectAboveWhatIsPinned() {
        let app = routinesApp()
        XCTAssertTrue(row(app, "Routines").exists, "Home has its Routines section")
        XCTAssertFalse(app.staticTexts["Site deploy"].exists, "the routine in the Website project is not on Home")
        shot("routine-projects-1-home")

        app.buttons["Projects"].tap()
        let website = app.buttons["Website"]
        XCTAssertTrue(website.waitForExistence(timeout: 5), "The projects sheet lists Website\n\(app.debugDescription)")
        XCTAssertEqual(website.value as? String, "2 sessions", "The Website project counts its group session and its routine once\n\(app.debugDescription)")
        assertTouchable(website, "Website")
        assertTouchable(app.buttons["Actions for Website"], "Actions for Website")
        shot("organise-projects-sheet")
        app.buttons["Actions for Website"].tap()
        for item in ["New group here", "Rename", "Delete project"] {
            XCTAssertTrue(app.buttons[item].firstMatch.waitForExistence(timeout: 5), "The project menu has \(item)\n\(app.debugDescription)")
        }
        shot("organise-project-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(website.waitForExistence(timeout: 5), "A tap off the menu leaves the sheet open")
        website.tap()
        XCTAssertTrue(website.waitForNonExistence(timeout: 5), "A pick closes the sheet\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Site deploy"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Nightly check"].exists, "Home's routine is not in the project")
        // The footer also has a Routines link, so the heading is the highest element with that name.
        let top = { (label: String) in app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex.map(\.frame.minY).min() ?? .infinity }
        XCTAssertLessThan(top("Routines"), top("Pinned"), "Routines sits above Pinned in a project, as on Home")
        shot("routine-projects-2-project")

        app.buttons["Projects"].tap()
        app.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["Nightly check"].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testRoutinesAndScheduledEmptyStates() throws {
        let app = launch(stub: "routinesEmpty")
        signIn(app, stub: "routinesEmpty", expecting: "Look at the failing build")
        openFromFooter(app, "Routines")
        XCTAssertTrue(app.staticTexts["No routines yet."].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertLessThan(app.staticTexts["No routines yet."].frame.minX, 40, "The empty state is left aligned, as the page has it")
        shot("routines-0-empty")
        for button in app.buttons.matching(NSPredicate(format: "label == 'New routine'")).allElementsBoundByIndex { assertTouchable(button, "New routine") }
        back(app)
        openFromFooter(app, "Scheduled")
        XCTAssertTrue(app.staticTexts["No scheduled sessions."].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertLessThan(app.staticTexts["No scheduled sessions."].frame.minX, 40, "The empty state is left aligned, as the page has it")
        shot("scheduled-0-empty")
        for button in app.buttons.matching(NSPredicate(format: "label == 'Schedule a session'")).allElementsBoundByIndex { assertTouchable(button, "Schedule a session") }
    }

    /// The footer's links take the page's spacing, so at the largest text size they have to give way and leave the Account button on screen.
    func testTheFooterKeepsTheAccountButtonAtTheLargestTextSize() throws {
        let app = launch(stub: "routinesEmpty", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        signIn(app, stub: "routinesEmpty", expecting: nil)
        let account = app.buttons["Account"]
        XCTAssertTrue(account.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["Scheduled"].exists, app.debugDescription)
        shot("footer-largest-text")
        XCTAssertLessThanOrEqual(account.frame.maxX, app.frame.maxX + 0.5, "The Account button is on screen: \(account.frame) in \(app.frame)")
        assertTouchable(account, "Account")
        XCTAssertTrue(account.isHittable, app.debugDescription)
    }

    func testScheduledSessions() async throws {
        let app = routinesApp()
        openFromFooter(app, "Scheduled")
        XCTAssertTrue(app.staticTexts["Quarterly review"].waitForExistence(timeout: 10), app.debugDescription)
        shot("scheduled-1-list")
        for name in ["Start now", "Actions for Quarterly review", "Schedule a session"] { assertTouchable(app.buttons[name].firstMatch, name) }
        assertTouchable(reveal(app, app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Started'")).firstMatch), "Started")
        app.swipeDown()

        // Make one.
        app.buttons["Schedule a session"].tap()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        focusByEdge(title, "Title")
        title.typeText("Phone session")
        endEditing(app)
        shot("scheduled-2-form-top")
        let folder = reveal(app, app.textFields["Folder"])
        XCTAssertTrue(waitForValue(folder, "/Users/me"), "The folder is the server's home, not the phone's: \(folder.value ?? "")\n\(app.debugDescription)")
        focusByEdge(folder, "Folder")
        endEditing(app)
        for (name, element) in [("Cancel", app.buttons["Cancel"]), ("Save", app.buttons["Save"]), ("Date and time", app.datePickers.firstMatch)] { assertTouchable(element, name) }
        let prompt = app.textViews["Prompt"]
        XCTAssertGreaterThanOrEqual(reveal(app, prompt).frame.height, 255, "The prompt box is at least 256pt tall, as the page has it")
        shot("scheduled-3-form-bottom")
        reveal(app, prompt).tap()
        prompt.typeText("Say hello")
        reveal(app, app.buttons["Save"]).tap()
        XCTAssertTrue(app.staticTexts["Phone session"].waitForExistence(timeout: 10), app.debugDescription)
        shot("scheduled-4-after-save")
        let made = try await writes("POST", "/api/scheduled").last
        XCTAssertEqual(body(made)["title"] as? String, "Phone session")
        XCTAssertEqual(body(made)["cwd"] as? String, "/Users/me")
        XCTAssertEqual(body(made)["prompt"] as? String, "Say hello")
        XCTAssertNotNil(body(made)["at"] as? String)

        // Start one now, on the stub only.
        reveal(app, app.buttons["Start now"].firstMatch).tap()
        let startedAt = Date()

        // Save takes a tap while the Started note shows. The note's 10 seconds count from the Start now tap, so a slow runner can open the form after it has gone, and then only the tap is checked.
        let startedNote = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Started \u{201C}")).firstMatch
        pickMenu(app, app.buttons["Actions for Phone session"], "Edit")
        let formTitle = app.textFields["Title"]
        XCTAssertTrue(formTitle.waitForExistence(timeout: 10), app.debugDescription)
        let formSave = reveal(app, app.buttons["Save"])
        if startedNote.exists {
            shot("scheduled-3b-form-with-note")
            XCTAssertLessThanOrEqual(formSave.frame.maxY, startedNote.frame.minY, "Save sits above the note, not under it")
        }
        formSave.tap()
        XCTAssertTrue(formTitle.waitForNonExistence(timeout: 5), "Save took the tap and left the form\n\(app.debugDescription)")
        let noteLeft = 12 - Date().timeIntervalSince(startedAt)
        XCTAssertTrue(startedNote.waitForNonExistence(timeout: max(noteLeft, 1)), "The Started note is gone about 11 seconds after Start now\n\(app.debugDescription)")
        let started = try await writes("POST", "/api/scheduled/").filter { ($0["pathname"] as? String)?.hasSuffix("/start") == true }
        XCTAssertEqual(started.count, 1, "One tap starts one session")

        // Edit it.
        pickMenu(app, app.buttons["Actions for Phone session"], "Edit")
        let editTitle = app.textFields["Title"]
        XCTAssertTrue(editTitle.waitForExistence(timeout: 10), app.debugDescription)
        replace(editTitle, with: "Phone session 2")
        endEditing(app)
        reveal(app, app.buttons["Save"]).tap()
        XCTAssertTrue(app.staticTexts["Phone session 2"].waitForExistence(timeout: 10), app.debugDescription)
        let edited = try await writes("PATCH", "/api/scheduled/made-").last
        XCTAssertEqual(Set(body(edited).keys), ["title"], "An edit sends only what changed")

        // Delete one from the actions menu.
        pickMenu(app, app.buttons["Actions for Phone session 2"], "Delete")
        let confirm = app.buttons["Delete scheduled session"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        shot("scheduled-5-delete-question")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Phone session 2"].waitForNonExistence(timeout: 10), "The deleted session is gone")
        let deleted = try await writes("DELETE", "/api/scheduled/made-")
        XCTAssertEqual(deleted.count, 1)

        // The form's own Delete, on a pending session.
        pickMenu(app, app.buttons["Actions for Quarterly review"], "Edit")
        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 10))
        let remove = app.buttons["Delete"]
        reveal(app, remove)
        shot("scheduled-6-form-delete")
        assertTouchable(remove, "Delete")
    }

    // MARK: Organising sessions

    // These sign in to the scratch server, which holds eight seeded sessions. Each test works on sessions of its own, because the server keeps what a test did.

    /// The seeded scratch server. `stub` names another one with the same seed, for a test whose shots must not see what the others changed.
    private func organiseApp(_ stub: String = "organise") -> XCUIApplication {
        let app = launch(stub: stub)
        signIn(app, stub: stub)
        return app
    }

    /// A long press on a row, then one item of its menu.
    private func menu(_ app: XCUIApplication, _ title: String, _ items: String...) {
        let line = reveal(app, rowStarting(app, title))
        // A row can be hittable while the footer covers its middle, so it is scrolled up until it clears the bar.
        for _ in 0..<3 where line.frame.midY > app.frame.height - 110 { app.swipeUp() }
        clearOfTheBars(app, line)
        line.press(forDuration: 1.0)
        for item in items {
            let entry = app.buttons[item].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 5), "No \(item) in the menu of \(title)\n\(app.debugDescription)")
            entry.tap()
        }
    }

    private func heading(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", name)).firstMatch
    }

    /// The page's inline name form: the row or heading becomes a field with its text selected, and Return saves.
    private func name(_ app: XCUIApplication, as text: String, prompt: String = "Name", shot named: String? = nil) {
        let field = app.textFields[prompt]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The row has a field named \(prompt)\n\(app.debugDescription)")
        let sheetBar = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Rename' OR identifier BEGINSWITH 'New group'"))
        XCTAssertTrue(sheetBar.count == 0 && !app.buttons["Save"].exists, "No name sheet opens\n\(app.debugDescription)")
        if let named { shot(named) }
        field.typeText(text + "\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "The field closes once the name is saved\n\(app.debugDescription)")
    }

    /// The + menu's New group.
    private func newGroup(_ app: XCUIApplication) {
        let plus = app.buttons["New session or group"]
        XCTAssertTrue(plus.waitForExistence(timeout: 10), app.debugDescription)
        plus.tap()
        let item = app.buttons["New group"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The + menu offers New group\n\(app.debugDescription)")
        item.tap()
    }

    func testOrganiseASessionFromItsMenu() throws {
        let app = organiseApp()
        shot("organise-1-list")
        assertTouchable(app.buttons["New session or group"], "New session or group")

        // Rename.
        menu(app, "Plan the release notes", "Rename")
        name(app, as: "Release plan", prompt: "Title", shot: "organise-inline-rename")
        XCTAssertTrue(rowStarting(app, "Release plan").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(rowStarting(app, "Plan the release notes").exists)

        // New group, then Move to it.
        newGroup(app)
        let section = app.descendants(matching: .any).matching(NSPredicate(format: "label IN[c] %@", ["Ungrouped", "Terminal and other"])).firstMatch
        XCTAssertTrue(app.textFields["New group"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(app.textFields["New group"].frame.maxY, section.frame.minY, "On Home the field stays above the first section\n\(app.debugDescription)")
        name(app, as: "Sprint nine", prompt: "New group", shot: "organise-inline-new-group")
        let group = heading(app, "Sprint nine")
        XCTAssertTrue(group.waitForExistence(timeout: 10), "The new group has a heading\n\(app.debugDescription)")
        menu(app, "Review the sign-in change", "Move to", "Sprint nine")
        let moved = rowStarting(app, "Review the sign-in change")
        XCTAssertTrue(moved.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(moved.frame.minY, heading(app, "Sprint nine").frame.minY, "The session sits under the group's heading")
        shot("organise-2-moved")

        // Nest under.
        menu(app, "Tidy the settings page", "Nest under", "Fix the flaky upload test")
        let child = app.staticTexts["Tidy the settings page"], parent = app.staticTexts["Fix the flaky upload test"]
        XCTAssertTrue(child.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertGreaterThan(child.frame.minX, parent.frame.minX, "The nested session is indented under its parent")
        shot("organise-3-nested")

        // Pin, which the page does through Move to.
        menu(app, "Add dark mode to the chart", "Move to", "Pinned")
        // The menu can leave the list scrolled down, and the Pinned section is at its top.
        let pinned = heading(app, "Pinned")
        for _ in 0..<4 where !pinned.waitForExistence(timeout: 3) { app.swipeDown() }
        XCTAssertTrue(pinned.waitForExistence(timeout: 5), "A pinned session makes the Pinned section\n\(app.debugDescription)")
        shot("organise-4-pinned")
        menu(app, "Add dark mode to the chart", "Move to", "Sprint nine")
        XCTAssertTrue(heading(app, "Pinned").waitForNonExistence(timeout: 10))

        // Archive.
        menu(app, "Investigate slow startup", "Archive")
        XCTAssertTrue(rowStarting(app, "Investigate slow startup").waitForNonExistence(timeout: 10), "An archived session leaves the list")
        shot("organise-5-archived")
    }

    /// No test can hold a drag over a row, so a Debug hook puts the list into each state of one, on the drag stub's sidebar.
    func testTheListUnderADrag() throws {
        let folder = "/tmp/gs-iphone-drag-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let app = launch(stub: "drag", attachDir: folder)
        signIn(app, stub: "drag", expecting: "Pinned checklist")
        func carry(_ request: String) throws { try request.write(toFile: folder + "/drag.txt", atomically: true, encoding: .utf8) }
        let nestHere = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Nest here'")).firstMatch
        let dropHere = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Drop here'")).firstMatch
        let cantNest = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Can't nest")).firstMatch
        let moveStrip = app.staticTexts["Move to"].firstMatch
        // Only "Write the changelog" is running a turn here.
        let clock = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+m [0-9]{2}s")).firstMatch

        try carry("1 nest")
        XCTAssertTrue(nestHere.waitForExistence(timeout: 10), app.debugDescription)
        shot("16-drag-nest")
        clearOfTheBars(app, reveal(app, rowStarting(app, "Write the changelog")))
        XCTAssertTrue(clock.waitForExistence(timeout: 10), app.debugDescription)

        try carry("2 cant-nest")
        XCTAssertTrue(cantNest.waitForExistence(timeout: 10), app.debugDescription)
        clearOfTheBars(app, reveal(app, rowStarting(app, "Write the changelog")))
        XCTAssertFalse(clock.exists, "The label takes the clock's place\n\(app.debugDescription)")
        shot("16-drag-cant-nest")

        // A carried group puts the Move strip over the header.
        try carry("3 group-slot")
        XCTAssertTrue(moveStrip.waitForExistence(timeout: 10), app.debugDescription)
        clearOfTheBars(app, reveal(app, rowStarting(app, "Answer the open tickets")))
        shot("16-drag-group-slot")

        try carry("4 section")
        XCTAssertTrue(moveStrip.waitForNonExistence(timeout: 10), app.debugDescription)
        clearOfTheBars(app, reveal(app, rowStarting(app, "Answer the open tickets")))
        shot("16-drag-section-ring")

        try carry("5 drop-here")
        clearOfTheBars(app, reveal(app, dropHere))
        shot("16-drag-drop-here")

        try carry("6 none")
        XCTAssertTrue(dropHere.waitForNonExistence(timeout: 10), "The hint goes with the drag\n\(app.debugDescription)")
    }

    // MARK: Real drags

    func testAFingerDragNestsASessionUnderAnotherRow() async throws {
        let (app, folder) = try dragApp()
        let since = try await layoutCalls().count
        shot("593-a-before")
        let released = drag(rowStarting(app, "Answer the open tickets"), to: middle(of: rowStarting(app, "Write the changelog")))
        try await expectDrop(app, folder, "593-a", route: "nest", [#""id":"sup-1""#, #""parent":"rel-2""#], since: since, released: released)
    }

    func testAFingerDragMovesASessionOntoAGroupHeading() async throws {
        let (app, folder) = try dragApp()
        let since = try await layoutCalls().count
        shot("593-b-before")
        let released = drag(rowStarting(app, "Write the changelog"), to: middle(of: heading(app, "Support")))
        try await expectDrop(app, folder, "593-b", route: "move", [#""id":"rel-2""#, #""group":"g5""#], since: since, released: released)
    }

    func testAFingerDragPutsAGroupBesideAnotherGroup() async throws {
        let (app, folder) = try dragApp()
        let since = try await layoutCalls().count
        shot("593-c-before")
        // Low on the heading, so the group lands below it.
        let below = heading(app, "Support").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let released = drag(heading(app, "Release"), to: below)
        try await expectDrop(app, folder, "593-c", route: "group/order", [#""id":"g1""#, #""after":"g5""#], since: since, released: released)
    }

    func testAFingerDragPutsAGroupAboveAnotherGroup() async throws {
        let (app, folder) = try dragApp()
        let since = try await layoutCalls().count
        shot("593-g-before")
        // High on the heading, so the group lands above it.
        let above = heading(app, "Release").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let released = drag(heading(app, "Support"), to: above)
        try await expectDrop(app, folder, "593-g", route: "group/order", [#""id":"g5""#, #""before":"g1""#], since: since, released: released)
    }

    func testAFingerDragMovesAGroupOntoAMoveToChip() async throws {
        let (app, folder) = try dragApp()
        // The strip only shows mid-drag, when nothing can be read, so the Debug hook shows it first to find the chip.
        try "1 group-slot".write(toFile: folder + "/drag.txt", atomically: true, encoding: .utf8)
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Move to Website'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), app.debugDescription)
        let spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: chip.frame.midX, dy: chip.frame.midY))
        try "2 none".write(toFile: folder + "/drag.txt", atomically: true, encoding: .utf8)
        XCTAssertTrue(chip.waitForNonExistence(timeout: 10), app.debugDescription)
        let since = try await layoutCalls().count
        shot("593-d-before")
        let released = drag(heading(app, "Support"), to: spot)
        try await expectDrop(app, folder, "593-d", route: "group/move", [#""id":"g5""#, #""project":"p1""#], since: since, released: released)
    }

    func testAFingerDragLetGoOnNothingClearsItsHints() async throws {
        let (app, folder) = try dragApp()
        let since = try await layoutCalls().count
        shot("593-e-before")
        // The footer takes no drop. A cold Simulator can start the system drag only once the finger is already there, so that try proves nothing and goes again.
        var released: TimeInterval = 0
        for _ in 0..<3 {
            let heard = dragLog(folder).count
            released = drag(heading(app, "Release"), to: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.935)))
            if dragLog(folder).dropFirst(heard).contains(" over ") { break }
        }
        let strip = app.staticTexts["Move to"].firstMatch
        let soon = strip.waitForNonExistence(timeout: 3)
        let soonAt = ProcessInfo.processInfo.systemUptime
        shot("593-e-after-3s")
        // The fades have no element to read, and they go when the app hears the drag end.
        let ended = dragLog(folder).split(separator: "\n").last { $0.hasSuffix(" end") }.flatMap { TimeInterval($0.prefix { $0 != " " }) }
        let sent = Array(try await layoutCalls().dropFirst(since))
        let saw = seen(app, folder, "593-e", sent, released)
        XCTAssertTrue(dragLog(folder).contains(" over "), "No drag moved over the list, so the strip was not tested. \(saw)")
        XCTAssertTrue(soon, "The Move strip is still up at \(String(format: "%.1f", soonAt)). \(saw)")
        XCTAssertTrue(ended.map { $0 < released + 3 } ?? false, "The drag had not ended within 3s of the release. \(saw)")
        XCTAssertEqual(sent, [], "A drop on nothing sends nothing. \(saw)")
    }

    /// A long press that only opens a menu lifts the row too, so the layer that takes drops must be gone once the menu is closed.
    func testALongPressThatOnlyOpensAMenuLeavesTheListTappable() async throws {
        let (app, folder) = try dragApp()
        rowStarting(app, "Answer the open tickets").press(forDuration: 1.0)
        let item = app.buttons["Archive"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 10), app.debugDescription)
        // A tap on a group's name opens its session, which it can't if a drop layer is left over the list.
        heading(app, "Support").tap()
        let opened = app.staticTexts["Group session"].waitForExistence(timeout: 5)
        shot("593-f-after-tap")
        let saw = seen(app, folder, "593-f", [], ProcessInfo.processInfo.systemUptime)
        XCTAssertTrue(opened, "The tap after the menu did not open Support's session. \(saw)")
    }

    /// The drag stub's list with finger drags left on, and the folder the app logs each drag in.
    private func dragApp() throws -> (XCUIApplication, String) {
        let folder = "/tmp/gs-iphone-live-drag-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let app = launch(stub: "drag", attachDir: folder, liveDrags: true)
        signIn(app, stub: "drag", expecting: "Pinned checklist")
        XCTAssertTrue(app.staticTexts["Answer the open tickets"].waitForExistence(timeout: 10), app.debugDescription)
        return (app, folder)
    }

    private func middle(of element: XCUIElement) -> XCUICoordinate { element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }

    /// A short press, so the finger moves before the menu is fully open, then a slow drag and a hold for the target to hear of it. Returns when the gesture was over.
    private func drag(_ from: XCUIElement, to: XCUICoordinate) -> TimeInterval {
        XCTAssertTrue(from.waitForExistence(timeout: 10))
        from.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.6, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 1.5)
        return ProcessInfo.processInfo.systemUptime
    }

    /// The layout changes the drag stub has been sent, each `route body`.
    private func layoutCalls() async throws -> [String] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: (env["GS_ADDRESS_DRAG"] ?? address) + "/__calls")!)
        return (try JSONSerialization.jsonObject(with: data) as? [String] ?? []).filter { $0.hasPrefix("/api/layout/") }
    }

    private func dragLog(_ folder: String) -> String { (try? String(contentsOfFile: folder + "/drag-log.txt", encoding: .utf8)) ?? "" }

    /// What the test saw of a drag, on one line for the failure and then the element tree. It is kept beside the shots too, so a pass shows it.
    private func seen(_ app: XCUIApplication, _ folder: String, _ name: String, _ sent: [String], _ released: TimeInterval) -> String {
        let line = "Stub got: \(sent). Move strip up: \(app.staticTexts["Move to"].exists). Gesture over at \(String(format: "%.1f", released)). App heard: \(dragLog(folder).replacingOccurrences(of: "\n", with: " | "))"
        if let out = env["GS_SHOTDIR"] { try? line.write(toFile: "\(out)/\(name)-\(device)-\(appearance).txt", atomically: true, encoding: .utf8) }
        return "\(line)\n\(app.debugDescription)"
    }

    /// Waits for the change a drop sends, then fails with what the test saw.
    private func expectDrop(_ app: XCUIApplication, _ folder: String, _ name: String, route: String, _ fields: [String], since: Int, released: TimeInterval) async throws {
        var sent: [String] = []
        for _ in 0..<20 {
            sent = Array(try await layoutCalls().dropFirst(since))
            if !sent.isEmpty { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        shot("\(name)-after")
        let saw = seen(app, folder, name, sent, released)
        XCTAssertTrue(sent.contains { call in call.hasPrefix("/api/layout/\(route) ") && fields.allSatisfy { call.contains($0) } }, "No \(route) with \(fields). \(saw)")
    }

    /// The Debug hook stages one project over another in the sheet, then lets it go there.
    func testOrderProjectsInTheirSheet() throws {
        let folder = "/tmp/gs-iphone-project-drag-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let app = launch(stub: "drag", attachDir: folder)
        signIn(app, stub: "drag", expecting: "Pinned checklist")
        func carry(_ request: String) throws { try request.write(toFile: folder + "/drag.txt", atomically: true, encoding: .utf8) }
        let website = app.buttons["Website"], docs = app.buttons["Docs"]
        // Waits, because the new order comes with the next list.
        func expect(_ top: XCUIElement, above bottom: XCUIElement, _ message: String) {
            for _ in 0..<30 {
                if top.frame.minY < bottom.frame.minY { break }
                usleep(300_000)
            }
            XCTAssertLessThan(top.frame.minY, bottom.frame.minY, "\(message)\n\(app.debugDescription)")
        }
        // The dots are tapped outright, because `isHittable` can say no for a button in a panel's scroll view.
        func moveDown() {
            app.buttons["Actions for Docs"].tap()
            let item = app.buttons["Move down"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "No Move down\n\(app.debugDescription)")
            item.tap()
        }

        app.buttons["Projects"].tap()
        XCTAssertTrue(docs.waitForExistence(timeout: 10), app.debugDescription)
        expect(website, above: docs, "The stub lists Website first")
        try carry("1 project-slot")
        // The fade and the line have no element to wait on.
        sleep(2)
        shot("16-drag-project-slot")

        try carry("2 project-drop")
        expect(docs, above: website, "The drop puts Docs before Website")

        // The menu still orders them, and two steps down leave the stub in the order the other tests expect.
        moveDown()
        expect(website, above: docs, "Move down puts Docs below Website")
        moveDown()
        expect(app.buttons["Empty"], above: docs, "Move down puts Docs below Empty")
    }

    func testANewGroupInAProjectOpensItsFieldUnderTheGroups() throws {
        let app = launch(stub: "drag")
        signIn(app, stub: "drag", expecting: "Pinned checklist")
        pickProject(app, "Website")
        XCTAssertTrue(app.staticTexts["Redo the landing page"].waitForExistence(timeout: 10), app.debugDescription)
        newGroup(app)
        let field = app.textFields["New group"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "New group opens a name field\n\(app.debugDescription)")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
        shot("organise-project-new-group")
        XCTAssertGreaterThan(field.frame.minY, heading(app, "Site").frame.maxY, "The field sits under the project's groups, as on the page\n\(app.debugDescription)")
        XCTAssertTrue(field.isHittable, "The field is in view above the keyboard\n\(app.debugDescription)")
        // An empty name cancels, so the stub is sent nothing.
        field.typeText("\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), app.debugDescription)
    }

    func testOrganiseGroupsFromTheirHeadings() throws {
        let app = organiseApp()
        for text in ["Heading one", "Heading two"] {
            newGroup(app)
            name(app, as: text, prompt: "New group")
            XCTAssertTrue(heading(app, text).waitForExistence(timeout: 10), app.debugDescription)
        }
        shot("organise-groups-1-two-groups")

        // Rename, from the long-press menu.
        heading(app, "Heading one").press(forDuration: 1.0)
        let rename = app.buttons["Rename"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "A heading's long press opens its menu\n\(app.debugDescription)")
        shot("organise-groups-2-heading-menu")
        rename.tap()
        name(app, as: "Heading uno", shot: "organise-groups-2b-heading-rename")
        XCTAssertTrue(heading(app, "Heading uno").waitForExistence(timeout: 10), app.debugDescription)

        // Move down: the first group goes below the second.
        let before = heading(app, "Heading two").frame.minY
        heading(app, "Heading uno").press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Move down"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Move down"].firstMatch.tap()
        let uno = heading(app, "Heading uno")
        for _ in 0..<20 where uno.frame.minY < heading(app, "Heading two").frame.minY { usleep(300_000) }
        XCTAssertGreaterThan(uno.frame.minY, heading(app, "Heading two").frame.minY, "Move down puts the group below the next one")
        XCTAssertNotEqual(heading(app, "Heading two").frame.minY, before)
        shot("organise-groups-3-moved-down")

        // Delete, with the question.
        uno.press(forDuration: 1.0)
        let remove = app.buttons["Delete group"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription)
        remove.tap()
        let confirm = app.buttons["Delete group"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        shot("organise-groups-4-delete-question")
        confirm.tap()
        XCTAssertTrue(heading(app, "Heading uno").waitForNonExistence(timeout: 10), "The deleted group is gone")
        XCTAssertTrue(heading(app, "Heading two").exists)
    }

    func testAGroupHeadingHasItsNameNewSessionMoreAndChevron() throws {
        let app = organiseApp()
        newGroup(app)
        name(app, as: "Heading three", prompt: "New group")
        XCTAssertTrue(heading(app, "Heading three").waitForExistence(timeout: 10), app.debugDescription)
        let start = app.buttons["New session in Heading three"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10), "A group heading has New session in the group\n\(app.debugDescription)")
        for button in ["Open the Heading three chat", "New session in Heading three", "Actions for Heading three", "Fold Heading three"] {
            assertTouchable(app.buttons.matching(NSPredicate(format: "label ==[c] %@", button)).firstMatch, button)
        }
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Open the Heading three chat")).count, 1, "The heading has one chat button")
        shot("organise-groups-heading-buttons")
        app.buttons["Actions for Heading three"].firstMatch.tap()
        for item in ["Rename", "New session", "Delete group"] {
            XCTAssertTrue(app.buttons[item].firstMatch.waitForExistence(timeout: 5), "The group's more menu has \(item)\n\(app.debugDescription)")
        }
        shot("organise-groups-heading-more-menu")
        app.buttons["New session"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Start outside Heading three"].firstMatch.waitForExistence(timeout: 10), "The menu opens the new session screen in the group\n\(app.debugDescription)")
        back(app)
        start.tap()
        XCTAssertTrue(app.buttons["Start outside Heading three"].firstMatch.waitForExistence(timeout: 10), "New session in a group names the group\n\(app.debugDescription)")
        back(app)

        // The group goes again, so the later tests see the list they were written for.
        let more = app.buttons["Actions for Heading three"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription)
        more.tap()
        app.buttons["Delete group"].firstMatch.tap()
        let confirm = app.buttons["Delete group"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(heading(app, "Heading three").waitForNonExistence(timeout: 10), "The group is deleted")
    }

    func testAnArchiveSaysSoWithAnUndoThatPutsTheSessionBack() throws {
        let app = organiseApp()
        menu(app, "Investigate slow startup", "Archive")
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "An archive offers Undo\n\(app.debugDescription)")
        XCTAssertEqual(app.alerts.count, 0, "The note is a toast, not an alert")
        shot("organise-toast-undo")
        undo.tap()
        XCTAssertTrue(rowStarting(app, "Investigate slow startup").waitForExistence(timeout: 10), "Undo puts the session back\n\(app.debugDescription)")
    }

    func testThePinnedHeadingOpensItsChatAndStartsAPinnedSession() throws {
        let app = organiseApp("organisepin")
        menu(app, "Add dark mode to the chart", "Move to", "Pinned")
        XCTAssertTrue(heading(app, "Pinned").waitForExistence(timeout: 10), app.debugDescription)
        for button in ["Open the Pinned chat", "New session in Pinned", "Fold Pinned"] {
            let found = app.buttons.matching(NSPredicate(format: "label ==[c] %@", button)).firstMatch
            XCTAssertTrue(found.waitForExistence(timeout: 5), "The Pinned heading has \(button)\n\(app.debugDescription)")
            assertTouchable(found, button)
        }
        XCTAssertFalse(app.buttons["Actions for Pinned"].exists, "Pinned has no menu, as on the page")
        let chat = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Open the Pinned chat")).firstMatch
        XCTAssertEqual(chat.value as? String, "1 session", "Pinned holds the one session pinned above\n\(app.debugDescription)")
        app.buttons["New session in Pinned"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Start without pinning"].firstMatch.waitForExistence(timeout: 10), "New session in Pinned starts a pinned session\n\(app.debugDescription)")
        focusByEdge(message(app), "Message")
        message(app).typeText("Start from the pin")
        let start = app.buttons["Send"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5), app.debugDescription)
        start.tap()
        XCTAssertTrue(app.buttons["Start without pinning"].firstMatch.waitForNonExistence(timeout: 20), "The chat opens once the session starts\n\(app.debugDescription)")
        // The list is back once the chat is left, and the new session counts under Pinned, so a failed pin would leave it at 1.
        for _ in 0..<3 where !chat.waitForExistence(timeout: 3) { back(app) }
        XCTAssertTrue(chat.exists, "Back returns to the list\n\(app.debugDescription)")
        for _ in 0..<20 where chat.value as? String != "2 sessions" { usleep(500_000) }
        XCTAssertEqual(chat.value as? String, "2 sessions", "The new session landed under Pinned\n\(app.debugDescription)")
        XCTAssertTrue(rowStarting(app, "Start from the pin").waitForExistence(timeout: 5), "The new session has a row\n\(app.debugDescription)")
    }

    func testANewParentFromASelectionAndANewSessionUnderAFamily() throws {
        let app = organiseApp("organiseFamily")
        menu(app, "Write the migration guide", "Select")
        reveal(app, rowStarting(app, "Check the nightly build")).tap()
        XCTAssertTrue(app.staticTexts["2 selected"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Move"].tap()
        let item = app.buttons["New parent session"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "A selection of several offers New parent session\n\(app.debugDescription)")
        item.tap()
        let field = app.textFields.matching(NSPredicate(format: "label CONTAINS[c] 'parent'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The parent form has a title field\n\(app.debugDescription)")
        shot("organise-parent-form")
        // The form starts with a suggested title, which is cleared first.
        let suggested = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: suggested.count) + "Release work\n")
        XCTAssertTrue(rowStarting(app, "Release work").waitForExistence(timeout: 10), "The new parent has a row\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 10), "The new parent offers Undo\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["New session under Release work"].firstMatch.waitForExistence(timeout: 10), "A family row can start a session under it\n\(app.debugDescription)")
        shot("organise-family-new-session")
    }

    func testTheRowMoreMenuRenamesInline() throws {
        let app = organiseApp()
        // Edit mode archives the nightly build row earlier in the same run, and a pinned row stays on screen.
        let more = reveal(app, app.buttons["Actions for Add dark mode to the chart"])
        assertTouchable(more, "Actions for Add dark mode to the chart")
        more.tap()
        let rename = app.buttons["Rename"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "The row's menu has the long press's items\n\(app.debugDescription)")
        shot("organise-row-more-menu")
        rename.tap()
        name(app, as: "Dark mode chart", prompt: "Title", shot: "organise-row-more-inline-rename")
        XCTAssertTrue(rowStarting(app, "Dark mode chart").waitForExistence(timeout: 10), app.debugDescription)
    }

    func testTheTopBarAndFooterMenusAndSearch() throws {
        let app = organiseApp("organiseMenus")
        let plus = app.buttons["New session or group"]
        XCTAssertTrue(plus.waitForExistence(timeout: 10), app.debugDescription)
        plus.tap()
        XCTAssertTrue(app.buttons["New session"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["New session in Home"].firstMatch.exists, "The plus menu starts a session in the home folder too\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["New group"].firstMatch.exists)
        shot("organise-plus-menu")
        app.buttons["New group"].firstMatch.tap()
        let field = app.textFields["New group"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription)
        // Return typed while the menu is still closing can miss the field, so it waits for the keyboard first.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        field.typeText("\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "An empty name cancels\n\(app.debugDescription)")

        let account = app.buttons["Account"]
        assertTouchable(account, "Account")
        account.tap()
        for item in ["Accounts", "Passkeys", "Sign out"] {
            XCTAssertTrue(app.buttons[item].firstMatch.waitForExistence(timeout: 5), "The account menu has \(item)\n\(app.debugDescription)")
        }
        shot("organise-account-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()

        let search = app.buttons["Search"]
        assertTouchable(search, "Search")
        search.tap()
        let box = app.textFields["Search"]
        XCTAssertTrue(box.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Recents'")).firstMatch.waitForExistence(timeout: 5), "An empty search shows the recents\n\(app.debugDescription)")
        shot("organise-search-open")
        box.typeText("release")
        // An earlier test may have renamed Plan the release notes, so any hit with the word will do.
        let hit = app.buttons.matching(identifier: "search-hit").matching(NSPredicate(format: "label CONTAINS[c] 'release'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 5), "Search finds the row\n\(app.debugDescription)")
        shot("organise-search-results")
        box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "release".count))
        app.buttons["Groups"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Recents'")).firstMatch.waitForNonExistence(timeout: 5), "A chip narrows the search to its sections\n\(app.debugDescription)")
        app.buttons["All"].tap()
        box.typeText("zzzz-no-match")
        XCTAssertTrue(app.staticTexts["Nothing matches."].waitForExistence(timeout: 5), app.debugDescription)
        shot("organise-empty-list")
        app.buttons["Close search"].tap()
        XCTAssertTrue(box.waitForNonExistence(timeout: 5), "Close hides the dialog")
    }

    func testNewSessionInTheOpenProjectsFirstGroupShowsTheStartChip() async throws {
        // A list whose Site project holds the group Release. Home has no group to start in, so the project is opened first.
        let app = launch(stub: "listGroup")
        signIn(app, stub: "listGroup", expecting: nil)
        XCTAssertTrue(app.buttons["Projects"].waitForExistence(timeout: 45), "The Projects menu shows once the list has a project\n\(app.debugDescription)")
        app.buttons["Projects"].tap()
        let site = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Site'")).firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 5), app.debugDescription)
        site.tap()
        let plus = app.buttons["New session or group"]
        XCTAssertTrue(plus.waitForExistence(timeout: 10), app.debugDescription)
        plus.tap()
        app.buttons["New session"].firstMatch.tap()
        // Command-N's group, as the page takes it: the chip names the group, and its X starts outside it.
        let outside = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start outside'")).firstMatch
        XCTAssertTrue(outside.waitForExistence(timeout: 15), "The chip has a button that starts outside the group\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Starts Claude Code in'")).firstMatch.exists, app.debugDescription)
        assertTouchable(outside, "Start outside the group")
        shot("new-session-3-group")
        outside.tap()
        XCTAssertTrue(outside.waitForNonExistence(timeout: 5), "Starting outside takes the chip off\n\(app.debugDescription)")
        shot("new-session-4-outside")
    }

    func testSwipeARowToArchiveIt() throws {
        let app = organiseApp()
        let row = reveal(app, rowStarting(app, "Check the nightly build"))
        // Held part of the way across, the row stays open on its Archive button.
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)))
        let archive = app.buttons["Archive"].firstMatch
        XCTAssertTrue(archive.waitForExistence(timeout: 5), "A swipe shows Archive\n\(app.debugDescription)")
        shot("organise-swipe-archive")
        archive.tap()
        XCTAssertTrue(rowStarting(app, "Check the nightly build").waitForNonExistence(timeout: 10), "Archive takes the row off the list\n\(app.debugDescription)")
        shot("organise-swipe-archive-done")
        // On the SE the Archived toast covers the next row, and a drag across it moves the toast instead, so a swipe right takes it away first.
        let toast = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Archived'")).firstMatch
        if toast.waitForExistence(timeout: 5) { toast.swipeRight() }
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5), "A swipe right takes the toast away\n\(app.debugDescription)")
        // A swipe the other way, all the way across, archives without the tap.
        // XCUIElement.swipeRight is a flick that only opens the row on its Archive button, so the drag runs the row's whole width, high on the row where the footer does not cover it.
        let next = reveal(app, rowStarting(app, "Write the migration guide"))
        next.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.25))
            .press(forDuration: 0.1, thenDragTo: next.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.25)))
        XCTAssertTrue(rowStarting(app, "Write the migration guide").waitForNonExistence(timeout: 10), "A full swipe archives\n\(app.debugDescription)")
    }

    func testTheEmptyListAnEmptyProjectAndTheProblemLine() async throws {
        let app = launch(stub: "listEmpty")
        signIn(app, stub: "listEmpty", expecting: nil)
        XCTAssertTrue(app.staticTexts["No sessions found"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Tap + to start one."].exists, "The empty list tells a phone to tap the plus\n\(app.debugDescription)")
        shot("organise-0-empty-list")

        // A project with no groups says so once and offers New group.
        _ = try await get("/__project", stub: "listEmpty")
        XCTAssertTrue(app.buttons["Projects"].waitForExistence(timeout: 45), "The Projects menu shows once the list has a project\n\(app.debugDescription)")
        app.buttons["Projects"].tap()
        let empty = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Empty'")).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 5), app.debugDescription)
        empty.tap()
        XCTAssertTrue(app.staticTexts["No groups yet"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Make one with New group, or move one here from a group's menu in Home."].exists, app.debugDescription)
        assertTouchable(app.buttons["New group"].firstMatch, "New group")
        shot("organise-0-empty-project")
        app.buttons["Projects"].tap()
        app.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["No sessions found"].waitForExistence(timeout: 10), app.debugDescription)

        // The line the server sends when it cannot read the Desktop list, shown over the list.
        _ = try await get("/__problem", stub: "listEmpty")
        XCTAssertTrue(app.staticTexts["Could not read the Desktop list."].waitForExistence(timeout: 45), "The problem line shows on the next poll\n\(app.debugDescription)")
        shot("organise-0-problem-line")
    }

    func testSelectManySessionsInEditMode() throws {
        let app = organiseApp("organiseSelect")
        let list = app.buttons["New session or group"]
        menu(app, "Write the migration guide", "Select")
        let done = app.buttons["Clear selection"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Select starts edit mode\n\(app.debugDescription)")
        XCTAssertTrue(list.exists, "Select leaves the list on screen, with no chat opened")
        XCTAssertTrue(app.staticTexts["1 selected"].exists, app.debugDescription)
        // The bar takes room from the list, so the chosen row is brought back above it.
        let chosen = rowStarting(app, "Write the migration guide")
        let bar = app.buttons["Archive"].firstMatch
        var visible = false
        for _ in 0..<20 where !visible {
            visible = chosen.exists && chosen.isHittable && chosen.frame.maxY <= bar.frame.minY
            if !visible { usleep(250_000) }
        }
        XCTAssertTrue(visible, "The chosen row is above the select bar\n\(chosen.frame) \(bar.frame)")
        shot("organise-select-1-edit-mode")
        assertTouchable(done, "Clear selection")
        assertTouchable(app.buttons["Move"], "Move")
        assertTouchable(app.buttons["Archive"].firstMatch, "Archive")

        // A tap chooses another row and opens nothing.
        reveal(app, rowStarting(app, "Check the nightly build")).tap()
        XCTAssertTrue(app.staticTexts["2 selected"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(list.exists, "A tap in edit mode does not open a chat")
        rowStarting(app, "Write the migration guide").tap()
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5), "A second tap takes the row off")
        rowStarting(app, "Write the migration guide").tap()
        shot("organise-select-2-two-chosen")

        // The page's Move menu, in the select bar. Archive and clear are buttons of their own.
        app.buttons["Move"].tap()
        for item in ["Move to", "Nest under"] {
            XCTAssertTrue(app.buttons[item].firstMatch.waitForExistence(timeout: 5), "Move offers \(item)\n\(app.debugDescription)")
        }
        shot("organise-select-3-actions")

        // A bulk Move to ends edit mode.
        app.buttons["Move to"].firstMatch.tap()
        let place = app.buttons["Pinned"].firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 5), app.debugDescription)
        place.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10), "A finished bulk write leaves edit mode")
        XCTAssertTrue(reveal(app, heading(app, "Pinned")).exists, "Both sessions were pinned\n\(app.debugDescription)")
        shot("organise-select-4-after-move")

        // The X clears the choice and leaves edit mode.
        menu(app, "Write the migration guide", "Select")
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "Clear selection leaves edit mode")
        XCTAssertTrue(list.exists)

        // A bulk Archive.
        menu(app, "Write the migration guide", "Select")
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        reveal(app, rowStarting(app, "Check the nightly build")).tap()
        app.buttons["Archive"].firstMatch.tap()
        XCTAssertTrue(rowStarting(app, "Check the nightly build").waitForNonExistence(timeout: 10), "The archived sessions leave the list\n\(app.debugDescription)")
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "Archive leaves edit mode")
        shot("organise-select-5-after-archive")
    }

    // MARK: Linked computers

    private func linkedApp(_ stub: String = "linked") -> XCUIApplication {
        let app = launch(stub: stub)
        signIn(app, stub: stub, expecting: "Write the changelog")
        return app
    }

    private func pickProject(_ app: XCUIApplication, _ name: String) {
        app.buttons["Projects"].tap()
        let project = app.buttons[name]
        XCTAssertTrue(project.waitForExistence(timeout: 5), "The projects sheet lists \(name)\n\(app.debugDescription)")
        project.tap()
    }

    /// Opens a row that waits on a card from a linked computer, whose panel stands where the thread would.
    private func openFar(_ app: XCUIApplication, _ title: String, showing text: String, file: StaticString = #filePath, line: UInt = #line) {
        // A short phone drops the panel's icon and title while a card is up, so the line under them is waited on.
        open(app, title, expecting: "Read it and reply to it on claude.ai.")
        XCTAssertTrue(contains(app, text).waitForExistence(timeout: 10), "\(title) shows \(text)\n\(app.debugDescription)", file: file, line: line)
        XCTAssertFalse(message(app).exists, "A session on another computer has no message box", file: file, line: line)
    }

    func testSessionsOnALinkedComputer() async throws {
        // Every device and appearance shares the stub, so the cards are put back first.
        _ = try await get("/__mode?to=reset", stub: "linked")
        let app = linkedApp()
        sleep(1)
        shot("linked-rows")

        openFar(app, "Add a dark mode", showing: "npm test")
        sleep(1)
        shot("linked-card")
        app.buttons["Allow"].firstMatch.tap()
        XCTAssertTrue(contains(app, "Read it and reply to it on claude.ai.").waitForExistence(timeout: 15), "The answered card leaves\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Allow"].firstMatch.waitForNonExistence(timeout: 10))
        shot("linked-away")
        _ = try await get("/__mode?to=cardsoff", stub: "linked")
        XCTAssertTrue(contains(app, "answer its prompts on claude.ai").waitForExistence(timeout: 30), "The panel says the prompts stay there\n\(app.debugDescription)")
        shot("linked-cardsoff")
        back(app)

        openFar(app, "Migrate the database", showing: "This is too long to show in full.")
        XCTAssertFalse(app.buttons["Allow"].firstMatch.exists, "A cut card has no Allow")
        shot("linked-cut")
        back(app)
        openFar(app, "Update the dependencies", showing: "Your answer is on its way to Work laptop.")
        shot("linked-answering")
        back(app)
        openFar(app, "Rebuild the search index", showing: "GhostShell could not reach the session on Work laptop.")
        shot("linked-unreachable")
        back(app)
        openFar(app, "Choose a logo colour", showing: "Which colour should the logo use?")
        sleep(1)
        shot("linked-question")
    }

    func testSubSessionsAndChipsOnALinkedComputer() throws {
        let app = linkedApp()
        openGroupChat(app)
        XCTAssertTrue(contains(app, "Started on Work laptop").waitForExistence(timeout: 15), "The started chip names the computer\n\(app.debugDescription)")
        XCTAssertTrue(contains(app, "Starts on Work laptop").waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
        shot("linked-chip")
        tapClearOfTheBars(app, reveal(app, app.buttons["Start session"].firstMatch))
        XCTAssertTrue(app.buttons["Starting"].firstMatch.waitForExistence(timeout: 5), "The card waits on the computer\n\(app.debugDescription)")
        shot("linked-chip-starting")

        subSessions(app).tap()
        XCTAssertTrue(contains(app, "On another computer").waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        shot("linked-subs")
        app.buttons["Close panel"].firstMatch.tap()
        back(app)

        openChipsPage(app, waiting: 2)
        XCTAssertTrue(contains(app, "Starts on Work laptop").waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        shot("linked-chips-page")
        // The other chip is already starting from the chat, so this one is pressed.
        let start = chipButton(app, "Start session", under: "Cover the retry with a test")
        reveal(app, start).tap()
        XCTAssertTrue(app.buttons["Starting"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        shot("linked-chips-starting")
    }

    func testStartingOnALinkedComputer() throws {
        // The Runs on menu for each answer the computer list can give.
        for (stub, expected) in [("linked", "Work laptop"), ("linkednone", "No computer is online"), ("linkedfail", "claude.ai could not be reached")] {
            let app = linkedApp(stub)
            app.buttons["Projects"].tap()
            let actions = app.buttons["Actions for Website"]
            XCTAssertTrue(actions.waitForExistence(timeout: 5), app.debugDescription)
            // A menu does not redraw while open, so the list loads first.
            sleep(2)
            actions.tap()
            let runsOn = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Runs on'")).firstMatch
            XCTAssertTrue(runsOn.waitForExistence(timeout: 5), "The project menu has Runs on\n\(app.debugDescription)")
            runsOn.tap()
            XCTAssertTrue(contains(app, expected).waitForExistence(timeout: 5), app.debugDescription)
            sleep(1)
            switch stub {
            case "linked": shot("linked-runs-on")
            case "linkednone": shot("linked-runs-on-none")
            default: shot("linked-runs-on-fail")
            }
        }

        let app = linkedApp()
        pickProject(app, "Website")
        startOffline(app, in: "Launch", shooting: true)
        XCTAssertTrue(app.buttons["Start on this Mac"].waitForExistence(timeout: 10), app.debugDescription)
        shot("linked-offline")
        app.buttons["Cancel"].firstMatch.tap()
        back(app)

        pickProject(app, "Scripts")
        startOffline(app, in: "Cleanup", shooting: false)
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Start on this Mac"].exists, "A folder this Mac lacks offers no start here")
        shot("linked-cannot")
    }

    /// Starts a session in `group`, whose project runs on a computer that turns out to be offline.
    private func startOffline(_ app: XCUIApplication, in group: String, shooting: Bool) {
        let plus = app.buttons["New session in \(group)"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), app.debugDescription)
        plus.tap()
        XCTAssertTrue(contains(app, "Starts on ").waitForExistence(timeout: 15), "The draft names the computer\n\(app.debugDescription)")
        if shooting { shot("linked-draft") }
        focusField(message(app), in: app)
        message(app).typeText("Run the tests")
        app.buttons["Send"].firstMatch.tap()
    }
}
