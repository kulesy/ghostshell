import GhostShellKit
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

/// The prompt box under a thread, and on the New Session screen: the quotes and attachments, the text, the slash list and a footer with the
/// attach button, the pickers and Send. It stays inside the thread's column.
struct ComposerView: View {
    let model: ComposerModel
    var placeholder = "Type / for commands"
    var autofocus = false
    @State private var importing = false
    private var targeted: Bool { ComposerStore.shared.isLit(model) }
    #if os(iOS)
    @State private var photos: [PhotosPickerItem] = []
    #endif
    @State private var boxTop: CGFloat = 0
    private let rem = GhostMetrics.current.rem

    /// The page caps the list at 300 and at the room above the box, less its 8 point edge and 0.5rem.
    private var menuLimit: CGFloat { min(300, max(0, boxTop - 8 - 0.5 * rem)) }

    var body: some View {
        content
        .frame(maxWidth: ChatStyle.column)
        .padding(.horizontal, Self.sidePadding).padding(.top, Self.topPadding).padding(.bottom, Self.bottomPadding)
        .frame(maxWidth: .infinity)
        .background(Self.dock)
        .layoutPriority(1)
        .task(id: model.commandsAsk) { if model.commandsAsk != nil { await model.loadCommands() } }
        // The terminal knows the home folder, which the hint under a command names the folder with.
        .task(id: model.bang != nil) { if model.bang != nil { model.chat?.terminal.start() } }
        .onChange(of: model.bang != nil) { _, now in if now { AccessibilityNotification.Announcement(model.bangAnnouncement).post() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.attach(urls: urls); model.requestFocus() }
        }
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
    private static let sidePadding: CGFloat = 8
    private static let topPadding: CGFloat = 8
    private static let bottomPadding: CGFloat = 12
    private static let dock = AnyShapeStyle(.bar)
    private static let hintInk = AnyShapeStyle(.tertiary)
    #else
    private static let sidePadding = ChatStyle.threadInset
    private static let topPadding = 0.5 * GhostMetrics.current.rem
    private static let bottomPadding = 0.5 * GhostMetrics.current.rem
    private static let dock = ChatStyle.dock
    private static let hintInk = ChatStyle.muted
    #endif

    #if os(iOS)
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            notice.padding(.bottom, 0.5 * GhostMetrics.current.rem)
            VStack(alignment: .leading, spacing: 8) {
                ComposerChips(model: model)
                field
                bangHint
                // The ring sits outside the choice so it is built once and keeps its popover open.
                HStack(spacing: 0) {
                    // With the ring in the row the words seldom fit on one line, so the pickers drop to their own line before they shrink to icons.
                    ViewThatFits(in: .horizontal) {
                        footer(compact: false)
                        VStack(alignment: .leading, spacing: 0) {
                            footer(compact: false, pickers: false)
                            ComposerPickers(model: model, compact: false)
                        }
                        footer(compact: true)
                    }
                    if let chat = model.chat { ContextMeter(sessionID: chat.sessionID) }
                }
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(targeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator), lineWidth: targeted ? 2 : 1))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.screen)).minY } action: { boxTop = $0 }
            .overlay(alignment: .top) { if model.menuOpen { SlashMenu.above(model, limit: menuLimit) } }
        }
    }
    #else
    @Environment(\.colorScheme) private var scheme

    /// The page's box: the attachments over one row of attach button, field and Send, with the pickers under it.
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            notice.padding(.bottom, 0.5 * rem)
            VStack(alignment: .leading, spacing: 0) {
                ComposerChips(model: model)
                HStack(alignment: .bottom, spacing: 0) {
                    Button { importing = true } label: {
                        PageIcon(.plus, size: rem).foregroundStyle(Color.ghost.foreground)
                            .frame(width: 2 * rem, height: 2 * rem).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Attach files")
                    .accessibilityLabel("Attach files")
                    .padding(.bottom, 0.375 * rem)
                    field.padding(.horizontal, 0.25 * rem).padding(.vertical, 0.75 * rem).frame(minHeight: 2.75 * rem)
                    SendButton(model: model).padding(.bottom, 0.375 * rem)
                }
                .padding(.horizontal, 0.375 * rem)
                bangHint.padding(.horizontal, rem).padding(.bottom, 0.625 * rem)
            }
            // The page's border sits outside the row, and the stroke here is drawn inside the shape.
            .padding(1)
            .background(targeted ? Color.ghost.accent : (scheme == .dark ? Color.ghost.input.opacity(0.3) : .clear), in: GhostCorner(GhostMetrics.current.xl))
            .overlay(GhostCorner(GhostMetrics.current.xl).strokeBorder(targeted || model.focused ? Color.ghost.ring : Color.ghost.input, style: StrokeStyle(lineWidth: 1, dash: targeted ? [4, 3] : [])))
            .overlay { if model.focused { GhostCorner(GhostMetrics.current.xl).inset(by: -1.5).stroke(Color.ghost.ring.opacity(0.5), lineWidth: 3) } }
            .background { if model.focused { halo } }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { boxTop = $0 }
            .overlay(alignment: .top) { if model.menuOpen { SlashMenu.above(model, limit: menuLimit) } }
            // As on the page, the row wraps when it does not fit: the mode on one line, the account, model and effort under it at the right.
            // The ring sits outside the choice so it is built once and keeps its popover open.
            if model.startsOn == nil {
                HStack(alignment: .bottom, spacing: 0.1 * rem) {
                    ViewThatFits(in: .horizontal) {
                        ComposerPickers(model: model, compact: false)
                        ComposerPickers(model: model, compact: false, wrapped: true)
                    }
                    if let chat = model.chat { ContextMeter(sessionID: chat.sessionID) }
                }
                .padding(.horizontal, 0.25 * rem).padding(.top, 0.3 * rem)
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
                if model.text.isEmpty { Text(model.offersBang ? Self.bangPlaceholder : placeholder).foregroundStyle(Self.hintInk) }
                if !model.hint.isEmpty {
                    (Text(verbatim: model.text).foregroundStyle(.clear) + Text(verbatim: model.hint).foregroundStyle(Self.hintInk)).lineLimit(1)
                }
            }
            // The draft's line is taller than the font's.
            #if os(macOS)
            .frame(minHeight: ComposerTextView.line)
            #endif
            .allowsHitTesting(false)
            ComposerTextView(model: model, text: model.text, settle: model.settle, focusRequests: model.focusRequests, autofocus: autofocus, mono: model.bang != nil)
        }
        .font(ChatStyle.body)
    }

    /// What a `!` command does, as the page's `bang-hint` says it.
    @ViewBuilder private var bangHint: some View {
        if model.bang != nil {
            Text(verbatim: model.bangHint).font(ChatStyle.small).foregroundStyle(Self.hintInk)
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
    #endif

    /// The side of a control: the page's 2rem under a pointer, 44pt for a thumb.
    nonisolated static let hit: CGFloat = {
        #if os(iOS)
        44
        #else
        30
        #endif
    }()

    #if os(iOS)
    private func footer(compact: Bool, pickers: Bool = true) -> some View {
        HStack(spacing: 4) {
            Button { importing = true } label: { Image(systemName: "plus").font(.system(size: 13, weight: .medium)).frame(width: Self.hit, height: Self.hit).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Attach files")
                .accessibilityLabel("Attach files")
            #if os(iOS)
            PhotosPicker(selection: $photos, maxSelectionCount: 5, matching: .images) {
                Image(systemName: "photo").font(.system(size: 13, weight: .medium)).frame(width: Self.hit, height: Self.hit).contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel("Attach photos")
            .onChange(of: photos) { _, picked in
                guard !picked.isEmpty else { return }
                photos = []
                Task { await attach(picked) }
            }
            #endif
            if pickers, model.startsOn == nil { ComposerPickers(model: model, compact: compact) }
            Spacer(minLength: 8)
            SendButton(model: model)
        }
    }
    #endif
}

private struct SendButton: View {
    let model: ComposerModel
    @Environment(\.colorScheme) private var scheme

    #if os(macOS)
    private static let disc = ComposerView.hit
    private func fill(ready: Bool) -> Color { Color.ghost.primary.opacity(ready ? 1 : 0.5) }
    private func glyph(ready: Bool) -> Color { Color.ghost.primaryForeground }
    #else
    private static let disc: CGFloat = 24
    private func fill(ready: Bool) -> Color { ready ? Color.accentColor : Color.secondary.opacity(0.3) }
    private func glyph(ready: Bool) -> AnyShapeStyle { ready ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary) }
    #endif

    var body: some View {
        let stop = model.showsStop
        #if os(macOS)
        // The page reads Send on a new chat and Starting, with a turning ring and the disc kept solid, while the session starts.
        let starting = model.chat == nil && model.sending
        let label = starting ? "Starting" : (stop ? "Stop" : (model.bang != nil ? "Run command" : "Send"))
        #else
        let starting = false
        let label = model.chat == nil ? "Start session" : (stop ? "Stop" : (model.bang != nil ? "Run command" : "Send"))
        #endif
        Button { Task { if stop { await model.stop() } else { await model.send() } } } label: {
            ZStack {
                Circle().fill(fill(ready: stop || model.canSend || starting))
                // The page swaps the arrow for a spinner only while a new chat starts.
                if starting {
                    #if os(macOS)
                    StartingRing().foregroundStyle(glyph(ready: true))
                    #endif
                } else if model.sending, model.chat == nil {
                    Spinner().tint(scheme == .dark ? .black : .white)
                } else if !stop, model.bang != nil {
                    PageIcon(.play, size: Self.disc / 2).foregroundStyle(glyph(ready: model.canSend))
                } else {
                    Image(systemName: stop ? "stop.fill" : "arrow.up").font(.system(size: 11, weight: .bold)).foregroundStyle(glyph(ready: stop || model.canSend))
                }
            }
            .frame(width: Self.disc, height: Self.disc)
            .frame(width: ComposerView.hit, height: ComposerView.hit)
            .contentShape(Rectangle())
        }
        #if os(macOS)
        .buttonStyle(SolidStyle())
        #else
        .buttonStyle(.plain)
        #endif
        .disabled(!stop && !model.canSend)
        .help(label)
        .accessibilityLabel(label)
    }
}

#if os(macOS)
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
#endif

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
                .padding(.trailing, 12)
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
