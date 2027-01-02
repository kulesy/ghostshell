import GhostShellKit
import SwiftUI

@main
struct GhostShellWatchApp: App {
    @State private var model: WatchModel
    @State private var flow: RecordingFlow
    @State private var path: [WatchRow]
    private let events: AsyncStream<RecordingEvent>?
    private let firstPage: WatchRoot.Page

    init() {
        let wiring: Wiring
        #if DEBUG
        wiring = DebugHooks.wiring()
        _path = State(initialValue: DebugHooks.openedRow.map { [$0] } ?? [])
        firstPage = DebugHooks.page
        #else
        wiring = .live(store: DefaultsWatchStore())
        _path = State(initialValue: [])
        firstPage = .record
        #endif
        _model = State(initialValue: wiring.model)
        _flow = State(initialValue: wiring.flow)
        events = wiring.events
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if DebugHooks.complications { ComplicationGallery() } else { root }
            #else
            root
            #endif
        }
    }

    private var root: some View {
        WatchRoot(path: $path, page: firstPage, events: events)
            .environment(model)
            .environment(flow)
    }
}

/// What the app is built from. The Debug hooks build their own, with no microphone and no iPhone.
struct Wiring {
    let model: WatchModel
    let flow: RecordingFlow
    let events: AsyncStream<RecordingEvent>?

    @MainActor static func live(store: DefaultsWatchStore) -> Wiring {
        let link = PhoneLink()
        let directory = (try? RecordingFiles.directory()) ?? FileManager.default.temporaryDirectory
        let flow = RecordingFlow(engine: AudioRecorder(), transport: link, box: WatchRecordingBox(store: store, directory: directory), store: store)
        return Wiring(model: WatchModel(relay: link, store: store), flow: flow, events: link.events)
    }
}

/// Two pages one swipe apart: recording first, and the sessions waiting below it.
struct WatchRoot: View {
    enum Page { case record, list }

    @Environment(WatchModel.self) private var model
    @Environment(RecordingFlow.self) private var flow
    @Environment(\.scenePhase) private var phase
    @Binding var path: [WatchRow]
    @State var page: Page
    @State private var wasInBackground = false
    let events: AsyncStream<RecordingEvent>?

    var body: some View {
        NavigationStack(path: $path) {
            TabView(selection: $page) {
                RecordScreen().tag(Page.record)
                WaitingListScreen().tag(Page.list)
            }
            .tabViewStyle(.verticalPage)
            .navigationDestination(for: WatchRow.self) { SessionScreen(row: $0) }
        }
        // A tap on the complication. `begin` does nothing while one is under way, so the return from the background may call it too.
        .onOpenURL { url in
            guard ComplicationLink.matches(url) else { return }
            page = .record
            path = []
            if phase == .active { Task { await flow.begin() } }
        }
        .task {
            #if DEBUG
            if await DebugHooks.script(flow) { return }
            #endif
            if page == .record, path.isEmpty { await flow.begin() }
        }
        .task {
            guard let events else { return }
            for await event in events { flow.handle(event) }
        }
        // The countdown and the longest recording end on a clock, and one that ends in the background must still send.
        .task(id: phase == .background) {
            while !Task.isCancelled {
                flow.tick()
                if phase == .background { flow.enteredBackground() }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        // Polls only while the app is on screen. The phone is woken by each ask, so a hidden watch app asks for nothing.
        .task(id: phase == .active) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await model.refreshList()
                if case .loaded(let rows) = model.list { flow.noteWaiting(rows) }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onChange(of: phase) { _, new in
            if new == .background {
                flow.enteredBackground()
                wasInBackground = true
            }
            // A return from the background starts a new recording. Inactive alone does not, because the screen never went away.
            if new == .active, wasInBackground {
                wasInBackground = false
                if page == .record, path.isEmpty { Task { await flow.begin() } }
            }
        }
    }
}
