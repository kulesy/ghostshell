import GhostShellKit
import SwiftUI

/// Starts a session in a folder, in a group or outside one: the first message goes in the same box a chat has. The server makes the session and the chat opens on it.
/// `start` says where: its group, the parent it nests under (which gives the parent's folder), or the session it starts beside (its folder, and its group in a project). Nothing starts in Home.
public struct NewSessionScreen: View {
    @Environment(AppModel.self) private var app
    private let start: SidebarOutline.NewStart

    public init(_ start: SidebarOutline.NewStart = .init()) { self.start = start }

    public var body: some View {
        if let client = app.client { NewSessionBody(client: client, app: app, start: start) } else { Color.clear }
    }
}

private struct NewSessionBody: View {
    let client: GhostShellClient
    let app: AppModel
    let start: SidebarOutline.NewStart
    @State private var model: ComposerModel
    @State private var beside: String?
    @State private var folders: [String] = []

    /// The page names the top of the family a new session nests under, and starts in its folder.
    private var parentRoot: SessionRow? { app.index.flatMap { index in model.parent.flatMap { OrganiseRules.root(index, $0) } } }

    /// The page's `folder`: the parent's folder, then the beside session's, else nil for Home.
    private var startFolder: String? {
        let cwd = parentRoot?.cwd ?? beside.flatMap { id in app.index.flatMap { OrganiseRules.besideStart($0, id)?.cwd } }
        return cwd?.isEmpty == false ? cwd : nil
    }

    private static func group(_ app: AppModel, _ start: SidebarOutline.NewStart) -> String? {
        start.group ?? start.beside.flatMap { id in app.index.flatMap { OrganiseRules.besideStart($0, id)?.group } }
    }

    init(client: GhostShellClient, app: AppModel, start: SidebarOutline.NewStart) {
        self.client = client
        self.app = app
        self.start = start
        _beside = State(initialValue: start.beside)
        // The page sends the group in the start only when the server pins on start, and else moves the session after.
        _model = State(initialValue: ComposerModel.newSession(client: client, group: Self.group(app, start), parent: start.parent, joinsGroup: { [weak app] in app?.index?.features?.accountPins == true }, refreshIndex: { [app] in await app.refreshIndex() },
                                                                  notGrouped: { [weak app] why in app?.organise?.say("Started the session, but could not put it in the group: \(why)", problem: true) },
                                                                  notNested: { [weak app] in app?.organise?.say("Started the session, but could not nest it under its parent.", problem: true) },
                                                                  notPinned: { [weak app] why in app?.organise?.say("Started the session, but could not pin it: \(why)", problem: true) }) { app.navigator.openSession($0) })
    }

    private static let rem = GhostMetrics.current.rem

    /// The parent, the group, or the pin, the session starts in, as the page's chip names it.
    private var startName: String? {
        if model.parent != nil, let root = parentRoot { return root.title.isEmpty ? "Untitled" : root.title }
        guard let id = model.group else { return nil }
        return app.index?.groups.first { $0.id == id }?.name ?? (id == ComposerModel.pinnedSection ? "Pinned" : nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Starts Claude Code in \(startsIn)").font(.geistMono(0.75 * Self.rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
                if let name = startName {
                    StartGroupChip(name: name, pinning: model.parent == nil && model.group == ComposerModel.pinnedSection, nested: model.parent != nil) { model.group = nil; model.parent = nil; beside = nil }
                }
            }
            .padding(.horizontal, Self.rem).padding(.vertical, 0.65 * Self.rem)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Hairline() }
            Text("Say what Claude should do. Your first message starts the session.")
                .font(.geist(0.875 * Self.rem)).lineSpacing(0.875 * Self.rem * 0.16).foregroundStyle(Color.ghost.mutedForeground).multilineTextAlignment(.center)
                // Keeps both lines when the keyboard is up on the SE, where the space below gives way first.
                .fixedSize(horizontal: false, vertical: true)
                // The page's .new-hint: the transcript's 1rem, the hint's 1rem out and 3rem in at the top, so the line sits 5rem down, 2.5rem in from the sides, on a 1.5 line.
                .padding(.horizontal, 2.5 * Self.rem).padding(.top, 5 * Self.rem)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            ComposerView(model: model, autofocus: true)
        }
        .navigationTitle("New session")
        #if os(iOS)
        // NOTE: [11 Nov 2026] EK - A large title looped the layout on the iPhone 16 Pro and stalled the screen.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: startFolder) {
            folders = (try? await client.folders()) ?? []
            if let folder = startFolder ?? folders.first { model.folder = folder }
        }
        // The screen is reused when it is shown again, so the state above keeps the picks, and the start follows the new request.
        .onChange(of: start) {
            model.group = Self.group(app, start)
            model.parent = start.parent
            beside = start.beside
        }
        .task(id: model.folder) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await model.loadDefaults()
        }
    }

    /// The folder's short name, or the home folder, which `folders()` lists first and the page leaves unnamed.
    private var startsIn: String {
        let name = model.folder.isEmpty ? "" : SidebarOutline.folderName(model.folder, home: folders.first ?? NSHomeDirectory())
        return name.isEmpty ? "your home folder" : name
    }
}

/// The page's `.start-group` chip: the group a new session starts in, with a button that starts it outside instead.
private struct StartGroupChip: View {
    let name: String
    let pinning: Bool
    /// The chip names the parent the session nests under, not a group.
    var nested = false
    let clear: () -> Void

    private static let rem = GhostMetrics.current.rem
    private static let slot = GhostMetrics.current.touch ? 2 * rem : 1.5 * rem
    private static let hit = GhostMetrics.current.touch ? max(slot, 44) : slot

    var body: some View {
        HStack(spacing: 0.375 * Self.rem) {
            PageIcon(nested ? .indentIncrease : pinning ? .pin : .folder, size: 0.75 * Self.rem).foregroundStyle(Color.ghost.mutedForeground)
            Text(verbatim: name).foregroundStyle(Color.ghost.foreground).lineLimit(1).truncationMode(.tail)
            Button(action: clear) {
                PageIcon(.x, size: 0.75 * Self.rem).foregroundStyle(Color.ghost.mutedForeground)
                    .frame(width: Self.hit, height: Self.hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // The page's coarse-pointer button is 2rem square with a negative block margin, so it takes 2rem by 1.25rem of the chip. The touch hit area is the 44pt minimum, which spills past that box.
            .frame(width: Self.slot, height: GhostMetrics.current.touch ? 1.25 * Self.rem : Self.slot)
            .accessibilityLabel(pinning ? "Start without pinning" : "Start outside \(name)")
            .help(pinning ? "Start without pinning" : nested ? "Start outside the parent" : "Start outside the group")
        }
        .font(.geist(0.75 * Self.rem))
        .padding(.leading, 0.5 * Self.rem).padding(.trailing, 0.25 * Self.rem)
        .background(Color.ghost.muted, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.ghost.border, lineWidth: 1))
        .padding(.top, 0.375 * Self.rem)
    }
}

extension AppModel {
    /// Where Command-N starts a session, as the page's Ctrl+N does from the screen on show.
    public func newSessionStart() -> SidebarOutline.NewStart {
        guard let index else { return .init() }
        return SidebarOutline.newStart(index, at: navigator.place ?? navigator.selectedSessionID.map { .session($0) }, view: defaults.string(forKey: SidebarState.projectKey))
    }
}

extension Navigator {
    /// Shows the new session page for `start`, and remembers it so Command-N can start beside it.
    public func startSession(_ start: SidebarOutline.NewStart = .init()) { show(at: .newSession(start)) { NewSessionScreen(start) } }
}
