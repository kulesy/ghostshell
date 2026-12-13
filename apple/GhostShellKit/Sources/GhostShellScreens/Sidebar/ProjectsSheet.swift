#if os(iOS)
import GhostShellKit
import SwiftUI

/// The projects panel on a phone, the page's left sheet: Home and each project with its lamp, count and actions. A pick closes it.
struct ProjectsSheet: ViewModifier {
    @Environment(SidebarState.self) private var state

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    if state.projectsOpen {
                        ZStack(alignment: .leading) {
                            Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { state.projectsOpen = false }.accessibilityHidden(true)
                            ProjectsPanel()
                                .frame(width: min(proxy.size.width * 0.85, 360))
                                .transition(.move(edge: .leading))
                        }
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: state.projectsOpen)
    }
}

private struct ProjectsPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(SidebarState.self) private var state
    @Environment(OrganiseModel.self) private var organise
    private let metrics = GhostMetrics.current

    var body: some View {
        let index = app.index ?? SessionIndex()
        let shown = SidebarOutline.view(state.project, in: index)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { state.projectsOpen = false } label: {
                    Image(systemName: "sidebar.left").font(.system(size: 17)).foregroundStyle(Color.ghost.sidebarForeground).sidebarIconTouch()
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Close projects")
                Text("Projects").font(.geist(14, weight: .semibold, relativeTo: .headline)).foregroundStyle(Color.ghost.sidebarForeground).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            ScrollView {
                VStack(spacing: 4) {
                    scope("Home", id: nil, project: nil, current: shown == nil, in: index)
                    Rectangle().fill(Color.ghost.sidebarBorder).frame(height: 1).padding(.horizontal, 8)
                    ForEach(index.projects) { project in scope(project.name, id: project.id, project: project, current: shown == project.id, in: index) }
                    Button { state.projectsOpen = false; organise.newProject() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).frame(width: 8)
                            Text("New project").font(.geist(metrics.rowFont, relativeTo: .body))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Color.ghost.sidebarMuted)
                        .padding(.leading, 10)
                        .frame(minHeight: metrics.target)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(app.index == nil)
                    .accessibilityLabel("New project")
                }
                .padding(8)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.ghost.sidebar.ignoresSafeArea())
        .overlay(alignment: .trailing) { Rectangle().fill(Color.ghost.sidebarBorder).frame(width: 1).ignoresSafeArea() }
        .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.width < -45 { state.projectsOpen = false } })
        .accessibilityAddTraits(.isModal)
    }

    /// One view's row. A project has its actions button beside it, and Home has none.
    private func scope(_ name: String, id: String?, project: SessionProject?, current: Bool, in index: SessionIndex) -> some View {
        let lamp = SidebarOutline.lamp(of: id, in: index)
        let count = id.map { SidebarOutline.count(of: $0, in: index, idleRoutines: state.idleRoutines) }
        return HStack(spacing: 0) {
            Button { state.project = id; state.projectsOpen = false } label: {
                HStack(spacing: 10) {
                    ChatLamp(state: lamp.map { $0 == .waiting ? "waiting" : "working" }).accessibilityHidden(true)
                    Text(name).font(.geist(metrics.rowFont, weight: current ? .medium : .regular, relativeTo: .body)).foregroundStyle(Color.ghost.sidebarForeground).lineLimit(1)
                    Spacer(minLength: 4)
                    if let count { Text("\(count)").font(.geist(metrics.countFont, relativeTo: .caption2)).monospacedDigit().foregroundStyle(Color.ghost.sidebarMuted) }
                }
                .padding(.leading, 10)
                .frame(minHeight: metrics.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityValue([count.map { "\($0) session\($0 == 1 ? "" : "s")" }, lamp.map { $0 == .waiting ? "needs you" : "working" }].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(current ? .isSelected : [])
            if let project {
                Menu {
                    ProjectActionsMenu(project: project) { state.projectsOpen = false }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ghost.sidebarMuted)
                        .frame(width: metrics.button.width, height: metrics.button.height).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("Actions for \(project.name)")
            }
        }
        .background(current ? Color.ghost.sidebarAccent : .clear, in: RoundedRectangle(cornerRadius: metrics.md))
    }
}
#endif
