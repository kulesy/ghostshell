import Foundation

/// The page's `withoutRow`, `placeRow`, `nestRow` and `unnestRow` in `public/ui/tree.js`: where a row shows until the server's list arrives and replaces the guess.
/// Each list is drawn in title order, so a guess keeps which list holds a row and not where it stands in it.
extension OrganiseRules {
    private static func mapLists(_ index: SessionIndex, _ edit: ([SessionRow], String) -> [SessionRow]) -> SessionIndex {
        var next = index
        next.pinned = edit(index.pinned, "pinned")
        next.groups = index.groups.map { group in
            var copy = group
            copy.sessions = edit(group.sessions, group.id)
            return copy
        }
        next.started = edit(index.started, "started")
        next.ungrouped = edit(index.ungrouped, "ungrouped")
        next.other = edit(index.other, "other")
        return next
    }

    /// The index with a session taken out of every place it shows. A routine whose latest run it was shows its next run, and one with no run left is gone.
    /// The sessions nested under it move up into its list unless `withChildren` keeps them with it, and a nested session leaves its parent.
    public static func withoutRow(_ index: SessionIndex, _ id: String, withChildren: Bool = false) -> SessionIndex {
        let gone = find(index, id)
        let freed = withChildren ? [] : (gone?.children ?? []).map { child -> SessionRow in
            var copy = child
            copy.parent = nil
            return copy
        }
        func home(_ child: SessionRow) -> String? { gone?.pinned == true ? "pinned" : gone?.group ?? looseHome(child) }
        var next = mapLists(index) { list, name in
            let kept = list.filter { $0.id != id }.map { row -> SessionRow in
                guard row.children.contains(where: { $0.id == id }) else { return row }
                var copy = row
                copy.children = row.children.filter { $0.id != id }
                return copy
            }
            return kept + freed.filter { home($0) == name }
        }
        next.routines = index.routines.compactMap { run in
            var copy = run
            if run.latest?.id != id {
                copy.earlier = run.earlier.filter { $0.id != id }
                return copy
            }
            guard let latest = run.earlier.first else { return nil }
            copy.latest = latest
            copy.earlier = Array(run.earlier.dropFirst())
            return copy
        }
        return next
    }

    /// The index with a dropped row in `section`, or `index` itself when the drop changes nothing. A nested row leaves its parent, and a row that holds others takes them along.
    public static func placeRow(_ index: SessionIndex, _ id: String, section: String) -> SessionIndex {
        guard let row = find(index, id) else { return index }
        let group = index.groups.contains { $0.id == section } ? section : nil
        let inPlace = row.parent == nil && (section == "pinned" ? row.pinned : group != nil ? row.group == group && !row.pinned : row.group == nil && !row.pinned)
        if inPlace { return index }
        var moved = row
        (moved.pinned, moved.group, moved.parent) = (section == "pinned", group, nil)
        moved.children = row.children.map { child in
            var copy = child
            (copy.pinned, copy.group) = (moved.pinned, group)
            return copy
        }
        let lands = loose.contains(section) ? looseHome(row) : section
        return mapLists(withoutRow(index, id, withChildren: true)) { list, name in name == lands ? list + [moved] : list }
    }

    /// The index with a row nested under `parent`'s root, or `index` itself when it is nested there already or would go under itself or its own child.
    /// A family is one level deep, so the sessions nested under the row go under the same root.
    public static func nestRow(_ index: SessionIndex, _ id: String, under parent: String) -> SessionIndex {
        guard let row = find(index, id), let top = Self.root(index, parent), top.id != id, row.parent != top.id else { return index }
        let family = ([row] + row.children).map { member -> SessionRow in
            var copy = member
            (copy.children, copy.group, copy.pinned, copy.parent) = ([], top.group, top.pinned, top.id)
            return copy
        }
        return mapLists(withoutRow(index, id, withChildren: true)) { list, _ in
            list.map { member in
                guard member.id == top.id else { return member }
                var copy = member
                copy.children += family
                return copy
            }
        }
    }

    /// The index with a nested row taken out of its parent: it stays in Pinned or the group its parent is in, and otherwise shows in the loose list of its own app.
    /// A routine run has no loose list. `index` itself comes back for a row that is not nested.
    public static func unnestRow(_ index: SessionIndex, _ id: String) -> SessionIndex {
        guard let row = find(index, id), row.parent != nil else { return index }
        return placeRow(index, id, section: row.pinned ? "pinned" : row.group ?? looseHome(row) ?? "")
    }

    /// The index with a session and the ones under it taken out, as the page's `withoutFamily` does when an archive is asked for.
    public static func withoutFamily(_ index: SessionIndex, _ id: String) -> SessionIndex {
        (descendants(every(index), of: id).map(\.id) + [id]).reduce(index) { withoutRow($0, $1, withChildren: true) }
    }

    /// Where the picked sessions show until the server's list arrives, as the page's `guessMany`. A nest that is refused leaves the list as it is.
    public static func guessMany(_ index: SessionIndex, _ ids: [String], to target: ManyTarget) -> SessionIndex {
        let rows = carried(index, ids)
        switch target {
        case .parent(let parent?):
            return refuseNest(index, ids, under: parent) != nil ? index : rows.reduce(index) { nestRow($0, $1.id, under: parent) }
        case .parent(nil):
            return rows.reduce(index) { unnestRow($0, $1.id) }
        case .pinned:
            return rows.reduce(index) { placeRow($0, $1.id, section: "pinned") }
        case .group(let group):
            return rows.reduce(index) { placeRow($0, $1.id, section: group ?? looseHome($1) ?? "ungrouped") }
        }
    }
}
