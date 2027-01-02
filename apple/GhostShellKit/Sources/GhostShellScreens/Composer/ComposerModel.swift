import Foundation
import GhostShellKit
import Observation

/// What the footer's pickers can change. The account and its overflow are the chat's pin and not part of its status. `pin` is the account the overflow belongs to.
enum ComposerSetting: Equatable {
    case mode(String), model(String), effort(String), fast(Bool), remote(Bool)
    case account(String?), overflow(String?, pin: String?)
}

/// The keys the text box hands to the slash list.
enum SlashKey { case up, down, accept }

/// The state of one composer: the text box, what is attached, the slash list and the settings. It sits in a chat's `store` for one visit, or belongs to
/// the New Session screen. What must outlive the visit is in `ComposerStore`.
@Observable @MainActor
final class ComposerModel {
    /// What a new session starts with, which the person may change before the first message.
    struct Fresh: Equatable {
        var mode: String?
        var model: String?
        var effort: String?
        var fast = false
        var account: String?
        var touched: Set<String> = []
    }

    let client: GhostShellClient
    /// The chat this composer belongs to, or nil on the New Session screen.
    let chat: ChatContext?
    private let store = ComposerStore.shared
    @ObservationIgnored private let started: (String) -> Void
    /// Whether the server takes the group on the start, as the page asks of its pins feature. Without it the session is moved into the group after.
    @ObservationIgnored private let joinsGroup: @MainActor () -> Bool
    /// Called after `started` with the reason when the session started but could not be moved into its group.
    @ObservationIgnored private let notGrouped: @MainActor (String) -> Void
    /// Called after `started` when the server could not nest the new session under its parent.
    @ObservationIgnored private let notNested: @MainActor () -> Void
    /// Called after `started` with the reason when the session started but could not be pinned, as the page's Pinned start.
    @ObservationIgnored private let notPinned: @MainActor (String) -> Void
    /// The group a new session starts in, or nil for Home. The New Session screen updates it when it is shown again for another one.
    var group: String?
    /// The session a new session is nested under, set from the row's New session under button.
    var parent: String?
    /// The computer the group or parent above puts a new session on, or nil for this Mac.
    @ObservationIgnored private let linked: @MainActor (_ group: String?, _ parent: String?) -> LinkedComputer?
    /// What to ask before a start on this Mac, while the linked computer is offline.
    var offline: OfflineQuestion?
    /// Reads the session list again after a write, so the sidebar does not wait for the next poll.
    @ObservationIgnored private let refreshIndex: @MainActor () async -> Void

    var fresh = Fresh()
    /// The folder a new session starts in.
    var folder = ""
    var text: String { didSet { if text != oldValue { store.setText(text, for: draftID); ping() } } }
    /// Where the caret is, or nil while text is selected.
    var caret: Int?
    var focused = false
    var composing = false
    var notice = ""
    private(set) var sending = false
    /// Where a pick put the caret. The box moves its caret when `serial` is new.
    struct Settle: Equatable { var at = 0, serial = 0 }
    private(set) var settle = Settle()
    /// Counts up when something outside the box, such as Quote, wants the cursor back in it.
    private(set) var focusRequests = 0
    /// Set by the host from the session list, because the box is in a group's own chat only as far as the list says.
    var typingOffered = false
    @ObservationIgnored private var lastPing: Date?
    private var dismissed: String?
    private var chosen: (query: String?, at: Int) = (nil, 0)

    private init(client: GhostShellClient, chat: ChatContext?, group: String? = nil, parent: String? = nil, linked: @escaping @MainActor (String?, String?) -> LinkedComputer? = { _, _ in nil }, joinsGroup: @escaping @MainActor () -> Bool = { true }, refreshIndex: @escaping @MainActor () async -> Void, started: @escaping (String) -> Void, notGrouped: @escaping @MainActor (String) -> Void = { _ in }, notNested: @escaping @MainActor () -> Void = {}, notPinned: @escaping @MainActor (String) -> Void = { _ in }) {
        self.client = client
        self.chat = chat
        self.group = group
        self.parent = parent
        self.linked = linked
        self.refreshIndex = refreshIndex
        self.started = started
        self.joinsGroup = joinsGroup
        self.notGrouped = notGrouped
        self.notNested = notNested
        self.notPinned = notPinned
        text = ComposerStore.shared.text(for: chat?.sessionID ?? DraftTexts.new)
    }

    /// The composer of an open chat, made on first use.
    static func of(_ chat: ChatContext, refreshIndex: @escaping @MainActor () async -> Void) -> ComposerModel {
        chat.store(ComposerModel.self) { ComposerModel(client: chat.client, chat: chat, refreshIndex: refreshIndex, started: { _ in }) }
    }

