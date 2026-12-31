import GhostShellKit
import Observation
import SwiftUI

/// What a chat knows of its chips: the server's record of each, read when a chip first shows, and the presses in flight. One per open chat, kept in `ChatContext.store`.
@Observable @MainActor
final class ChipStore {
    private(set) var chips: [String: ChipRecord] = [:]
    private(set) var busy: Set<String> = []
    /// The busy chips whose press was Start.
    private(set) var starting: Set<String> = []
    /// The linked computer a chip the server has not stored starts on.
    private(set) var computerDefault: String?
    /// The question a Start whose computer is offline asks, by chip, and the press that a yes sends again.
    var offline: [String: OfflineQuestion] = [:]
    @ObservationIgnored private var retries: [String: ChipRequest] = [:]
    private(set) var problems: [String: String] = [:]
    /// The words for a chip the server has not stored, and the accounts the card's line and menu name. The names come only from the accounts list.
    private(set) var accountDefault: ChipAccountCard?
    private(set) var accounts: [Account]?
    /// The owner's pick on each card, kept for as long as the chat is open.
    private(set) var picks: [String: ChipPick] = [:]
    private(set) var signingIn: Set<String> = []
    /// The server's home folder, which the card writes as ~.
    private(set) var home = startFolder
    @ObservationIgnored private var homeAsked = false
    @ObservationIgnored private var accountsKey: String?
    @ObservationIgnored private var accountsAt = Date.distantPast
    @ObservationIgnored private var asking = false
    @ObservationIgnored private var pinsSeen: String?
    @ObservationIgnored private let client: GhostShellClient
    @ObservationIgnored private let sessionID: String
    @ObservationIgnored private let refreshIndex: @MainActor () async -> Void
    @ObservationIgnored private var checked: Set<String> = []
    @ObservationIgnored private var inflight: Task<Void, Never>?
    /// Where a reload reads the chips from. A chat's store reads its own chat's, and the Chips page's reads everyone's.
    @ObservationIgnored var read: (@MainActor () async -> ChipList?)?

    init(client: GhostShellClient, sessionID: String, refreshIndex: @escaping @MainActor () async -> Void) { (self.client, self.sessionID, self.refreshIndex) = (client, sessionID, refreshIndex) }

    /// Reads the chips list the first time a chip shows. A chip the server does not list is open, since it has been neither started nor dismissed.
    func load(_ toolID: String) async {
        guard chips[toolID] == nil, !checked.contains(toolID) else { return }
        if let inflight {
            await inflight.value
            if chips[toolID] != nil || checked.contains(toolID) { return }
        }
        checked.insert(toolID)
        await reload()
    }

    /// Reads the server's home, which is the first of its folders. A failed read is tried again by the next card that shows.
    func loadHome() async {
        guard !homeAsked else { return }
        homeAsked = true
        guard let found = (try? await client.folders())?.first else { return homeAsked = false }
        home = found
    }

    private func reload() async {
        let task = Task { [client, sessionID, read] in
            let found = if let read { await read() } else { try? await client.chipList(sessionID: sessionID) }
            if let list = found {
                for chip in list.chips { chips[chip.toolUseId] = chip }
                accountDefault = list.accountDefault
                computerDefault = list.computerDefault
            }
        }
        inflight = task
        await task.value
        inflight = nil
    }

    /// The computer a card names. A stored chip says for itself, and one the server has not stored takes its session's project's.
    func computer(_ record: ChipRecord?) -> String? { record.map(\.computer) ?? computerDefault }

    func pick(_ choice: ChipPick, for toolID: String) { picks[toolID] = choice }

    /// Reads the accounts, at most once in three seconds unless `force`. A change in who is listed, signed in or active asks for the cards again.
    func loadAccounts(force: Bool = false) async {
        guard !asking, force || Date().timeIntervalSince(accountsAt) > 3 else { return }
        asking = true
        defer { asking = false }
        guard let list = try? await client.accounts() else { return }
        await take(list.accounts)
    }

    private func take(_ list: [Account]) async {
        accountsAt = Date()
        let key = list.map { "\($0.id)|\($0.name)|\($0.signedOut)|\($0.active)" }.joined(separator: ",")
        let changed = accountsKey != nil && accountsKey != key
        accounts = list
        accountsKey = key
        if changed { await reload() }
    }

    /// A card drawn from the pins is asked for again when a pin moves.
    func pins(_ key: String) async {
        defer { pinsSeen = key }
        if let seen = pinsSeen, seen != key { await reload() }
    }

