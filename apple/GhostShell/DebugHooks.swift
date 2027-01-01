#if DEBUG
import AppKit
import GhostShellKit
import GhostShellScreens
import SwiftUI
import WebKit

/// Hooks for the scripted test run, compiled into Debug builds only. A Release build has none of this, and `apple/scripts/build` checks that.
/// They are read from the launch arguments: -GSKeychainService, -GSAddress, -GSDefaultsSuite, -GSAppearance (light or dark), -GSShotDir,
/// -GSNotify (on turns notifications on in a test run, which otherwise starts with them off) and -GSAlertLog (a file that gets one line per alert).
enum DebugHooks {
    // A test run must never raise the system permission dialog, because System Events keystrokes are global and the dialog would take them.
    static var notificationsOnByDefault: Bool {
        let args = UserDefaults.standard
        return args.string(forKey: "GSDefaultsSuite") == nil || args.string(forKey: "GSNotify") == "on"
    }

    @MainActor static func alertPoster() -> AlertPoster? {
        UserDefaults.standard.string(forKey: "GSAlertLog").map { AlertLogPoster(file: URL(fileURLWithPath: $0)) }
    }

    @MainActor static func makeModel() -> AppModel {
        let args = UserDefaults.standard
        let store: TokenStore = args.string(forKey: "GSKeychainService").map { KeychainTokenStore(service: $0) } ?? KeychainTokenStore()
        let defaults = args.string(forKey: "GSDefaultsSuite").flatMap { UserDefaults(suiteName: $0) } ?? .standard
        switch args.string(forKey: "GSAppearance") {
        case "light": NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case "dark": NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        // Only a real launch argument arms the watchers. `UserDefaults` also reads a stored `defaults write` value, which would arm the click hook in
        // every later Debug launch.
        let shotDir = ProcessInfo.processInfo.arguments.firstIndex(of: "-GSShotDir").flatMap { at in
            ProcessInfo.processInfo.arguments.dropFirst(at + 1).first
        }
        if let shotDir {
            ShotWatcher.start(folder: URL(fileURLWithPath: shotDir))
            ClickWatcher.start(folder: URL(fileURLWithPath: shotDir))
            // A regular test app is fronted by macOS when a sibling test app quits. An accessory app is not.
            NSApplication.shared.setActivationPolicy(.accessory)
            ClipSound.silent = true
            LiveMotion.still = true
        }
        let drafts = args.string(forKey: "GSDefaultsSuite").map { FileManager.default.temporaryDirectory.appending(path: "\($0).drafts", directoryHint: .isDirectory) }
        let model = AppModel(store: store, defaults: defaults, address: args.string(forKey: "GSAddress"), draftsFolder: drafts)
        model.ignoresOcclusion = shotDir != nil
        ShotWatcher.listCovered = { [weak model] in model?.projectsSheetOpen == true }
        ShotWatcher.listDimmed = { [weak model] in model?.organiseAskOpen == true }
        return model
    }
}

/// Writes one line per alert to a file, so a test can see what would have been shown without touching the notification centre.
@MainActor
final class AlertLogPoster: AlertPoster {
    var onOpen: ((String) -> Void)?
    private let file: URL

    init(file: URL) { self.file = file }

    func requestAuthorization() async { append("authorize") }
    func isDenied() async -> Bool { false }
    func post(_ alert: SessionAlert) { append("post \(alert.sessionID) \(alert.kind.rawValue) \(alert.title)") }
    func withdraw(_ sessionIDs: [String]) { sessionIDs.forEach { append("withdraw \($0)") } }
    func setBadge(_ count: Int?) { append("badge \(count.map(String.init) ?? "none")") }

    private func append(_ line: String) {
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: file)
        }
    }
}

/// Screen capture permission is off for the test run, so the window draws itself to a PNG.
/// A script writes `request.txt` holding `<number> <name>`. The app saves `<name>.png` and writes the number to `done.txt`.
@MainActor
enum ShotWatcher {
    private static var handled = ""
    private static var timer: Timer?
    /// The projects sheet hides the list, so its rows must not be laid over the picture.
    static var listCovered: () -> Bool = { false }
    /// An alert dims the list with the rest of the window, so the rows laid over the picture need the dim again.
    static var listDimmed: () -> Bool = { false }

    // Matches the system alert's dim in the CI shots on macOS 27.
    private static func alertDim(_ appearance: NSAppearance) -> NSColor {
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let grey: CGFloat = dark ? 20 / 255 : 174 / 255
        return NSColor(srgbRed: grey, green: grey, blue: grey, alpha: dark ? 0.57 : 0.63)
    }