    /// The composer of the New Session screen. `started` hears the id of the session the server made, `group` is where it starts and `parent` the session it nests under.
    static func newSession(client: GhostShellClient, group: String?, parent: String? = nil, linked: @escaping @MainActor (String?, String?) -> LinkedComputer? = { _, _ in nil }, joinsGroup: @escaping @MainActor () -> Bool = { true }, refreshIndex: @escaping @MainActor () async -> Void, notGrouped: @escaping @MainActor (String) -> Void = { _ in }, notNested: @escaping @MainActor () -> Void = {}, notPinned: @escaping @MainActor (String) -> Void = { _ in }, started: @escaping (String) -> Void) -> ComposerModel {
        ComposerModel(client: client, chat: nil, group: group, parent: parent, linked: linked, joinsGroup: joinsGroup, refreshIndex: refreshIndex, started: started, notGrouped: notGrouped, notNested: notNested, notPinned: notPinned)
    }

    /// The id the Pinned heading starts a session in.
    static let pinnedSection = "pinned"

    var draftID: String { chat?.sessionID ?? DraftTexts.new }
    func requestFocus() { focusRequests += 1 }

    // MARK: What the box holds

    var attachments: [Attachment] { store.attachments[draftID] ?? [] }
    var quotes: [Quote] { store.quotes }
    /// The computer a new session's first message goes to. Such a draft takes none of the pickers.
    var startsOn: LinkedComputer? { chat == nil ? linked(group, parent) : nil }
    var preparing: Bool { attachments.contains(where: \.working) }
    var status: ChatStatus? { chat?.status }
    /// Working or waiting on the person, as the page counts it.
    var busy: Bool { status.map { $0.state == .working || $0.state == .waiting } ?? false }
    var ready: Bool { bang.map { !$0.isEmpty } ?? (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty || !quotes.isEmpty) }
    /// While Claude works and the box is empty, Send is Stop.
    var showsStop: Bool { busy && !ready && bang == nil }
    /// A file still being prepared holds a message back but not a command, which leaves the attachments alone.
    var canSend: Bool { ready && (bang != nil || !preparing) && !sending }

    // MARK: Settings

    var mode: String? { chat != nil ? status?.mode : fresh.mode }
    var shownModel: String? { chat != nil ? (status?.shownModel ?? status?.model) : fresh.model }
    var effort: String? { chat != nil ? status?.effort : fresh.effort }
    var fast: Bool { chat != nil ? status?.fast ?? false : fresh.fast }
    var listedModels: [ListedModel]? { store.modelLists[listKey ?? ""]?.list ?? store.lastModels }
    var takesFast: Bool { ComposerOptions.takesFast(shownModel, listed: listedModels) }

    // MARK: The slash list

    private var listKey: String? { chat.map { "id:\($0.sessionID)" } ?? (folder.isEmpty ? nil : "cwd:\(folder)") }
    private var target: GhostShellClient.ListTarget? { chat.map { .session($0.sessionID) } ?? (folder.isEmpty ? nil : .folder(folder)) }
    var commands: [SlashCommand]? { store.commandLists[listKey ?? ""]?.list }
    /// Why the last ask for the commands failed, or nil while it has not or the list is in.
    private(set) var commandsError: String?
    /// What follows the `/` while the first word is being typed with the caret in it.
    var slashQuery: String? { caret.flatMap { SlashRules.typed(in: text, caret: $0)?.query } }
    var wantsCommands: Bool { text.hasPrefix("/") && focused }
    /// The list to load now, so a change of folder re-asks as the page does. Nil while none is wanted or a New Session has no folder yet.
    var commandsAsk: String? { wantsCommands ? listKey : nil }
    var matches: [SlashCommand] { slashQuery.flatMap { q in commands.map { SlashRules.matching($0, query: q) } } ?? [] }
    /// Open while the commands load or fail to, so the list can say so, as the page's does. Closed with no list to ask for, which would never load.
    var menuOpen: Bool { listKey != nil && slashQuery != nil && focused && !composing && dismissed != slashQuery && (commands == nil || !matches.isEmpty) }
    var highlighted: Int { menuOpen && commands != nil ? (chosen.query == slashQuery ? min(chosen.at, matches.count - 1) : 0) : -1 }
    var hint: String { SlashRules.hint(for: commands, text: text) }

    func loadCommands() async {
        guard let key = listKey, let target else { return }
        if let held = store.commandLists[key], Date().timeIntervalSince(held.at) < 60 { return }
        commandsError = nil
        do { store.store(commands: try await client.commands(target), for: key) } catch {
            // A load dropped for a newer one says nothing.
            if !Task.isCancelled { commandsError = error.localizedDescription }
        }
    }

