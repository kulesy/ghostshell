import GhostShellKit
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import AVFoundation
import PhotosUI
import UIKit
#endif

/// The prompt box under a thread, and on the New Session screen: the quotes and attachments over one row of attach button, text and Send,
/// with the slash list above it and the pickers in a bar under it. It stays inside the thread's column.
struct ComposerView: View {
    let model: ComposerModel
    var placeholder = "Type / for commands"
    var autofocus = false
    @State private var importing = false
    private var targeted: Bool { ComposerStore.shared.isLit(model) }
    #if os(iOS)
    @State private var photos: [PhotosPickerItem] = []
    @State private var picking = false
    @State private var shooting = false
    #if DEBUG
    @Environment(AppModel.self) private var app
    #endif
    #endif
    @Environment(\.colorScheme) private var scheme
    @State private var boxTop: CGFloat = 0
    private let rem = GhostMetrics.current.rem

    /// The page caps the list at 300 and at the room above the box, less its 8 point edge and 0.5rem.
    private var menuLimit: CGFloat { min(300, max(0, boxTop - 8 - 0.5 * rem)) }

    var body: some View {
        content
        .frame(maxWidth: ChatStyle.column)
        .padding(.horizontal, ChatStyle.threadInset).padding(.vertical, 0.5 * rem)
        .frame(maxWidth: .infinity)
        .background(ChatStyle.dock)
        .layoutPriority(1)
        .task(id: model.commandsAsk) { if model.commandsAsk != nil { await model.loadCommands() } }
        // The terminal knows the home folder, which the hint under a command names the folder with.
        .task(id: model.bang != nil) { if model.bang != nil { model.chat?.terminal.start() } }
        .onChange(of: model.bang != nil) { _, now in if now { AccessibilityNotification.Announcement(model.bangAnnouncement).post() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.attach(urls: urls); model.requestFocus() }
        }
        #if os(iOS)
        .photosPicker(isPresented: $picking, selection: $photos, matching: .images)
        .onChange(of: photos) { _, picked in
            guard !picked.isEmpty else { return }
            photos = []
            Task { await attach(picked) }
        }
        .fullScreenCover(isPresented: $shooting) { camera }
        .task { await model.loadUploadLimits() }
        #endif
        #if DEBUG
        // The test run attaches a file this way, because the file panel and the pasteboard can't be driven in the background.
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("GSDebugAttach"))) { note in
            if let path = note.object as? String { model.attach(urls: [URL(fileURLWithPath: path)]) }
        }
        #endif
        #if os(macOS)
        .onAppear { ComposerStore.shared.show(model) }
        .onDisappear { ComposerStore.shared.hide(model) }
        #endif
    }

    #if os(iOS)
    /// The column a screen stacks the box in. It starts under the header or the navigation bar, which would cover the top of a taller list.
    static let screen = "composer screen"
    #endif

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            notice.padding(.bottom, 0.5 * rem)
            VStack(alignment: .leading, spacing: 0) {
                ComposerChips(model: model)
                HStack(alignment: .bottom, spacing: macOr(0, 0.375 * rem)) {
                    attachButton.padding(.bottom, 0.375 * rem)
                    // The iPhone's text view holds the vertical padding itself.
                    field.padding(.horizontal, 0.25 * rem).padding(.vertical, macOr(0.75 * rem, 0)).frame(minHeight: 2.75 * rem)
                    SendButton(model: model).padding(.bottom, 0.375 * rem)
                }
                .padding(.horizontal, 0.375 * rem)
                bangHint.padding(.horizontal, rem).padding(.bottom, 0.625 * rem)
            }
            // The page's border sits outside the row, and the stroke here is drawn inside the shape.
            .padding(1)
            .background(targeted ? Color.ghost.accent : (scheme == .dark ? Color.ghost.input.opacity(0.3) : .clear), in: GhostCorner(GhostMetrics.current.xl))
            .overlay {
                GhostCorner(GhostMetrics.current.xl).strokeBorder(targeted || model.focused ? Color.ghost.ring : Color.ghost.input, style: StrokeStyle(lineWidth: 1, dash: targeted ? [4, 3] : []))
                    #if os(iOS)
                    .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
                    #endif
            }
            .overlay { if model.focused { GhostCorner(GhostMetrics.current.xl).inset(by: -1.5).stroke(Color.ghost.ring.opacity(0.5), lineWidth: 3) } }
            .background { if model.focused { halo } }
            #if os(iOS)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.screen)).minY } action: { boxTop = $0 }
            #else
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { boxTop = $0 }
            #endif
            .overlay(alignment: .top) { if model.menuOpen { SlashMenu.above(model, limit: menuLimit) } }
            // As on the page, the row wraps when it does not fit: the mode on one line, the account, model and effort under it at the right.
            // The ring sits outside the choice so it is built once and keeps its popover open.
            if model.startsOn == nil {
                HStack(alignment: .bottom, spacing: 0.1 * rem) {
                    ViewThatFits(in: .horizontal) {
                        ComposerPickers(model: model, compact: false)
                        ComposerPickers(model: model, compact: false, wrapped: true)
                        #if os(iOS)
                        // Large text can leave even the wrapped words no room.
                        ComposerPickers(model: model, compact: true, wrapped: true)
                        #endif
                    }
                    if let chat = model.chat { ContextMeter(sessionID: chat.sessionID) }
                }
                .padding(.horizontal, macOr(0.25, 0.2) * rem).padding(.top, 0.3 * rem)
            }
        }
    }

    /// The page's glow round a focused box. CSS draws an outer shadow only outside the box, and the light box has no fill, so the inside is cut out.
    private var halo: some View {
        let box = GhostCorner(GhostMetrics.current.xl)
        return box.inset(by: 0.5 * rem).fill(Color.ghost.ring.opacity(0.45)).blur(radius: 0.75 * rem)
            .mask { Rectangle().padding(-2 * rem).overlay { box.blendMode(.destinationOut) }.compositingGroup() }
            .allowsHitTesting(false)
    }

    private var plus: some View { PageIcon(.plus, size: rem).foregroundStyle(Color.ghost.foreground) }

    #if os(iOS)
    /// A file input on iPhone Safari offers the photo library, the camera and the Files sheet, so the page's one plus opens a menu of them.
    private var attachButton: some View {
        Menu {
            Button("Photo Library", systemImage: "photo.on.rectangle") { picking = true }
            if offersCamera { Button(model.takesFiles ? "Take Photo or Video" : "Take Photo", systemImage: "camera") { Task { await takePhoto() } } }
            Button("Choose Files", systemImage: "folder") { importing = true }
        } label: { plus.phoneIconTouch() }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .accessibilityLabel("Attach files")
        // The page's 2rem in the layout, with the menu's own frame left at 44pt.
        .padding(-(44 - 2 * rem) / 2)
    }
    #else
    private var attachButton: some View {
        Button { importing = true } label: { plus.phoneIconTouch(drawn: 2 * rem) }
            .buttonStyle(.plain)
            .help("Attach files")
            .accessibilityLabel("Attach files")
    }
    #endif

    @ViewBuilder private var notice: some View {
        if !model.notice.isEmpty {
            // The minimum width stops the Mac window's minimum height being measured at a width of 0, where fixedSize gives each letter a line.
            DockNotice(text: model.notice).frame(minWidth: 200).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The page shortens its terminal hint below 40rem, so the phone always takes the short one.
    #if os(iOS)
    static let bangPlaceholder = "/ for commands, ! for shell"
    #else
    static let bangPlaceholder = "Type / for commands, or ! to run a command"
    #endif

    private var field: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if model.text.isEmpty { Text(model.offersBang ? Self.bangPlaceholder : placeholder).foregroundStyle(ChatStyle.muted) }
                if !model.hint.isEmpty {
                    (Text(verbatim: model.text).foregroundStyle(.clear) + Text(verbatim: model.hint).foregroundStyle(ChatStyle.muted)).lineLimit(1)
                }
            }
            // The draft's line is taller than the font's.
            #if os(macOS)
            .frame(minHeight: ComposerTextView.line)
            #else
            .padding(.vertical, ComposerTextView.inset)
            #endif
            .allowsHitTesting(false)
            ComposerTextView(model: model, text: model.text, settle: model.settle, focusRequests: model.focusRequests, autofocus: autofocus, mono: model.bang != nil)
        }
        .font(ChatStyle.body)
    }

    /// What a `!` command does, as the page's `bang-hint` says it.
    @ViewBuilder private var bangHint: some View {
        if model.bang != nil {
            Text(verbatim: model.bangHint).font(ChatStyle.small).foregroundStyle(ChatStyle.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("bang-hint")
        }
    }

    #if os(iOS)
    private func attach(_ picked: [PhotosPickerItem]) async {
        var items: [Incoming] = []
        for (n, item) in picked.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            items.append(Incoming(name: "Photo \(n + 1).\(item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")", data: data))
        }
        if items.count < picked.count { model.notice = "Some of those photos could not be read." }
        if !items.isEmpty { model.attach(items) }
    }

    /// Safari leaves the camera out of its sheet on a device without one.
    private var offersCamera: Bool {
        #if DEBUG
        if app.cameraStub != nil { return true }
        #endif
        return UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    private func takePhoto() async {
        guard await cameraAllowed() else {
            model.notice = "GhostShell can't use the camera. Turn it on in Settings, GhostShell, Camera."
            return
        }
        shooting = true
    }

    private func cameraAllowed() async -> Bool {
        #if DEBUG
        if let stub = app.cameraStub { return stub == .granted }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    @ViewBuilder private var camera: some View {
        #if DEBUG
        if app.cameraStub != nil { CameraStubScreen(video: model.takesFiles, done: took) } else { CameraPicker(video: model.takesFiles, done: took).ignoresSafeArea() }
        #else
        CameraPicker(video: model.takesFiles, done: took).ignoresSafeArea()
        #endif
    }

    /// Nil is Cancel. The name takes the first free number, so two shots in one draft keep apart.
    private func took(_ shot: CameraShot?) {
        shooting = false
        switch shot {
        case .photo(let image): attach(photo: image)
        case .video(let url): attach(video: url)
        case nil: break
        }
    }

    private func attach(photo image: UIImage) {
        Task {
            // A full-size shot takes a moment to encode, so it happens off the main actor, as files are read.
            guard let data = await Task.detached(operation: { image.jpegData(compressionQuality: 0.9) }).value else {
                model.notice = "That photo could not be read."
                return
            }
            model.attach([Incoming(name: freeName("Photo", "jpg"), data: data)])
        }
    }

    private func attach(video url: URL) {
        Task {
            let data = await Task.detached(operation: { () -> Data? in
                defer { try? FileManager.default.removeItem(at: url) }
                return try? Data(contentsOf: url)
            }).value
            guard let data else {
                model.notice = "That video could not be read."
                return
            }
            let ext = url.pathExtension.lowercased()
            model.attach([Incoming(name: freeName("Video", ext.isEmpty ? "mov" : ext), data: data)])
        }
    }

    private func freeName(_ stem: String, _ ext: String) -> String {
        var n = 1
        while model.attachments.contains(where: { $0.name == "\(stem) \(n).\(ext)" }) { n += 1 }
        return "\(stem) \(n).\(ext)"
    }
    #endif

}

private struct SendButton: View {
    let model: ComposerModel
    /// The page's 2rem disc, which a thumb still hits at 44pt.
    private static let disc = 2 * GhostMetrics.current.rem

    var body: some View {
        let stop = model.showsStop
        // The page reads Send on a new chat and Starting, with a turning ring and the disc kept solid, while the session starts.
        let starting = model.chat == nil && model.sending
        let label = starting ? "Starting" : (stop ? "Stop" : (model.bang != nil ? "Run command" : "Send"))
        let ready = stop || model.canSend || starting
        Button { Task { if stop { await model.stop() } else { await model.send() } } } label: {
            ZStack {
                // The page fades the whole button. The Mac fades its disc alone.
                Circle().fill(Color.ghost.primary.opacity(ready ? 1 : macOr(0.5, 1)))
                // The page swaps the arrow for a spinner only while a new chat starts.
                if starting {
                    StartingRing()
                } else if !stop, model.bang != nil {
                    PageIcon(.play, size: Self.disc / 2)
                } else {
                    #if os(macOS)
                    Image(systemName: stop ? "stop.fill" : "arrow.up").font(.system(size: 11, weight: .bold))
                    #else
                    if stop { Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold)) } else { PageIcon(.arrowUp, size: Self.disc / 2) }
                    #endif
                }
            }
            .foregroundStyle(Color.ghost.primaryForeground)
            .compositingGroup()
            .opacity(ready ? 1 : macOr(1, 0.5))
            .phoneIconTouch(drawn: Self.disc)
        }
        .buttonStyle(SolidStyle())
        .disabled(!stop && !model.canSend)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The plain style dims a disabled label by itself, which faded the half strength disc a second time.
struct SolidStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.8 : 1) }
}