    func signIn(_ toolID: String, account: String) async {
        guard signingIn.insert(toolID).inserted else { return }
        defer { signingIn.remove(toolID) }
        problems[toolID] = nil
        do { await take(try await client.signIn(account: account).accounts) } catch { problems[toolID] = error.localizedDescription }
    }

    /// `line` is the account line the card showed. Start posts what it holds, and is refused here when the card disabled it.
    @discardableResult
    func press(start: Bool, _ call: ToolCall, folder: String, line: ChipAccountLine? = nil) async -> Bool {
        let input = call.input
        func text(_ key: String) -> String? { input[key]?.string.flatMap { $0.isEmpty ? nil : $0 } }
        let request = ChipRequest(sessionID: sessionID, toolUseID: call.id, title: text("title") ?? "", tldr: text("tldr") ?? "", prompt: text("prompt") ?? "", cwd: text("cwd"),
                                  folder: folder, model: text("model"), effort: text("effort"), account: start ? line?.post : nil,
                                  on: start ? StartPlace(computer: computer(chips[call.id])) : nil)
        return await send(start: start, request, line: line)
    }

    /// The same press for a row of the Chips page, which holds the whole chip and so needs no tool call.
    @discardableResult
    func press(start: Bool, _ chip: ChipRecord, folder: String, line: ChipAccountLine? = nil) async -> Bool {
        let request = ChipRequest(sessionID: chip.sessionId, toolUseID: chip.toolUseId, title: chip.title, tldr: chip.tldr, prompt: chip.prompt, cwd: chip.cwd.flatMap { $0.isEmpty ? nil : $0 },
                                  folder: folder, model: chip.model.flatMap { $0.isEmpty ? nil : $0 }, effort: chip.effort.flatMap { $0.isEmpty ? nil : $0 }, account: start ? line?.post : nil,
                                  on: start ? StartPlace(computer: chip.computer) : nil)
        return await send(start: start, request, line: line)
    }

    /// Takes a linked computer's chip on this Mac, with the folder and account the offline question showed.
    @discardableResult
    func startHere(_ id: String, _ question: OfflineQuestion) async -> Bool {
        guard var request = retries[id] else { return false }
        (request.folder, request.account, request.here) = (question.folder, question.account, true)
        return await send(start: true, request, line: nil)
    }

    func offlineBinding(_ id: String) -> Binding<OfflineQuestion?> { Binding(get: { self.offline[id] }, set: { self.offline[id] = $0 }) }

    /// True when the server took the press, false when it was refused or never sent.
    private func send(start: Bool, _ request: ChipRequest, line: ChipAccountLine?) async -> Bool {
        if start, let line, !line.ok { return false }
        let id = request.toolUseID
        guard busy.insert(id).inserted else { return false }
        if start { starting.insert(id) }
        defer { busy.remove(id); starting.remove(id) }
        problems[id] = nil
        do {
            let result = start ? try await client.startChip(request) : try await client.dismissChip(request)
            chips[id] = result.chip ?? ChipRecord(toolUseId: id, sessionId: request.sessionID, status: start ? .started : .dismissed, startedId: result.id)
            await refreshIndex()
            return true
        } catch let refusal as StartRefusal {
            // The link changed under the card, which is read again to say where it starts now.
            if refusal.moved { await reload() }
            if let asked = refusal.offline {
                retries[id] = request
                offline[id] = await OfflineQuestion.reading(asked, changed: request.here, client: client)
            } else {
                problems[id] = refusal.message
            }
        } catch GhostShellError.refused(let status, let message, _, _) where status == 409 || (status == 400 && start && line != nil) {
            // Another screen settled it first, or the account the card showed is not the one it would start on. The refusal's body is not kept, so the list says how.
            // The card and the accounts are read again and nothing is posted a second time.
            checked.insert(id)
            await reload()
            if line != nil { await loadAccounts(force: true) }
            if chips[id]?.status == .open || chips[id] == nil { problems[id] = message }
        } catch {
            problems[id] = error.localizedDescription
        }
        return false
    }

    /// What a card or a row says of the account, worked out from the chip the server stored (or, for a chip it has not stored, the default for the chat).
    func state(_ id: String, record: ChipRecord?) -> ChipCardState {
        // The card's account words are the server's: the chip's own, or for a chip it has not stored the default for this chat. The account is the chip's, never the tool input's.
        let card = (record?.status ?? .open) == .open ? (record?.accountCard ?? (record == nil ? accountDefault : nil)) : nil
        let line = chipAccount(card: card, accounts: accounts, named: record?.account, pick: picks[id])
        let signing = line?.state == .signedOut ? accounts?.first { $0.id == line?.id } : nil
        let failure = signing?.stage == .failed ? signing?.problem ?? "" : ""
        return ChipCardState(card: card, line: line, signing: signing, problem: problems[id] ?? (failure.isEmpty ? nil : failure))
    }
}

