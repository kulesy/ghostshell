#if os(iOS)
import GhostShellKit
import SwiftUI

/// A group heading on the phone, as the page draws it: the name opens the group's chat, then New session in the group, its actions, and the chevron that folds.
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
            HeadingLabel(heading: heading, count: count)
                .frame(maxWidth: .infinity, minHeight: metrics.heading, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Open the \(name) chat")
                .accessibilityValue("\(count) session\(count == 1 ? "" : "s")")
                .accessibilityAddTraits(.isButton)
                .onTapGesture { openGroupChat(heading, in: app) }
            if let group = heading.group {
                Button { app.navigator.show { NewSessionScreen(group: group.id) } } label: {
                    Image(systemName: "square.and.pencil").font(.system(size: 15)).foregroundStyle(Color.ghost.sidebarMuted)
                        .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("New session in \(group.name)")
                if hasActions(group) {
                    Menu {
                        GroupHeadingMenu(heading: heading)
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted)
                            .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .accessibilityLabel("Actions for \(group.name)")
                }
            }
            FoldButton(fold: RowFold(open: open, label: open ? "Fold \(name)" : "Unfold \(name)") { state.setOpen(heading.id, !open) })
        }
    }

    private func hasActions(_ group: SessionGroup) -> Bool {
        organise.features.groupEdits || !OrganiseRules.moveTargets(organise.index.projects, group).isEmpty
    }
}
#endif
