import GhostShellKit
import Observation
import SwiftUI

/// A message the composer has handed to the server and the transcript does not hold yet. The thread draws it as a faded bubble.
struct SendingMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var images: [OutgoingImage] = []
    var files: [ChatFile] = []

    /// The id of a sending picture's tile, which stands in for a ref until it saves.
    func ref(_ n: Int) -> String { "sending-\(id.uuidString)-\(n)" }
}

/// What a feature that plugs into the chat can see of it. One per open chat. A slot in `ChatSlots` gets this and keeps its own state in `store`,
/// so it never needs an edit to the chat's own files.
@Observable @MainActor
final class ChatContext {
    let sessionID: String
    let client: GhostShellClient
    /// What the messages route says of the session: title, folder, branch, connectors.
    var session: ChatSessionInfo
    /// The last status the stream or a send reported, including `pending` prompts. Nil until the first frame.
    var status: ChatStatus?
    /// "Group" or "Section" when this chat is a group's or section's own, else nil.
    var groupKind: String?
    /// The server serves linked files for this chat. Until it says so, a path in a reply stays text.
    var fileLinks = false
    /// The server has a terminal for this chat.
    var terminalAvailable = false
    #if os(macOS)
    /// The Mac's one side panel keeps what is open per chat in the app's `PanelState`, which `ChatHost` hands in. A chat built on its own keeps it in memory.
    var panels = PanelState()
    /// The chat has sub sessions to list, as the side panel last worked out from the list.
    var subsOffered = false
    /// The server sends subagents and the chat has had a helper, as the side panel last worked out.
    var agentsOffered = false

    /// The tabs the chat's panel offers, in the page's order.
    var offeredTabs: [PanelKind] { PanelRules.tabs(subs: subsOffered, agents: agentsOffered, terminal: terminalAvailable, file: FilesSlot.store(self).file != nil) }

    /// The tab on show, or nil while the panel is closed.
    var shownTab: PanelKind? {
        let choice = panels.choice(sessionID)
        return choice.open ? PanelRules.shown(choice.tab, in: offeredTabs) : nil
    }

    /// The file panel and the terminal are tabs of that one panel, so each reads and sets the chat's saved tab.
    var filePanelOpen: Bool {
        get { shownTab == .file }
        set {
            if newValue { panels.show(sessionID, .file) } else if panels.choice(sessionID).tab == .file { leaveFile() }
        }
    }

    var terminalOpen: Bool {
        get { shownTab == .terminal }
        set {
            if newValue { panels.show(sessionID, .terminal) } else if shownTab == .terminal { panels.hide(sessionID) }
        }
    }

    /// Whether the panel covers the chat, which the layout sets from the pane's width.
    var panelOver = false
    /// Puts the cursor in the prompt box, which `ComposerHost` sets.
    @ObservationIgnored var focusComposer: (@MainActor () -> Void)?

    /// Esc in the panel, as the page's `leave`: a panel over the chat closes, and one beside it hands the cursor back to the prompt box.
    func leavePanel() {
        if panelOver { closePanel() } else { focusComposer?() }
    }

    /// The cursor goes back to the prompt box, or the next Esc would reach nothing and beep.
    func closePanel() {
        panels.hide(sessionID)
        focusComposer?()
    }

    /// As the page's `closeFile`: back to the terminal or Sub sessions when the chat offers one, else the panel closes.
    private func leaveFile() {
        if let back = PanelRules.backFromFile(in: offeredTabs) { panels.select(sessionID, back) } else { panels.hide(sessionID) }
    }
    #else
    /// The panel the file opens in. A phone covers the chat with it.
    var filePanelOpen = false
    /// The panel under the thread, which draws `ChatSlots.terminal`.
    var terminalOpen = false
    #endif
    private(set) var sending: [SendingMessage] = []
    /// The transcript's ref for each picture that was sending, so a viewer opened on the sending tile can give focus to the saved one.
    @ObservationIgnored private(set) var savedRefs: [String: String] = [:]
    /// Counts up each time the thread should jump to its end, such as after a send.
    private(set) var scrollRequests = 0

    @ObservationIgnored private var listeners: [UUID: AsyncStream<SSEEvent>.Continuation] = [:]
    @ObservationIgnored private var stores: [ObjectIdentifier: AnyObject] = [:]
    /// Where a feature's toast goes: the window's one note.
    @ObservationIgnored var toasts: ToastCenter?
    @ObservationIgnored var refreshHandler: (@MainActor () -> Void)?
    /// Runs when a message starts to send, so the chat's notice goes as the page's does.
    @ObservationIgnored var sendHandler: (@MainActor () -> Void)?

    init(sessionID: String, client: GhostShellClient, session: ChatSessionInfo? = nil) {
        self.sessionID = sessionID
        self.client = client
        self.session = session ?? ChatSessionInfo(id: sessionID)
    }

    /// Every event of the one stream this chat holds, raw, from now on. Opening a second stream would mark the session read, so a feature listens here.
    /// The stream ends when the chat leaves the screen. The current state is in `status`, because nothing is replayed.
    func events() -> AsyncStream<SSEEvent> {
        let (stream, continuation) = AsyncStream<SSEEvent>.makeStream(bufferingPolicy: .unbounded)
        let id = UUID()
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.listeners[id] = nil } }
        return stream
    }

    /// The state a feature keeps for this chat, made on first use. Keyed by its type, so each feature has its own and the chat's files never name it.
    /// It lasts one visit: opening another session makes a new `ChatContext` (`.id(sessionID)` in `ChatScreen`). State that must survive a switch, such
    /// as the per-session draft in docs/adr/20261102-a-draft-for-each-session.md, belongs with `AppModel`.
    func store<T: AnyObject>(_ type: T.Type = T.self, make: @MainActor () -> T) -> T {
        if let held = stores[ObjectIdentifier(type)] as? T { return held }
        let fresh = make()
        stores[ObjectIdentifier(type)] = fresh
        return fresh
    }

    /// For a status a call returned, such as a send, so the chat does not wait for the stream to say it.
    func apply(status fresh: ChatStatus) { status = fresh }

    @discardableResult
    func beginSending(_ message: SendingMessage) -> UUID {
        sending.append(message)
        sendHandler?()
        scrollRequests += 1
        return message.id
    }

    func endSending(_ id: UUID, savedAs refs: [String] = []) {
        if let sent = sending.first(where: { $0.id == id }) {
            for (n, ref) in refs.enumerated() { savedRefs[sent.ref(n)] = ref }
        }
        sending.removeAll { $0.id == id }
    }

    func scrollToEnd() { scrollRequests += 1 }

    /// Asks the thread to read what is new now, without waiting for the stream to say the transcript grew.
    func refresh() { refreshHandler?() }

    // MARK: For the chat's own model

    func publish(_ event: SSEEvent) { listeners.values.forEach { $0.yield(event) } }

    func close() {
        listeners.values.forEach { $0.finish() }
        listeners = [:]
    }
}
