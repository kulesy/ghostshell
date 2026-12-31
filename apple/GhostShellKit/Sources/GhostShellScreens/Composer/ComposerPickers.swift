import GhostShellKit
import SwiftUI

/// The permission mode and the model menu of the chat, in the bar under the box. The model menu holds the effort, fast mode and account too, as the page's does.
/// The row wraps when it does not fit, as the page's does, and on the Mac the account the chat runs on shows before the model.
struct ComposerPickers: View {
    let model: ComposerModel
    let compact: Bool
    /// The permission mode on one line and the account, model and effort on the next, at the right.
    var wrapped = false
    #if os(macOS)
    /// The number keys are on the rows only while their menu is open. A standing `keyboardShortcut` could take a digit typed in the message box.
    @State private var modelMenuOpen = false
    #endif

    var body: some View {
        row
        .task(id: model.folder) {
            // A typed folder probes the CLI on the server, so wait for typing to pause.
            if model.chat == nil {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
            }
            await model.loadModels()
        }
        #if os(macOS)
        // The page asks again when the menu opens after a failure, or once a held list is a minute old. `loadModels` returns at once before that.
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { note in
            guard let menu = note.object as? NSMenu, ModelMenuRules.isModelMenu(menu.items.map(\.title)) else { return }
            modelMenuOpen = true
            Task { await model.loadModels() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { note in
            if let menu = note.object as? NSMenu, ModelMenuRules.isModelMenu(menu.items.map(\.title)) { modelMenuOpen = false }
        }
        #endif
    }

    @ViewBuilder private var row: some View {
        // The page puts the permission mode on the left and the account and model on the right, with no chevrons.
        if wrapped {
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 2) { modeMenu; Spacer(minLength: 0) }
                HStack(spacing: 2) { accountLabel; modelMenu }
            }
        } else {
            HStack(spacing: 2) { modeMenu; Spacer(minLength: 8); accountLabel; modelMenu }
        }
    }

    @ViewBuilder private var accountLabel: some View {
        // The page hides the label below 448pt, which every iPhone is in portrait.
        #if os(macOS)
        AccountLabel(model: model)
        #endif
    }

    #if os(macOS)
    private static let font = ChatStyle.body
    #else
    private static let font = Font.geist(0.875 * GhostMetrics.current.rem, weight: .medium)
    #endif
    /// What the menu's 44pt reaches past the page's 2rem button, above and below.
    private static let overhang = macOr(0, (44 - 2 * GhostMetrics.current.rem) / 2)

    /// The effort is the quiet one, as on the page.
    private func ink(_ quiet: Bool) -> AnyShapeStyle { quiet ? ChatStyle.muted : AnyShapeStyle(Color.ghost.foreground) }

    private func framed<Content: View>(_ content: Content) -> some View {
        content
        .font(Self.font)
        .padding(.horizontal, macOr(6, 12)).padding(.vertical, 3)
        #if os(iOS)
        .frame(minWidth: 44, minHeight: 44)
        #else
        // The page's buttons are 2rem tall, which is also the context ring's height beside them.
        .frame(minHeight: 2 * GhostMetrics.current.rem)
        #endif
        .contentShape(Rectangle())
    }

    private func look(_ name: String, _ symbol: String) -> some View {
        framed(Group { if compact || name.isEmpty { Image(systemName: symbol) } else { Text(name) } }.foregroundStyle(ink(false)))
    }

    private func choice<T: Equatable>(_ get: @escaping @MainActor () -> T, _ set: @escaping (T) -> ComposerSetting) -> Binding<T> {
        Binding(get: get, set: { value in Task { await model.pick(set(value)) } })
    }

    /// The page's `pick` button is disabled until the chat's status has loaded. A new session has no chat to wait for.
    private var waiting: Bool { model.chat != nil && model.status == nil }

    private var button: ModelMenuRules.Button {
        ModelMenuRules.button(model: model.shownModel, effort: model.effort, fast: model.fast, listed: model.listedModels)
    }

    private var warning: some View {
        Image(systemName: "exclamationmark.triangle").font(.system(size: 0.875 * GhostMetrics.current.rem)).foregroundStyle(Color.ghost.warningForeground)
    }

    private var remoteConnected: Bool { model.status?.remote?.connected == true }

