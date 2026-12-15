import GhostShellKit
import SwiftUI

/// New project, and for a project on show, its rename and delete.
struct ProjectMenuItems: View {
    @Environment(OrganiseModel.self) private var organise: OrganiseModel?
    let project: String?

    var body: some View {
        Button("New project\u{2026}", systemImage: "folder.badge.plus") { organise?.newProject() }
            .disabled(organise == nil)
        if let organise, let shown = organise.index.projects.first(where: { $0.id == project }) {
            Button { organise.rename(shown) } label: { Label("Rename project\u{2026}", page: .pencil) }
            Button("Delete project\u{2026}", systemImage: "trash", role: .destructive) { organise.delete(shown) }
        }
    }
}

/// A project's own actions in the projects panel, in the page's order.
struct ProjectActionsMenu: View {
    @Environment(OrganiseModel.self) private var organise
    let project: SessionProject
    var onNewGroup: () -> Void = {}

    var body: some View {
        let ids = organise.index.projects.map(\.id)
        let at = ids.firstIndex(of: project.id)
        let ordering = organise.features.projectOrder
        Button("New group here", systemImage: "folder.badge.plus") { onNewGroup(); organise.newGroup(in: project) }
        Button { organise.rename(project) } label: { Label("Rename", page: .pencil) }
        if ordering, let at, at > 0 { Button("Move up", systemImage: "arrow.up") { organise.order(project, .before, beside: ids[at - 1]) } }
        if ordering, let at, at < ids.count - 1 { Button("Move down", systemImage: "arrow.down") { organise.order(project, .after, beside: ids[at + 1]) } }
        if OrganiseRules.offersAccountPick(organise.features, organise.accounts, pin: project.account), let accounts = organise.accounts {
            PinAccountMenu(accounts: accounts, kind: .project, id: project.id, pin: project.account, overflow: project.overflow)
        }
        Divider()
        Button("Delete project", systemImage: "trash", role: .destructive) { organise.delete(project) }
    }
}

extension View {
    /// The ⌘A the page's menu shows beside Archive on a Mac. A phone has no such key.
    @ViewBuilder func archiveKeyHint() -> some View {
        #if os(macOS)
        keyboardShortcut("a", modifiers: .command)
        #else
        self
        #endif
    }
}

/// The right-click menu on a session row. A row inside a selection of several gets the menu for the whole selection.
struct SessionRowMenu: View {
    @Environment(OrganiseModel.self) private var organise
    let row: SessionRow

    var body: some View {
        if row.archived {
            EmptyView()
        } else if let ids = organise.selection(with: row) {
            SelectionMenu(ids: ids)
        } else {
            SingleRowMenu(row: row)
        }
    }
}

private struct SingleRowMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(OrganiseModel.self) private var organise
    @Environment(SidebarState.self) private var state
    let row: SessionRow

    var body: some View {
        let index = organise.index
        let parent = OrganiseRules.find(index, row.parent)
        let under = OrganiseRules.nestTargets(index, row)
        // Pinned has its own item below, so Move to leaves it out.
        let places = OrganiseRules.sessionTargets(index, row).filter { $0 != .place(PlaceTarget(label: "Pinned", section: "pinned")) }
        let running = OrganiseRules.isRunning(row)
        let below = OrganiseRules.subsRunning(OrganiseRules.every(index), row.id) > 0
        let picked = state.isPicked(row.id)
        if let routine = titledRoutine(index, row.id) {
            Button { organise.rename(row, routine: routine) } label: { Label("Rename", page: .pencil) }
        } else if !isEarlierRun(index, row.id) {
            Button { organise.rename(row) } label: { Label("Rename", page: .pencil) }
        }
        if let parent { Button("Move out of \u{201C}\(parent.title.isEmpty ? "Untitled" : parent.title)\u{201D}", systemImage: "decrease.indent") { organise.nest(row, under: nil) } }
        if !under.isEmpty { NestMenu(rows: under) { organise.nest(row, under: $0) } }
        if !places.isEmpty { PlaceMenu(entries: places) { organise.place(row, section: $0) } }
        if row.pinned {
            // A nested row carries its family's pinned flag, and a move to loose would unlink it instead.
            if row.parent == nil { Button("Unpin", systemImage: "pin.slash") { organise.place(row, section: "ungrouped") } }
        } else {
            Button("Pin", systemImage: "pin") { organise.pin(row) }
        }
        if OrganiseRules.offersAccountPick(organise.features, organise.accounts, pin: row.accountPin), let accounts = organise.accounts {
            AccountMenu(accounts: accounts, row: row)
        }
        Button(picked ? "Deselect" : "Select", systemImage: "checkmark.square") {
            state.togglePick(row.id, open: app.navigator.selectedSessionID)
        }
        Divider()
        if running { Button("Stop", systemImage: "stop.circle") { organise.stop(row) } }
        Button(running || below ? "Stop and archive" : "Archive", systemImage: "archivebox", role: running || below ? .destructive : nil) { organise.archive(row) }
            .archiveKeyHint()
    }
}

