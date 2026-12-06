import GhostShellKit
import SwiftUI

public struct AccountsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var state = AccountsState()
    @State private var name = ""

    public init() {}

    public var body: some View {
        FlatForm(spacing: 16) {
            if let card = chromeCard(state.list?.chrome) {
                BannerCardView(card: card, problem: state.refused["chrome"] ?? "", busy: state.pending.contains("chrome"),
                               onAction: { act("chrome") { try await $0.chromeOpen() } },
                               onDismiss: { act("chrome") { try await $0.chromeSeen() } })
            }
            Text(state.list.map(accountsLead) ?? "Chats and routines run on the active account.").ghostMuted(ghostBodySize).fixedSize(horizontal: false, vertical: true)
            if let list = state.list {
                // The page's list draws its top rule even with no accounts in it.
                if !list.accounts.isEmpty || macOr(false, true) {
                    VStack(alignment: .leading, spacing: 0) {
                        Rule()
                        ForEach(list.accounts) { account in
                            AccountRow(account: account, list: list, state: state)
                            Rule()
                        }
                    }
                }
                addForm(list)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: Binding(get: { list.autoSwitch }, set: { on in act("auto") { try await $0.setAutoSwitch(on) } })) {
                        Text("Switch accounts by itself").font(.geist(14, weight: macOr(.regular, .medium))).foregroundStyle(Color.ghost.foreground)
                    }
                    .tint(Color.ghost.primary)
                    .disabled(state.pending.contains("auto"))
                    Text("When the active account runs out of usage, new messages go to another signed-in account. A chat that is mid-turn finishes where it is.")
                        .ghostMuted().fixedSize(horizontal: false, vertical: true)
                    if let words = state.refused["auto"] { Notice(text: words) }
                }
            } else if state.problem.isEmpty {
                Text("Loading accounts").ghostMuted()
            }
            if !state.problem.isEmpty { Notice(text: state.problem) }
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

    // The page's placeholder is the muted grey, and the phone's system grey is lighter.
    private var namePrompt: Text {
        #if os(iOS)
        Text("Name, such as Work").foregroundStyle(Color.ghost.mutedForeground)
        #else
        Text("Name, such as Work")
        #endif
    }

    private func addForm(_ list: AccountList) -> some View {
        let clean = cleanName(name)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Add an account").font(.geist(14, weight: .medium)).foregroundStyle(Color.ghost.foreground)
            HStack(spacing: 8) {
                TextField("Name", text: $name, prompt: namePrompt)
                    .onChange(of: name) { _, text in if text.count > addNameLimit { name = String(text.prefix(addNameLimit)) } }
                    .onSubmit { add(clean, list) }
                    .ghostInput()
                Button("Add and sign in") { add(clean, list) }
                    .disabled(clean.isEmpty || list.waiting || state.pending.contains("add"))
                    .buttonStyle(.ghost(.primary))
            }
            Text("Signing in opens a page in the browser on the Mac. Approve it with the Claude account you want to add.").ghostMuted(13).fixedSize(horizontal: false, vertical: true)
            if let words = state.refused["add"] { Notice(text: words) }
        }
    }

    private func add(_ clean: String, _ list: AccountList) {
        guard !clean.isEmpty, !list.waiting, let client = model.client else { return }
        Task { if await state.act("add", client, { try await $0.addAccount(name: clean) }) { name = "" } }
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
    @AccessibilityFocusState private var renameButton: Bool

    var body: some View {
        let waiting = account.stage == .waiting
        let same = account.sameAs == nil ? "" : sameAccountWords(account, in: list)
        let plan = planRows(account.plan?.limits)
        VStack(alignment: .leading, spacing: 8) {
            // The buttons sit beside the details when both fit on a line, and drop under them when they do not, as the page's wrapping row does.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) { details; Spacer(minLength: 8); actions(waiting: waiting) }
                VStack(alignment: .leading, spacing: 8) { details; actions(waiting: waiting) }
            }
            if let out = account.out { Warning(text: outWords(out), mac: macOr(true, false)) }
            if !same.isEmpty { Warning(text: same, mac: macOr(true, false)) }
            if waiting { Text(waitingWords(account)).ghostMuted().fixedSize(horizontal: false, vertical: true) }
            if let words = state.refused[account.id] ?? (account.stage == .failed && !account.problem.isEmpty ? account.problem : nil) { Notice(text: words) }
            if !plan.isEmpty, let at = account.plan?.at {
                Text("Plan usage").ghostMuted(13)
                PlanBars(rows: plan, page: true)
                Text("As of \(planAsOf(at))").ghostMuted(12)
            }
            if !account.chats.isEmpty { chats }
        }
        .padding(.vertical, 14)
    }

    private var pins: String { pinnedWords(account.pinned) }
    private var noChrome: String { pinnedChromeWords(account, in: list.accounts) }

    private var details: some View {
        let meta = [account.email, account.planType].compactMap { $0 }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 3) {
            if renaming { renameForm } else { title }
            if !meta.isEmpty { Text(meta.joined(separator: "   ")).font(.geistMono(12)).foregroundStyle(Color.ghost.mutedForeground) }
            Text(signInLine(account)).ghostMuted()
            if !pins.isEmpty { Text(pins).ghostMuted() }
            if !noChrome.isEmpty { Text(noChrome).ghostMuted() }
        }
    }

    private var title: some View {
        HStack(spacing: 6) {
            Text(account.name).font(.geist(ghostBodySize, weight: .semibold)).foregroundStyle(Color.ghost.foreground)
            if account.active {
                Text("Active").font(.geist(12, weight: .medium)).foregroundStyle(Color.ghost.foreground).padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Color.ghost.muted, in: macOr(AnyShape(GhostShape(GhostRadius.sm)), AnyShape(Capsule())))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var renameForm: some View {
        #if os(iOS)
        // The page shows the field alone: Return saves, and leaving the field cancels.
        TextField("Rename \(account.name)", text: $draft)
            .labelsHidden()
            .onChange(of: draft) { _, text in if text.count > renameLimit { draft = String(text.prefix(renameLimit)) } }
            .submitLabel(.done)
            .onSubmit(save)
            .focused($renameField)
            .onAppear { renameField = true }
            .onChange(of: renameField) { _, focused in if !focused && !saving { closeRename() } }
            .ghostInput()
        #else
        HStack {
            TextField("Rename \(account.name)", text: $draft)
                .labelsHidden()
                .onChange(of: draft) { _, text in if text.count > renameLimit { draft = String(text.prefix(renameLimit)) } }
                .onSubmit(save)
                .ghostInput()
            Button("Save", action: save).disabled(cleanName(draft).isEmpty).buttonStyle(.ghost(.primary, size: .compact))
            Button("Cancel") { renaming = false }.buttonStyle(.ghost(.outline, size: .compact))
        }
        #endif
    }

    private func closeRename() {
        renaming = false
        saving = false
        #if os(iOS)
        DispatchQueue.main.async { renameButton = true }
        #endif
    }

    private func save() {
        let text = cleanName(draft)
        #if os(iOS)
        // A blank or unchanged name ends the form without a request, as the page's does.
        if text.isEmpty || text == cleanName(account.name) { closeRename(); return }
        #endif
        guard !text.isEmpty, let client = model.client else { return }
        saving = true
        Task {
            if await state.act(account.id, client, { try await $0.rename(account: account.id, name: text) }) { closeRename() } else {
                saving = false
                #if os(iOS)
                renameField = true
                #endif
            }
        }
    }

    @ViewBuilder private func actions(waiting: Bool) -> some View {
        let busy = state.pending.contains(account.id)
        HStack(spacing: 6) {
            if !account.active && !account.signedOut {
                Button("Switch to this") { run { try await $0.use(account: account.id) } }.disabled(busy).buttonStyle(.ghost(.outline, size: .compact))
            }
            if needsSignIn(account) {
                Button(waiting ? "Waiting for the Mac" : "Sign in") { run { try await $0.signIn(account: account.id) } }
                    .disabled(busy || waiting || list.waiting)
                    .buttonStyle(.ghost(macOr(GhostButtonStyle.Kind.primary, account.signedOut ? .primary : .outline), size: .compact))
            }
            if !renaming {
                Button("Rename") { draft = account.name; renaming = true }
                    .buttonStyle(.ghost(.ghost, size: .compact))
                    .accessibilityLabel("Rename \(account.name)")
                    .accessibilityFocused($renameButton)
            }
        }
    }

    private func run(_ call: @escaping @Sendable (GhostShellClient) async throws -> AccountList) {
        guard let client = model.client else { return }
        Task { await state.act(account.id, client, call) }
    }

    private var chats: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Running chats").font(.geist(12, weight: .semibold)).foregroundStyle(Color.ghost.mutedForeground)
            ForEach(account.chats) { chat in chatRow(chat) }
        }
    }

    @ViewBuilder private func chatRow(_ chat: RunningChat) -> some View {
        #if os(iOS)
        // The page links the title in ink with an underline, and the state drops under it when the two do not fit on a line.
        let link = Button { model.navigator.openSession(chat.id) } label: { Text(chat.title).font(.geist(14)).underline().multilineTextAlignment(.leading) }
            .buttonStyle(.plain).foregroundStyle(Color.ghost.foreground).phoneField()
            .accessibilityLabel(chat.title.isEmpty ? "Untitled" : chat.title)
        let state = Text(chatStateWords(chat.state)).ghostMuted(14)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) { link; state }
            VStack(alignment: .leading, spacing: 0) { link; state }
        }
        #else
        HStack {
            Button { model.navigator.openSession(chat.id) } label: { Text(chat.title.isEmpty ? "Untitled" : chat.title).font(.geist(14)).lineLimit(1) }
                .buttonStyle(.plain).foregroundStyle(Color.ghost.foreground).phoneField().contentShape(Rectangle())
            Spacer(minLength: 8)
            Text(chatStateWords(chat.state)).ghostMuted(12)
        }
        #endif
    }
}
