import Foundation
import GhostShellKit
import Observation

/// What the whole window knows: where it points, whether it is signed in, and the live list. Screens read it from the environment.
@Observable @MainActor
public final class AppModel {
    public enum Phase: Equatable { case starting, signedOut, signedIn }

    public private(set) var phase = Phase.starting
    /// The whole index the feed last reported, for screens that need more than the rows.
    public private(set) var index: SessionIndex?
    /// Counts the lists put on screen, which the page calls `shown`.
    @ObservationIgnored private var drawn = 0
    /// Counts the writes out, which the page calls `writing`. The feed's timed looks wait while one is, so a guess is not drawn over.
    @ObservationIgnored private(set) var writes = 0
    public var rows: [SessionRow] { index?.rows ?? [] }
    /// The accounts the Account menus and the composer's label name. Nil until the first read, and a failed read keeps the last list.
    public private(set) var accounts: [Account]?
    public private(set) var connection = FeedConnection.connecting
    /// Why the first list has not loaded, until it does.
    private(set) var loadError: String?
    /// False until the first list arrives, which is when the sidebar shows its skeleton.
    public private(set) var hasLoaded = false
    public private(set) var address: ServerAddress?
    public let navigator = Navigator()
    public let routines = RoutinesStore()
    /// Which side panel each chat has open, which outlasts the chat screen.
    let panels: PanelState
    let links = LinkStore()
    /// The sidebar's organising state, set when the sidebar appears, so the chat header can archive through the same landing.
    weak var organise: OrganiseModel?
    /// The projects rail, which the header's button, the window's width and the Projects command in the menu bar all read.
    let rail: ProjectsRail
    /// The one note the window shows, which any screen says through. `RootView` draws it.
    let toasts = ToastCenter()

    /// Set by an app that may use passkeys (the iPhone's, with its Associated Domains entitlement). Nil hides every passkey control.
    public var passkeySupport: PasskeySupport?

    #if DEBUG && os(iOS)
    /// Set by the iPhone app's `-GSCameraStub`. Nil uses the device's camera.
    public var cameraStub: CameraStub?
    #endif

    /// Set by the iPhone app, which takes the watch's recordings. Nil hides the "Watch inbox" menu item.
    public var watchInbox: WatchInboxChoice?

    /// The text in the sign-in address field, kept between launches. It is an address, not a secret.
    public var addressText: String

    private let store: TokenStore
    /// Where screens keep small settings, such as the sidebar's folds. The test run points it at a suite of its own.
    let defaults: UserDefaults
    /// Screens call the server through this, so a new area needs no edit here.
    public private(set) var client: GhostShellClient?
    private var feed: SessionIndexFeed?
    private var tasks: [Task<Void, Never>] = []
    public private(set) var visible = true
    /// Open streams listen here, so a network change or a wake from sleep makes them open again at once.
    public let reconnects = ReconnectSignal()
    #if os(macOS)
    /// The scripted run keeps polling while its window is covered, because it runs in the background.
    public var ignoresOcclusion = false
    /// Keeps the feed running while the window is hidden, for notifications. Set by the notifier.
    public var watchesWhileHidden = false { didSet { syncFeed() } }
    private var keepsPolling: Bool { watchesWhileHidden }
    #else
    // NOTE: [8 Nov 2026] EK - iOS suspends a hidden app, so there is nothing to keep polling. Push is a later PBI.
    private var keepsPolling: Bool { false }
    #endif

    private static let addressKey = "serverAddress"

    /// `draftsFolder` is where unsaved file text is kept. The test run gives a folder of its own, so it never touches the real one.
    public init(store: TokenStore, defaults: UserDefaults = .standard, address: String? = nil, draftsFolder: URL? = nil) {
        self.store = store
        self.defaults = defaults
        self.rail = ProjectsRail(defaults: defaults)
        self.panels = PanelState(defaults: defaults)
        ComposerStore.shared.bind(defaults)
        if let draftsFolder { FileDrafts.bind(draftsFolder) }
        #if os(iOS)
        // localhost on a phone is the phone, so a new install asks for the address.
        self.addressText = address ?? defaults.string(forKey: Self.addressKey) ?? ""
        #else
        self.addressText = address ?? defaults.string(forKey: Self.addressKey) ?? ServerAddress.local.baseURL.absoluteString
        #endif
        routines.afterWrite = { [weak self] in await self?.refreshIndex() }
        routines.toasts = toasts
        routines.openSession = { [weak self] in self?.navigator.openSession($0) }
    }