private struct AccountMenu: View {
    @Environment(OrganiseModel.self) private var organise
    let accounts: [Account]
    let row: SessionRow

    var body: some View {
        Menu("Account", systemImage: "person.crop.circle") {
            AccountChoices(accounts: accounts, pin: row.accountPin, follows: OrganiseRules.accountFollows(accounts, row), pick: { organise.pinAccount(row, to: $0) })
        }
    }
}

/// The inside of an Account menu, which the row menu and the composer share: the choices, the spill group under a pin when `pickOverflow` is given, and the notes.
struct AccountChoices: View {
    let accounts: [Account]
    let pin: String?
    let follows: String
    var overflow: String?
    let pick: (String?) -> Void
    var pickOverflow: ((String?) -> Void)?

    var body: some View {
        ForEach(OrganiseRules.accountChoices(accounts, pin: pin, follows: follows)) { choice in
            Toggle(choice.label, isOn: Binding(get: { choice.checked }, set: { _ in pick(choice.account) }))
                .disabled(!choice.picks)
        }
        if let pickOverflow, let spill = OrganiseRules.accountSpill(accounts, pin: pin, overflow: overflow) {
            Section(spill.title) {
                ForEach(spill.choices) { choice in
                    Toggle(choice.label, isOn: Binding(get: { choice.checked }, set: { _ in pickOverflow(choice.account) }))
                        .disabled(!choice.picks)
                }
            }
        }
        Divider()
        Text(OrganiseRules.pickNote)
        Text(OrganiseRules.accountChromeNote(accounts))
    }
}

/// The moves a selection takes, as the page's pick bar Move menu lists them: Move to, Nest under, Move out of, then New parent session.
struct SelectionMoveMenu: View {
    @Environment(OrganiseModel.self) private var organise
    let ids: [String]

    var body: some View {
        let index = organise.index
        if organise.features.many {
            let rows = OrganiseRules.carried(index, ids)
            let places = OrganiseRules.manyTargets(index, rows)
            let under = OrganiseRules.manyNestTargets(index, ids)
            let out = OrganiseRules.leavers(index, rows)
            if !places.isEmpty { PlaceMenu(entries: places) { organise.moveMany(ids, section: $0) } }
            if !under.isEmpty { NestMenu(rows: under) { organise.nestMany(ids, under: $0) } }
            if !out.rows.isEmpty {
                let name = out.parent.map { "Move out of \u{201C}\($0.title.isEmpty ? "Untitled" : $0.title)\u{201D}" } ?? "Move out of parent"
                Button { organise.nestMany(ids, under: nil) } label: { Label(name, page: .indentDecrease) }
            }
        }
        if organise.makesParent(ids) { Button { organise.startParent(ids) } label: { Label("New parent session", page: .indentIncrease) } }
    }
}

struct SelectionMenu: View {
    @Environment(OrganiseModel.self) private var organise
    let ids: [String]

    var body: some View {
        let index = organise.index
        let top = OrganiseRules.topmost(index, ids)
        let all = OrganiseRules.every(index)
        let busy = top.contains { OrganiseRules.isRunning($0) || OrganiseRules.subsRunning(all, $0.id) > 0 }
        let below = top.reduce(0) { $0 + OrganiseRules.descendants(all, of: $1.id).count }
        if organise.features.many || organise.makesParent(ids) {
            SelectionMoveMenu(ids: ids)
            Divider()
        }
        Button("Archive \(OrganiseRules.sessions(top.count))\(OrganiseRules.withSubs(below))", systemImage: "archivebox", role: busy ? .destructive : nil) { organise.archiveMany(ids) }
            .archiveKeyHint()
        Button("Clear selection", systemImage: "xmark") { organise.clearSelection() }
    }
}

