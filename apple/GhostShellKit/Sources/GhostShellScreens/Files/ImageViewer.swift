import GhostShellKit
import Observation
import SwiftUI
import ImageIO
import QuickLook
import UniformTypeIdentifiers

/// The viewer's buttons in the page's Tab order.
enum ViewerControl: Hashable { case fit, open, close, previous, next }

/// What the zoomable canvas tells the viewer's buttons, and what they ask of it.
@Observable @MainActor
final class ZoomController {
    /// The button last clicked or reached by Tab, which Return and Space press.
    var focus: ViewerControl?
    /// The ring waits for a key, as the browser's `:focus-visible` does.
    var keyed = false
    /// True once the picture is drawn, which the fit and open buttons wait for.
    @ObservationIgnored var shown = false
    @ObservationIgnored var panHandler: ((LayerKey) -> Void)?
    @ObservationIgnored var openHandler: (() -> Void)?

    private(set) var atFit = true
    /// False when the picture is already shown at its own size, so there is nothing to toggle to.
    private(set) var canToggle = false
    @ObservationIgnored var toggleHandler: (() -> Void)?

    func update(atFit: Bool, canToggle: Bool) {
        self.atFit = atFit
        self.canToggle = canToggle
    }

    func toggle() { toggleHandler?() }

    func pan(_ key: LayerKey) { panHandler?(key) }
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
        // The Mac hands the viewer to the root view, which lays it over the whole window.
        Color.clear.allowsHitTesting(false)
            .onChange(of: store.viewer != nil, initial: true) { _, open in
                if open { app.navigator.raise("viewer", blur: true, keys: { [weak store] in store?.viewerKeys?($0) ?? false }, AnyView(WindowViewer(store: store))) } else { app.navigator.lower("viewer") }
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
            ViewerContent(store: store, viewer: viewer).environment(\.colorScheme, .dark)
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
    /// The picture's file while Quick Look shows it.
    @State private var preview: URL?
    @State private var opening = false

    private let rem = GhostMetrics.current.rem
    /// A phone button carries 4pt of its touch area inside the page's gaps, so the gaps shrink by that much.
    private let pad = macOr(CGFloat(0), 4)

    var body: some View {
        let total = viewer.pictures.count
        // The page draws the pager, with no count, while the pictures before this one are still loading.
        let waiting = store.widening
        return ZStack {
            backdrop
            VStack(spacing: 0) {
                bar
                stage
                if total > 1 || waiting { pager(total: total, waiting: waiting) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .task(id: viewer.current.id) { await load() }
        .onChange(of: failed) { if failed { AccessibilityNotification.Announcement("This image could not be loaded.").post() } }
        .quickLookPreview($preview)
        .onChange(of: preview) { old, new in
            if new == nil { removeCopy(old) }
        }
        #if os(macOS)
        // The layer hands every key to this one place. The arrows step while the picture is fitted and pan it once zoomed, as the page does.
        .onAppear {
            zoom.openHandler = { openInQuickLook() }
            store.viewerKeys = { [weak store, zoom] key in
                guard let store else { return true }
                zoom.keyed = true
                switch key {
                case .escape: store.closeViewer()
                case .left, .right: if zoom.atFit { store.step(key == .left ? -1 : 1) } else { zoom.pan(key) }
                case .up, .down, .pageUp, .pageDown, .home, .end: zoom.pan(key)
                case .tab, .backTab:
                    let list = Self.controls(store, zoom)
                    let next = ViewerRules.tabTarget(count: list.count, at: zoom.focus.flatMap { list.firstIndex(of: $0) } ?? -1, back: key == .backTab)
                    zoom.focus = list.indices.contains(next) ? list[next] : nil
                case .activate: Self.press(zoom.focus, store, zoom)
                }
                return true
            }
        }
        .onDisappear {
            removeCopy(preview)
            zoom.openHandler = nil
        }
        #endif
    }

    /// The buttons Tab can reach now, in the page's order.
    private static func controls(_ store: FilesStore, _ zoom: ZoomController) -> [ViewerControl] {
        guard let viewer = store.viewer else { return [] }
        var list: [ViewerControl] = []
        if zoom.shown { list += (zoom.canToggle ? [.fit] : []) + [.open] }
        list.append(.close)
        if viewer.index > 0 { list.append(.previous) }
        if viewer.index < viewer.pictures.count - 1 { list.append(.next) }
        return list
    }

    private static func press(_ control: ViewerControl?, _ store: FilesStore, _ zoom: ZoomController) {
        guard let control, controls(store, zoom).contains(control) else { return }
        switch control {
        case .fit: zoom.toggle()
        case .open: zoom.openHandler?()
        case .close: store.closeViewer()
        case .previous: store.step(-1)
        case .next: store.step(1)
        }
    }

    /// The page's `.viewer`: black at 80%, and at 90% from its 40rem media query down. A media query's rem is always 16px, so that is 640 at any text size.
    private var backdrop: some View {
        GeometryReader { proxy in Color.black.opacity(proxy.size.width <= 640 ? 0.9 : 0.8) }
            .ignoresSafeArea().contentShape(Rectangle()).onTapGesture { store.closeViewer() }
    }

    // The page's viewer is three rows: the bar, the stage and the pager, each padded 0.75rem by 1rem.
    private var bar: some View {
        let stuck = zoom.atFit && !zoom.canToggle && loaded != nil
        let fit = zoom.atFit ? "Actual size" : "Fit to screen"
        return HStack(spacing: max(0, 0.5 * rem - 2 * pad)) {
            Spacer()
            tool(fit, zoom.atFit ? "plus.magnifyingglass" : "minus.magnifyingglass", tip: stuck ? "Already at actual size" : fit, control: .fit) { zoom.toggle() }
                .disabled(!zoom.canToggle || loaded == nil)
            tool("Open in new tab", control: .open) { openInQuickLook() } icon: { NewTabIcon(size: rem) }.disabled(loaded == nil)
            tool("Close", "xmark", key: "Esc", control: .close) { store.closeViewer() }
                #if os(iOS)
                .keyboardShortcut(.escape, modifiers: [])
                #endif
        }
        .padding(.horizontal, rem - pad).padding(.vertical, 0.75 * rem - pad)
    }

    private func pager(total: Int, waiting: Bool) -> some View {
        HStack(spacing: 0.5 * rem - pad) {
            tool("Previous image", "chevron.left", tip: "Previous", key: "\u{2190}", control: .previous) { store.step(-1) }.disabled(viewer.index == 0)
            Text(verbatim: waiting ? "" : "\(viewer.index + 1) of \(total)")
                .font(.geist(0.875 * rem, relativeTo: .subheadline).monospacedDigit()).foregroundStyle(ViewerInk.muted)
                .frame(minWidth: 4.5 * rem)
            tool("Next image", "chevron.right", tip: "Next", key: "\u{2192}", control: .next) { store.step(1) }.disabled(viewer.index == total - 1)
        }
        .padding(.horizontal, rem - pad).padding(.vertical, 0.75 * rem - pad)
    }

    private var stage: some View {
        ZStack {
            if let loaded {
                ZoomCanvas(image: loaded, alt: viewer.current.alt, controller: zoom) { store.closeViewer() }
                    .id(viewer.current.id)
                    .accessibilityLabel(viewer.current.alt)
            } else if failed {
                Text("This image could not be loaded.").font(.geist(0.875 * rem, relativeTo: .subheadline)).foregroundStyle(ViewerInk.destructive)
            } else {
                LoadingNote(rem: rem)
            }
        }
        // The canvas keeps the page's padding itself, because a zoomed picture runs to the edges of the stage.
        .padding(.top, macOr(0, 0.25 * rem)).padding(.bottom, macOr(0, 0.5 * rem))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        // A drag while fitted steps, as gallery.js `swipeStep` decides. A zoomed picture pans instead, which ZoomCanvas does.
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
            guard zoom.atFit, abs(drag.translation.width) >= 48, abs(drag.translation.width) >= 1.5 * abs(drag.translation.height) else { return }
            store.step(drag.translation.width < 0 ? 1 : -1)
        })
        #endif
    }

    /// The page's outline icon button: 2.25rem square, the card colour, a hairline and the page's corner. The tooltip is the Mac's hover text with the page's key hint.
    private func tool(_ name: String, _ symbol: String, tip: String? = nil, key: String? = nil, control: ViewerControl, action: @escaping () -> Void) -> some View {
        tool(name, tip: tip, key: key, control: control, action: action) { Image(systemName: symbol).font(.system(size: 0.75 * rem, weight: .medium)) }
    }

    private func tool(_ name: String, tip: String? = nil, key: String? = nil, control: ViewerControl, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        Button {
            (zoom.focus, zoom.keyed) = (control, false)
            action()
        } label: { icon() }
            .buttonStyle(ViewerToolStyle(size: 2.25 * rem, pad: pad, ringed: zoom.keyed && zoom.focus == control)).accessibilityLabel(name)
            .help(key.map { "\(tip ?? name) (\($0))" } ?? tip ?? name)
    }

    /// Quick Look shows the picture's own bytes, which is what the page's new tab does. It needs the signed-in server, so the app fetches them.
    private func openInQuickLook() {
        guard !opening, let picture = store.viewer?.current else { return }
        opening = true
        Task {
            defer { opening = false }
            guard let data = await store.pictures.data(picture), store.viewer?.current.id == picture.id else { return }
            let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(UUID().uuidString, isDirectory: true)
            let url = folder.appendingPathComponent("Image.\(Self.fileExtension(of: data))")
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil, (try? data.write(to: url)) != nil else { return }
            #if os(macOS)
            // Quick Look on a Mac has an Open with button.
            FilesStore.quarantine(url)
            #endif
            preview = url
        }
    }

    private func removeCopy(_ url: URL?) {
        if let url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }

    private static func fileExtension(of data: Data) -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source),
              let ext = UTType(type as String)?.preferredFilenameExtension else { return "png" }
        return ext
    }

