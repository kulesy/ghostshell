import GhostShellKit
import SwiftUI

/// Starts a session in the home folder, in a group or outside one: the first message goes in the same box a chat has. The server makes the session and the chat opens on it.
/// `group` is the group it starts in, and nil starts it in Home. `parent` is a session it nests under, which also gives it the parent's folder.
/// `beside` is a session it starts next to, which gives its folder and its group when that group is in a project.
public struct NewSessionScreen: View {
    @Environment(AppModel.self) private var app
    private let group: String?
    private let parent: String?
    private let beside: String?

    public init(group: String? = nil, parent: String? = nil, beside: String? = nil) { (self.group, self.parent, self.beside) = (group, parent, beside) }

    public var body: some View {
        let near = beside.flatMap { id in app.index.flatMap { NewSessionRules.beside($0, id) } }
        if let client = app.client { NewSessionBody(client: client, app: app, group: group ?? near?.group, parent: parent, besideFolder: near?.cwd) } else { Color.clear }
    }
}

private struct NewSessionBody: View {
    let client: GhostShellClient
    let app: AppModel
    let group: String?
    let parent: String?
    /// The folder of the session it starts beside.
    let besideFolder: String?
    @State private var model: ComposerModel
    @State private var folders: [String] = []

    /// The page names the top of the family a new session nests under, and starts in its folder.
    private var parentRoot: SessionRow? {
        guard let index = app.index, let row = parent.flatMap({ OrganiseRules.find(index, $0) }) else { return nil }
        return row.parent.flatMap { OrganiseRules.find(index, $0) } ?? row
    }

    /// The page's folder for a new session: the family top's, else the folder it starts beside.
    private var startFolder: String? { [parentRoot?.cwd, besideFolder].compactMap { $0 }.first { !$0.isEmpty } }

    init(client: GhostShellClient, app: AppModel, group: String?, parent: String?, besideFolder: String?) {
        self.client = client
        self.app = app
        self.group = group
        self.parent = parent
        self.besideFolder = besideFolder
        // The page sends the group in the start only when the server pins on start, and else moves the session after.
        _model = State(initialValue: ComposerModel.newSession(client: client, group: group, parent: parent, linked: { [weak app] in LinkedRules.draftComputer(app?.index, group: $0, parent: $1) }, joinsGroup: { [weak app] in app?.index?.features?.accountPins == true }, refreshIndex: { [app] in await app.refreshIndex() },
                                                                  notGrouped: { [weak app] why in app?.organise?.say("Started the session, but could not put it in the group: \(why)", problem: true) },
                                                                  notNested: { [weak app] in app?.organise?.say("Started the session, but could not nest it under its parent.", problem: true) },
                                                                  notPinned: { [weak app] why in app?.organise?.say("Started the session, but could not pin it: \(why)", problem: true) }) { app.navigator.openSession($0, focusingComposer: true) })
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
            head
            VStack(spacing: 0) {
                Text("Say what Claude should do. Your first message starts the session.")
                    .font(.geist(0.875 * Self.rem)).lineSpacing(0.875 * Self.rem * 0.16).foregroundStyle(Color.ghost.mutedForeground).multilineTextAlignment(.center)
                    // Keeps both lines when the keyboard is up on the SE, where the space below gives way first.
                    .fixedSize(horizontal: false, vertical: true)
                    // The page's .new-hint: the transcript's 1rem, the hint's 1rem out and 3rem in at the top, so the line sits 5rem down, 2.5rem in from the sides, on a 1.5 line.
                    .padding(.horizontal, 2.5 * Self.rem).padding(.top, 5 * Self.rem)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                ComposerView(model: model, autofocus: true)
            }
            #if os(iOS)
            // Starts under the header, so the slash list stops at it.
            .coordinateSpace(.named(ComposerView.screen))
            #endif
        }
        .modifier(OfflineAlert(question: Binding(get: { model.offline }, set: { model.offline = $0 })) { question in Task { await model.send(here: question) } })
        #if os(iOS)
        // The page's surface, not the system's white or black.
        .background(Color.ghost.background)
        #endif
        .navigationTitle("New session")
        #if os(macOS)
        .background(Color.ghost.background)
        // The head above carries the title, as a chat's does. The empty item keeps the window's bar as tall as it is over a chat.
        .toolbar(removing: .title)
        .toolbar { BareToolbarItems { ToolbarItem { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } } }
        .toolbarBackground(Color.ghost.background, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        #else
        // NOTE: [11 Nov 2026] EK - A large title looped the layout on the iPhone 16 Pro and stalled the screen.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            folders = (try? await client.folders()) ?? []
            if model.folder.isEmpty, let cwd = startFolder { model.folder = cwd }
            if model.folder.isEmpty, let first = folders.first { model.folder = first }
        }
        // The screen is reused when it is shown again, so the state above keeps the folder and picks, and the group follows the new request.
        .onChange(of: group) { model.group = group }
        .onChange(of: parent) { model.parent = parent }
        // With no parent and nothing beside it a session starts in the home folder, never in the last request's.
        .onChange(of: startFolder) { model.folder = startFolder ?? folders.first ?? "" }
        .task(id: model.folder) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await model.loadDefaults()
        }
    }

    @ViewBuilder private var head: some View {
        #if os(iOS)
        PhoneHeader(goBack: { app.navigator.clear() }, meta: model.startsOn.map(LinkedRules.startsOn) ?? "Starts Claude Code in \(startsIn)", metaID: "chat-meta") {
            PhoneTitle(text: "New session", identifier: "chat-title")
        } tools: {
            ChatLamp(state: "idle").accessibilityHidden(true)
        } below: {
            chip
        }
        #else
        HStack(alignment: .center, spacing: 0.75 * Self.rem) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "New session").font(.geist(Self.rem, weight: .bold)).foregroundStyle(Color.ghost.foreground).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(verbatim: model.startsOn.map(LinkedRules.startsOn) ?? "Starts Claude Code in \(startsIn)").font(.geistMono(0.75 * Self.rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
                chip
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ChatLamp(state: "idle").accessibilityHidden(true)
        }
        .padding(.horizontal, Self.rem).padding(.vertical, 0.65 * Self.rem)
        .overlay(alignment: .bottom) { Hairline() }
        #endif
    }

    @ViewBuilder private var chip: some View {
        if let name = startName {
            StartGroupChip(name: name, pinning: model.parent == nil && model.group == ComposerModel.pinnedSection, nested: model.parent != nil) { app.navigator.startSession(NewSessionStart()) }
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
    /// Starts a session where the page's Cmd+N would: beside what is on screen, else in the first group of the project the sidebar shows, else in Home.
    public func newSession() {
        guard let index else { return navigator.startSession(NewSessionStart()) }
        let groupPage = OrganiseRules.groupPage("")
        let page: OpenPage
        if let fresh = navigator.newSession { page = .newSession(fresh) }
        else if let id = navigator.selectedSessionID { page = index.groups.first { $0.session?.id == id }.map { OpenPage.group($0.id) } ?? .session(id) }
        else if let tag = navigator.page, tag.hasPrefix(groupPage) { page = .group(String(tag.dropFirst(groupPage.count))) }
        else { page = .other }
        navigator.startSession(NewSessionRules.start(index, page: page, view: defaults.string(forKey: SidebarState.projectKey)))
    }
}