    /// Why the CLI's models could not be read, shown at the end of More models. It belongs to the list it failed for, so it goes when that list
    /// arrives from a newer load or the chat or folder changes. Another chat's list filling the names does not hide it, as on the page.
    var modelsError: String? {
        guard let failure = modelsFailure, failure.key == listKey else { return nil }
        if let held = store.modelLists[failure.key], held.at >= failure.asked { return nil }
        return failure.message
    }
    private var modelsFailure: (key: String, asked: Date, message: String)?

    func loadModels() async {
        guard let key = listKey, let target else { return }
        if let held = store.modelLists[key], Date().timeIntervalSince(held.at) < 60 { return }
        let asked = Date()
        // The last failure stays up until this load ends, because an open Mac menu does not redraw and would hold a loading row for good.
        do { store.store(models: try await client.models(target), for: key) } catch {
            // A load dropped for a newer one says nothing.
            if !Task.isCancelled { modelsFailure = (key, asked, error.localizedDescription) }
        }
    }

    func choose(_ command: SlashCommand) {
        let next = SlashRules.pick(command.name, in: text)
        text = next.text
        settle = Settle(at: next.caret, serial: settle.serial + 1)
        caret = next.caret
    }

    func highlight(_ n: Int) { chosen = (slashQuery, n) }

    /// True when the key was used by the list.
    func slashKey(_ key: SlashKey) -> Bool {
        // The loading and error lines have no row to choose, so the keys go on to the box.
        guard menuOpen, commands != nil else { return false }
        switch key {
        case .up, .down:
            chosen = (slashQuery, max(0, min(highlighted + (key == .down ? 1 : -1), matches.count - 1)))
        case .accept:
            choose(matches[highlighted])
        }
        return true
    }

    /// Escape leaves command mode, or closes the list, and with neither it stops a busy chat. True when it did any of them.
    func escape() -> Bool {
        // Command mode is left before anything else, so the same key does not also stop Claude.
        if bang != nil { text = TerminalRules.leaveBang(text); return true }
        if menuOpen { dismissed = slashQuery; return true }
        if chat != nil, busy { Task { await stop() }; return true }
        return false
    }

    // MARK: Command mode and the typing ping

    /// Whether a leading `!` runs a command: the chat has a terminal.
    var offersBang: Bool { chat?.terminalAvailable ?? false }
    /// What follows the leading `!`, or nil when the box is not in command mode.
    var bang: String? { TerminalRules.bangMode(text: text, terminal: offersBang, draft: chat == nil) }
    /// The page's `bang-hint`: the folder a command runs in.
    var bangHint: String {
        guard let chat else { return "" }
        let cwd = chat.session.cwd
        return "Runs in \(cwd.isEmpty ? "the session folder" : TerminalRules.inHome(cwd, home: chat.terminal.state.home)). Claude sees the result."
    }
    var bangAnnouncement: String {
        #if os(macOS)
        "Command mode. Enter runs the command."
        #else
        "Command mode. Send runs the command."
        #endif
    }

    /// Tells the server a group's chat has a person typing in it, no more often than the page does. The text a box opens with never gets here, because this runs on a change.
    private func ping() {
        guard typingOffered, let chat, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, GroupRules.pingDue(last: lastPing) else { return }
        lastPing = Date()
        let client = client
        Task { try? await client.typing(sessionID: chat.sessionID) }
    }

    /// The command shows in the transcript at once, and the text comes back to be fixed if the server turns the command away.
    private func run(_ command: String) async {
        guard let chat else { return }
        let typed = text
        text = ""
        notice = ""
        let terminal = chat.terminal
        terminal.start()
        chat.scrollToEnd()
        if let problem = await terminal.run(command, source: .bang) {
            // Anything typed while the command was turned away stays, after the command.
            text = text.isEmpty ? typed : typed + "\n" + text
            notice = problem
        }
    }

    // MARK: Attaching

    /// False until the server has said it takes files, as the page's `uploads.limits` is.
    var takesFiles: Bool { store.limits != nil }
    func loadUploadLimits() async { await store.peekUploadLimits(client) }

    func attach(_ items: [Incoming]) {
        Task { await store.attach(items, to: draftID, client: client) { [weak self] in self?.notice = $0 } }
    }

    func attach(urls: [URL]) {
        Task {
            let items = await Incoming.read(urls)
            if items.count < urls.count { notice = "Some of those files could not be read." }
            await store.attach(items, to: draftID, client: client) { [weak self] in self?.notice = $0 }
        }
    }

