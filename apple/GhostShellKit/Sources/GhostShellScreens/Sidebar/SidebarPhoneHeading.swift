#if os(iOS)
import GhostShellKit
import SwiftUI

/// A group or built-in section heading on the phone, as the page draws it: the name opens the chat, then New session where the section starts one, its actions, and the chevron that folds.
// NOTE: [3 Dec 2026] EK - The name is a tap gesture with its own label, not a Button: the list merges a heading's content into one AXHeading, so a Button would be its AXPress. See GroupHeadingButton.
struct PhoneHeadingBar: View {
    @Environment(AppModel.self) private var app
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise
    let heading: SidebarHeading
    let count: Int
    let open: Bool
    private let metrics = GhostMetrics.current

    var body: some View {
        let name = heading.title
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                HeadingLabel(heading: heading, count: count)
                if let lamp { StatusDot(dot: lamp) }
            }
                .frame(maxWidth: .infinity, minHeight: metrics.heading, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Open the \(name) chat")
                .accessibilityValue("\(count) session\(count == 1 ? "" : "s")")
                .accessibilityAddTraits(.isButton)
                .onTapGesture { openGroupChat(heading, in: app) }
            if let start {
                Button { app.navigator.show { NewSessionScreen(group: start.group) } } label: {
                    PageIcon(.messageSquarePlus).foregroundStyle(Color.ghost.sidebarForeground)
                        .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("New session in \(start.name)")
            }
            RoutineHeadingTool(heading: heading)
            if let group = heading.group, hasActions(group) {
                Menu {
                    GroupHeadingMenu(heading: heading)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted)
                        .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("Actions for \(group.name)")
            }
            FoldButton(fold: RowFold(open: open, label: open ? "Fold \(name)" : "Unfold \(name)") { state.setOpen(heading.id, !open) })
        }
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
#endif