/// A Move to menu. A project's groups sit under the project's name.
// NOTE: [11 Nov 2026] EK - A native submenu: iOS menus cannot hold a search field, which the page's Move to has.
private struct PlaceMenu: View {
    let entries: [PlaceEntry]
    let pick: (String) -> Void

    var body: some View {
        Menu {
            ForEach(entries) { entry in
                switch entry {
                case .place(let place): Button(place.label) { pick(place.section) }
                case .project(let name, let items):
                    Section(name) { ForEach(items) { place in Button(place.label) { pick(place.section) } } }
                }
            }
        } label: { Label("Move to", page: .folderInput) }
    }
}

private struct NestMenu: View {
    let rows: [SessionRow]
    let pick: (String) -> Void

    var body: some View {
        Menu {
            ForEach(rows) { row in Button(row.title.isEmpty ? "Untitled" : row.title) { pick(row.id) } }
        } label: { Label("Nest under", page: .indentIncrease) }
    }
}

/// The menu on a group's heading, in the page's order. Without the server's group edits only the moves are offered, as on the page.
struct GroupHeadingMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(OrganiseModel.self) private var organise
    let heading: SidebarHeading

    var body: some View {
        if heading.kind == .group, let group = heading.group { items(for: group) }
    }

    @ViewBuilder
    private func items(for group: SessionGroup) -> some View {
        let index = organise.index
        let moves = OrganiseRules.moveTargets(index.projects, group)
        let ids = OrganiseRules.groups(index, view: organise.view).map(\.id)
        let at = ids.firstIndex(of: group.id)
        let moveButtons = ForEach(moves) { move in Button { organise.move(group, toProject: move.project) } label: { Label(move.label, page: .folderInput) } }
        if organise.features.groupEdits {
            // A part with nothing in it leaves no separator behind, as the page's parts do.
            let rename = organise.features.groupRename
            let up = at.map { $0 > 0 } ?? false, down = at.map { $0 < ids.count - 1 } ?? false
            let account = OrganiseRules.offersAccountPick(organise.features, organise.accounts, pin: group.account) ? organise.accounts : nil
            if rename { Button { organise.rename(group) } label: { Label("Rename", page: .pencil) } }
            if rename { Divider() }
            Button { app.navigator.startSession(NewSessionStart(group: group.id)) } label: { Label("New session", page: .messageSquarePlus) }
            if up || down || !moves.isEmpty { Divider() }
            if let at, up { Button("Move up", systemImage: "arrow.up") { organise.order(group, .before, beside: ids[at - 1]) } }
            if let at, down { Button("Move down", systemImage: "arrow.down") { organise.order(group, .after, beside: ids[at + 1]) } }
            if (up || down) && !moves.isEmpty { Divider() }
            moveButtons
            if let accounts = account {
                if up || down || !moves.isEmpty { Divider() }
                PinAccountMenu(accounts: accounts, kind: .group, id: group.id, pin: group.account, overflow: group.overflow)
            }
            Divider()
            Button("Delete group", systemImage: "trash", role: .destructive) { organise.delete(group) }
        } else if !moves.isEmpty {
            Menu("Move \(group.name)") { moveButtons }
        }
    }
}

/// A group's or project's Account menu: the pin, and where it spills to when it runs out.
struct PinAccountMenu: View {
    @Environment(OrganiseModel.self) private var organise
    let accounts: [Account]
    let kind: PinKind
    let id: String
    let pin: String?
    let overflow: String?

    var body: some View {
        Menu("Account", systemImage: "person.crop.circle") {
            AccountChoices(accounts: accounts, pin: pin, follows: "", overflow: overflow,
                           pick: { organise.pinAccount(kind, id: id, to: $0) },
                           pickOverflow: { organise.pinAccount(kind, id: id, to: pin, overflow: .some($0)) })
        }
    }
}