    func remove(_ attachment: Attachment) { store.remove(attachment.id, from: draftID) }
    func remove(_ quote: Quote) { store.removeQuote(quote.key) }

    // MARK: Sending

    /// `here` is the answered offline question, for a start brought to this Mac.
    func send(here: OfflineQuestion? = nil) async {
        guard canSend else { return }
        if let command = bang { return await run(command) }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let held = attachments
        let heldQuotes = quotes
        let files = held.compactMap(\.file)
        if SlashRules.isCommand(typed) && !files.isEmpty { notice = "Send a slash command on its own, without files."; return }
        // A slash command has to stay first to run, so the quotes wait for the next message.
        let (words, kept) = QuoteRules.messageFor(heldQuotes, text: typed, here: chat?.sessionID)
        let pictures = held.compactMap(\.image)
        let message = OutgoingMessage(text: words, mode: mode, images: pictures.map(\.outgoing), files: files.map(\.id))
        let draft = draftID
        let clear = { [self] in text = ""; _ = store.takeAttachments(from: draft); store.setQuotes(kept) }
        // The page keeps a new chat's first message in the box until its session exists.
        let fresh = chat == nil
        if !fresh { clear() }
        notice = ""
        sending = true
        let sent = await deliver(message, here: here, files: files)
        sending = false
        if sent && fresh { clear() }
        guard !sent, !fresh else { return }
        text = text.isEmpty ? typed : typed + "\n" + text
        store.restore(held, to: draftID)
        store.setQuotes(heldQuotes + store.quotes.filter { q in !heldQuotes.contains { $0.key == q.key } })
    }

