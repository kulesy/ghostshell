import GhostShellKit
import SwiftUI

/// A group or built-in section heading as the page draws it: the name opens the chat, then New session where the section starts one, its actions, and the chevron that folds.
/// On the Mac the New session and actions buttons show while the pointer is over the heading, as the page's do.
// NOTE: [3 Dec 2026] EK - The name is a tap gesture with its own label, not a Button: the list merges a heading's content into one AXHeading, so a Button would be its AXPress. Tapping the name opens the chat, the chevron folds.
struct HeadingBar: View {
    @Environment(AppModel.self) private var app
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise
    let heading: SidebarHeading
    let count: Int
    let open: Bool
    var hovered = false
    @State private var menuOpen = false
    private let metrics = GhostMetrics.current

    var body: some View {
        let name = heading.title
        let touch = metrics.touch
        HStack(spacing: touch ? 0 : metrics.gap) {
            HStack(spacing: metrics.inset) {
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
            if let start {
                Button { app.navigator.startSession(NewSessionStart(group: start.group)) } label: {
                    PageIcon(.messageSquarePlus, size: metrics.touch ? 16 : 15).foregroundStyle(Color.ghost.sidebarForeground)
                        .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("New session in \(start.name)")
                .accessibilityLabel("New session in \(start.name)")
                .drawn(touch || hovered)
            }
            RoutineHeadingTool(heading: heading, shown: hovered)
            if let group = heading.group, hasActions(group) {
                Menu {
                    GroupHeadingMenu(heading: heading)
                } label: {
                    MoreIcon()
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .buttonStyle(MenuOpenStyle { menuOpen = $0 })
                .help("Actions for \(group.name)")
                .accessibilityLabel("Actions for \(group.name)")
                .drawn(touch || hovered || menuOpen)
            }
            FoldButton(fold: RowFold(open: open, label: touch ? (open ? "Fold \(name)" : "Unfold \(name)") : "Sessions in \(name)") { state.setOpen(heading.id, !open) })
        }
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
        let state = headingChat(heading, app)?.state
        return state == .working ? .running : state == .waiting ? .awaiting : nil
    }

    private func hasActions(_ group: SessionGroup) -> Bool {
        organise.features.groupEdits || !OrganiseRules.moveTargets(organise.index.projects, group).isEmpty
    }
}

// The Routines section's chat is Home's, so a project's Routines section has no link to it, as on the page. Nor has a section the server doesn't list.
@MainActor func hasChat(_ heading: SidebarHeading, _ app: AppModel, _ state: SidebarState) -> Bool {
    guard heading.kind != .routineHeading, let index = app.index, GroupRules.target(index, heading.id) != nil else { return false }
    return heading.kind != .routines || SidebarOutline.view(state.project, in: index) == nil
}

/// The session behind a heading's name, once its chat has been booked.
@MainActor func headingChat(_ heading: SidebarHeading, _ app: AppModel) -> GroupChat? {
    app.index.flatMap { GroupRules.target($0, heading.id)?.chat }
}

@MainActor func openGroupChat(_ heading: SidebarHeading, in app: AppModel) {
    app.navigator.show(page: OrganiseRules.groupPage(heading.id)) { GroupScreen(id: heading.id).id(heading.id) }
}