    /// The page's `pick-line`: the model, Fast, Remote, the quiet effort and a warning at Max. With little room it is the icon, or the word Remote.
    private var modelLook: some View {
        let look = button
        return framed(Group {
            if compact {
                HStack(spacing: 3) {
                    if remoteConnected { Text("Remote") } else { Image(systemName: look.fast ? "bolt.fill" : "cpu") }
                    if look.max { warning }
                }
            } else {
                HStack(spacing: 0.375 * GhostMetrics.current.rem) {
                    Text(look.model ?? "Model")
                    if look.fast { Text("Fast") }
                    if remoteConnected { Text("Remote") }
                    if let effort = look.effort { Text(effort).foregroundStyle(ink(true)) }
                    if look.max { warning }
                }
            }
        }.foregroundStyle(ink(false)))
    }

    private func run(_ pick: ModelMenuRules.Pick?) {
        guard let pick else { return }
        Task {
            switch pick {
            case .model(let id): await model.pick(.model(id))
            case .effort(let id): await model.pick(.effort(id))
            case .fast(let on): await model.pick(.fast(on))
            }
        }
    }

    /// A native submenu has no slot for a value or a trailing icon, so the effort is in the title, as the account's is, and the warning leads.
    private func title(_ text: String, warn: Bool) -> some View {
        Group { if warn { Label(text, systemImage: "exclamationmark.triangle") } else { Text(text) } }
    }

    @ViewBuilder private func rowView(_ row: ModelMenuRules.Row) -> some View {
        if row.disabled {
            Button(row.label) {}.disabled(true)
        } else {
            // A check, or the fast mode switch. A checked row does nothing, as on the page.
            Toggle(isOn: Binding(get: { row.isOn ?? row.checked }, set: { _ in run(row.pick) })) { title(row.label, warn: row.warn) }
                .help(row.tip ?? "")
                #if os(macOS)
                .keyboardShortcut(modelMenuOpen ? row.hint?.first.map { KeyboardShortcut(KeyEquivalent($0), modifiers: []) } : nil)
                #endif
        }
    }

    @ViewBuilder private func rowViews(_ rows: [ModelMenuRules.Row]) -> some View {
        ForEach(rows) { rowView($0) }
    }

    private var items: [ModelMenuRules.Item] {
        ModelMenuRules.menu(model: model.shownModel, effort: model.effort, fast: model.fast, listed: model.listedModels, error: model.modelsError)
    }

    @ViewBuilder private var modelItems: some View {
        let items = items
        ForEach(Array(items.enumerated()), id: \.offset) { at, item in
            switch item {
            case .separator:
                // A heading starts its own section, which the menu already sets apart.
                if !(items.indices.contains(at + 1) && items[at + 1].hasHeading) { Divider() }
            case .group(let name, let heading, let rows):
                if heading { Section(name) { rowViews(rows) } } else { rowViews(rows) }
            case .submenu(let label, let value, let warn, let rows):
                Menu { rowViews(rows) } label: { title(value.map { "\(label): \($0)" } ?? label, warn: warn) }
            }
        }
        // Only an open chat has a process to connect, and an older server sends no `remote`.
        if let remote = model.status?.remote {
            Divider()
            Toggle("Remote Control", isOn: choice({ model.status?.remote?.on ?? false }, { .remote($0) }))
            // The failure reason is the server's words, so nothing in it is read as markup.
            if remote.on {
                #if os(iOS)
                // NOTE: [30 Dec 2026] EK - A no-op button, because iOS draws a menu's plain text as a disabled item at 2.15:1, below the page's 6.56:1.
                // A failure's reason has to be readable. See https://github.com/kulesy/ghostshell/issues/510.
                Button {} label: { Text(verbatim: ComposerOptions.remoteNote(remote)) }
                #else
                Text(verbatim: ComposerOptions.remoteNote(remote))
                #endif
            }
        }
        AccountSubmenu(model: model)
    }

    private var modelMenu: some View {
        Menu { modelItems } label: { modelLook }
        .pickerMenuStyle()
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(waiting)
        .help(button.label)
        .accessibilityLabel(button.label + (remoteConnected ? ", Remote Control connected" : ""))
        .padding(.vertical, -Self.overhang)
    }