    /// The menu bar's Projects command: opens the projects rail, or closes it.
    public func toggleProjects() { rail.toggle() }
    /// The rail covers the list as a sheet.
    public var projectsSheetOpen: Bool { rail.sheet && !rail.wide }
    /// An organising question, such as deleting a project, is up in its alert.
    public var organiseAskOpen: Bool { organise?.asking != nil }

    /// Reads the saved token once. A token opens the window, otherwise sign-in. The Keychain read happens inside the client, off the main actor.
    public func start() async {
        guard phase == .starting else { return }
        guard let saved = ServerAddress(addressText) else { phase = .signedOut; return }
        let candidate = GhostShellClient(address: saved, store: store)
        if await candidate.restore() { enter(candidate) } else { phase = .signedOut }
    }

    /// Throws what the sign-in screen shows under its fields.
    public func signIn(address text: String, password: String) async throws {
        guard let typed = ServerAddress(text) else { throw GhostShellError.badAddress }
        let candidate = GhostShellClient(address: typed, store: store)
        try await candidate.signIn(password: password)
        // A passkey picked from AutoFill may have signed in while this waited.
        guard phase != .signedIn else { return }
        addressText = text
        defaults.set(text, forKey: Self.addressKey)
        enter(candidate)
        passkeyOfferDue = true
    }

    /// Set by a password sign-in. The banner stack takes it to make the page's one-time passkey offer (public/ui/passkeys.js `usePasskeyOffer`).
    public private(set) var passkeyOfferDue = false

    /// Whether to show the offer now: once per server, where this build can use passkeys at this address and the server lists none for its host.
    /// Marks the offer made when it says yes, so it does not come back.
    public func takePasskeyOffer() async -> Bool {
        guard passkeyOfferDue else { return false }
        // Cleared on the way out, because clearing it first would restart the banner stack's task that is waiting on this answer.
        defer { passkeyOfferDue = false }
        guard let support = passkeySupport, let client, let address, support.allows(address), !PasskeyOfferFlag(defaults: defaults).isMade(at: address),
              let list = try? await client.passkeys(origin: address.origin), list.available else { return false }
        let host = address.baseURL.host?.lowercased()
        if list.passkeys.contains(where: { $0.rpId.lowercased() == host }) { return false }
        PasskeyOfferFlag(defaults: defaults).markMade(at: address)
        return true
    }

    /// Whether the sign-in screen offers a passkey for the typed address, and the hint under its buttons. A build without passkey support says so,
    /// and an address that is not a server address yet says nothing.
    public func offersPasskey(address text: String) async -> PasskeyOffer {
        guard let support = passkeySupport else { return PasskeyOffer(options: false, why: passkeyBuildWords) }
        guard let typed = ServerAddress(text) else { return PasskeyOffer(options: false, why: "") }
        return await GhostShellClient(address: typed, store: store).offersPasskey(using: support)
    }

    /// Throws what the sign-in screen shows under its fields. A person backing out of the system sheet throws `CancellationError`.
    /// `fromAutoFill` waits for a passkey picked from the keyboard's suggestions, and ends quietly when its task is cancelled.
    public func signInWithPasskey(address text: String, fromAutoFill: Bool = false) async throws {
        guard let support = passkeySupport else { throw GhostShellError.refused(status: 0, message: "This build cannot use passkeys.") }
        guard let typed = ServerAddress(text) else { throw GhostShellError.badAddress }
        let candidate = GhostShellClient(address: typed, store: store)
        try await candidate.signIn(passkeyUsing: support, fromAutoFill: fromAutoFill)
        guard phase != .signedIn else { return }
        addressText = text
        defaults.set(text, forKey: Self.addressKey)
        enter(candidate)
    }

