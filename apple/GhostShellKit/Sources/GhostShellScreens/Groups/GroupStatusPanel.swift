#if os(macOS)
import GhostShellKit
import SwiftUI

/// The page's `GroupStatus` (public/ui/group-status.js): the panel a server without `subStatus` draws between a group's chat head and its thread. A summary line folds it,
/// and under it come the live parts, then a fold for the idle and the archived sessions. The folds are kept per group, as the page keeps them in `groupShut` and `groupMore`.
struct GroupStatusPanel: View {
    let target: GroupTarget
    @Environment(\.windowHeight) private var windowHeight
    @AppStorage("groupShut") private var shutKept = ""
    @AppStorage("groupMore") private var moreKept = ""
    @State private var width: CGFloat = 0
    private static let rem = GhostMetrics.current.rem

    var body: some View {
        let rem = Self.rem
        let members = GroupRules.members(of: target)
        let buckets = GroupRules.buckets(members)
        let open = !Self.set(shutKept).contains(target.id)
        let gutter = max(0.5 * rem, (width - 46 * rem) / 2)
        let sumHeight = 2.25 * rem
        VStack(spacing: 0) {
            Fold(label: GroupRules.statusSummary(buckets, archived: target.archived), font: .geist(0.8125 * rem, weight: .medium), open: open, radius: 0, expandedLabel: "Sessions in \(target.name)") {
                shutKept = Self.join(GroupRules.flipped(Self.set(shutKept), target.id))
            }
            .padding(.horizontal, gutter).frame(minHeight: sumHeight)
            if open {
                HuggingScroll(maxHeight: max(0, 0.4 * windowHeight - sumHeight)) {
                    VStack(alignment: .leading, spacing: 0.25 * rem) {
                        ForEach(GroupBucket.live, id: \.self) { bucket in
                            if let rows = buckets[bucket], !rows.isEmpty { Part(label: bucket.label, rows: rows, wide: width >= 36 * rem) }
                        }
                        if !(buckets[.idle] ?? []).isEmpty || target.archived > 0 {
                            Rest(target: target, idle: buckets[.idle] ?? [], wide: width >= 36 * rem, open: Self.set(moreKept).contains(target.id)) {
                                moreKept = Self.join(GroupRules.flipped(Self.set(moreKept), target.id))
                            }
                        }
                        if members.isEmpty, target.archived == 0 { Text(GroupRules.emptyNote(target)).font(.geist(0.8125 * rem)).foregroundStyle(Color.ghost.mutedForeground).padding(0.5 * rem) }
                    }
                    .padding(.horizontal, gutter).padding(.bottom, 0.5 * rem)
                }
            }
        }
        .foregroundStyle(Color.ghost.sidebarForeground)
        .background(Color.ghost.sidebar)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sessions in \(target.name)")
    }

    // The page keeps each fold as an object of group ids, so the Mac keeps the ids in one line of text.
    private static func set(_ kept: String) -> Set<String> { Set(kept.split(separator: "\n").map(String.init)) }
    private static func join(_ ids: Set<String>) -> String { ids.sorted().joined(separator: "\n") }
}

extension GroupBucket {
    /// The parts the panel always draws, before the fold for the idle.
    fileprivate static let live: [GroupBucket] = [.needs, .working, .recent]
}

/// A full-width fold button: the words, and a chevron at the end that turns down when open.
private struct Fold: View {
    let label: String
    let font: Font
    let open: Bool
    let radius: CGFloat
    var expandedLabel: String?
    let action: () -> Void
    @State private var hover = false
    private let rem = GhostMetrics.current.rem

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0.5 * rem) {
                Text(verbatim: label).font(font).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                PageIcon(.chevronRight, size: rem).rotationEffect(.degrees(open ? 90 : 0)).animation(.easeInOut(duration: 0.2), value: open)
            }
            .padding(.horizontal, 0.5 * rem).padding(.vertical, 0.25 * rem)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hover ? Color.ghost.sidebarAccent : .clear, in: GhostShape(radius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityValue(open ? "expanded" : "collapsed")
    }
}

/// One part of the panel: a heading with its count, and a row for each session.
private struct Part<Extra: View>: View {
    let label: String
    let rows: [SessionRow]
    var count: Int?
    let wide: Bool
    @ViewBuilder var extra: Extra
    private let rem = GhostMetrics.current.rem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\(label) (\(count ?? rows.count))").font(.geist(0.75 * rem, weight: .semibold))
                .padding(.horizontal, 0.5 * rem).padding(.vertical, 0.25 * rem)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0.125 * rem) {
                ForEach(rows) { Member(row: $0, wide: wide) }
            }
            extra
        }
    }
}

