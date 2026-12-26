import GhostShellKit
import Observation
import SwiftUI
#if os(iOS)
import ImageIO
import QuickLook
import UniformTypeIdentifiers
#endif

/// What the zoomable canvas tells the viewer's buttons, and what they ask of it.
@Observable @MainActor
final class ZoomController {
    private(set) var atFit = true
    /// False when the picture is already shown at its own size, so there is nothing to toggle to.
    private(set) var canToggle = false
    @ObservationIgnored var toggleHandler: (() -> Void)?

    func update(atFit: Bool, canToggle: Bool) {
        self.atFit = atFit
        self.canToggle = canToggle
    }

    func toggle() { toggleHandler?() }
}

/// Drawn over the whole chat while the store holds a viewer. The picture sits on a dark backdrop, and a click outside it, Esc or Close puts it away.
struct ImageViewerOverlay: View {
    @Environment(AppModel.self) private var app
    let store: FilesStore

    var body: some View {
        #if os(iOS)
        // An overlay on a phone stops under the navigation bar, so the viewer is a page of its own that covers the screen.
        Color.clear.allowsHitTesting(false)
            .fullScreenCover(isPresented: Binding(get: { store.viewer != nil }, set: { if !$0 { store.closeViewer() } })) {
                if let viewer = store.viewer { ViewerContent(store: store, viewer: viewer).presentationBackground(.clear).preferredColorScheme(.dark) }
            }
        #else
        // The Mac hands the viewer to the root view, which draws it over the detail pane and dims the sidebar to match.
        Color.clear.allowsHitTesting(false)
            .onChange(of: store.viewer != nil, initial: true) { _, open in
                if open { app.navigator.raise("viewer", dim: 0.92, AnyView(WindowViewer(store: store))) } else { app.navigator.lower("viewer") }
            }
            .onDisappear { app.navigator.lower("viewer") }
        #endif
    }
}

#if os(macOS)
/// The Mac's viewer layer, read from the store so a step redraws it.
struct WindowViewer: View {
    let store: FilesStore

    var body: some View {
        if let viewer = store.viewer {
            ViewerContent(store: store, viewer: viewer).environment(\.colorScheme, .dark).transition(.opacity)
        }
    }
}
#endif

private struct ViewerContent: View {
    let store: FilesStore
    let viewer: FilesStore.Viewer

    @State private var zoom = ZoomController()
    /// The decoded picture and the id it belongs to, so a step never shows the last picture under the new count.
    @State private var decoded: (id: String, image: PlatformImage)?
    @State private var failed = false
    #if os(iOS)
    /// The picture's file while Quick Look shows it full screen.
    @State private var preview: URL?
    @State private var opening = false
    #endif

    var body: some View {
        #if os(iOS)
        phone
        #else
        mac
        #endif
    }

    #if os(macOS)
    private var mac: some View {
        let total = viewer.pictures.count
        return ZStack {
            Color.black.opacity(0.92).ignoresSafeArea().onTapGesture { store.closeViewer() }
            if let loaded {
                ZoomCanvas(image: loaded, alt: viewer.current.alt, controller: zoom) { store.closeViewer() }
                    .clipShape(GhostShape(GhostRadius.md))
                    .padding(24)
                    .id(viewer.current.id)
                    .accessibilityLabel(viewer.current.alt)
            } else if failed {
                Text("This image could not be loaded.").font(.geist(14, relativeTo: .subheadline)).foregroundStyle(.white.opacity(0.85))
            } else {
                ProgressView().controlSize(.large).environment(\.colorScheme, .dark)
            }
            chrome(total)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .task(id: viewer.current.id) { await load() }
    }
    #endif

    #if os(iOS)
    // The page's viewer is three rows: the bar, the stage and the pager, each padded 0.75rem by 1rem. Each button below carries 4pt of that itself, for a 44pt touch area.
    private var phone: some View {
        let total = viewer.pictures.count
        return ZStack {
            Color.black.opacity(0.9).ignoresSafeArea().onTapGesture { store.closeViewer() }
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Spacer()
                    tool(zoom.atFit ? "Actual size" : "Fit to screen", zoom.atFit ? "plus.magnifyingglass" : "minus.magnifyingglass") { zoom.toggle() }
                        .disabled(!zoom.canToggle || loaded == nil)
                    tool("Open in new tab", "arrow.up.right.square") { openInQuickLook() }.disabled(loaded == nil)
                    tool("Close", "xmark") { store.closeViewer() }.keyboardShortcut(.escape, modifiers: [])
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                stage
                if total > 1 {
                    HStack(spacing: 4) {
                        tool("Previous image", "chevron.left") { store.step(-1) }.disabled(viewer.index == 0)
                        Text(verbatim: "\(viewer.index + 1) of \(total)")
                            .font(.geist(14, relativeTo: .subheadline).monospacedDigit()).foregroundStyle(Color.ghost.mutedForeground)
                            .frame(minWidth: 72)
                        tool("Next image", "chevron.right") { store.step(1) }.disabled(viewer.index == total - 1)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .task(id: viewer.current.id) { await load() }
        .quickLookPreview($preview)
        .onChange(of: preview) { old, new in
            if new == nil, let old { try? FileManager.default.removeItem(at: old) }
        }
    }

    private var stage: some View {
        ZStack {
            if let loaded {
                ZoomCanvas(image: loaded, alt: viewer.current.alt, controller: zoom) { store.closeViewer() }
                    .id(viewer.current.id)
                    .accessibilityLabel(viewer.current.alt)
            } else if failed {
                Text("This image could not be loaded.").font(.geist(14, relativeTo: .subheadline)).foregroundStyle(.white.opacity(0.85))
            } else {
                Text("Loading").font(.geist(14, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground)
            }
        }
        .padding(.top, 4).padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A drag while fitted steps, as gallery.js `swipeStep` decides. A zoomed picture pans instead, which ZoomCanvas does.
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
            guard zoom.atFit, abs(drag.translation.width) >= 48, abs(drag.translation.width) >= 1.5 * abs(drag.translation.height) else { return }
            store.step(drag.translation.width < 0 ? 1 : -1)
        })
    }

    /// The page's outline icon button: 36pt, filled with the card colour, with the page's corner.
    private func tool(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 16, weight: .medium)) }
            .buttonStyle(ViewerToolStyle()).accessibilityLabel(name)
    }

