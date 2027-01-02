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
    /// The group above ends in a row, which already leaves 1pt under itself.
    var afterRow = false
    /// The section above this one, whose ring hides this heading's rule.
    var above: String?
    var top: ((CGFloat) -> Void)?
    @State private var hovered = false
    private let metrics = GhostMetrics.current

    var body: some View {
        let open = state.isOpen(heading.id)
        let sub = heading.kind == .routineHeading
        let ringed = state.ring == WalkStop.key(.heading, heading.id)
        // The name opens the chat and only the chevron folds, as on the page. A routine's heading has no chat, so the whole heading folds.
        let opensChat = hasChat(heading, app, state)
        // The page fills the heading whose chat is open, as it does an open session's row.
        let current = opensChat && (app.navigator.page == OrganiseRules.groupPage(heading.id) || headingChat(heading, app).map { $0.id == app.navigator.selectedSessionID } ?? false)
        let renaming: OrganiseModel.Naming? = {
            guard let named = organise.naming, let group = heading.group, named.target == .group(group.id) else { return nil }
            return named
        }()
        let ruled = !first && !sub
        let ruleHidden = metrics.touch && organise.coversRule(of: heading.id, after: above)
        VStack(spacing: 0) {
            // The page pads each group above and below, and draws the rule inside the lower group's padding.
            if ruled {
                let rowGap: CGFloat = metrics.touch ? 0 : 1
                Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1).padding(.trailing, metrics.touch ? 8 : 0).opacity(ruleHidden ? 0 : 1)
                    .padding(.top, metrics.rule - (afterRow ? rowGap : 0)).padding(.bottom, metrics.rule - rowGap)
            }
            HStack(spacing: metrics.gap) {
                if let renaming {
                    SidebarNameField(naming: renaming, heading: true).id(renaming.id)
                } else {
                    if opensChat {
                        HeadingBar(heading: heading, count: count, open: open, hovered: hovered || ringed)
                    } else {
                        HeadingLabel(heading: heading, count: count)
                        Spacer(minLength: 4)
                        RoutineHeadingTool(heading: heading, shown: hovered || ringed)
                        FoldButton(fold: RowFold(open: open, label: open ? "Fold \(heading.title)" : "Unfold \(heading.title)") { state.setOpen(heading.id, !open) }, muted: !(hovered || ringed))
                            // The page's chevron stands 2pt further in where no buttons share the heading.
                            .offset(x: metrics.touch && !sub ? -2 : 0)
                    }
                }
            }
            .padding(.leading, metrics.inset)
            .padding(.trailing, metrics.end)
            .frame(minHeight: metrics.heading)
            .sidebarBox((hovered || current) && renaming == nil, ringed: ringed)
            .onHover { hovered = $0 }
            // The page pads the first group too, where no rule is drawn. A phone's label already sits a point down in its row.
            .padding(.top, first ? (metrics.touch ? 0.5 * metrics.rem - 1 : metrics.rule) : 0)
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top?($0) }
        .contentShape(Rectangle())
        .onTapGesture { if renaming == nil, !opensChat { state.setOpen(heading.id, !open) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(heading.title)
        .accessibilityAddTraits(.isHeader)
        .contextMenu { HeadingMenuSlot(heading: heading) }
        // A phone's ring starts at the section's own rule, and the one round the section above ends there.
        .modifier(HeadingSlot(heading: heading, count: count, ringTop: metrics.touch && ruled ? metrics.rule : 0))
        .overlay(alignment: .top) { if metrics.touch, let above { RingTail(section: above) } }
        .sidebarListRow(ringed: ringed)
        .selectionDisabled()
        .id(heading.id)
    }
}

/// A heading's name in bold tracked capitals, with its session count.
struct HeadingLabel: View {
    let heading: SidebarHeading
    let count: Int
    private let metrics = GhostMetrics.current

    var body: some View {
        let sub = heading.kind == .routineHeading
        let touch = metrics.touch
        HStack(spacing: touch ? 8 : metrics.inset) {
            Text(heading.title)
                .font(.geist(metrics.headingFont, weight: sub ? .medium : .semibold, relativeTo: .caption))
                .textCase(sub ? nil : .uppercase)
                .tracking(sub ? 0 : 0.96)
                .foregroundStyle(sub ? Color.ghost.sidebarMuted : Color.ghost.sidebarForeground)
                .lineLimit(1)
            // The page's `.badge.count`: 12px medium figures, 4px in from each side of a box at least 20px wide.
            Text("\(count)").font(.geist(touch ? 12 : metrics.countFont, weight: .medium, relativeTo: .caption2)).monospacedDigit().foregroundStyle(Color.ghost.sidebarMuted)
                .padding(.horizontal, touch ? 4 : 0)
                .frame(minWidth: touch ? 20 : 18.75)
                .accessibilityLabel("\(count) session\(count == 1 ? "" : "s")")
        }
        // The page's label sits a point lower against the heading's icons.
        .offset(y: touch ? 1 : 0)
    }
}

/// The field in the list while a new group is being named, drawn like a heading. On a phone its box starts where a row does, as the page's does.
struct NewGroupRow: View {
    /// The list scrolls to the row by this, which it must see on the row itself before the row is drawn.
    static let scrollID = "new-group"
    @Environment(OrganiseModel.self) private var organise

    var body: some View {
        if let naming = organise.naming, naming.target == .newGroup {
            SidebarNameField(naming: naming, heading: true).id(naming.id).padding(.leading, GhostMetrics.current.touch ? 0 : GhostMetrics.current.inset).sidebarListRow().selectionDisabled()
        }
    }
}

/// A search result group's label, drawn as a heading with no fold.
struct SectionLabel: View {
    let title: String

    var body: some View {
        Text(title).font(.geist(GhostMetrics.current.headingFont, weight: .semibold, relativeTo: .caption)).textCase(.uppercase).tracking(0.96)
            .foregroundStyle(Color.ghost.sidebarForeground)
            .padding(.leading, GhostMetrics.current.inset)
            .frame(maxWidth: .infinity, minHeight: GhostMetrics.current.heading, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .sidebarListRow()
            .selectionDisabled()
    }
}
