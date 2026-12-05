import GhostShellKit
import SwiftUI

/// A section, group or routine heading drawn as an ordinary row of the list, so a long press opens its menu. Its name is in bold tracked capitals,
/// the count follows it, and the fold chevron ends the row. A rule above it separates it from the group before.
// NOTE: [11 Nov 2026] EK - Not a Section header: a header takes a long press as a tap on the fold and never opens a context menu. See SidebarSections.
struct HeadingRow: View {
    @Environment(AppModel.self) private var app
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise
    let heading: SidebarHeading
    let count: Int
    var first = false
    private let metrics = GhostMetrics.current

    var body: some View {
        let open = state.isOpen(heading.id)
        let sub = heading.kind == .routineHeading
        // On a phone the name opens the chat and only the chevron folds, as on the page.
        let opensChat: Bool = {
            #if os(iOS)
            hasChat(heading, app, state)
            #else
            false
            #endif
        }()
        let renaming: OrganiseModel.Naming? = {
            guard let named = organise.naming, let group = heading.group, named.target == .group(group.id) else { return nil }
            return named
        }()
        VStack(spacing: 0) {
            // The page puts 8pt of group padding each side of the rule, and rows already leave 2pt below themselves.
            if !first && !sub { Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1).padding(.trailing, 8).padding(.vertical, metrics.rule) }
            HStack(spacing: 6) {
                if let renaming {
                    SidebarNameField(naming: renaming, heading: true).id(renaming.id)
                } else {
                    #if os(iOS)
                    if opensChat {
                        PhoneHeadingBar(heading: heading, count: count, open: open)
                    } else {
                        HeadingLabel(heading: heading, count: count)
                        Spacer(minLength: 4)
                        FoldButton(fold: RowFold(open: open, label: open ? "Fold \(heading.title)" : "Unfold \(heading.title)") { state.setOpen(heading.id, !open) })
                    }
                    #else
                    HeadingLabel(heading: heading, count: count)
                    Spacer(minLength: 4)
                    // The page keeps the chat icon for real groups. Ungrouped and the built-in sections have no group chat there.
                    if heading.kind == .group { HeadingAccessorySlot(heading: heading) }
                    FoldButton(fold: RowFold(open: open, label: open ? "Fold \(heading.title)" : "Unfold \(heading.title)") { state.setOpen(heading.id, !open) })
                    #endif
                }
            }
            .padding(.leading, 6)
            .frame(minHeight: metrics.heading)
        }
        .contentShape(Rectangle())
        .onTapGesture { if renaming == nil, !opensChat { state.setOpen(heading.id, !open) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(heading.title)
        .accessibilityAddTraits(.isHeader)
        .contextMenu { HeadingMenuSlot(heading: heading) }
        .modifier(HeadingSlot(heading: heading))
        .sidebarListRow()
        .selectionDisabled()
    }
}

/// A heading's name in bold tracked capitals, with its session count.
struct HeadingLabel: View {
    let heading: SidebarHeading
    let count: Int
    private let metrics = GhostMetrics.current

    var body: some View {
        let sub = heading.kind == .routineHeading
        HStack(spacing: 6) {
            Text(heading.title)
                .font(.geist(metrics.headingFont, weight: sub ? .medium : .semibold, relativeTo: .caption))
                .textCase(sub ? nil : .uppercase)
                .tracking(sub ? 0 : 0.96)
                .foregroundStyle(Color.ghost.sidebarForeground)
                .lineLimit(1)
            Text("\(count)").font(.geist(metrics.countFont, relativeTo: .caption2)).monospacedDigit().foregroundStyle(Color.ghost.sidebarMuted)
                .accessibilityLabel("\(count) session\(count == 1 ? "" : "s")")
        }
    }
}

/// The field at the top of the list while a new group is being named, drawn like a heading.
struct NewGroupRow: View {
    @Environment(OrganiseModel.self) private var organise

    var body: some View {
        if let naming = organise.naming, naming.target == .newGroup {
            SidebarNameField(naming: naming, heading: true).id(naming.id).padding(.leading, 6).sidebarListRow().selectionDisabled()
        }
    }
}

/// A search result group's label, drawn as a heading with no fold.
struct SectionLabel: View {
    let title: String

    var body: some View {
        Text(title).font(.geist(GhostMetrics.current.headingFont, weight: .semibold, relativeTo: .caption)).textCase(.uppercase).tracking(0.96)
            .foregroundStyle(Color.ghost.sidebarForeground)
            .padding(.leading, 6)
            .frame(maxWidth: .infinity, minHeight: GhostMetrics.current.heading, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .sidebarListRow()
            .selectionDisabled()
    }
}
