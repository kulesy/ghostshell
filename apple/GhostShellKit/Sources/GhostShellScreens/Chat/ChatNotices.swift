import GhostShellKit
import SwiftUI

// Ported from Holds in public/ui/holds.js and from SwitchAndContinue, SpillNotice and BlockedNotice in public/ui/accounts.js. Change them together.

/// What sits between the approvals and the prompt box, in the page's order: held messages, a blocked pin, an overflow account, then the chat's own notice
/// with its switch button.
struct ChatNotices: View {
    @Environment(AppModel.self) private var app
    @Environment(ChatModel.self) private var model
    @Environment(\.chatHeight) private var chatHeight
    @State private var fetched: [Account]?
    @State private var target: AccountRef?
    @State private var problem = ""

    private static let k = GhostMetrics.current.scale
    /// The page's `.dock .notice-action` sits 0.25rem up under what is above it, and `.holds` leaves 0.75rem under it where a notice leaves 0.5rem. The Mac has them
    /// from https://github.com/kulesy/ghostshell/issues/295, and the iPhone keeps the spacing it was tuned to.
    #if os(macOS)
    private static let lift = 4 * k
    #else
    private static let lift: CGFloat = 0
    #endif
    private var accounts: [Account]? { app.accounts ?? fetched }
    private var row: SessionRow? { ChatNoticeRules.row(app.index, model.chat.sessionID) }
    private var blocked: SessionBlock? {
        if let row { return row.blocked }
        return model.chat.status?.blocked
    }
    private var offersSwitch: Bool { model.usageOut && !model.notice.isEmpty }

    var body: some View {
        let held = ChatNoticeRules.groupHolds((model.chat.status?.holds ?? []).map { (id: $0.id, from: $0.from, why: $0.cause) })
        let ended = ChatNoticeRules.groupHolds(model.endedHolds.map { (id: $0.id, from: $0.from, why: $0.outcome) })
        let plan = ChatNoticeRules.blockedPlan(blocked)
        let status = model.chat.status
        let running = ChatNoticeRules.runningLine(row, status, accounts ?? [])
        let apart = OrganiseRules.runningApart(row, status) != nil
        let spill = running.isEmpty ? ChatNoticeRules.spillLine(row, accounts ?? [], status) : running
        let shown = !held.groups.isEmpty || held.hidden > 0 || !ended.groups.isEmpty || ended.hidden > 0 || plan != nil || !spill.isEmpty || !model.notice.isEmpty
        // The tasks sit on a view that always exists, since a modifier on an empty Group never fires and the accounts that fill the spill line would never load.
        VStack(spacing: 0) {
            Color.clear.frame(height: 0).accessibilityHidden(true)
                .task(id: plan != nil || row?.accountSpill != nil || apart) {
                    if plan != nil || row?.accountSpill != nil || apart, app.accounts == nil, fetched == nil { fetched = try? await model.chat.client.accounts().accounts }
                }
                .task(id: model.usageOut) { if model.usageOut { await app.loadAccounts() } }
                .task(id: offersSwitch) {
                    target = nil
                    if offersSwitch { target = try? await model.chat.client.banners().accounts?.out?.to }
                }
            if shown {
                VStack(alignment: .leading, spacing: 8) {
                    if !held.groups.isEmpty || held.hidden > 0 || !ended.groups.isEmpty || ended.hidden > 0 { holds(held, ended).padding(.bottom, Self.lift) }
                    if let plan, let blocked { blockedNotice(plan, blocked) }
                    if !spill.isEmpty { hint(spill) }
                    if !model.notice.isEmpty { DockNotice(text: model.notice) }
                    if offersSwitch { switchAction }
                }
                .frame(maxWidth: ChatStyle.column, alignment: .leading)
                .padding(.horizontal, ChatStyle.threadInset).padding(.top, 8)
                .frame(maxWidth: .infinity)
                .background(ChatStyle.dock)
            }
        }
        .layoutPriority(0.5)
        .onChange(of: blocked?.message) { problem = "" }
    }

    // MARK: Held messages

