import GhostShellKit
import SwiftUI

public struct AccountsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var state = AccountsState()
    @State private var name = ""
    @FocusState private var addField: Bool
    private let rem = GhostMetrics.current.rem

    public init() {}

    // The page spaces this screen by each item's own margin, so the Mac gets its gaps as padding and the phone keeps its even 16pt.
    public var body: some View {
        let noticeSize = macOr(0.875 * rem, 14)
        FlatForm(spacing: macOr(0, 16)) {
            if let card = chromeCard(state.list?.chrome) {
                BannerCardView(card: card, problem: state.refused["chrome"] ?? "", busy: state.pending.contains("chrome"),
                               onAction: { act("chrome") { try await $0.chromeOpen() } },
                               onDismiss: { act("chrome") { try await $0.chromeSeen() } })
                    .padding(.bottom, macOr(1.25 * rem, 0))
            }
            Text(accountsLead(state.list)).ghostMuted(macOr(rem, ghostBodySize)).macLeading(rem).fixedSize(horizontal: false, vertical: true)
            if let list = state.list {
                // The page's list draws its top rule even with no accounts in it.
                VStack(alignment: .leading, spacing: 0) {
                    Rule()
                    ForEach(list.accounts) { account in
                        AccountRow(account: account, list: list, state: state)
                        Rule()
                    }
                }
                .padding(.top, macOr(1.25 * rem, 0))
                addForm(list).padding(.top, macOr(1.25 * rem, 0))
                VStack(alignment: .leading, spacing: macOr(0.3 * rem, 6)) {
                    Toggle(isOn: Binding(get: { list.autoSwitch }, set: { on in act("auto") { try await $0.setAutoSwitch(on) } })) {
                        Text("Switch accounts by itself").font(.geist(0.875 * rem, weight: .medium)).foregroundStyle(Color.ghost.foreground)
                    }
                    .tint(Color.ghost.primary)
                    .disabled(state.pending.contains("auto"))
                    Text("When the active account runs out of usage, new messages go to another signed-in account. A chat that is mid-turn finishes where it is.")
                        .ghostMuted(macOr(0.8125 * rem, 14)).macLeading(0.8125 * rem).fixedSize(horizontal: false, vertical: true)
                    if let words = state.refused["auto"] { Notice(text: words, size: noticeSize).padding(.top, macOr(0.25 * rem, 0)) }
                }
                .padding(.top, macOr(1.5 * rem, 0))
            } else if state.problem.isEmpty {
                Text("Loading accounts").ghostMuted(macOr(rem, 14)).macLeading(rem)
            }
            if !state.problem.isEmpty { Notice(text: state.problem, size: noticeSize).padding(.top, macOr(0.85 * rem, 0)) }
        }
        .pageHeader("Accounts")
        .onAppear { AccountsPresence.shared.open = true }
        .onDisappear { AccountsPresence.shared.open = false }
        .task(id: model.visible) {
            guard model.visible, let client = model.client else { return }
            repeat { await state.load(client) } while await pause(state.polling)
        }
        .task(id: model.visible) {
            guard model.visible, let client = model.client else { return }
            repeat { await state.refreshPlans(client) } while await pause(60)
        }
    }

    private func act(_ key: String, _ call: @escaping @Sendable (GhostShellClient) async throws -> AccountList) {
        guard let client = model.client else { return }
        Task { await state.act(key, client, call) }
    }

    // The page's placeholder is the muted grey, and the system grey is lighter.
    private var namePrompt: Text { Text("Name, such as Work").foregroundStyle(Color.ghost.mutedForeground) }

    private func addForm(_ list: AccountList) -> some View {
        let clean = cleanName(name)
        return VStack(alignment: .leading, spacing: macOr(0.4 * rem, 6)) {
            Text("Add an account").font(.geist(0.875 * rem, weight: .medium)).foregroundStyle(Color.ghost.foreground)
            HStack(spacing: macOr(0.5 * rem, 8)) {
                TextField("Name", text: $name, prompt: namePrompt)
                    .onChange(of: name) { _, text in if text.count > addNameLimit { name = String(text.prefix(addNameLimit)) } }
                    .onSubmit { add(clean, list) }
                    .focused($addField)
                    .ghostInput(scale: GhostMetrics.current.scale)
                Button("Add and sign in") { add(clean, list) }
                    .disabled(clean.isEmpty || list.waiting || state.pending.contains("add"))
                    .buttonStyle(.ghost(.primary))
            }
            Text("Signing in opens a page in the browser on the Mac. Approve it with the Claude account you want to add.").ghostMuted(0.8125 * rem).macLeading(0.8125 * rem).fixedSize(horizontal: false, vertical: true)
            if let words = state.refused["add"] { Notice(text: words, size: macOr(0.875 * rem, 14)).padding(.top, macOr(0.25 * rem, 0)) }
        }
    }

    private func add(_ clean: String, _ list: AccountList) {
        guard !clean.isEmpty, !list.waiting, let client = model.client else { return }
        Task {
            if await state.act("add", client, { try await $0.addAccount(name: clean) }) { name = "" } else {
                // The page puts the cursor back in the box after a refusal. The phone keeps its keyboard down.
                #if os(macOS)
                addField = true
                #endif
            }
        }
    }
}

