import Foundation
import GhostShellKit
import Observation
import SwiftUI
#if os(macOS)
import AppKit
import CoreServices
#endif

/// Everything the file panel and the image viewer of one chat hold. One per visit, kept on the `ChatContext`. All bytes come through `client`, and none is written
/// to disk except by Download, to a place the person picks, by Open in new tab, whose copy is removed when its preview closes, and by `FileDrafts`, which keeps unsaved text.
@Observable @MainActor
final class FilesStore {
    /// The file the panel shows. `preview` is nil while it loads or when it failed.
    struct Opened {
        var path: String
        var line: Int?
        var preview: FilePreview?
        var blocks: [MDBlock]?
        /// The text split for the numbered view, for a markdown or text file.
        var lines: [String]?
        var error: String?
    }

    struct Edit {
        /// Typing puts away a failed save's reason and the restored hint, as the page's does.
        var text: String { didSet { if text != oldValue { error = nil; restored = false } } }
        /// The text as the server last sent it, so "changed" means different from this.
        var original: String
        /// The `version` this text started from, which a save sends back.
        var base: String
        var conflict = false
        var restored = false
        var saving = false
        /// Tells a save's answer whether the edit on screen is the one that sent it.
        let id = UUID()
        /// A save the server refused for a reason other than a change on disk, shown over the text as the page does.
        var error: String?
        var changed: Bool { text != original }
    }

    struct Alert: Identifiable {
        let id = UUID()
        var title: String
        var message: String
    }

    enum Media {
        case none, loading, audio
        case pdf(Data)
        case failed(String)
    }

    struct Viewer {
        var pictures: [ChatPicture]
        var index: Int
        var current: ChatPicture { pictures[index] }
    }

    private(set) var file: Opened?
    private(set) var loading = false
    private(set) var media: Media = .none
    var showSource = false
    var edit: Edit?
    var alert: Alert?
    var confirmDiscard = false
    private(set) var viewer: Viewer?
    /// What the open viewer does with a key. The viewer sets it, because only it knows whether the picture is fitted.
    @ObservationIgnored var viewerKeys: ((LayerKey) -> Bool)?
    /// True while the viewer waits for the chat's other pictures, so it can draw the pager with an empty count as the page does.
    private(set) var widening = false

    let player = ClipPlayer()
    let sessionID: String
    let client: GhostShellClient
    let pictures: PictureCache
    // Weak, because the chat holds this store.
    private weak var chat: ChatContext?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var galleryToken = 0
    /// The thumbnail the viewer opened from and the ones on screen, so closing can hand focus back as the page does.
    @ObservationIgnored private var opener: String?
    @ObservationIgnored private var thumbs: [String] = []
    private(set) var focusBack: String?
    private(set) var focusTurn = 0

    init(chat: ChatContext) {
        self.chat = chat
        sessionID = chat.sessionID
        client = chat.client
        pictures = PictureCache(client: chat.client, sessionID: chat.sessionID)
    }

    // MARK: Opening a file

