import Foundation
import GhostShellKit
import Observation
#if os(macOS)
import AppKit
#endif

/// What the sidebar remembers: the view, what is folded and which rows are chosen. Slots read it from the environment.
/// The view and the folds are kept in the model's defaults, so they survive a restart.
@Observable @MainActor
final class SidebarState {
    /// The project on show, or nil for Home.
    var project: String? { didSet { save() } }
    /// Sections, groups and routine headings that are folded, by id. Routine headings use `routine-heading:<name>`, as the page does.
    private(set) var collapsed: Set<String> = []
    /// Family heads whose nested sessions are hidden.
    private(set) var folded: Set<String> = []
    /// Routines whose earlier runs are showing. Not kept, so they start closed, as on the page.
    var openEarlier: Set<String> = []
    /// The chosen rows. One chosen row is open in the detail pane. Several are a selection for bulk actions.
    var selection: Set<String> = []
    /// A phone's edit mode: rows show checkmarks and a tap chooses a row instead of opening it. Never on in the Mac app.
    var editing = false
    /// The row whose actions menu is open, which the list draws as chosen, as the page does.
    var menuRow: String?
    /// The Mac's pick, as the page's: on once rows are chosen on purpose, so the bar shows and `selection` holds only the picked rows. Off, `selection` is the open chat.
    var picking = false
    /// After a keyboard move the prompt box holds the focus while the list keeps its arrow keys, until the owner types or clicks.
    @ObservationIgnored var walking = false
    /// A selection this model set itself, which the list's change handler lets pass once.
    @ObservationIgnored var settled: Set<String>?
    /// The page's pick bookkeeping: the anchor a Shift range runs from and the rows it is added to. `selection` holds the picked rows while `picking`.
    @ObservationIgnored var pick = PickState.none
    /// The stop the keyboard is on, as the page's focus ring, kept apart from the open chat. A `WalkStop` key, or nil once a click or a typed key clears it.
    var ring: String?
    /// The stop a Cmd or Shift click left the focus on, where the next key starts. The page draws no ring there.
    @ObservationIgnored var walkFrom: String?
    /// The session row under the pointer, which a Cmd or Shift click reads to pick that row.
    @ObservationIgnored var hovered: String?
    #if os(macOS)
    /// The list's own view, so a key can tell the sidebar's table from any other.
    @ObservationIgnored weak var listView: NSView?
    #endif
    /// A group the search dialog chose, which the list scrolls to once and clears.
    var revealing: String?
    /// Routines that have never run, shown in Routines beside the ones that have. Issue 92 fills this from `/api/routines`.
    var idleRoutines: [IdleRoutine] = []

    private let defaults: UserDefaults
    static let projectKey = "sidebar.project"
    private static let collapsedKey = "sidebar.collapsed", foldedKey = "sidebar.folded"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        // Assigning `project` here runs its didSet, which saves, so the folds load first or empty ones would overwrite the stored folds.
        collapsed = Set(defaults.stringArray(forKey: Self.collapsedKey) ?? [])
        folded = Set(defaults.stringArray(forKey: Self.foldedKey) ?? [])
        project = defaults.string(forKey: Self.projectKey)
    }

    /// Whether the menu offers Deselect. A phone keeps the open chat in `selection`, so it only counts as chosen in edit mode. A Mac list does so until a pick starts.
    func isPicked(_ id: String) -> Bool {
        #if os(iOS)
        editing && selection.contains(id)
        #else
        picking && selection.contains(id)
        #endif
    }

    /// Rows are being chosen: a phone's edit mode, or a Mac's pick.
    var isPicking: Bool { editing || picking }

    /// Whether the row is drawn as chosen: picked, or on a Mac also the open chat, which the page draws the same way.
    func isHighlighted(_ id: String, open: String?) -> Bool {
        #if os(iOS)
        isPicked(id)
        #else
        isPicked(id) || id == open
        #endif
    }

    /// Whether the row's name is bright: any row in `selection`, and on a Mac the open chat.
    func isBright(_ id: String, open: String?) -> Bool {
        #if os(iOS)
        selection.contains(id)
        #else
        selection.contains(id) || id == open
        #endif
    }

    /// Sets the selection and the pick from the model, so the list's change handler does not read it as a click.
    func setSelection(_ ids: Set<String>, picking on: Bool) {
        if ids != selection { settled = ids }
        selection = ids
        picking = on
    }

    /// Guarded, since every row reads the ring and each typed key comes here.
    func clearRing() {
        walkFrom = nil
        if ring != nil { ring = nil }
    }

    /// What is picked now, in screen order, keeping the anchor. A selection the list or a menu changed since leaves the base to start again from it.
    func pickNow(_ order: [String]) -> PickState {
        let ids = picking ? order.filter(selection.contains) : []
        if Set(pick.ids) != Set(ids) { pick = PickState(ids: ids, base: ids, anchor: pick.anchor) }
        return pick
    }

    /// Takes a pick the keys or the pointer made. Nothing left picked puts the open chat back as the selection.
    func apply(_ next: PickState, open: String?) {
        pick = next
        if next.ids.isEmpty { setSelection(open.map { [$0] } ?? [], picking: false) } else { setSelection(Set(next.ids), picking: true) }
    }

    /// Takes rows that are no longer drawn out of the pick. The selection is checked too, since `pickNow` has already dropped them from `pick`.
    func prunePick(_ order: [String], open: String?) {
        let kept = PickRules.prune(pickNow(order), order)
        if picking, Set(kept.ids) != selection { apply(kept, open: open) } else { pick = kept }
    }

    /// The row menu's Select. A phone starts edit mode with this row chosen, and sets `editing` first so the choice does not open the chat.
    func togglePick(_ id: String, open: String? = nil) {
        #if os(iOS)
        if !editing { editing = true; selection = [id]; return }
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        #else
        // The row becomes the anchor of the next Shift range, as the page's `toggle` makes it.
        apply(PickRules.toggle(pickNow(Array(selection)), id), open: open)
        #endif
    }

    func isOpen(_ id: String) -> Bool { !collapsed.contains(id) }
    func setOpen(_ id: String, _ open: Bool) {
        if open { collapsed.remove(id) } else { collapsed.insert(id) }
        save()
    }

    func isUnfolded(_ rowID: String) -> Bool { !folded.contains(rowID) }
    func setUnfolded(_ rowID: String, _ open: Bool) {
        if open { folded.remove(rowID) } else { folded.insert(rowID) }
        save()
    }

    private func save() {
        defaults.set(project, forKey: Self.projectKey)
        defaults.set(collapsed.sorted(), forKey: Self.collapsedKey)
        defaults.set(folded.sorted(), forKey: Self.foldedKey)
    }
}