    public func signOut() async {
        guard let old = client else { return }
        await old.signOut()
        // Only this explicit sign-out empties the drafts. An expired sign-in keeps them, as the page does.
        FileDrafts.forgetAll()
        ComposerStore.shared.clearAll()
        if client === old { leave() }
    }

    /// Reads the accounts when the server pins to them. Both the sidebar's menus and the composer read the result, and the sidebar's poll keeps it fresh.
    public func loadAccounts() async {
        guard index?.features?.accountPins == true, let asked = client else { return }
        guard let list = try? await asked.accounts().accounts, client === asked else { return }
        accounts = list
    }

    /// Looks at the server's list now. A screen calls it after a change so the list does not wait for the next look.
    /// Returns the list it found, because `index` takes it from the feed a moment later.
    /// `redraw` follows a refused guess, which may have put back another refused guess the unchanged list would leave in place.
    @discardableResult
    public func refreshIndex(redraw: Bool = false) async -> SessionIndex? {
        guard let feed else { return nil }
        await feed.refresh(redraw: redraw)
        return await feed.last
    }

    /// Shows `guess` until the server's list replaces it. The mark it returns lets `restore` tell whether anything newer has been drawn since.
    func show(guess: SessionIndex) -> Int {
        drawn += 1
        index = guess
        return drawn
    }

    /// Runs a write with the timed looks held. The count comes back down on a throw or a cancel too, and overlapping writes each hold it.
    func writing<T: Sendable>(_ work: () async throws -> T) async rethrows -> T {
        writes += 1
        defer { writes -= 1 }
        return try await work()
    }

    /// Puts `list` in place of a guess after the server refused it, as the page does, unless a newer list has been drawn since.
    /// Pass what it returns to `refreshIndex(redraw:)`, so a skipped restore leaves the newer guess alone.
    @discardableResult
    func restore(_ list: SessionIndex?, ifStill mark: Int) -> Bool {
        guard drawn == mark else { return false }
        drawn += 1
        index = list
        return true
    }

    /// The network came back or changed, or the app returned from the background. The open chat opens its stream again, and the list looks now.
    public func reconnect() async {
        reconnects.nudge()
        await feed?.refresh()
    }

    /// The window calls this as it shows and hides, so a hidden app stops asking the server.
    public func setVisible(_ shown: Bool) {
        #if os(macOS)
        let shown = shown || ignoresOcclusion
        #endif
        visible = shown
        routines.setVisible(shown)
        syncFeed()
    }

    private func syncFeed() {
        guard let feed else { return }
        let poll = visible || keepsPolling
        Task { if poll { await feed.resume() } else { await feed.pause() } }
    }

    /// Opens the window on a signed-in client. Tests pass one with a stubbed network.
    func enter(_ fresh: GhostShellClient) {
        stopWork()
        ComposerStore.shared.resetServerCaches()
        client = fresh
        address = fresh.address
        index = nil
        accounts = nil
        hasLoaded = false
        connection = .connecting
        loadError = nil
        let list = fresh.indexFeed()
        routines.start(fresh, polling: visible)
        feed = list
        phase = .signedIn
        tasks = [
            Task { [weak self] in
                for await state in fresh.authChanges where state == .signedOut { self?.leave(); return }
            },
            Task { [weak self] in
                for await update in list.updates {
                    guard let self else { return }
                    switch update {
                    case .index(let latest): drawn += 1; index = latest; hasLoaded = true
                    case .connection(let state): connection = state
                    case .loadFailed(let words): loadError = words
                    }
                }
            },
        ]
        Task {
            await list.hold { [weak self] in (self?.writes ?? 0) > 0 }
            if visible || keepsPolling { await list.resume() }
        }
    }

    // Reached by sign-out and by any 401, which the client reports through authChanges.
    private func leave() {
        stopWork()
        client = nil
        address = nil
        index = nil
        accounts = nil
        hasLoaded = false
        navigator.clear()
        phase = .signedOut
    }

    private func stopWork() {
        tasks.forEach { $0.cancel() }
        tasks = []
        if let feed { Task { await feed.stop() } }
        feed = nil
        routines.stop()
    }
}