    private func deliver(_ message: OutgoingMessage, here: OfflineQuestion?, files: [UploadedFile]) async -> Bool {
        if let chat {
            let outgoing = SendingMessage(text: message.text, images: message.images,
                                         files: files.map { ChatFile(name: $0.name, type: $0.type, size: $0.size, path: "") })
            let mine = chat.beginSending(outgoing)
            do {
                let sent = try await client.sendMessage(message, to: chat.sessionID)
                if sent.queued { chat.endSending(mine) }
                var reply = sent.status
                // Each change of fast mode and Remote Control reaches the chat over its stream, and a reply can be older than the last one.
                if let now = chat.status { (reply.fast, reply.remote) = (now.fast, now.remote) }
                chat.apply(status: reply)
                chat.refresh()
                await refreshIndex()
                return true
            } catch {
                chat.endSending(mine)
                notice = ChatNoticeRules.notSent(error.localizedDescription)
                return false
            }
        }
        let place = folder.trimmingCharacters(in: .whitespaces)
        // Pinned is a section, not a group the server knows: the session starts loose and is pinned after.
        let pinning = group == ComposerModel.pinnedSection
        // The page puts the session in its group on the start only when the server pins on start, and else moves it after.
        let joins = !pinning && group != nil && joinsGroup()
        let on = here?.computer ?? startsOn?.name
        // A linked computer takes none of the picks, and a start brought back to this Mac takes this Mac's defaults, so neither posts any.
        let picks = on == nil
        var first = message
        if !picks { first.mode = nil }
        func picked(_ kind: String) -> Bool { picks && fresh.touched.contains(kind) }
        let request = NewSessionRequest(cwd: here?.folder ?? (place.isEmpty ? nil : place), message: first,
                                        model: picked("model") ? fresh.model : nil,
                                        effort: picked("effort") ? fresh.effort : nil,
                                        fast: picked("fast") ? fresh.fast : nil, group: joins ? group : nil,
                                        account: here != nil ? here?.account?.account : (picked("account") ? fresh.account : nil), parent: parent,
                                        on: StartPlace(computer: on), here: here != nil, confirmCwd: here?.folder, confirmAccount: here?.account?.confirmAccount)
        do {
            let made = try await client.startSession(request)
            var pinFailure: String?
            var moveFailure: String?
            if pinning {
                do { try await client.pinSession(made.id) } catch { pinFailure = error.localizedDescription }
            } else if let group, !joins {
                do { try await client.moveSession(made.id, group: group) } catch { moveFailure = error.localizedDescription }
            }
            await refreshIndex()
            started(made.id)
            if made.notNested { notNested() }
            if let pinFailure { notPinned(pinFailure) }
            if let moveFailure { notGrouped(moveFailure) }
            return true
        } catch let refusal as StartRefusal {
            if let asked = refusal.offline {
                offline = await OfflineQuestion.reading(asked, changed: here != nil, client: client)
            } else {
                // A project's link changed under the draft, so the list is read again for it to say where it starts now.
                if refusal.moved { await refreshIndex() }
                notice = refusal.message
            }
            return false
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func stop() async {
        guard let chat else { return }
        do {
            chat.apply(status: try await client.stop(sessionID: chat.sessionID))
            await refreshIndex()
        } catch { notice = error.localizedDescription }
    }

    // MARK: Changing a setting

    func pick(_ setting: ComposerSetting) async {
        notice = ""
        guard let chat else {
            change(&fresh, setting)
            fresh.touched.insert(Self.kind(setting))
            return
        }
        switch setting {
        case .account(let account): return await repin(chat, account: account)
        case .overflow(let overflow, let pin): return await repin(chat, account: pin, overflow: .some(overflow))
        default: break
        }
        let before = chat.status
        var shown = before ?? ChatStatus()
        change(&shown, setting)
        chat.apply(status: shown)
        do {
            switch setting {
            case .mode(let mode): try await client.setMode(mode, sessionID: chat.sessionID)
            case .model(let model): chat.apply(status: try await client.setModel(model, sessionID: chat.sessionID))
            case .effort(let effort): chat.apply(status: try await client.setEffort(effort, sessionID: chat.sessionID))
            case .fast(let fast): chat.apply(status: try await client.setFast(fast, sessionID: chat.sessionID))
            case .remote(let on):
                var reply = try await client.setRemote(on, sessionID: chat.sessionID)
                // The connection can move on while the reply travels, so the chat keeps what it last heard.
                if let now = chat.status { reply.remote = now.remote }
                chat.apply(status: reply)
            case .account, .overflow: break
            }
        } catch {
            // Only the setting that was tried goes back, so a change the stream reported meanwhile stays.
            if var now = chat.status, let before {
                if case .remote = setting {
                    // The whole earlier object goes back, unless the stream has reported something newer.
                    if now.remote == shown.remote { now.remote = before.remote }
                } else {
                    change(&now, Self.previous(setting, in: before))
                }
                chat.apply(status: now)
            }
            notice = error.localizedDescription
        }
    }

    /// Changes the chat's pin, then reads the list so the label and the menu follow. A refusal, such as a signed out account, goes to the notice.
    private func repin(_ chat: ChatContext, account: String?, overflow: String?? = nil) async {
        do {
            try await client.pinAccount(id: chat.sessionID, account: account, overflow: overflow)
            await refreshIndex()
        } catch { notice = error.localizedDescription }
    }

    private static func kind(_ setting: ComposerSetting) -> String {
        switch setting {
        case .mode: "mode"
        case .model: "model"
        case .effort: "effort"
        case .fast: "fast"
        case .remote: "remote"
        case .account, .overflow: "account"
        }
    }

    private static func previous(_ setting: ComposerSetting, in status: ChatStatus) -> ComposerSetting {
        switch setting {
        case .mode: .mode(status.mode ?? "")
        case .model: .model(status.shownModel ?? status.model ?? "")
        case .effort: .effort(status.effort ?? "")
        case .fast: .fast(status.fast)
        case .remote, .account, .overflow: setting
        }
    }

    private func change(_ status: inout ChatStatus, _ setting: ComposerSetting) {
        switch setting {
        case .mode(let mode): status.mode = mode.isEmpty ? nil : mode
        case .model(let model): (status.model, status.shownModel) = (model, model)
        case .effort(let effort): status.effort = effort.isEmpty ? nil : effort
        case .fast(let fast): status.fast = fast
        case .remote(let on): status.remote = ChatRemote(on: on, state: on ? "connecting" : "off")
        case .account, .overflow: break
        }
    }

    private func change(_ fresh: inout Fresh, _ setting: ComposerSetting) {
        switch setting {
        case .mode(let mode): fresh.mode = mode
        case .model(let model): fresh.model = model
        case .effort(let effort): fresh.effort = effort
        case .fast(let fast): fresh.fast = fast
        case .account(let account): fresh.account = account
        case .remote, .overflow: break
        }
    }

    /// The folder's own mode, model and effort, for the ones the person has not changed.
    func loadDefaults() async {
        let asked = folder.trimmingCharacters(in: .whitespaces)
        guard chat == nil, !asked.isEmpty, let found = try? await client.defaults(cwd: asked), asked == folder.trimmingCharacters(in: .whitespaces) else { return }
        if !fresh.touched.contains("mode") { fresh.mode = found.mode }
        if !fresh.touched.contains("model") { fresh.model = found.shownModel ?? found.model }
        if !fresh.touched.contains("effort") { fresh.effort = found.effort }
    }
}