struct ChipCardState {
    let card: ChipAccountCard?
    let line: ChipAccountLine?
    let signing: Account?
    let problem: String?
}

/// Start session and Dismiss under a suggested task, and once it is settled what became of it. With more than one account listed an open card also says which account
/// Start uses and where that comes from, and offers Change account and Sign in.
struct ChipActions: View {
    @Environment(AppModel.self) private var app
    let call: ToolCall
    let chat: ChatContext

    var body: some View {
        let store = chat.store(ChipStore.self) { ChipStore(client: chat.client, sessionID: chat.sessionID, refreshIndex: { [app] in await app.refreshIndex() }) }
        let record = store.chips[call.id]
        let folder = GroupRules.chipFolder(record: record?.cwd, input: call.input["cwd"]?.string, session: chat.session.cwd)
        let state = store.state(call.id, record: record)
        VStack(alignment: .leading, spacing: macOr(ChatStyle.chipGap, 6)) {
            Text(verbatim: GroupRules.chipStartsIn(folder: folder, home: store.home, model: GroupRules.chipValue(record: record?.model, input: call.input["model"]?.string),
                                                   effort: GroupRules.chipValue(record: record?.effort, input: call.input["effort"]?.string),
                                                   computer: store.computer(record), started: record?.status == .started))
                .font(ChatStyle.monoSmall)
                .foregroundStyle(Self.quiet)
                .pageLeading(4.4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("chip-starts-in")
            if let opens = record?.opensIn, !opens.isEmpty {
                Text(verbatim: opens).font(ChatStyle.monoSmall).foregroundStyle(Self.quiet).pageLeading(4.4).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            if let line = state.line { ChipAccountLineView(line: line, inChat: true) }
            // The page says why a press was refused over the buttons of a task that still waits, and the phone says it under them.
            if macOr(true, false), (record?.status ?? .open) == .open, let problem = state.problem { refusal(problem) }
            ChipButtons(store: store, id: call.id, record: record, state: state, size: Self.button, inChat: true) { start in
                Task { await store.press(start: start, call, folder: folder, line: start ? state.line : nil) }
            }
            .padding(.top, Self.lift)
            if macOr(false, true), let problem = state.problem { refusal(problem) }
        }
        .padding(.top, macOr(0, 6))
        .task(id: call.id) { await store.load(call.id) }
        .chipCardTasks(store: store, state: state)
        .modifier(OfflineAlert(question: store.offlineBinding(call.id)) { question in Task { await store.startHere(call.id, question) } })
    }

    /// The page's button height and colours on the Mac, and its 0.75rem over the buttons less the gap above them.
    static let button: GhostButtonStyle.Size = macOr(.regular, .compact)
    static let quiet = macOr(ChatStyle.muted, AnyShapeStyle(Color.secondary))
    static let stopped = macOr(Color.ghost.destructive, GroupTint.color(.error))
    static let lift: CGFloat = macOr(8 * GhostMetrics.current.scale, 0)

    /// Why the last press was refused. The page says it over the buttons, in the account line's type.
    private func refusal(_ problem: String) -> some View {
        Text(verbatim: problem).font(macOr(ChatStyle.monoSmall, ChatStyle.small)).foregroundStyle(Self.stopped).pageLeading(4.4).accessibilityLabel("Not done: \(problem)")
    }
}

/// What a card and a row of the Chips page both keep fresh: the server's home, the accounts while a card names one, and the pins.
extension View {
    func chipCardTasks(store: ChipStore, state: ChipCardState) -> some View { modifier(ChipCardTasks(store: store, state: state)) }
}

private struct ChipCardTasks: ViewModifier {
    @Environment(AppModel.self) private var app
    let store: ChipStore
    let state: ChipCardState

    func body(content: Content) -> some View {
        let seconds = state.line?.state == .signedOut ? (state.signing?.stage == .waiting ? 2 : 5) : 0
        content
            .task { await store.loadHome() }
            .task(id: state.card != nil) { if state.card != nil { await store.loadAccounts() } }
            .task(id: seconds) {
                while seconds > 0, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(seconds))
                    if !Task.isCancelled { await store.loadAccounts(force: true) }
                }
            }
            .task(id: pinsKey(app.index)) { await store.pins(pinsKey(app.index)) }
    }
}