/// The page's `Ring`: a round stroke with a gap, turning once every 900 ms, still under Reduce Motion.
private struct StartingRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || LiveMotion.still)) { now in
            let turn = reduceMotion || LiveMotion.still ? 0 : now.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360
            Circle().trim(from: 0, to: 30 / (2 * .pi * 6.5)).stroke(style: StrokeStyle(lineWidth: 2 * 0.8, lineCap: .round))
                .frame(width: 13 * 0.8, height: 13 * 0.8).rotationEffect(.degrees(turn))
                .frame(width: 16, height: 16)
        }
        .accessibilityHidden(true)
    }
}

/// The slot's body: the chat's composer, made on first use and kept for the visit.
struct ComposerHost: View {
    @Environment(AppModel.self) private var app
    @Environment(\.draftTyped) private var draftTyped
    let chat: ChatContext

    var body: some View {
        let model = ComposerModel.of(chat) { [app] in await app.refreshIndex() }
        // The sidebar opens a chat on each arrow key, so a chat's box takes the focus only when a started session or search hands it on, as on the page (composer.js:187).
        ComposerView(model: model, autofocus: app.navigator.focusOnOpen == chat.sessionID)
            .onChange(of: model.text) { _, text in draftTyped?(!text.isEmpty) }
            .onChange(of: GroupRules.typingOffered(app.index, sessionID: chat.sessionID), initial: true) { _, offered in model.typingOffered = offered }
            #if os(iOS)
            .overlay(alignment: .topTrailing) { QuoteSelectionButton(chat: chat, model: model).alignmentGuide(.top) { $0[.bottom] + 8 } }
            #else
            .background(EscapeStop(model: model))
            #endif
            #if os(macOS)
            .onAppear { chat.focusComposer = { model.requestFocus() } }
            #endif
    }
}

