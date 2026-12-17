#if os(macOS)
import AppKit
import GhostShellKit
import SwiftUI

/// The chat's one side panel, as `public/ui/panel.js` draws it: Sub sessions, Terminal and File as tabs, Clear finished commands and Close panel on the right, and a handle on the
/// left edge to resize it when it sits beside the chat. A narrower pane has no room beside the chat, so the panel covers it and has no handle. It is a plain split in the chat's
/// column and never an `.inspector`, which crashed the app (https://github.com/kulesy/ghostshell/issues/173).
struct SidePanel: View {
    @Environment(AppModel.self) private var app
    let chat: ChatContext
    let over: Bool
    let paneWidth: CGFloat
    @FocusState private var focused: Bool

    var body: some View {
        let tabs = chat.offeredTabs
        if let shown = PanelRules.shown(chat.panels.choice(chat.sessionID).tab, in: tabs) {
            VStack(spacing: 0) {
                head(tabs, shown)
                // Every tab stays mounted, so a tab put away keeps its scroll, its draft and its terminal as it was.
                ZStack {
                    ForEach(tabs, id: \.self) { tab in
                        pane(tab, active: tab == shown && app.visible)
                            .opacity(tab == shown ? 1 : 0).allowsHitTesting(tab == shown).disabled(tab != shown).accessibilityHidden(tab != shown)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.ghost.background)
            .overlay(alignment: .leading) { if !over { ResizeHandle(chat: chat, paneWidth: paneWidth) } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(PanelRules.name(tabs))
            .focusable().focused($focused).focusEffectDisabled()
            .onEscape { chat.leavePanel() }
            // Esc reaches only what has the keyboard, so a panel the owner opened takes it. The terminal's own box does that for its tab.
            .onChange(of: chat.panels.want, initial: true) {
                if shown != .terminal, chat.panels.takeWant(chat.sessionID) { focused = true }
            }
        }
    }

    private func head(_ tabs: [PanelKind], _ shown: PanelKind) -> some View {
        PanelHead(tabs: tabs.map(\.tab), selected: shown.rawValue, closeKey: tabs.contains(.terminal) ? "Ctrl+`" : nil, select: { id in
            if let kind = PanelKind(rawValue: id) { chat.panels.select(chat.sessionID, kind) }
        }, close: { chat.closePanel() }) {
            if shown == .terminal { ClearButton(store: chat.terminal) }
        }
    }

    @ViewBuilder private func pane(_ tab: PanelKind, active: Bool) -> some View {
        switch tab {
        case .subs: SubsPane(chat: chat)
        case .terminal: ChatSlots.terminal(chat)
        case .file: ChatSlots.filePanel(chat)
        case .agents: SubagentsPane(active: active)
        }
    }
}

private extension PanelKind {
    var tab: PanelTab {
        switch self {
        case .subs: PanelTab(id: rawValue, label: label, symbol: "list.bullet.indent", shape: .listTree)
        case .agents: PanelTab(id: rawValue, label: label, symbol: "ladybug", shape: .bot)
        case .terminal: PanelTab(id: rawValue, label: label, symbol: "terminal", shape: .terminal)
        case .file: PanelTab(id: rawValue, label: label, symbol: "doc", shape: .file)
        }
    }
}

/// Clear finished commands, which does nothing while every command is still running.
private struct ClearButton: View {
    let store: TerminalStore

    var body: some View {
        PanelHeadButton(label: "Clear finished commands", symbol: "trash", shape: .trash) { Task { await store.clear() } }
            .disabled(!store.state.runs.contains { !$0.running })
    }
}

/// The Sub sessions tab: the group's sessions for a group's chat, and the sessions nested under the chat for any other.
private struct SubsPane: View {
    @Environment(AppModel.self) private var app
    let chat: ChatContext

    var body: some View {
        let cards = chat.store(GroupCards.self) { GroupCards(client: chat.client, refreshIndex: { [app] in await app.refreshIndex() }) }
        SubSessionsPanel(target: GroupRules.groupOfChat(app.index, chat.sessionID), chat: chat.sessionID, cards: cards)
    }
}

/// The Subagents tab: the summary line, then the running cards and the fold of finished ones, which are the iPhone's cards. `active` stops a tab put away from drawing a clock or asking for steps.
private struct SubagentsPane: View {
    @Environment(ChatModel.self) private var model
    let active: Bool
    private static let rem = GhostMetrics.current.rem

    var body: some View {
        let agents = model.agents
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: ChatAgents.summaryLine(agents)).font(.geist(0.8125 * Self.rem, weight: .medium)).foregroundStyle(Color.ghost.foreground).cardLine(0.8125, 1.25)
                    .padding(.top, 0.25 * Self.rem).padding(.horizontal, 0.5 * Self.rem).padding(.bottom, Self.rem)
                AgentCards(agents: agents, active: active).padding(.horizontal, 0.25 * Self.rem)
            }
            .padding(.horizontal, 0.5 * Self.rem).padding(.top, 0.5 * Self.rem).padding(.bottom, Self.rem)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Subagents")
    }
}

/// The page's `.panel-resize`: 0.5rem wide on the panel's left edge with a 1pt line, which grows to 3pt in the ring colour on hover, while dragging and with the keyboard.
/// A drag moves the width as it goes and keeps it when the pointer lets go. Left and Right move it 16pt, 64pt with Shift, and Home and End go to the ends.
private struct ResizeHandle: View {
    let chat: ChatContext
    let paneWidth: CGFloat
    @State private var hovering = false
    @State private var dragging = false
    @State private var from: Double?
    @FocusState private var focused: Bool

    private static let rem = GhostMetrics.current.rem

    var body: some View {
        let width = PanelRules.clamp(chat.panels.width, paneWidth)
        let lit = hovering || dragging || focused
        Color.clear
            .frame(width: 0.5 * Self.rem)
            .overlay(alignment: .leading) { Rectangle().fill(lit ? Color.ghost.ring : Color.ghost.border).frame(width: lit ? 3 : 1) }
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    dragging = true
                    let start = from ?? width
                    from = start
                    // The panel is on the right, so a drag to the left makes it wider.
                    chat.panels.setWidth(PanelRules.clamp(start - drag.translation.width, paneWidth), keep: false)
                }
                .onEnded { _ in
                    dragging = false
                    from = nil
                    chat.panels.setWidth(chat.panels.width)
                })
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat]) { press in
                let key: PanelKey
                switch press.key {
                case .leftArrow: key = .left
                case .rightArrow: key = .right
                case .home: key = .home
                case .end: key = .end
                default: return .ignored
                }
                chat.panels.setWidth(PanelRules.widthByKey(key, shift: press.modifiers.contains(.shift), width: width, paneWidth: paneWidth))
                return .handled
            }
            .accessibilityRepresentation {
                Slider(value: Binding(get: { width }, set: { chat.panels.setWidth($0) }), in: PanelRules.min...PanelRules.widest(paneWidth), step: PanelRules.step) { Text("Resize panel") }
            }
    }
}
#endif