    /// Quick Look shows the picture's own bytes full screen, which is what the page's new tab does.
    private func openInQuickLook() {
        let picture = viewer.current
        guard !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            guard let data = await store.pictures.data(picture), viewer.current.id == picture.id else { return }
            let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("\(UUID().uuidString).\(Self.fileExtension(of: data))")
            guard (try? data.write(to: url)) != nil else { return }
            preview = url
        }
    }

    private static func fileExtension(of data: Data) -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source),
              let ext = UTType(type as String)?.preferredFilenameExtension else { return "png" }
        return ext
    }
    #endif

    private var loaded: PlatformImage? { decoded?.id == viewer.current.id ? decoded?.image : nil }

    #if os(macOS)
    private func chrome(_ total: Int) -> some View {
        ZStack {
            VStack {
                HStack(spacing: 4) {
                    Spacer()
                    outline(zoom.atFit ? "Actual size" : "Fit to window", zoom.atFit ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                        zoom.toggle()
                    }
                    .disabled(!zoom.canToggle || loaded == nil)
                    outline("Close", "xmark") { store.closeViewer() }.keyboardShortcut(.escape, modifiers: [])
                }
                Spacer()
            }
            if total > 1 {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        outline("Previous image", "chevron.left") { store.step(-1) }.disabled(viewer.index == 0)
                        Text(verbatim: "\(viewer.index + 1) of \(total)")
                            .font(.geist(14, relativeTo: .subheadline).monospacedDigit()).foregroundStyle(Color.white.opacity(0.85))
                            .frame(minWidth: 72)
                        outline("Next image", "chevron.right") { store.step(1) }.disabled(viewer.index == total - 1)
                    }
                }
                // The arrow keys step only while the picture is fitted, because a zoomed picture uses them to scroll.
                keys.disabled(!zoom.atFit)
            }
        }
        .padding(14)
    }

    private var keys: some View {
        Group {
            Button("Previous image") { store.step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Next image") { store.step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .frame(width: 0, height: 0).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func outline(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .medium)) }
            // The page's viewer buttons are dark and filled, with a light icon.
            .buttonStyle(.plain).foregroundStyle(.white).frame(width: 32, height: 32)
            .background(Color.black.opacity(0.6), in: GhostShape(GhostRadius.md)).contentShape(Rectangle())
            .help(name).accessibilityLabel(name)
    }
    #endif

    private func load() async {
        let picture = viewer.current
        failed = false
        if let hit = store.pictures.cached(picture.id) {
            decoded = (picture.id, hit)
        } else {
            let image = await store.pictures.image(picture)
            guard !Task.isCancelled else { return }
            if let image { decoded = (picture.id, image) } else { failed = true }
        }
        // The neighbours decode while this one is looked at, so stepping is quick.
        for neighbour in [viewer.index - 1, viewer.index + 1] where viewer.pictures.indices.contains(neighbour) {
            let next = viewer.pictures[neighbour]
            Task { _ = await store.pictures.image(next) }
        }
    }
}

#if os(iOS)
/// The page's viewer button (`.btn[data-variant="outline"]` inside `.viewer`): 36pt square, the card colour, a hairline and the page's corner. The 4pt around it is touch area.
private struct ViewerToolStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = GhostShape(GhostRadius.md)
        configuration.label
            .foregroundStyle(Color.ghost.foreground)
            .frame(width: 36, height: 36)
            .background(Color.ghost.card, in: shape)
            .overlay(shape.strokeBorder(Color.ghost.input, lineWidth: 1))
            .compositingGroup()
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
            .padding(4)
            .contentShape(Rectangle())
    }
}
#endif