#if os(iOS)
/// The page's touch Quote button, above the box on the right while some of a message is selected. It adds the selection as a quote.
private struct QuoteSelectionButton: View {
    let chat: ChatContext
    let model: ComposerModel

    var body: some View {
        let selection = MessageSelection.of(chat)
        if let picked = selection.picked {
            Button {
                ComposerStore.shared.addQuote(picked, fromID: chat.sessionID, fromTitle: chat.session.title)
                selection.end()
                model.requestFocus()
            } label: { Label("Quote", systemImage: "quote.closing") }
                // The page's `.btn.quote-pick`: an outline button with a raised shadow.
                .buttonStyle(.ghost(.outline, size: .compact))
                .shadow(color: .black.opacity(0.1), radius: 6, y: 4)
                .padding(.trailing, ChatStyle.threadInset)
                .help("Add to your message")
                .accessibilityIdentifier("quote-selection")
        }
    }
}
#endif

/// "Quote" in the menu of a user or assistant message. It adds the whole message to the quotes every composer in the app shows.
struct QuoteMenuItem: View {
    @Environment(AppModel.self) private var app
    @Environment(\.selectedWords) private var selectedWords
    let message: ChatItem
    let chat: ChatContext

    var body: some View {
        if let text {
            Button("Quote", systemImage: "quote.opening") {
                ComposerStore.shared.addQuote(selectedWords() ?? text, fromID: chat.sessionID, fromTitle: chat.session.title)
                ComposerModel.of(chat) { [app] in await app.refreshIndex() }.requestFocus()
            }
            #if os(iOS)
            // The message box lets go of the keyboard first, or closing the menu hands the focus back to it and the message is never selected.
            Button("Select text", systemImage: "text.cursor") { dismissKeyboard(); MessageSelection.of(chat).begin(message.key) }
            #endif
        }
    }

    private var text: String? {
        switch message.body {
        case .user(let user): user.text
        case .assistant(_, let text): text
        default: nil
        }
    }
}
