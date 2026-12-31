import GhostShellKit
import SwiftUI

/// The page's projects rail: Home and each project with its lamp, count and actions, and New project at the foot.
/// The Mac docks it beside the list or draws it as the sheet. The phone draws it as the sheet. A pick closes the sheet and leaves a docked rail open.
struct ProjectsPanel: View {
    /// The column beside the list, whose head is only its title. The sheet's head also holds the button that closes it.
    let docked: Bool
    @Environment(AppModel.self) private var app
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise
    @Environment(\.narrowWindow) private var narrowWindow
    @FocusState private var focus: Stop?
    @State private var hovered: String?
    private let metrics = GhostMetrics.current

    /// A row the arrow keys can land on.
    enum Stop: Hashable { case home, project(String), new }

    private var rail: ProjectsRail { app.rail }
    private var pointer: Bool { !metrics.touch }

    var body: some View {
        let index = app.index ?? SessionIndex()
        let shown = SidebarOutline.view(state.project, in: index)
        let stops: [Stop] = [.home] + index.projects.map { .project($0.id) } + [.new]
        let current = shown.flatMap { id in index.projects.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(spacing: pointer ? 0.25 * metrics.rem : 4) {
                    scope("Home", id: nil, project: nil, current: shown == nil, in: index)
                    Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1).padding(.horizontal, pointer ? 0.5 * metrics.rem : 8)
                    ForEach(index.projects) { project in
                        if let naming = organise.naming, naming.target == .project(project.id) {
                            SidebarNameField(naming: naming, rail: true).id(naming.id)
                        } else {
                            scope(project.name, id: project.id, project: project, current: shown == project.id, in: index)
                        }
                    }
                    newProject
                }
                .padding(inset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.ghost.sidebar.ignoresSafeArea())
        // The computers a project's "Runs on" menu lists, asked for as the panel shows and as the pointer reaches a project.
        .task(id: organise.features.linkedComputers) { organise.loadComputers() }
        .onChange(of: hovered) { _, key in if let key, key != "home", key != "new" { organise.loadComputers() } }
        #if os(iOS)
        .overlay(alignment: .trailing) { Rectangle().fill(Color.ghost.sidebarBorder).frame(width: 1).ignoresSafeArea() }
        .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.width < -45 { rail.closeSheet() } })
        .accessibilityAddTraits(.isModal)
        #else
        .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { walk($0, stops: stops, current: current) }
        .onEscape { escape() }
        .onAppear { if !docked { focus = stops[current] } }
        .onChange(of: !docked || focus != nil || organise.naming?.inRail == true, initial: true) { _, now in rail.holdsFocus = now }
        .onDisappear { endNaming() }
        #endif
    }

    // MARK: Head

    @ViewBuilder private var head: some View {
        #if os(iOS)
        HStack(spacing: 0) {
            Button { rail.closeSheet() } label: {
                Image(systemName: "sidebar.left").font(.system(size: 17)).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Close projects")
            Text("Projects").font(.geist(14, weight: .semibold, relativeTo: .headline)).foregroundStyle(Color.ghost.sidebarForeground).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        #else
        if docked {
            // The page's docked `.rail-title`: 2rem tall, 0.75rem in medium at 70% of the sidebar's text.
            Text("Projects")
                .font(.geist(0.75 * metrics.rem, weight: .medium, relativeTo: .caption))
                .foregroundStyle(Color.ghost.sidebarMuted)
                .padding(.horizontal, 0.5 * metrics.rem)
                .frame(maxWidth: .infinity, minHeight: 2 * metrics.rem, alignment: .leading)
                .padding(.horizontal, 0.5 * metrics.rem)
                .padding(.top, 0.5 * metrics.rem)
                .accessibilityAddTraits(.isHeader)
        } else {
            HStack(spacing: 0.5 * metrics.rem) {
                Button { organise.saveRailName(); rail.toggle() } label: {
                    PageIconShape.panelLeft.image().sidebarToggle(open: true)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Projects")
                .accessibilityValue("Expanded")
                Text("Projects")
                    .font(.geist(0.875 * metrics.rem, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Color.ghost.sidebarForeground)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(0.5 * metrics.rem)
            .frame(minHeight: 3.25 * metrics.rem)
        }
        #endif
    }

    // MARK: Rows

    /// The page's `.scopes` padding: 0.5rem, with no top inset under the docked title.
    private var inset: EdgeInsets {
        let side = pointer ? 0.5 * metrics.rem : 8
        return EdgeInsets(top: pointer && docked ? 0 : side, leading: side, bottom: side, trailing: side)
    }
    private var leading: CGFloat { pointer ? 0.5 * metrics.rem : 10 }
    private var gap: CGFloat { pointer ? 0.5 * metrics.rem : 10 }
    private var rowHeight: CGFloat { pointer ? 2 * metrics.rem : metrics.target }
    private var font: CGFloat { pointer ? 0.875 * metrics.rem : metrics.rowFont }
    private func rowShape() -> GhostShape { GhostShape(GhostRadius.md) }

    /// One view's row. A project has its actions button on the row, and Home has none.
    private func scope(_ name: String, id: String?, project: SessionProject?, current: Bool, in index: SessionIndex) -> some View {
        let lamp = SidebarOutline.lamp(of: id, in: index)
        let count = id.map { SidebarOutline.count(of: $0, in: index, idleRoutines: state.idleRoutines) }
        let key = id ?? "home"
        let over = hovered == key
        // The page keeps the dots beside the count on touch and below 48rem. Wider, a pointer swaps the count for them on hover.
        let keepsDots = metrics.touch || narrowWindow
        let showsCount = keepsDots || project == nil || !(over || focus == id.map { Stop.project($0) })
        let summary = [count.map { "\($0) session\($0 == 1 ? "" : "s")" }, lamp.map { $0 == .waiting ? "needs you" : "working" }].compactMap { $0 }.joined(separator: ", ")
        let button = Button { pick(id) } label: {
            HStack(spacing: gap) {
                ChatLamp(state: lamp.map { $0 == .waiting ? "waiting" : "working" })
                    .padding(.horizontal, pointer ? 0.125 * metrics.rem : 0)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.geist(font, weight: current ? .medium : .regular, relativeTo: .body))
                    .foregroundStyle(Color.ghost.sidebarForeground)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let count {
                    Text("\(count)")
                        .font(.geist(metrics.countFont, relativeTo: .caption2)).monospacedDigit()
                        .foregroundStyle(pointer ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted)
                        .frame(minWidth: pointer ? 1.25 * metrics.rem : 0, minHeight: pointer ? 1.25 * metrics.rem : 0)
                        .opacity(showsCount ? 1 : 0)
                        .padding(.trailing, pointer ? -0.25 * metrics.rem : 0)
                }
            }
            .padding(.leading, leading)
            .padding(.trailing, pointer ? (project != nil && keepsDots ? 2 : 0.5) * metrics.rem : 0)
            .frame(minHeight: rowHeight)
            .contentShape(Rectangle())
        }
        #if os(macOS)
        .buttonStyle(ClickPress())
        .focusable(true, interactions: .activate)
        .onKeyPress(.space) { pick(id); return .handled }
        // A button style of our own gives VoiceOver no promise of a button, so the row says it is one.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { pick(id) }
        #else
        .buttonStyle(.plain)
        #endif
        .focused($focus, equals: id.map { Stop.project($0) } ?? Stop.home)
        .accessibilityLabel(name)
        .accessibilityValue(summary)
        .accessibilityAddTraits(current ? .isSelected : [])
        #if os(iOS)
        let row = HStack(spacing: 0) {
            button
            if let project { actions(for: project) }
        }
        #else
        let showsDots = keepsDots || over || focus == (id.map { Stop.project($0) } ?? Stop.home)
        // The dots lie over the row's end, where the count gives way to them. They are never fully clear, because SwiftUI drops a clear
        // view from the accessibility tree and VoiceOver would lose the menu.
        let row = ZStack(alignment: .trailing) {
            button
            if let project {
                actions(for: project)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .opacity(showsDots ? 1 : 0.01)
                    .padding(.trailing, (keepsDots ? 0.25 : 0.125) * metrics.rem)
            }
        }
        #endif
        return row
            .background(current || over ? Color.ghost.sidebarAccent : .clear, in: rowShape())
            #if os(macOS)
            .overlay { if current { rowShape().strokeBorder(Color.ghost.sidebarForeground.opacity(0.16), lineWidth: 1).allowsHitTesting(false) } }
            .onHover { inside in
                if inside { hovered = key } else if hovered == key { hovered = nil }
            }
            #endif
            .modifier(RailRowDrag(id: id, height: rowHeight))
            #if os(macOS)
            .contextMenu {
                if let project { ProjectActionsMenu(project: project) { rail.closeSheet() } }
            }
            #endif
    }

    /// The dots on a project's row, which open its menu.
    private func actions(for project: SessionProject) -> some View {
        let size = metrics.touch ? metrics.button : CGSize(width: 1.25 * metrics.rem, height: 1.25 * metrics.rem)
        return Menu {
            ProjectActionsMenu(project: project) { rail.closeSheet() }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: pointer ? metrics.rem : 15, weight: .semibold))
                .foregroundStyle(pointer ? Color.ghost.sidebarForeground : Color.ghost.sidebarMuted)
                .frame(width: size.width, height: size.height).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel("Actions for \(project.name)")
    }

    /// New project, which becomes the inline field. A refusal shows under it in the field.
    @ViewBuilder private var newProject: some View {
        if let naming = organise.naming, naming.target == .newProject {
            SidebarNameField(naming: naming, rail: true).id(naming.id)
        } else {
            Button { begin() } label: {
                HStack(spacing: gap) {
                    Image(systemName: "plus").font(.system(size: pointer ? metrics.rem : 14, weight: pointer ? .regular : .semibold)).frame(width: pointer ? metrics.rem : 8)
                    Text("New project").font(.geist(font, relativeTo: .body))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.ghost.sidebarMuted)
                .padding(.leading, leading)
                .frame(minHeight: rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            #if os(macOS)
            .focusable(true, interactions: .activate)
            #endif
            .focused($focus, equals: .new)
            .background(hovered == "new" ? Color.ghost.sidebarAccent : .clear, in: rowShape())
            .onHover { inside in
                if inside { hovered = "new" } else if hovered == "new" { hovered = nil }
            }
            .disabled(app.index == nil)
            .accessibilityLabel("New project")
        }
    }

    // MARK: Actions

    private func pick(_ id: String?) {
        organise.saveRailName()
        state.project = id
        rail.closeSheet()
    }

    /// The phone names a project in its sheet, so the rail steps aside first. The Mac keeps the rail open, because the field is in it.
    private func begin() {
        #if os(iOS)
        rail.closeSheet()
        #endif
        organise.newProject()
    }

    #if os(macOS)
    /// Escape ends a half typed name first, then closes the sheet.
    private func escape() {
        if !endNaming(), !docked { rail.closeSheet() }
    }

    /// Drops an open project name. Closing the rail does the same, as on the page.
    @discardableResult private func endNaming() -> Bool {
        guard organise.naming?.inRail == true else { return false }
        organise.cancelName()
        return true
    }

    private func walk(_ press: KeyPress, stops: [Stop], current: Int) -> KeyPress.Result {
        // A name field keeps its own arrows.
        guard organise.naming?.inline != true else { return .ignored }
        let step: ProjectsRail.Step
        switch press.key {
        case .upArrow: step = .up
        case .downArrow: step = .down
        case .home: step = .first
        case .end: step = .last
        default: return .ignored
        }
        let at = focus.flatMap { stops.firstIndex(of: $0) }
        if let to = ProjectsRail.stop(step, focused: at, current: current, count: stops.count) { focus = stops[to] }
        return .handled
    }
    #endif
}

#if os(macOS)
/// A button that fires on a whole click, so a press that turns into a drag lifts the row. The plain style takes the press for itself.
private struct ClickPress: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.onTapGesture { configuration.trigger() } }
}
#endif

/// A rail row's drag and drop. A project's row drags to be ordered among the others when the server takes it, and a row takes a carried project, which lands
/// beside it. On the Mac it also takes a carried group, which moves there. Home never moves and takes no project.
private struct RailRowDrag: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    let id: String?
    let height: CGFloat
    #if os(macOS)
    @State private var width: CGFloat = 0
    #endif

    private var orders: Bool { organise.features.projectOrder && organise.index.projects.count > 1 }

    func body(content: Content) -> some View {
        let height = height
        let id = id
        let gap = 0.125 * GhostMetrics.current.rem
        source(content)
            // Each row takes half the gap on either side, so a project let go between two rows still lands.
            .padding(.vertical, gap)
            .contentShape(Rectangle())
            .onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: "rail:\(id ?? "home")") { target(below: $0.y > gap + height / 2) })
            .padding(.vertical, -gap)
            #if os(macOS)
            .opacity(id != nil && organise.carryingProject == id ? 0.4 : 1)
            .dragRing(organise.over == .view(id))
            .overlay(alignment: .top) { if line(.before) { DropLine().offset(y: -gap) } }
            .overlay(alignment: .bottom) { if line(.after) { DropLine().offset(y: gap) } }
            #else
            .compositingGroup()
            .opacity(id != nil && organise.fadedProject == id ? 0.4 : 1)
            // Over the row, because the current view's fill would hide a ring behind it.
            .overlay { if line(.before) || line(.after) { DropRing(corner: GhostRadius.md) } }
            #endif
    }

    private func target(below: Bool) -> DragOver? {
        #if os(macOS)
        organise.dropOver(rail: id, below: below)
        #else
        organise.touchOver(rail: id, below: below)
        #endif
    }

    @ViewBuilder private func source(_ content: Content) -> some View {
        if let id, orders {
            #if os(iOS)
            // The system's long press lift, which the test runs leave off as a group's heading does.
            if LiveMotion.still {
                content
            } else {
                content.onDrag { organise.begin(project: id) }
            }
            #else
            // The preview inherits no environment, so it is built from the name and width read here.
            let (name, width) = (organise.index.projects.first { $0.id == id }?.name ?? "", self.width)
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { self.width = $0 }
                .onDrag { organise.begin(project: id) } preview: { DragPreview(title: name, width: width, count: 1) }
            #endif
        } else {
            content
        }
    }

    private func line(_ side: OrderSide) -> Bool {
        guard let id, case let .slot(slot)? = organise.over else { return false }
        return slot.side == side && slot.beside == id
    }
}