    private var loaded: PlatformImage? { decoded?.id == viewer.current.id ? decoded?.image : nil }

    private func load() async {
        let picture = viewer.current
        failed = false
        zoom.shown = false
        if let hit = store.pictures.cached(picture.id) {
            decoded = (picture.id, hit)
            zoom.shown = true
        } else {
            let image = await store.pictures.image(picture)
            guard !Task.isCancelled else { return }
            if let image { decoded = (picture.id, image); zoom.shown = true } else { failed = true }
        }
        // The neighbours decode while this one is looked at, so stepping is quick.
        for neighbour in [viewer.index - 1, viewer.index + 1] where viewer.pictures.indices.contains(neighbour) {
            let next = viewer.pictures[neighbour]
            Task { _ = await store.pictures.image(next) }
        }
    }
}

/// The page's `.viewer` sets its own colours, the same in light and dark and a step darker than the theme's.
private enum ViewerInk {
    static let foreground = OKLCH(0.985).color
    static let muted = OKLCH(0.708).color
    static let card = OKLCH(0.205).color
    static let input = OKLCH(1, alpha: 0.15).color
    static let ring = OKLCH(0.556).color
    static let destructive = OKLCH(0.704, 0.191, 22.216).color
}

/// The page's `NewTab` icon, an open box with the arrow leaving it, drawn on its 20 unit grid. SF Symbols only has closed boxes.
private struct NewTabIcon: View {
    let size: CGFloat

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 8.5, y: 5))
            for (corner, end) in [((4, 5), (4, 16)), ((4, 16), (15, 16)), ((15, 16), (15, 11.5))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                path.addArc(tangent1End: CGPoint(x: corner.0, y: corner.1), tangent2End: CGPoint(x: end.0, y: end.1), radius: 1.5)
            }
            path.addLine(to: CGPoint(x: 15, y: 11.5))
            path.addLines([CGPoint(x: 11.5, y: 4), CGPoint(x: 16, y: 4), CGPoint(x: 16, y: 8.5)])
            path.move(to: CGPoint(x: 16, y: 4))
            path.addLine(to: CGPoint(x: 10, y: 10))
        }
        .applying(CGAffineTransform(scaleX: size / 20, y: size / 20))
        .stroke(style: StrokeStyle(lineWidth: 1.8 * size / 20, lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size)
    }
}