extension Part where Extra == EmptyView {
    fileprivate init(label: String, rows: [SessionRow], count: Int? = nil, wide: Bool) {
        self.init(label: label, rows: rows, count: count, wide: wide) { EmptyView() }
    }
}

/// A session as a sidebar row shows it: its mark, name, folder and branch, state and when it last ran. Wide, they share a line.
private struct Member: View {
    @Environment(AppModel.self) private var app
    let row: SessionRow
    let wide: Bool
    @State private var hover = false
    private let rem = GhostMetrics.current.rem

    var body: some View {
        let title = row.title.isEmpty ? SidebarOutline.untitled : row.title
        let meta = GroupRules.memberMeta(row)
        let when = SidebarOutline.when(row.lastActivityAt)
        let muted = hover ? Color.ghost.sidebarForeground : Color.ghost.mutedForeground
        Button { app.navigator.openSession(row.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0.5 * rem) {
                    StatusDot(dot: row.dot).frame(width: 0.75 * rem).accessibilityHidden(true)
                    Text(verbatim: title).font(.geist(0.875 * rem)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                    if wide { Text(verbatim: meta).font(.geist(0.75 * rem)).foregroundStyle(muted).lineLimit(1).truncationMode(.tail).frame(width: 18 * rem, alignment: .trailing) }
                    Text(verbatim: when).font(.geist(0.75 * rem).monospacedDigit()).foregroundStyle(muted).lineLimit(1).frame(width: wide ? 3.5 * rem : nil, alignment: .trailing)
                }
                if !wide, !meta.isEmpty {
                    Text(verbatim: meta).font(.geist(0.75 * rem)).foregroundStyle(muted).lineLimit(1).truncationMode(.tail).padding(.leading, 1.25 * rem)
                }
            }
            .padding(.horizontal, 0.5 * rem).padding(.vertical, (wide ? 0.25 : 0.375) * rem)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hover ? Color.ghost.sidebarAccent : .clear, in: GhostShape(GhostRadius.md))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, meta, when].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// The fold for the idle and the archived. The archived sessions are read from the server only while it is open.
private struct Rest: View {
    @Environment(AppModel.self) private var app
    let target: GroupTarget
    let idle: [SessionRow]
    let wide: Bool
    let open: Bool
    let flip: () -> Void
    @State private var archived: [SessionRow]?
    @State private var problem = ""
    @State private var limit = GroupRules.archivedShown
    private let rem = GhostMetrics.current.rem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Fold(label: "Idle and archived (\(idle.count + target.archived))", font: .geist(0.75 * rem, weight: .semibold), open: open, radius: GhostRadius.md, action: flip)
            if open {
                if !idle.isEmpty { Part(label: "Idle", rows: idle, wide: wide) }
                if target.archived > 0 { archivedPart }
            }
        }
    }

    @ViewBuilder private var archivedPart: some View {
        let failed = problem.isEmpty ? nil : "Could not load the archived sessions: \(problem)"
        Group {
            if let archived {
                if !archived.isEmpty {
                    Part(label: "Archived", rows: Array(archived.prefix(limit)), count: archived.count, wide: wide) {
                        let more = GroupRules.showMore(total: archived.count, limit: limit)
                        if more > 0 {
                            Button("Show \(more) more") { limit += GroupRules.archivedShown }
                                .buttonStyle(.plain).font(.geist(0.875 * rem, weight: .medium)).foregroundStyle(Color.ghost.sidebarForeground)
                                .padding(.horizontal, 0.75 * rem).frame(height: 2 * rem)
                                .padding(.top, 0.25 * rem).padding(.leading, 0.5 * rem)
                        }
                    }
                }
                if let failed { note(failed) }
            } else {
                note(failed ?? "Loading the archived sessions")
            }
        }
        // The page reads again when the group's count of archived sessions changes.
        .task(id: "\(target.id)|\(target.archived)") {
            guard let client = app.client else { return }
            do {
                archived = try await client.archivedSessions(group: target.id)
                problem = ""
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.geist(0.8125 * rem)).foregroundStyle(Color.ghost.mutedForeground).padding(0.5 * rem)
    }
}
#endif
