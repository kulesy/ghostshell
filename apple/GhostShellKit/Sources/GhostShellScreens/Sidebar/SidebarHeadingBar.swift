import GhostShellKit
import SwiftUI

/// A group or built-in section heading as the page draws it: the name opens the chat, then New session where the section starts one (the phone only for now), its actions, and the chevron that folds.
/// On the Mac the actions button shows while the pointer is over the heading or its menu is open, as the page's does.
// NOTE: [3 Dec 2026] EK - The name is a tap gesture with its own label, not a Button: the list merges a heading's content into one AXHeading, so a Button would be its AXPress. Tapping the name opens the chat, the chevron folds.
struct HeadingBar: View {
    @Environment(AppModel.self) private var app
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise
    let heading: SidebarHeading
    let count: Int
    let open: Bool
    @State private var hovered = false
    @State private var menuOpen = false
    private let metrics = GhostMetrics.current

    var body: some View {
        let name = heading.title
        let touch = metrics.touch
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                HeadingLabel(heading: heading, count: count)
                if let lamp { StatusDot(dot: lamp) }
            }
                .frame(maxWidth: .infinity, minHeight: metrics.heading, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(touch ? "Open the \(name) chat" : opensWords)
                .help(touch ? "" : opensWords)
                .accessibilityValue("\(count) session\(count == 1 ? "" : "s")")
                .accessibilityAddTraits(.isButton)
                .onTapGesture { openGroupChat(heading, in: app) }
            #if os(iOS)
            if let start {
                Button { app.navigator.show { NewSessionScreen(group: start.group) } } label: {
                    PageIcon(.messageSquarePlus).foregroundStyle(Color.ghost.sidebarForeground)
                        .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("New session in \(start.name)")
            }
            #endif
            RoutineHeadingTool(heading: heading)
            if let group = heading.group, hasActions(group) {
                Menu {
                    GroupHeadingMenu(heading: heading)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted)
                        .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .buttonStyle(MenuOpenStyle { menuOpen = $0 })
                .help("Actions for \(group.name)")
                .accessibilityLabel("Actions for \(group.name)")
                .opacity(touch || hovered || menuOpen ? 1 : 0)
            }
            FoldButton(fold: RowFold(open: open, label: touch ? (open ? "Fold \(name)" : "Unfold \(name)") : "Sessions in \(name)") { state.setOpen(heading.id, !open) })
        }
        .onHover { hovered = $0 }
    }

    /// The page's words for the name: "Open Release's session", with the lamp's state after a comma while it is lit.
    private var opensWords: String {
        "Open \(heading.group == nil ? "the \(heading.title) section's" : "\(heading.title)'s") session" + (lamp == .running ? ", working" : lamp == .awaiting ? ", needs you" : "")
    }

    /// What New session starts in, as the page's `startsFrom`: the group, Pinned (which pins), or no group for Started here. The other sections have no button.
    private var start: Start? {
        switch heading.kind {
        case .group: heading.group.map { Start(group: $0.id, name: $0.name) }
        case .pinned: Start(group: ComposerModel.pinnedSection, name: heading.title)
        case .started: Start(group: nil, name: heading.title)
        default: nil
        }
    }

    private struct Start {
        let group: String?
        let name: String
    }

    /// The page's lamp: lit while the heading's own session works or waits.
    private var lamp: SessionDot? {
        let session = heading.group?.session?.state ?? app.index?.sections.first { $0.id == heading.id }?.session?.state
        return session == .working ? .running : session == .waiting ? .awaiting : nil
    }

    private func hasActions(_ group: SessionGroup) -> Bool {
        organise.features.groupEdits || !OrganiseRules.moveTargets(organise.index.projects, group).isEmpty
    }
}

// The Routines section's chat is Home's, so a project's Routines section has no link to it, as on the page.
@MainActor func hasChat(_ heading: SidebarHeading, _ app: AppModel, _ state: SidebarState) -> Bool {
    if heading.kind == .routines, let index = app.index, SidebarOutline.view(state.project, in: index) != nil { return false }
    return heading.kind != .routineHeading
}

@MainActor func openGroupChat(_ heading: SidebarHeading, in app: AppModel) {
    app.navigator.show(page: OrganiseRules.groupPage(heading.id)) { GroupScreen(id: heading.id).id(heading.id) }
}