struct AccountRow: View {
    @Environment(AppModel.self) private var model
    let account: Account
    let list: AccountList
    let state: AccountsState
    @State private var renaming = false
    @State private var draft = ""
    @State private var saving = false
    @FocusState private var renameField: Bool
    @FocusState private var renameKey: Bool
    @AccessibilityFocusState private var renameButton: Bool
    @State private var selection: TextSelection?
    private let rem = GhostMetrics.current.rem

    // The page spaces a row by each part's own margin, so the Mac gets them as padding and the phone keeps its even 8pt.
    var body: some View {
        let waiting = account.stage == .waiting
        let same = account.sameAs == nil ? "" : sameAccountWords(account, in: list)
        let plan = planRows(account.plan?.limits)
        let alert = macOr(0.8125 * rem, 13)
        let noticeSize = macOr(0.875 * rem, 14)
        VStack(alignment: .leading, spacing: macOr(0, 8)) {
            // The buttons sit beside the details when both fit on a line, and drop under them when they do not, as the page's wrapping row does.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: macOr(VerticalAlignment.center, .top), spacing: macOr(0, 8)) { details; Spacer(minLength: macOr(rem, 8)); actions(waiting: waiting) }
                VStack(alignment: .leading, spacing: macOr(0.5 * rem, 8)) { details; actions(waiting: waiting) }
            }
            if let out = account.out { WarningNote(text: outWords(out), size: alert).padding(.top, macOr(0.6 * rem, 0)) }
            if !same.isEmpty { WarningNote(text: same, size: alert).padding(.top, macOr(0.6 * rem, 0)) }
            if waiting { Text(waitingWords(account)).ghostMuted(macOr(0.8125 * rem, 14)).macLeading(0.8125 * rem).fixedSize(horizontal: false, vertical: true).padding(.top, macOr(0.5 * rem, 0)) }
            if let words = state.refused[account.id] ?? (account.stage == .failed && !account.problem.isEmpty ? account.problem : nil) { Notice(text: words, size: noticeSize).padding(.top, macOr(0.5 * rem, 0)) }
            if !plan.isEmpty, let at = account.plan?.at {
                Text("Plan usage").font(macOr(Font.geist(0.75 * rem, weight: .medium), Font.geist(13))).foregroundStyle(Color.ghost.mutedForeground).padding(.top, macOr(0.75 * rem, 0))
                PlanBars(rows: plan, page: true).padding(.top, macOr(0.5 * rem, 0))
                Text("As of \(planAsOf(at))").ghostMuted(macOr(0.75 * rem, 12)).padding(.top, macOr(0.25 * rem, 0))
            }
            if !account.chats.isEmpty { chats.padding(.top, macOr(0.75 * rem, 0)) }
        }
        .padding(.vertical, macOr(0.85 * rem, 14))
    }

    private var pins: String { pinnedWords(account.pinned) }
    private var noChrome: String { pinnedChromeWords(account, in: list.accounts) }

    private var lineSize: CGFloat { macOr(0.8125 * rem, 14) }

    private var details: some View {
        let meta = [account.email, account.planType].compactMap { $0 }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: macOr(0.1 * rem, 3)) {
            if renaming { renameForm } else { title }
            if !meta.isEmpty { metaLine(meta) }
            Text(signInLine(account)).ghostMuted(lineSize).macLeading(0.8125 * rem)
            if !pins.isEmpty { Text(pins).ghostMuted(lineSize).macLeading(0.8125 * rem) }
            if !noChrome.isEmpty { Text(noChrome).ghostMuted(lineSize).macLeading(0.8125 * rem) }
        }
    }

    // The page lays the email and plan out as spans 0.9rem apart, and the phone keeps its three spaces.
    @ViewBuilder private func metaLine(_ meta: [String]) -> some View {
        #if os(macOS)
        FlowLayout(spacing: 0.9 * rem) { ForEach(meta, id: \.self) { Text($0) } }
            .font(.geistMono(0.75 * rem)).foregroundStyle(Color.ghost.mutedForeground).macLeading(0.75 * rem)
        #else
        Text(meta.joined(separator: "   ")).font(.geistMono(12)).foregroundStyle(Color.ghost.mutedForeground)
        #endif
    }

    private var title: some View {
        HStack(spacing: macOr(0.4 * rem, 6)) {
            Text(account.name).font(.geist(macOr(rem, ghostBodySize), weight: .semibold)).macLeading(rem).foregroundStyle(Color.ghost.foreground)
            if account.active {
                Text("Active").font(.geist(0.75 * rem, weight: .medium)).foregroundStyle(Color.ghost.foreground).padding(.horizontal, 0.5 * rem).padding(.vertical, 0.125 * rem)
                    .background(Color.ghost.secondary, in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
    }

    // The page shows the field alone: Return saves, Escape cancels and the text starts selected. Leaving the box does nothing on the page, and the phone
    // cancels there (docs/parity-iphone.md P16.9).
    private var renameForm: some View {
        TextField("Rename \(account.name)", text: $draft, selection: $selection)
            .labelsHidden()
            .onChange(of: draft) { _, text in if text.count > renameLimit { draft = String(text.prefix(renameLimit)) } }
            .submitLabel(.done)
            .onSubmit(save)
            .onEscape { closeRename() }
            .focused($renameField)
            .onAppear { renameField = true }
            .onChange(of: renameField) { _, focused in
                #if os(iOS)
                if !focused && !saving { closeRename() }
                #endif
            }
            .task {
                // The selection is ignored until the field has taken focus, so it is set a beat later.
                try? await Task.sleep(for: .milliseconds(200))
                #if os(macOS)
                selection = TextSelection(range: draft.startIndex..<draft.endIndex)
                #endif
            }
            .ghostInput()
    }

    private func closeRename() {
        renaming = false
        saving = false
        // The Rename button is not back until the field has gone, so focus moves a beat later.
        DispatchQueue.main.async {
            renameButton = true
            #if os(macOS)
            renameKey = true
            #endif
        }
    }

    private func save() {
        let text = cleanName(draft)
        // A blank or unchanged name ends the form without a request, as the page's does.
        if text.isEmpty || text == cleanName(account.name) { closeRename(); return }
        guard let client = model.client else { return }
        saving = true
        Task {
            if await state.act(account.id, client, { try await $0.rename(account: account.id, name: text) }) { closeRename() } else {
                saving = false
                renameField = true
            }
        }
    }

    @ViewBuilder private func actions(waiting: Bool) -> some View {
        let busy = state.pending.contains(account.id)
        HStack(spacing: macOr(0.5 * rem, 6)) {
            if !account.active && !account.signedOut {
                // The page leaves this button live while its request runs, so a second press is dropped here without dimming it.
                Button("Switch to this") { if !busy { run { try await $0.use(account: account.id) } } }.buttonStyle(.ghost(.outline, size: .compact))
            }
            if needsSignIn(account) {
                Button(waiting ? "Waiting for the Mac" : "Sign in") { run { try await $0.signIn(account: account.id) } }
                    .disabled(busy || waiting || list.waiting)
                    .buttonStyle(.ghost(account.signedOut ? .primary : .outline, size: macOr(.offer, .compact)))
            }
            if !renaming {
                Button("Rename") { draft = account.name; renaming = true }
                    .buttonStyle(.ghost(.ghost, size: .compact))
                    .accessibilityLabel("Rename \(account.name)")
                    .accessibilityFocused($renameButton)
                    .focused($renameKey)
            }
        }
    }

    private func run(_ call: @escaping @Sendable (GhostShellClient) async throws -> AccountList) {
        guard let client = model.client else { return }
        Task { await state.act(account.id, client, call) }
    }

    private var chats: some View {
        VStack(alignment: .leading, spacing: macOr(0.25 * rem, 4)) {
            Text("Running chats").font(.geist(macOr(0.75 * rem, 12), weight: macOr(Font.Weight.medium, .semibold))).foregroundStyle(Color.ghost.mutedForeground)
            VStack(alignment: .leading, spacing: macOr(0.2 * rem, 4)) {
                ForEach(account.chats) { chat in chatRow(chat) }
            }
        }
    }

    // The page links the title in ink with an underline, and the state drops under it when the two do not fit on a line.
    @ViewBuilder private func chatRow(_ chat: RunningChat) -> some View {
        let size = 0.875 * rem
        let link = Button { model.navigator.openSession(chat.id) } label: { Text(chat.title).font(.geist(size)).underline().multilineTextAlignment(.leading) }
            .buttonStyle(.plain).foregroundStyle(Color.ghost.foreground).phoneField()
            .accessibilityLabel(chat.title.isEmpty ? "Untitled" : chat.title)
        let state = Text(chatStateWords(chat.state)).ghostMuted(size)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: macOr(0.6 * rem, 10)) { link; state }
            VStack(alignment: .leading, spacing: 0) { link; state }
        }
    }
}

extension View {
    /// The page's 1.5 line height on the Mac. The phone keeps the line its text had, which 1.3 leaves unchanged.
    func macLeading(_ size: CGFloat) -> some View { ghostLeading(size, macOr(1.5, 1.3)) }
}