    private var modeMenu: some View {
        let name = model.mode.map(ComposerOptions.modeName) ?? "Mode"
        return Menu {
            Picker("Permission mode", selection: choice({ model.mode ?? "" }, { .mode($0) })) {
                ForEach(ComposerOptions.modes) { Text($0.label).tag($0.id) }
            }
            .pickerStyle(.inline)
        } label: {
            look(name, "lock.shield")
        }
        .pickerMenuStyle()
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(waiting)
        .help("Permission mode: \(name)")
        .accessibilityLabel("Permission mode: \(name)")
        .padding(.vertical, -Self.overhang)
    }
}

private extension ModelMenuRules.Item {
    var hasHeading: Bool { if case .group(_, true, _) = self { true } else { false } }
}

private extension View {
    /// The borderless menu draws its label in one colour, which hides the quiet effort. A plain button keeps the label's own colour.
    @ViewBuilder func pickerMenuStyle() -> some View {
        #if os(macOS)
        menuStyle(.button).buttonStyle(.plain)
        #else
        // A menu opening upward from the box is reversed by default, which would put Remote Control's status line above its switch.
        menuStyle(.button).buttonStyle(.plain).menuOrder(.fixed)
        #endif
    }
}

/// What the composer shows of the account: the chat's own, or for a new session the one it will start on.
@MainActor private func accountOf(_ model: ComposerModel, _ app: AppModel) -> OrganiseRules.ChatAccount {
    let index = app.index ?? SessionIndex()
    if let chat = model.chat { return OrganiseRules.chatAccount(index, app.accounts, id: chat.sessionID, status: chat.status) }
    return OrganiseRules.chatAccount(index, app.accounts, group: model.group, parent: model.parent, picked: model.fresh.account)
}

#if os(macOS)
/// The account's name before the model, as the page's `account-label`. Menus are fixed in size, so this is the first thing to shrink.
private struct AccountLabel: View {
    @Environment(AppModel.self) private var app
    let model: ComposerModel
    private let rem = GhostMetrics.current.rem

    var body: some View {
        let name = OrganiseRules.accountLabel(app.accounts, accountOf(model, app).shown)
        if !name.isEmpty {
            CappedWidth(limit: 9 * rem) {
                Text(verbatim: name).font(Font.geist(0.75 * rem)).foregroundStyle(ChatStyle.muted).lineLimit(1).truncationMode(.tail)
            }
            .padding(.trailing, 0.25 * rem)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Account: \(name)")
        }
    }
}
#endif

/// The Account item at the end of the model menu, as the page's: the choice of account, and for an existing chat where it moves when its pin runs out.
private struct AccountSubmenu: View {
    @Environment(AppModel.self) private var app
    let model: ComposerModel

    /// The page shows the pin's name as the item's value, which a native submenu has no place for but its title.
    private func title(_ mine: OrganiseRules.ChatAccount, _ accounts: [Account]) -> String {
        guard let pin = mine.pin else { return "Account" }
        let name = OrganiseRules.accountName(accounts, pin)
        return "Account: \(name.isEmpty ? "Removed" : name)"
    }

    var body: some View {
        let mine = accountOf(model, app)
        if mine.offered, let accounts = app.accounts {
            Divider()
            Menu(title(mine, accounts)) {
                AccountChoices(accounts: accounts, pin: mine.pin, follows: mine.follows, overflow: mine.overflow,
                               pick: { account in Task { await model.pick(.account(account)) } },
                               pickOverflow: model.chat == nil ? nil : { overflow in Task { await model.pick(.overflow(overflow, pin: mine.pin)) } })
            }
        }
    }
}

#if os(macOS)
/// Holds its one child to a width, and no wider than the child wants, which a plain `frame(maxWidth:)` would not.
private struct CappedWidth: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews[0].sizeThatFits(fitted(proposal, subviews[0]))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let fit = fitted(ProposedViewSize(width: bounds.width, height: bounds.height), subviews[0])
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: fit)
    }

    private func fitted(_ proposal: ProposedViewSize, _ child: LayoutSubview) -> ProposedViewSize {
        let ideal = child.sizeThatFits(.unspecified).width
        return ProposedViewSize(width: min(ideal, limit, proposal.width ?? .infinity), height: proposal.height)
    }
}
#endif