/// The page's "Loading" note, which fades in after 240ms so a picture that is already cached never flashes it.
private struct LoadingNote: View {
    let rem: CGFloat
    @State private var shown = false

    var body: some View {
        Text("Loading").font(.geist(0.875 * rem, relativeTo: .subheadline)).foregroundStyle(ViewerInk.muted)
            .opacity(shown ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(240))
                withAnimation(.easeOut(duration: 0.2)) { shown = true }
            }
    }
}

/// The page's viewer button (`.btn[data-variant="outline"]` inside `.viewer`). Whatever `pad` is, on a phone, is touch area around it.
private struct ViewerToolStyle: ButtonStyle {
    let size: CGFloat
    let pad: CGFloat
    var ringed = false
    @Environment(\.isEnabled) private var enabled

    init(size: CGFloat, pad: CGFloat, ringed: Bool = false) {
        self.size = size
        self.pad = pad
        self.ringed = ringed
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = GhostShape(GhostRadius.md)
        let ringed = self.ringed && enabled
        configuration.label
            .foregroundStyle(ViewerInk.foreground)
            .frame(width: size, height: size)
            .background(ViewerInk.card, in: shape)
            .overlay(shape.strokeBorder(ringed ? ViewerInk.ring : ViewerInk.input, lineWidth: 1))
            .overlay { if ringed { shape.inset(by: -1.5).stroke(ViewerInk.ring, lineWidth: 3) } }
            .compositingGroup()
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
            .padding(pad)
            .contentShape(Rectangle())
    }
}
