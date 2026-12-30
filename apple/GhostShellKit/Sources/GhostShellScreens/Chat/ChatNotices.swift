import GhostShellKit
import SwiftUI

// Ported from Holds in public/ui/holds.js and from SwitchAndContinue, SpillNotice and BlockedNotice in public/ui/accounts.js. Change them together.

/// What sits between the approvals and the prompt box, in the page's order: held messages, a blocked pin, an overflow account, then the chat's own notice
/// with its switch button.
struct ChatNotices: View {
    @Environment(AppModel.self) private var app
    @Environment(ChatModel.self) private var model
    @Environment(\.windowHeight) private var windowHeight
    @State private var fetched: [Account]?
    @State private var target: AccountRef?
    @State private var problem = ""
    @State private var cardsMovedAt: ContinuousClock.Instant?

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
        let split = ChatNoticeRules.splitHolds(model.chat.status?.holds ?? [])
        let held = ChatNoticeRules.groupHolds(split.rest.map { (id: $0.id, from: $0.from, why: $0.cause) })
        let ended = ChatNoticeRules.groupHolds(model.endedHolds.map { (id: $0.id, from: $0.from, why: $0.outcome) })
        let plan = ChatNoticeRules.blockedPlan(blocked)
        let status = model.chat.status
        let running = ChatNoticeRules.runningLine(row, status, accounts ?? [])
        let apart = OrganiseRules.runningApart(row, status) != nil
        let spill = running.isEmpty ? ChatNoticeRules.spillLine(row, accounts ?? [], status) : running
        let hasHolds = !split.asked.isEmpty || !held.groups.isEmpty || held.hidden > 0 || !ended.groups.isEmpty || ended.hidden > 0
        let shown = hasHolds || plan != nil || !spill.isEmpty || !model.notice.isEmpty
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
                    if hasHolds { holds(split, held, ended).padding(.bottom, Self.lift) }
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
        .onChange(of: ChatNoticeRules.heldCards(model.chat.status?.holds ?? [], ended: model.endedHolds.map(\.id)), initial: true) { cardsMovedAt = .now }
    }

    // MARK: Held messages

    private func holds(_ split: (asked: [ChatHold], earlier: Int, rest: [ChatHold]), _ held: (groups: [HoldGroup], hidden: Int),
                       _ ended: (groups: [HoldGroup], hidden: Int)) -> some View {
        // The page's 40dvh, plus the 8pt the phone's 44pt Allow adds over the page's 36, so the sender stays in view above the buttons.
        HuggingScroll(maxHeight: windowHeight * 0.4 + (GhostMetrics.current.touch ? 8 : 0), anchor: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                more(held.hidden + split.earlier, "earlier held message")
                ForEach(held.groups) { group in
                    let n = group.ids.count
                    holdCard(lit: true, title: "\(ChatNoticeRules.holdLead(n, from: group.from)) \(n == 1 ? "is" : "are") held", text: ChatNoticeRules.holdCause(group.why), dismiss: nil)
                }
                if !held.groups.isEmpty { Text(verbatim: ChatNoticeRules.unseen).font(ChatStyle.body).lineSpacing(ChatStyle.noticeLineSpacing).foregroundStyle(ChatStyle.muted) }
                // Keyed by the hold, so a press and its busy state never move to another message.
                ForEach(split.asked) {
                    HoldDecideCard(hold: $0, bypass: model.chat.status?.mode == "bypassPermissions") { ChatNoticeRules.takesPress(movedAt: cardsMovedAt, at: .now) }
                }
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
        HoldCard(lit: lit, title: title, text: text) {
            if let dismiss {
                Button("Dismiss") { model.dismissHolds(dismiss) }.buttonStyle(.ghost(.ghost, size: .xs))
                    // The phone's 44pt touch area hangs outside the 24pt the page gives the button.
                    .padding(.vertical, GhostMetrics.current.touch ? -10 : 0).padding(.leading, -8).padding(.top, 4)
            }
        }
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

/// The card every hold sits in: the lamp, the heading, why it is held or how it ended, then what can be done.
private struct HoldCard<Content: View>: View {
    let lit: Bool
    let title: String
    let text: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ChatLamp(state: lit ? "waiting" : nil).padding(.top, ChatStyle.noticeLamp).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                // The stack takes a line off wrapped text to make room for the message's scroll, so the text holds its height.
                Text(verbatim: title).font(ChatStyle.body).fontWeight(.medium).tracking(ChatStyle.noticeTracking).foregroundStyle(ChatStyle.text)
                    .fixedSize(horizontal: false, vertical: true).lineBox()
                Text(verbatim: text).font(ChatStyle.body).lineSpacing(ChatStyle.noticeLineSpacing).foregroundStyle(ChatStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
                content
            }
            // Without a zero minimum a child a point too wide, such as the message's scroll, widens the card past the list, which cuts off its right edge.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .padding(ChatStyle.noticePadding)
        .background(ChatStyle.card, in: GhostCorner(ChatStyle.radiusNotice))
        .overlay(GhostCorner(ChatStyle.radiusNotice).strokeBorder(ChatStyle.border))
        .accessibilityElement(children: .contain)
    }
}

/// One held message the owner can let in or drop. Only a press here answers it, so neither button has a shortcut or is a default action.
/// The sender's name, the preview and the error come from elsewhere, so they are drawn and spoken verbatim.
private struct HoldDecideCard: View {
    @Environment(ChatModel.self) private var model
    let hold: ChatHold
    let bypass: Bool
    let takesPress: () -> Bool
    /// The hold that was pressed, so a message that replaces it under the same id has working buttons.
    @State private var sent: String?
    @State private var error = ""
    private static let rem = GhostMetrics.current.rem
    private static let k = GhostMetrics.current.scale
    private var busy: Bool { sent != nil && sent == hold.holdID }

    var body: some View {
        let from = hold.from.isEmpty ? "another session" : hold.from
        HoldCard(lit: true, title: "\(ChatNoticeRules.holdLead(1, from: hold.from)) is held", text: ChatNoticeRules.holdCause(hold.cause)) {
            // A replaced message starts at its top.
            if let preview = hold.preview { quoted(preview.text, from: from).id(hold.holdID) } else { line("GhostShell has no preview of this message.") }
            if hold.preview?.partial == true { line("Part of the message is not shown.") }
            if let preview = hold.preview, TerminalRules.hasHiddenCharacters(preview.text) { line(ChatNoticeRules.hiddenRisk, AnyShapeStyle(Color.ghost.warningForeground)) }
            if bypass { line(ChatNoticeRules.bypassRisk, AnyShapeStyle(Color.ghost.warningForeground)) }
            if !error.isEmpty { line(error, AnyShapeStyle(ChatStyle.removed)) }
            HStack(spacing: 8) {
                Button("Allow") { decide(.deliver) }.buttonStyle(.ghost(.primary, fills: GhostMetrics.current.touch))
                    .accessibilityLabel(Text(verbatim: "Allow message from \(from)"))
                Button("Deny") { decide(.drop) }.buttonStyle(.ghost(.outline, fills: GhostMetrics.current.touch))
                    .accessibilityLabel(Text(verbatim: "Deny message from \(from)"))
            }
            .disabled(busy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
        }
        .accessibilityLabel(Text(verbatim: "Held message from \(from)"))
    }

    private func line(_ text: String, _ ink: AnyShapeStyle = ChatStyle.muted) -> some View {
        Text(verbatim: text).font(ChatStyle.body).lineSpacing(ChatStyle.noticeLineSpacing).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
    }

    // NOTE: [24 Dec 2026] EK - The label sits on the box, never on the selectable text, which crashes SwiftUI (apple/README.md).
    private func quoted(_ text: String, from: String) -> some View {
        HuggingScroll(maxHeight: 8 * Self.rem, fades: .bottom, foot: 2 * Self.rem) {
            // The page's padding sits inside its 1px border, and each line has the card's 1.25rem box, so half its leading sits above the first line and under the last.
            Text(verbatim: text).font(ChatStyle.body).lineSpacing(ChatStyle.noticeLineSpacing).foregroundStyle(ChatStyle.text).selectableMarkdown().frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 0.625 * Self.rem + Self.k).padding(.vertical, 0.5 * Self.rem + Self.k + ChatStyle.noticeLineSpacing / 2)
        }
        // The page bevels the card but rounds the box inside it (`public/ghost.css`).
        .overlay(RoundedRectangle(cornerRadius: GhostMetrics.current.md).strokeBorder(ChatStyle.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Message from \(from)"))
        .padding(.top, 4)
    }

    private func decide(_ decision: HoldDecision) {
        guard !busy, takesPress(), let holdID = hold.holdID else { return }
        (sent, error) = (holdID, "")
        Task {
            if let failed = await model.decideHold(hold.id, holdID: holdID, decision) { (sent, error) = (nil, failed) }
        }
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