    static func start(folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { check(folder) }
        }
    }

    private static var attached = ""

    // `attach.txt` holds `<number> <file path>`. The composer attaches that file, because the file panel and the pasteboard can't be driven without input.
    private static func attachRequested(_ folder: URL) {
        guard let request = try? String(contentsOf: folder.appendingPathComponent("attach.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              request != attached, let space = request.firstIndex(of: " ") else { return }
        attached = request
        NotificationCenter.default.post(name: Notification.Name("GSDebugAttach"), object: String(request[request.index(after: space)...]))
    }

    private static var sidebarSet = ""

    // `sidebar.txt` holds `<number> <width>`. The window can't grow past the runner's screen, so the sidebar is narrowed to give the chat pane the width a wide window would.
    private static func sidebarRequested(_ folder: URL) {
        guard let request = try? String(contentsOf: folder.appendingPathComponent("sidebar.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              request != sidebarSet, let space = request.firstIndex(of: " ") else { return }
        sidebarSet = request
        NotificationCenter.default.post(name: Notification.Name("GSDebugSidebar"), object: String(request[request.index(after: space)...]))
    }

    private static var dragSet = ""

    // `drag.txt` holds `<number> <state>`. The sidebar is put into that drag, because a held pointer can't be driven without input.
    private static func dragRequested(_ folder: URL) {
        guard let request = try? String(contentsOf: folder.appendingPathComponent("drag.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              request != dragSet, let space = request.firstIndex(of: " ") else { return }
        dragSet = request
        NotificationCenter.default.post(name: Notification.Name("GSDebugDrag"), object: String(request[request.index(after: space)...]))
    }

    private static var markSet = ""

    // `mark.txt` holds `<number> <kind> <words>`. The composer takes the words as marked text, because an input method and an inline prediction can't be driven without input.
    private static func markRequested(_ folder: URL) {
        guard let request = try? String(contentsOf: folder.appendingPathComponent("mark.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              request != markSet, let space = request.firstIndex(of: " ") else { return }
        markSet = request
        NotificationCenter.default.post(name: Notification.Name("GSDebugMark"), object: String(request[request.index(after: space)...]))
    }

    private static func check(_ folder: URL) {
        markRequested(folder)
        attachRequested(folder)
        sidebarRequested(folder)
        dragRequested(folder)
        guard let request = try? String(contentsOf: folder.appendingPathComponent("request.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              request != handled else { return }
        let parts = request.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[1].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return }
        handled = request
        Task { @MainActor in
            let saved = await capture().flatMap { try? $0.write(to: folder.appendingPathComponent("\(parts[1]).png")) } != nil
            try? "\(parts[0]) \(saved ? "ok" : "failed")".write(to: folder.appendingPathComponent("done.txt"), atomically: true, encoding: .utf8)
        }
    }

    // The frame view above the content view includes the title bar and toolbar. An alert or a popover is a window of its own, so it is drawn over the main one.
    private static func capture() async -> Data? {
        let windows = NSApplication.shared.windows
        // Settings first, then the frontmost window. The app is never active, so there is no key window to go by, and some Macs order Settings behind the main window.
        let settings = windows.first { $0.isVisible && $0.title == "GhostShell Settings" }
        guard let main = settings ?? NSApplication.shared.orderedWindows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return nil }
        // NOTE: [30 Dec 2026] EK - On macOS 27.2 an alert's glass is a window of its own, created after the alert, so the windows go back to front or the glass covers the text. https://github.com/kulesy/ghostshell/issues/499
        let order = NSWindow.windowNumbers(options: [])?.map(\.intValue) ?? []
        let over = windows.filter { $0 !== main && $0.isVisible && !$0.canBecomeMain && $0.frame.width > 1 && $0.frame.intersects(main.frame) }
            .sorted { (order.firstIndex(of: $0.windowNumber) ?? -1) > (order.firstIndex(of: $1.windowNumber) ?? -1) }
        let canvas = over.reduce(main.frame) { $0.union($1.frame) }
        var drawn: [(NSImage, NSRect)] = []
        for window in [main] + over {
            guard let view = window.contentView?.superview, let picture = await picture(of: view) else { continue }
            drawn.append((picture, NSRect(x: window.frame.minX - canvas.minX, y: window.frame.minY - canvas.minY, width: window.frame.width, height: window.frame.height)))
        }
        let image = NSImage(size: canvas.size)
        image.lockFocus()
        for (picture, rect) in drawn { picture.draw(in: rect) }
        image.unlockFocus()
        return image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:])
    }

    // NOTE: [8 Nov 2026] EK - cacheDisplay draws a web view blank, so each one is snapshotted by WebKit and laid over the picture.
    private static func picture(of view: NSView) async -> NSImage? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        // The window layer (the image viewer, the force question, search) must go over the list rows and web views laid below, so it is drawn on its own and last.
        let layer = view.subviews.first { $0.identifier?.rawValue == "gs-window-layer" }
        layer?.isHidden = true
        view.cacheDisplay(in: view.bounds, to: rep)
        layer?.isHidden = false
        // An image blends over what is below it, where a bitmap drawn on its own replaces it.
        let layerPicture = layer.flatMap { top -> NSImage? in
            guard let layerRep = top.bitmapImageRepForCachingDisplay(in: top.bounds) else { return nil }
            top.cacheDisplay(in: top.bounds, to: layerRep)
            let image = NSImage(size: top.bounds.size)
            image.addRepresentation(layerRep)
            return image
        }
        var pieces: [(NSImage, NSRect)] = []
        for web in webViews(in: view) where !web.isHiddenOrHasHiddenAncestor && web.window != nil {
            // Only the part in view, so a partly scrolled widget does not draw over the toolbar or composer.
            let visible = web.visibleRect
            guard !visible.isEmpty else { continue }
            let config = WKSnapshotConfiguration()
            config.rect = visible
            if let image = try? await web.takeSnapshot(configuration: config) { pieces.append((image, web.convert(visible, to: view))) }
        }
        // The list's background is clear, so the picture shows the window's white behind a short list. The sidebar's colour goes between its header and footer, and the rows are clipped to it.
        // A list with no rows is left alone, because its empty notice is an overlay the plain picture already has.
        var listPictures: [(area: NSRect, colour: NSColor, rows: [(NSImage, NSRect)])] = []
        for scroll in listCovered() ? [] : lists(in: view) where scroll.window != nil {
            let shown = rows(in: scroll).filter { $0.window != nil && $0.bounds.height > 1 }
            if shown.isEmpty { continue }
            var colour = NSColor.clear
            scroll.window?.effectiveAppearance.performAsCurrentDrawingAppearance { colour = NSColor(Color.ghost.sidebar).usingColorSpace(.sRGB) ?? .clear }
            let inset = scroll.contentInsets
            let area = view.convert(NSRect(x: 0, y: scroll.isFlipped ? inset.top : inset.bottom, width: scroll.bounds.width, height: scroll.bounds.height - inset.top - inset.bottom), from: scroll)
            var pictures: [(NSImage, NSRect)] = []
            for row in shown {
                guard let rowRep = row.bitmapImageRepForCachingDisplay(in: row.bounds) else { continue }
                row.cacheDisplay(in: row.bounds, to: rowRep)
                let image = NSImage(size: row.bounds.size)
                image.addRepresentation(rowRep)
                pictures.append((image, view.convert(row.bounds, from: row)))
            }
            listPictures.append((area, colour, pictures))
        }
        let under = holes(in: view, picture: rep)
        let plain = NSImage(size: view.bounds.size)
        plain.addRepresentation(rep)
        let picture = NSImage(size: view.bounds.size)
        picture.lockFocus()
        for hole in under {
            hole.colour.setFill()
            hole.area.fill()
            hole.content.draw(in: hole.area)
        }
        plain.draw(in: NSRect(origin: .zero, size: view.bounds.size))
        for list in listPictures {
            list.colour.setFill()
            list.area.fill()
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: list.area).addClip()
            for (image, rect) in list.rows { image.draw(in: rect) }
            NSGraphicsContext.restoreGraphicsState()
            if listDimmed() {
                alertDim(view.effectiveAppearance).setFill()
                list.area.fill(using: .sourceOver)
            }
        }
        for (image, rect) in pieces { image.draw(in: rect) }
        if let layer, let layerPicture { layerPicture.draw(in: layer.frame) }
        picture.unlockFocus()
        return picture
    }

    // NOTE: [29 Dec 2026] EK - On macOS 27.2 cacheDisplay leaves the banner stack's scroll view as a clear hole, though its content draws on its own.
    // The content goes under the picture, so the fade over the stack's end stays on top. See https://github.com/kulesy/ghostshell/issues/489.
    private static func holes(in view: NSView, picture rep: NSBitmapImageRep) -> [(area: NSRect, colour: NSColor, content: NSImage)] {
        hostingScrolls(in: view).compactMap { scroll in
            guard !scroll.isHiddenOrHasHiddenAncestor, let document = scroll.documentView else { return nil }
            let shown = document.visibleRect
            let area = view.convert(shown, from: document)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            let top = view.isFlipped ? area.minY : view.bounds.height - area.maxY
            let column = Int(top * scale)..<max(Int(top * scale), Int((top + area.height) * scale))
            guard !shown.isEmpty, column.contains(where: { rep.colorAt(x: Int(area.midX * scale), y: $0)?.alphaComponent == 0 }),
                  let contentRep = document.bitmapImageRepForCachingDisplay(in: shown) else { return nil }
            document.cacheDisplay(in: shown, to: contentRep)
            let content = NSImage(size: shown.size)
            content.addRepresentation(contentRep)
            var colour = NSColor.clear
            scroll.window?.effectiveAppearance.performAsCurrentDrawingAppearance { colour = NSColor(Color.ghost.sidebar).usingColorSpace(.sRGB) ?? .clear }
            return (area, colour, content)
        }
    }

    private static func hostingScrolls(in view: NSView) -> [NSScrollView] {
        if let scroll = view as? NSScrollView, String(describing: type(of: scroll)).contains("HostingScrollView") { return [scroll] }
        return view.subviews.flatMap { hostingScrolls(in: $0) }
    }

    private static func lists(in view: NSView) -> [NSScrollView] {
        if let scroll = view as? NSScrollView, String(describing: type(of: scroll)).contains("ListCoreScrollView") { return [scroll] }
        return view.subviews.flatMap { lists(in: $0) }
    }

    // NOTE: [17 Nov 2026] EK - cacheDisplay leaves out a List's rows, which are table rows hosting their own SwiftUI views, so each is drawn on its own and laid over.
    private static func rows(in view: NSView) -> [NSView] {
        if String(describing: type(of: view)).contains("ListTableRowView") { return view.isHiddenOrHasHiddenAncestor ? [] : [view] }
        return view.subviews.flatMap { rows(in: $0) }
    }

    private static func webViews(in view: NSView) -> [WKWebView] {
        if let web = view as? WKWebView { return [web] }
        return view.subviews.flatMap { webViews(in: $0) }
    }
}

/// A script writes `click.txt` holding `<number> <x> <y>`, a point in screen coordinates as accessibility reports it. The app sends a left mouse
/// down and up there in its main window and writes the number to `clicked.txt`.
// NOTE: [8 Nov 2026] EK - A widget only counts an owner's click, and an accessibility press is not one, so this sends real mouse events to the app's
// own window. It is started only with -GSShotDir and only under #if DEBUG, so a Release build cannot be made to fake a click.
// See https://github.com/kulesy/ghostshell/issues/90.
@MainActor
enum ClickWatcher {
    private static var handled = ""
    private static var timer: Timer?

    static func start(folder: URL) {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated { check(folder) }
        }
    }

    private static func check(_ folder: URL) {
        guard let request = try? String(contentsOf: folder.appendingPathComponent("click.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              request != handled else { return }
        handled = request
        let parts = request.split(separator: " ").map(String.init)
        guard parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) else { return }
        let sent = click(atScreenPoint: CGPoint(x: x, y: y))
        try? "\(parts[0]) \(sent ? "ok" : "failed")".write(to: folder.appendingPathComponent("clicked.txt"), atomically: true, encoding: .utf8)
    }

    // Accessibility measures from the top left of the first screen, and a window from the bottom left.
    // NOTE: [8 Nov 2026] EK - The app is never active, and an inactive window swallows a click that is sent to it. So the event goes through
    // NSApplication.sendEvent, which is where the widget's click monitor sees it, and then straight to the view under the point.
    private static func click(atScreenPoint point: CGPoint) -> Bool {
        guard let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let screen = NSScreen.screens.first, let root = window.contentView else { return false }
        let inWindow = window.convertPoint(fromScreen: NSPoint(x: point.x, y: screen.frame.height - point.y))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0),
                  let view = root.hitTest(root.superview?.convert(inWindow, from: nil) ?? inWindow) else { return false }
            NSApplication.shared.sendEvent(event)
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
        return true
    }
}
#endif