    /// Fetches the preview, then shows it in the panel. A picture opens in the viewer instead, and the panel is left as it was.
    func open(path: String, line: Int?, autoplay: Bool = false) {
        guard let chat else { return }
        keepDraft(leavingFor: path)
        #if os(iOS)
        export = nil
        #endif
        edit = nil
        alert = nil
        player.stop()
        media = .none
        serial += 1
        let turn = serial
        let before = file
        loading = true
        // The panel opens at once if the preview is slow, so a click is never met with nothing.
        let reveal = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.serial == turn else { return }
            self.file = Opened(path: path, line: line)
            chat.filePanelOpen = true
        }
        Task {
            let result: Result<FilePreview, Error>
            do { result = .success(try await client.preview(sessionID: sessionID, path: path)) } catch { result = .failure(error) }
            reveal.cancel()
            guard serial == turn else { return }
            loading = false
            switch result {
            case .success(let preview) where preview.kind == .image && !preview.tooLarge:
                file = before
                if before == nil { chat.filePanelOpen = false }
                show([.file(path: path, alt: preview.name.isEmpty ? "Image" : preview.name)], at: 0, widen: nil)
            case .success(let preview):
                show(preview, path: path, line: line, autoplay: autoplay, turn: turn)
            case .failure(let error):
                let sentence = error.localizedDescription
                file = Opened(path: path, line: line, error: sentence)
                chat.filePanelOpen = true
            }
        }
    }

    private func show(_ preview: FilePreview, path: String, line: Int?, autoplay: Bool, turn: Int) {
        showSource = line != nil
        file = opened(preview, path: path, line: line)
        chat?.filePanelOpen = true
        guard !preview.tooLarge else { return }
        // A file with a parked draft opens straight into it, as the page does.
        if canEdit, FileDrafts.read(draftKey(path)) != nil { startEdit() }
        switch preview.kind {
        case .pdf: loadMedia(path, turn: turn) { .pdf($0) }
        // NOTE: [8 Nov 2026] EK - The page streams audio up to 1 GB with ranges. This app decodes from memory, so it stops at 200 MB.
        case .audio where preview.size > Self.clipLimit:
            media = .failed("This clip is too large to play here. Download it to listen.")
        case .audio: loadMedia(path, turn: turn, autoplay: autoplay) { _ in .audio }
        default: break
        }
    }

    private func opened(_ preview: FilePreview, path: String, line: Int?) -> Opened {
        var opened = Opened(path: path, line: line, preview: preview)
        guard let text = preview.text, preview.kind == .markdown || preview.kind == .text else { return opened }
        opened.lines = ChatFiles.lines(of: text)
        if preview.kind == .markdown, let chat { opened.blocks = ChatMarkdown.parse(text, fileLinks: chat.fileLinks) }
        return opened
    }

    private static let clipLimit = 200 * 1024 * 1024

    private func loadMedia(_ path: String, turn: Int, autoplay: Bool = false, as make: @escaping (Data) -> Media) {
        media = .loading
        Task {
            do {
                let data = try await client.fileBytes(sessionID: sessionID, path: path)
                guard serial == turn else { return }
                let loaded = make(data)
                if case .audio = loaded { player.load(data, autoplay: autoplay) }
                media = loaded
            } catch {
                guard serial == turn else { return }
                media = .failed(error.localizedDescription)
            }
        }
    }

    /// Re-reads the open file, for after a draft is discarded.
    func reload() {
        guard let file else { return }
        open(path: file.path, line: file.line)
    }

    /// The page's `openable`: a file the panel shows whole, which Open in new tab and Download are offered for.
    var openable: Bool { file?.preview.map { !$0.tooLarge && $0.kind.isShown } ?? false }

    func close() {
        keepDraft(leavingFor: "")
        #if os(iOS)
        export = nil
        #endif
        edit = nil
        player.stop()
        #if os(macOS)
        // As the page's `closeFile`: the file goes, so its tab goes and nothing is left to show again.
        file = nil
        #endif
        chat?.filePanelOpen = false
    }

    // MARK: Editing

    var canEdit: Bool {
        guard let preview = file?.preview else { return false }
        return preview.editable && preview.text != nil && preview.version != nil && !preview.truncated && edit == nil
    }

    func startEdit() {
        guard canEdit, let file, let text = file.preview?.text, let version = file.preview?.version else { return }
        if let draft = FileDrafts.read(draftKey(file.path)) {
            edit = Edit(text: draft.text, original: text, base: draft.base, conflict: draft.base != version, restored: draft.text != text)
        } else {
            edit = Edit(text: text, original: text, base: version)
        }
    }

    func cancelEdit() {
        guard let edit else { return }
        if edit.changed { confirmDiscard = true } else { discardEdit() }
    }

    /// Throws the text away and reads the file again, which may have changed since it was opened.
    func discardEdit() {
        if let file { FileDrafts.write(draftKey(file.path), nil) }
        edit = nil
        reload()
    }

    func save() {
        guard let file, let pending = edit, !pending.saving, pending.changed || pending.conflict else { return }
        edit?.saving = true
        edit?.error = nil
        parkDraft()
        FileDrafts.flush()
        let (path, name) = (file.path, file.preview?.name ?? "file")
        Task {
            do {
                let fresh = try await client.saveFile(sessionID: sessionID, path: path, text: pending.text, base: pending.base)
                // Cancel stays live during a save, as on the page. A newer edit, on screen or parked, keeps its text and draft.
                if let kept = FileDrafts.read(draftKey(path)), kept.text != pending.text { return }
                if self.file?.path == path, let edit, edit.id != pending.id, edit.text != pending.text { return }
                FileDrafts.write(draftKey(path), nil)
                guard self.file?.path == path else { return }
                #if os(iOS)
                // The page keeps the linked line lit after a save, and says so with a toast.
                self.file = opened(fresh, path: path, line: file.line)
                edit = nil
                say("Saved \(fresh.name.isEmpty ? name : fresh.name)")
                #else
                self.file = opened(fresh, path: path, line: nil)
                edit = nil
                say("Saved \(fresh.name.isEmpty ? name : fresh.name)")
                #endif
            } catch GhostShellError.refused(409, _, _, true) {
                guard self.file?.path == path, edit?.id == pending.id else { return }
                edit?.saving = false
                edit?.conflict = true
            } catch {
                guard self.file?.path == path, edit?.id == pending.id else { return }
                edit?.saving = false
                edit?.error = error.localizedDescription
            }
        }
    }

    /// For the conflict note: the person's text goes to the clipboard before they reload.
    func copyEdit() {
        guard let text = edit?.text else { return }
        ChatLinks.copy(text)
        say("Copied your text")
    }

    /// The page's toast (public/ui/toast.js), drawn once by the window.
    func say(_ text: String, problem: Bool = false) {
        chat?.toasts?.say(text, problem: problem)
    }

    /// Keeps unsaved text for the next time the file opens. The editor calls it on every change, so a switch of chats or a closed window loses nothing.
    func parkDraft() {
        guard let file, let edit else { return }
        FileDrafts.write(draftKey(file.path), edit.changed || edit.conflict ? FileDrafts.Draft(text: edit.text, base: edit.base) : nil)
    }

    private func draftKey(_ path: String) -> String { FileDrafts.key(client.address, sessionID: sessionID, path: path) }

    // MARK: Download

    #if os(macOS)
    /// The person picks where, and the bytes are fetched after they have.
    func download() {
        guard let file, let name = file.preview?.name else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ChatFiles.displayName(name)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url else { return }
        let path = file.path
        Task {
            do {
                let data = try await client.fileBytes(sessionID: sessionID, path: path, download: true)
                try data.write(to: target, options: .atomic)
                Self.quarantine(target)
            } catch {
                alert = Alert(title: "Cannot save this file", message: error.localizedDescription)
            }
        }
    }

    /// Marks a chat's file as downloaded, so macOS checks it before anything runs it. A volume with no extended attributes cannot be marked, and the file is still saved.
    static func quarantine(_ target: URL) {
        var marked = target
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        try? marked.setResourceValues(values)
    }
    #endif

    // MARK: Save to Files

    /// The name a saved copy is offered under: the file's own last path component, never anything the server sent as a path.
    static func exportName(_ path: String) -> String {
        let name = ChatFiles.displayName((path as NSString).lastPathComponent)
        return name.contains("/") ? "file" : name
    }

    /// Back hides the panel without closing the file, so a late answer checks the panel is still on screen as well as the path.
    private func stillShowing(_ path: String) -> Bool { file?.path == path && chat?.filePanelOpen == true }

    #if os(iOS)
    /// The bytes the system's Files sheet writes where the person picks. They are held in memory until the system sheet takes them.
    struct Export {
        var name: String
        var data: Data
    }

    var export: Export?
    @ObservationIgnored private var exporting = false

    func saveToFiles() {
        guard let file, let preview = file.preview, !preview.tooLarge, !exporting else { return }
        let path = file.path
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let data = try await client.fileBytes(sessionID: sessionID, path: path, download: true)
                guard stillShowing(path) else { return }
                export = Export(name: Self.exportName(path), data: data)
            } catch {
                guard stillShowing(path) else { return }
                alert = Alert(title: "Cannot save this file", message: error.localizedDescription)
            }
        }
    }
    #endif


    /// The page's leaveEdit: unsaved text stays parked as a draft, and a toast says so when another file takes the panel.
    private func keepDraft(leavingFor next: String) {
        guard let file, edit?.changed == true else { return }
        FileDrafts.flush()
        let name = file.preview?.name.isEmpty == false ? file.preview!.name : Self.exportName(file.path)
        if FileDrafts.lost.contains(draftKey(file.path)) {
            say("Your changes to \(name) could not be kept, because GhostShell would not store them.", problem: true)
        } else if file.path != next {
            say("Unsaved changes to \(name) are kept. Open the file again to finish.")
        }
    }

    /// Whether the open file's unsaved text could not be written to disk, which the panel says in its hint.
    var unstored: Bool { file.map { FileDrafts.lost.contains(draftKey($0.path)) } ?? false }

    // MARK: Open in new tab

    /// The whole file in the system's preview, which is the new tab of a phone and a Mac. It is written to the caches folder under its own name, and removed when the preview goes.
    var quickLook: URL?
    @ObservationIgnored private var opening = false

    func openInNewTab() {
        guard let file, let preview = file.preview, !preview.tooLarge, !opening else { return }
        let path = file.path
        opening = true
        Task {
            defer { opening = false }
            do {
                let data = try await client.fileBytes(sessionID: sessionID, path: path, download: true)
                guard stillShowing(path) else { return }
                let folder = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = folder.appendingPathComponent(Self.exportName(path))
                try data.write(to: target, options: .atomic)
                #if os(macOS)
                // Quick Look on a Mac has an Open with button.
                Self.quarantine(target)
                #endif
                quickLook = target
            } catch {
                guard stillShowing(path) else { return }
                alert = Alert(title: "Cannot open this file", message: error.localizedDescription)
            }
        }
    }

    func closeQuickLook() {
        if let url = quickLook { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        quickLook = nil
    }

    // MARK: Pictures

    /// Opens the viewer on pictures the caller already holds, then widens it to every picture of the chat when the server answers.
    func show(_ own: [ChatPicture], at index: Int, widen ref: String?) {
        guard own.indices.contains(index) else { return }
        viewer = Viewer(pictures: own, index: index)
        opener = own[index].id
        galleryToken += 1
        widening = ref != nil
        guard let ref else { return }
        let token = galleryToken
        Task {
            defer { if token == galleryToken { widening = false } }
            guard let items = try? await client.chatImages(sessionID: sessionID), token == galleryToken, let current = viewer?.current.id else { return }
            let all = ChatFiles.pictures(in: items)
            guard ChatFiles.start(of: ref, in: all) != nil else { return }
            let connectors = chat?.session.connectors ?? [:]
            let widened = all.map { ChatPicture.ref($0.ref, alt: Self.alt($0, connectors: connectors)) }
            // The person may have stepped on while this loaded, so the viewer keeps whichever picture they are on.
            if let at = widened.firstIndex(where: { $0.id == current }) { viewer = Viewer(pictures: widened, index: at) }
        }
    }

    static func alt(_ picture: ChatFiles.Picture, connectors: [String: String]) -> String {
        guard let tool = picture.tool else { return "Attached image" }
        return "Image from \(tool.isEmpty ? "a tool" : ChatFiles.toolSource(tool, connectors: connectors))"
    }

    func step(_ by: Int) {
        guard var current = viewer, current.pictures.indices.contains(current.index + by) else { return }
        current.index += by
        viewer = current
    }

    func thumbShown(_ id: String) { thumbs.append(id) }

    func thumbGone(_ id: String) { if let at = thumbs.firstIndex(of: id) { thumbs.remove(at: at) } }

    func closeViewer() {
        if let viewer, let opener {
            let saved = chat?.savedRefs ?? [:]
            let keys = viewer.pictures.map { saved[$0.id] ?? $0.id }
            let opened = saved[opener] ?? opener
            let at = ViewerRules.nearestThumb(shown: thumbs, keys: keys, start: keys.firstIndex(of: opened) ?? 0, opened: opened)
            focusBack = at.map { thumbs[$0] }
            focusTurn += 1
        }
        galleryToken += 1
        widening = false
        viewer = nil
    }
}

extension FileKind {
    /// The kinds the panel shows, which the page also offers Open in new tab and Download for.
    var isShown: Bool {
        switch self {
        case .markdown, .text, .pdf, .audio: true
        case .image, .binary, .other: false
        }
    }
}