/// Start session, Sign in, Change account and Dismiss for an open chip, and Open the session or Dismissed once it is settled. `press(true)` is Start.
struct ChipButtons: View {
    @Environment(AppModel.self) private var app
    let store: ChipStore
    let id: String
    let record: ChipRecord?
    let state: ChipCardState
    /// The chat card's buttons are compact on a phone. The Mac's card and the Chips page's rows use the page's default size.
    var size: GhostButtonStyle.Size = .compact
    /// The chat card on the Mac takes the page's `.chip-card` look, which the Chips page's rows do not.
    var inChat = false
    let press: (Bool) -> Void

    var body: some View {
        let busy = store.busy.contains(id)
        let pageLook = inChat && macOr(true, false)
        switch record?.status {
        case .started?:
            if let started = record?.startedId, !started.isEmpty {
                Button("Open the session") { app.navigator.openSession(started) }.buttonStyle(.ghost(.outline, size: size))
            }
        case .dismissed?:
            Text("Dismissed").font(pageLook ? ChatStyle.body : CardType.line).foregroundStyle(pageLook ? ChipActions.quiet : AnyShapeStyle(Color.secondary))
                .pageLeading(pageLook ? 1.8 : 0).preference(key: ChipDismissed.self, value: true)
        default:
            ChipFlow(spacing: pageLook ? 8 * GhostMetrics.current.scale : 8) {
                // A linked computer takes its time to answer a start, so the button says it is under way.
                Button(store.starting.contains(id) && store.computer(record) != nil ? "Starting" : "Start session") { press(true) }
                    .buttonStyle(.ghost(.primary, size: size))
                    .disabled(busy || (state.line.map { !$0.ok } ?? false))
                if let line = state.line, let card = state.card, let accounts = store.accounts {
                    if line.state == .signedOut, let account = line.id {
                        let waiting = state.signing?.stage == .waiting
                        Button(waiting ? "Waiting for the Mac" : "Sign in to \(line.name)") { Task { await store.signIn(id, account: account) } }
                            .buttonStyle(.ghost(.outline, size: size))
                            .disabled(waiting || store.signingIn.contains(id))
                    }
                    ChipAccountMenu(accounts: accounts, card: card, line: line, size: size) { store.pick($0, for: id) }
                }
                Button("Dismiss") { press(false) }
                    .buttonStyle(.ghost(.ghost, size: size))
                    .disabled(busy)
                if busy, !pageLook { ProgressView().controlSize(.small) }
            }
        }
    }
}

/// Set by a dismissed task's actions, so the card around them can fade as the page's does.
struct ChipDismissed: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The sentence under the folder that says which account Start uses and why, in red when Start is stopped, and the chip's note that it leaves its place's pin.
struct ChipAccountLineView: View {
    let line: ChipAccountLine
    /// The chat card draws the line in secondary grey. The Chips page draws it at full strength.
    var tint: Color = .secondary
    var inChat = false

    var body: some View {
        let pageLook = inChat && macOr(true, false)
        let shade = pageLook ? ChipActions.quiet : AnyShapeStyle(tint)
        let stopped = pageLook ? ChipActions.stopped : GroupTint.color(.error)
        VStack(alignment: .leading, spacing: pageLook ? ChatStyle.chipGap : 2) {
            lineBox(Text(verbatim: line.line))
                .foregroundStyle(line.ok ? shade : AnyShapeStyle(stopped))
                .accessibilityIdentifier("chip-account-line")
            if !line.replaces.isEmpty { lineBox(Text(verbatim: line.replaces)).foregroundStyle(shade) }
        }
        .font(ChatStyle.monoSmall)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func lineBox(_ text: Text) -> some View {
        if inChat { text.pageLeading(4.4) } else { text.cssLine(ChatStyle.monoSmallFace, ChatStyle.noticeLine) }
    }
}

/// The Change account control: follow the pins, or one listed account. Its menu is the Account menu's, as `OrganiseMenus` draws it.
struct ChipAccountMenu: View {
    let accounts: [Account]
    let card: ChipAccountCard
    let line: ChipAccountLine
    var size: GhostButtonStyle.Size = .compact
    let pick: (ChipPick) -> Void

    var body: some View {
        Menu {
            ForEach(chipAccountItems(accounts: accounts, card: card, line: line)) { item in
                Toggle(item.value.map { "\(item.label) (\($0))" } ?? item.label, isOn: Binding(get: { item.checked }, set: { _ in if item.picks, let choice = item.pick { pick(choice) } }))
                    .disabled(item.disabled)
            }
        } label: {
            Text("Change account")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.ghost(.ghost, size: size))
        .fixedSize()
        .accessibilityLabel("Change account")
    }
}