    private func holds(_ held: (groups: [HoldGroup], hidden: Int), _ ended: (groups: [HoldGroup], hidden: Int)) -> some View {
        HuggingScroll(maxHeight: chatHeight * 0.4, anchor: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                more(held.hidden, "earlier held message")
                ForEach(held.groups) { group in
                    let n = group.ids.count
                    holdCard(lit: true, title: "\(ChatNoticeRules.holdLead(n, from: group.from)) \(n == 1 ? "is" : "are") held", text: ChatNoticeRules.holdCause(group.why), dismiss: nil)
                }
                if !held.groups.isEmpty { Text(verbatim: ChatNoticeRules.unseen).font(ChatStyle.body).foregroundStyle(ChatStyle.muted) }
                more(ended.hidden, "earlier undelivered message")
                ForEach(ended.groups) { group in
                    let n = group.ids.count
                    holdCard(lit: false, title: "\(ChatNoticeRules.holdLead(n, from: group.from)) \(n == 1 ? "was" : "were") not delivered", text: ChatNoticeRules.holdEnd(group.why),
                             dismiss: group.ids)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func more(_ count: Int, _ what: String) -> some View {
        if count > 0 { Text(verbatim: ChatText.plural(count, what)).font(ChatStyle.body).foregroundStyle(ChatStyle.muted) }
    }

    private func holdCard(lit: Bool, title: String, text: String, dismiss: [String]?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ChatLamp(state: lit ? "waiting" : nil).padding(.top, ChatStyle.noticeLamp).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(ChatStyle.body).fontWeight(.medium).tracking(ChatStyle.noticeTracking).foregroundStyle(ChatStyle.text).lineBox()
                Text(verbatim: text).font(ChatStyle.body).lineSpacing(ChatStyle.noticeLineSpacing).foregroundStyle(ChatStyle.muted)
                if let dismiss {
                    Button("Dismiss") { model.dismissHolds(dismiss) }.buttonStyle(.ghost(.ghost, size: .xs)).padding(.leading, -8).padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(ChatStyle.noticePadding)
        .background(ChatStyle.card, in: GhostCorner(ChatStyle.radiusNotice))
        .overlay(GhostCorner(ChatStyle.radiusNotice).strokeBorder(ChatStyle.border))
        .accessibilityElement(children: .contain)
    }

    // MARK: The notice and what sits under it

    private func hint(_ text: String) -> some View {
        Text(verbatim: text).font(.geist(13 * Self.k, relativeTo: .footnote)).foregroundStyle(ChatStyle.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.top, -Self.lift)
    }

    /// Under a turn that ran out of usage: the switch to the account the server picked, or why a switch would not move this chat.
    @ViewBuilder private var switchAction: some View {
        let stays = ChatNoticeRules.pinnedStay(row, accounts ?? [], model.chat.status)
        if row?.accountSpill != nil {
            EmptyView()
        } else if !stays.isEmpty {
            hint(stays)
        } else if let target {
            actions { Button("Switch to \(target.name) and continue") { Task { await switchAndContinue(target) } }.buttonStyle(.ghost(.outline)) }
        }
    }

    private func switchAndContinue(_ target: AccountRef) async {
        do {
            _ = try await model.chat.client.use(account: target.id, continue: model.chat.sessionID)
            model.say("")
        } catch { model.say(error.localizedDescription) }
    }

    /// The page's `.notice-action`: buttons that wrap onto the next line when they do not fit.
    private func actions<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        FlowLayout(spacing: 8) { content() }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, -Self.lift)
    }

    // MARK: A pin that blocks the chat

    @ViewBuilder private func blockedNotice(_ plan: BlockedPlan, _ blocked: SessionBlock) -> some View {
        DockNotice(text: plan.message)
        actions {
            if let account = plan.signIn {
                Button("Sign in to \(account.name)") { run { try await signIn(account.id) } }.buttonStyle(.ghost(.outline))
            }
            if let change = plan.change, let accounts {
                Menu(plan.changeLabel) {
                    ForEach(OrganiseRules.accountChoices(accounts, pin: blocked.account?.id, follows: "")) { choice in
                        Toggle(choice.label, isOn: Binding(get: { choice.checked }, set: { _ in run { try await repin(change, to: choice.account) } })).disabled(!choice.picks)
                    }
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.ghost(.outline)).fixedSize()
            }
            if let clear = plan.clear {
                Button(plan.clearLabel) { run { try await repin(clear, to: nil) } }.buttonStyle(.ghost(.outline))
            }
            if let routine = plan.routine {
                Button("Open the routine") { openRoutine(routine) }.buttonStyle(.ghost(.outline))
            }
        }
        if !problem.isEmpty { DockNotice(text: problem) }
    }

    private func run(_ step: @escaping @MainActor () async throws -> Void) {
        problem = ""
        Task {
            do { try await step() } catch { problem = error.localizedDescription }
        }
    }

    private func signIn(_ account: String) async throws {
        fetched = try await model.chat.client.signIn(account: account).accounts
        await app.loadAccounts()
    }

    /// Pins or clears at the level that holds the pin, then drops the notice and reads the list again, as the page's `repin` does.
    private func repin(_ at: SessionBlock.Pin, to account: String?) async throws {
        guard let kind = PinKind(rawValue: at.kind) else { return }
        try await model.chat.client.pinAccount(kind, id: at.id, account: account)
        model.chat.status?.blocked = nil
        await app.refreshIndex()
    }

    private func openRoutine(_ id: String) {
        if app.routines.features.routineEdits { app.navigator.show(page: routinePage(id)) { RoutineFormScreen(id: id) } } else { app.navigator.show(page: "routines") { RoutinesScreen() } }
    }
}

/// The page's `.dock .notice`: the destructive colour on a card, with no button of its own.
struct DockNotice: View {
    let text: String
    private static let k = GhostMetrics.current.scale

    var body: some View {
        Text(verbatim: text).font(ChatStyle.body).lineSpacing(ChatStyle.noticeLineSpacing).foregroundStyle(ChatStyle.removed).textSelection(.enabled).lineBox()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 11 * Self.k, leading: 17 * Self.k, bottom: 11 * Self.k, trailing: 17 * Self.k))
            .background(ChatStyle.card, in: GhostCorner(ChatStyle.radiusNotice))
            .overlay(GhostCorner(ChatStyle.radiusNotice).strokeBorder(ChatStyle.border))
    }
}

private extension View {
    /// The page's 1.25rem line box, which a one-line title or notice fills and the Mac's text alone does not.
    @ViewBuilder func lineBox() -> some View {
        #if os(macOS)
        frame(minHeight: 20 * GhostMetrics.current.scale)
        #else
        self
        #endif
    }
}
