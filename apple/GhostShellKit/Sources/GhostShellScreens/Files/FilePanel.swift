import GhostShellKit
import QuickLook
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The page's `1rem`: 15pt for a pointer, 16pt for a finger.
let fileRem = GhostMetrics.current.rem

/// The file over the chat: one file, no history.
struct FilePanel: View {
    let chat: ChatContext
    @Bindable var store: FilesStore
    #if os(macOS)
    @Environment(AppModel.self) private var app
    @FocusState private var focused: Bool
    #endif

    var body: some View {
        VStack(spacing: 0) {
            PanelTabs(chat: chat, store: store)
            Rule()
            if let file = store.file {
                FileHeader(store: store, file: file)
                Rule()
                #if os(iOS)
                PhoneNotes(store: store, file: file)
                #else
                FileNotes(store: store, file: file)
                #endif
                FileBody(store: store, file: file)
                    // A new file or line starts a fresh view, so the text scrolls to its own line. Clips share one, so their list stays where it was.
                    .id(file.preview?.kind == .audio ? "audio" : "\(file.path)\u{0}\(file.line ?? 0)")
                    .clipped()
                FileFooter(file: file)
            } else {
                Text("No file open.").font(.geist(0.875 * fileRem, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.ghost.background.ignoresSafeArea())
        #if os(macOS)
        // Esc acts only with focus inside the panel, as on the page. A window-wide shortcut would also take Esc typed in the composer.
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onTapGesture { if store.edit == nil { focused = true } } // A click in the editor leaves the keys with its text view.
        .onAppear { focused = true }
        .onDisappear { store.closeQuickLook() }
        .onChange(of: store.edit != nil) { _, editing in if !editing { focused = true } }
        .onKeyPress(.escape) {
            guard store.escape() else { return .ignored }
            ComposerModel.of(chat) { [app] in await app.refreshIndex() }.requestFocus()
            return .handled
        }
        #endif
        // The chat sets this on the layout, and the inspector is part of it. Set again so a link in a rendered file can only reach the chat's own path.
        .environment(\.openURL, OpenURLAction { url in
            #if os(iOS)
            if url == openInNewTabLink { store.openInNewTab(); return .handled }
            #endif
            guard let link = ChatLink(url: url) else { return .discarded }
            return FilesSlot.openLink(link, chat) ? .handled : .discarded
        })
        .alert(store.alert?.title ?? "", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } }), presenting: store.alert) { alert in
            if alert.conflict {
                Button("Copy text") { store.copyEdit() }
                Button("Discard and reload", role: .destructive) { store.discardEdit() }
                Button("Keep editing", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { alert in
            Text(verbatim: alert.message)
        }
        .confirmationDialog("Your changes to this file will be lost.", isPresented: $store.confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { store.discardEdit() }
            Button("Keep editing", role: .cancel) {}
        }
        #if os(iOS)
        .fileExporter(isPresented: Binding(get: { store.export != nil }, set: { if !$0 { store.export = nil } }),
                      document: store.export.map { BytesDocument($0.data) }, contentType: .data, defaultFilename: store.export?.name) { result in
            if case .failure(let error) = result { store.alert = .init(title: "Cannot save this file", message: error.localizedDescription) }
        }
        #endif
        .quickLookPreview(Binding(get: { store.quickLook }, set: { if $0 == nil { store.closeQuickLook() } }))
    }
}

#if os(iOS)
/// The link at the end of the truncated note. The panel's openURL takes it before any chat link.
private let openInNewTabLink = URL(string: "ghostshell-file:open-in-new-tab")!

/// The page's toast (public/app.css `[data-sonner-toast]`) at the foot of a phone: a card 16pt in from the sides and the bottom, with the warning icon for a problem.
struct FileToast: View {
    let store: FilesStore

    var body: some View {
        let shape = GhostShape(GhostRadius.base)
        Group {
            if let toast = store.toast {
                HStack(spacing: 6) {
                    if toast.problem {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 14, weight: .medium))
                            .frame(width: 16, height: 16).padding(.leading, -3).padding(.trailing, 4)
                            .foregroundStyle(Color.ghost.warningForeground).accessibilityHidden(true)
                    }
                    Text(verbatim: toast.text).font(.geist(13, weight: .medium, relativeTo: .footnote)).foregroundStyle(Color.ghost.foreground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
                .background(Color.ghost.popover, in: shape)
                .overlay(shape.strokeBorder(Color.ghost.border, lineWidth: 1))
                .shadow(color: .black.opacity(0.1), radius: 6, y: 4)
                .padding(16)
                .id(toast.id)
                // A swipe right or down puts it away, as the page's does.
                .gesture(DragGesture(minimumDistance: 10).onEnded { drag in
                    if drag.translation.width > 45 || drag.translation.height > 45 { store.dismissToast() }
                })
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.4), value: store.toast)
    }
}
#endif

/// The page's 1px border between the panel's parts.
struct Rule: View {
    var body: some View { Rectangle().fill(Color.ghost.border).frame(height: 1) }
}

/// The page's bar above the file: the File tab and a close button. On a phone the close button puts the panel away and the chat shows, as the page's does.
private struct PanelTabs: View {
    let chat: ChatContext
    let store: FilesStore

    #if os(iOS)
    private static let tabHeight = 2.75 * fileRem
    // The close button draws 32pt inside its 44pt touch area, so 2pt of padding puts its edge 8pt from the screen's, as the page's is.
    private static let trailing: CGFloat = 2
    #else
    private static let tabHeight = 2 * fileRem
    private static let trailing = 0.5 * fileRem
    #endif

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0.375 * fileRem) {
                PageIcon(.file, size: fileRem)
                Text("File")
            }
                // One element, like main's Label: a lone Canvas shows up as an Alert to the iOS 27 UI tests.
                .accessibilityElement(children: .combine)
                .font(.geist(0.875 * fileRem, weight: .medium, relativeTo: .subheadline)).foregroundStyle(Color.ghost.foreground)
                .padding(.horizontal, 0.625 * fileRem).frame(height: Self.tabHeight).background(Color.ghost.muted, in: GhostShape(GhostRadius.md))
            Spacer(minLength: 4)
            #if os(macOS)
            Button { store.close() } label: { PageIcon(.x, size: fileRem) }
                .buttonStyle(.ghost(.ghost, size: .icon)).help("Close panel").accessibilityLabel("Close panel")
            #else
            Button { dismissKeyboard(); chat.filePanelOpen = false } label: { PageIcon(.x, size: fileRem) }
                .buttonStyle(.ghost(.ghost, size: .icon)).accessibilityLabel("Close panel")
            #endif
        }
        .padding(.leading, 0.75 * fileRem).padding(.trailing, Self.trailing).padding(.vertical, 0.25 * fileRem)
        // The page's height holds its border, which the Rule under this draws.
        .frame(minHeight: 3.375 * fileRem - 1)
    }
}

private struct FileHeader: View {
    let store: FilesStore
    let file: FilesStore.Opened

    var body: some View {
        #if os(iOS)
        HStack(spacing: 0) {
            title
            Spacer(minLength: 0)
            phoneActions
        }
        .padding(.leading, 0.75 * fileRem).padding(.vertical, 0.25 * fileRem)
        .frame(minHeight: 3.5 * fileRem - 1)
        #else
        HStack(spacing: 0.25 * fileRem) {
            title
            Spacer(minLength: 0)
            if store.edit != nil {
                Button("Cancel") { dismissKeyboard(); store.cancelEdit() }
                    .buttonStyle(.ghost(.outline, size: .compact)).disabled(store.edit?.saving == true)
                Button("Save") { dismissKeyboard(); store.save() }
                    .buttonStyle(.ghost(.primary, size: .compact))
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(store.edit.map { $0.saving || !($0.changed || $0.conflict) } ?? true)
            } else {
                actions
            }
        }
        .padding(.leading, 0.75 * fileRem).padding(.trailing, 0.5 * fileRem).padding(.vertical, 0.25 * fileRem)
        .frame(minHeight: 3.5 * fileRem - 1)
        #endif
    }

    private var title: some View {
        let preview = file.preview
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: ChatFiles.displayName(preview?.name.isEmpty == false ? preview!.name : (file.path as NSString).lastPathComponent))
                .font(.geist(0.875 * fileRem, weight: .semibold, relativeTo: .subheadline)).foregroundStyle(Color.ghost.foreground)
                .lineLimit(1).truncationMode(.tail)
            HStack(spacing: 0.75 * fileRem) {
                Text(verbatim: file.path).font(.geistMono(0.75 * fileRem, relativeTo: .caption)).lineLimit(1).truncationMode(.head)
                    .help(file.path)
                if let preview { Text(verbatim: ChatFiles.fileSize(preview.size)).font(.geist(0.75 * fileRem, relativeTo: .caption)).fixedSize() }
            }
            .foregroundStyle(Color.ghost.mutedForeground)
        }
    }

    private func iconButton(_ name: String, _ icon: PageIconShape, action: @escaping () -> Void) -> some View {
        Button(action: action) { PageIcon(icon, size: fileRem) }
            .buttonStyle(.ghost(.outline, size: .icon)).help(name).accessibilityLabel(name)
    }

    /// The page's buttons (public/ui/file-view.js:170), in its order. A file the panel cannot show has Close file alone.
    @ViewBuilder private var actions: some View {
        let preview = file.preview
        if store.canEdit { iconButton("Edit file", .pencil) { store.startEdit() } }
        if store.openable, preview?.kind == .markdown {
            iconButton(store.showSource ? "Show rendered" : "Show source", store.showSource ? .page : .code) {
                store.showSource.toggle()
            }
        }
        if store.openable, preview?.kind != .audio { iconButton("Open in new tab", .newTab) { store.openInNewTab() } }
        if store.openable {
            iconButton("Download", .download) {
                #if os(iOS)
                store.saveToFiles()
                #else
                store.download()
                #endif
            }
        }
        iconButton("Close file", .x) { store.close() }
    }

    #if os(iOS)
    @ViewBuilder private var phoneActions: some View {
        if let edit = store.edit {
            HStack(spacing: 4) {
                Button("Cancel") { dismissKeyboard(); store.cancelEdit() }
                    .buttonStyle(.ghost(.outline, size: .compact)).disabled(edit.saving)
                Button(edit.saving ? "Saving" : "Save") { dismissKeyboard(); store.save() }
                    .buttonStyle(.ghost(.primary, size: .compact))
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(edit.saving || !(edit.changed || edit.conflict))
            }
            .padding(.leading, 8).padding(.trailing, 8)
        } else {
            // Each button draws 32pt inside a 44pt touch area, so the 8pt overlap puts the drawn ones 4pt apart as the page's are.
            HStack(spacing: -8) { actions }
                .padding(.leading, 2).padding(.trailing, 2)
        }
    }
    #endif
}

/// The words over a draft the panel brought back.
private let restoredWords = "These are your unsaved edits from earlier. Nothing is saved yet."

/// The page's `.file-hint` and `.file-readonly`: plain words on a grey band, with no icon.
private struct FileHint: View {
    let words: String

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: words).font(.geist(0.8125 * fileRem, relativeTo: .subheadline)).lineSpacing(0.1875 * fileRem).foregroundStyle(Color.ghost.mutedForeground)
                .frame(maxWidth: .infinity, minHeight: 1.25 * fileRem, alignment: .leading)
                .padding(.horizontal, fileRem).padding(.vertical, 0.5 * fileRem)
                .background(Color.ghost.muted)
            Rule()
        }
    }
}

#if os(macOS)
/// The small lines between the header and the file: why it cannot be edited, what a draft is, a conflict, a save.
private struct FileNotes: View {
    let store: FilesStore
    let file: FilesStore.Opened

    // Editing with nothing to say shows no band at all, because an empty one is a stray grey block.
    private var banded: Bool {
        if store.saved != nil { return true }
        if let edit = store.edit { return edit.conflict }
        return file.preview?.readOnly != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if banded {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        // The page's read-only band is plain words, 13px, with no lock.
                        if store.edit == nil, let why = file.preview?.readOnly { note(why, nil) }
                        if store.edit?.conflict == true {
                            note("This file changed on disk after you opened it, so nothing was saved. Your text is still here.", "exclamationmark.triangle")
                        }
                        if let saved = store.saved { note(saved, "checkmark.circle") }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Color.ghost.muted)
                    Rule()
                }
            }
            if store.edit?.restored == true { FileHint(words: restoredWords) }
        }
    }

    @ViewBuilder private func note(_ words: String, _ symbol: String?) -> some View {
        Label { Text(verbatim: words) } icon: { if let symbol { Image(systemName: symbol) } }
            .font(.geist(13, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#else
/// The notes the page draws over the text (public/ui/file-edit.js:126, file-view.js:180): why a file is read-only, a draft restored, a save that failed, and a change on disk.
/// A save that went well is a toast, so no band says so.
private struct PhoneNotes: View {
    let store: FilesStore
    let file: FilesStore.Opened

    var body: some View {
        if let edit = store.edit {
            if edit.conflict { conflict }
            if let error = edit.error { alert { Text(verbatim: error) } }
            if edit.restored { FileHint(words: restoredWords) }
        } else if let why = file.preview?.readOnly {
            FileHint(words: why)
        }
    }

    private var conflict: some View {
        alert {
            Text("This file changed on disk after you opened it, so nothing was saved. Your text is still here.")
            HStack(spacing: 8) {
                Button("Copy text") { store.copyEdit() }.buttonStyle(.ghost(.outline, size: .compact))
                Button("Open the new version") { store.openInNewTab() }.buttonStyle(.ghost(.outline, size: .compact))
            }
            .padding(.top, 8)
        }
    }

    /// The page's `.file-alert`: the destructive colour on a faint wash, announced as an alert.
    private func alert<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) { content() }
                .font(.geist(13, relativeTo: .subheadline)).lineSpacing(3).foregroundStyle(Color.ghost.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Color.ghost.destructive.opacity(0.08))
            Rectangle().fill(Color.ghost.destructive).frame(height: 1)
        }
    }
}
#endif

private struct FileFooter: View {
    let file: FilesStore.Opened

    var body: some View {
        if let preview = file.preview, preview.truncated, let lines = file.lines {
            words(lines: lines.count, size: preview.size)
                .font(.geist(12, relativeTo: .caption)).foregroundStyle(Color.ghost.mutedForeground)
                .tint(Color.ghost.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.ghost.muted)
        }
    }

    private func words(lines: Int, size: Int) -> Text {
        let note = "Showing the first \(lines) lines of \(ChatFiles.fileSize(size))."
        #if os(iOS)
        // The page ends the note with a link to the whole file. It reaches the panel's openURL, which fetches and previews it.
        var text = AttributedString(note + " ")
        var link = AttributedString("Open in new tab")
        link.link = openInNewTabLink
        link.underlineStyle = .single
        text.append(link)
        return Text(text)
        #else
        return Text(verbatim: note)
        #endif
    }
}

private struct FileBody: View {
    let store: FilesStore
    let file: FilesStore.Opened

    var body: some View {
        if store.edit != nil {
            FileEditor(store: store)
        } else if let preview = file.preview {
            if preview.tooLarge {
                FileCard(store: store, preview: preview)
            } else {
                switch preview.kind {
                case .markdown where !store.showSource && file.blocks != nil:
                    ScrollView {
                        MarkdownView(blocks: file.blocks ?? [])
                            .padding(Self.documentPadding).frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .markdown, .text:
                    if let lines = file.lines { NumberedText(lines: lines, highlight: file.line) } else { FileCard(store: store, preview: preview) }
                case .pdf:
                    switch store.media {
                    case .pdf(let data): PDFPane(data: data)
                    case .failed(let words): problem(words)
                    default: loading
                    }
                case .audio:
                    AudioPane(store: store, path: file.path)
                default:
                    FileCard(store: store, preview: preview)
                }
            }
        } else if let error = file.error {
            // A clip that cannot be opened keeps the way to the chat's other clips, as on the page.
            if ChatFiles.isClip(file.path) { AudioPane(store: store, path: file.path, error: error) } else { problem(error) }
        } else {
            loading
        }
    }

    // The page's `.file-doc`.
    private static let documentPadding = EdgeInsets(top: 1.5 * fileRem, leading: fileRem, bottom: 1.5 * fileRem, trailing: fileRem)

    /// The page's file note says the word and nothing else.
    private var loading: some View {
        Text("Loading").font(.geist(0.875 * fileRem, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground)
            .padding(.horizontal, fileRem).padding(.vertical, 2 * fileRem)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func problem(_ words: String) -> some View {
        FileProblem(words: words).frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The page's inline file note, in the destructive colour because a problem is announced as an alert.
struct FileProblem: View {
    let words: String

    var body: some View {
        Text(verbatim: words).font(.geist(0.875 * fileRem, relativeTo: .subheadline)).foregroundStyle(Color.ghost.destructive)
            .multilineTextAlignment(.center).padding(.horizontal, fileRem).padding(.vertical, 2 * fileRem)
            .frame(maxWidth: .infinity)
    }
}

/// A file the panel cannot show: its kind, its size and, where it can be saved, Download. A phone's Download hands the file to the Files sheet.
private struct FileCard: View {
    let store: FilesStore
    let preview: FilePreview

    var body: some View {
        VStack(spacing: 0.25 * fileRem) {
            Text(verbatim: ChatFiles.kindName(preview.name)).font(.geist(fileRem, weight: .medium, relativeTo: .body)).foregroundStyle(Color.ghost.foreground)
                .frame(minHeight: 1.5 * fileRem)
            Text(verbatim: ChatFiles.fileSize(preview.size) + (preview.tooLarge ? ". This file is too large to open here." : ""))
                .font(.geist(0.875 * fileRem, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground).multilineTextAlignment(.center)
                .frame(minHeight: 1.25 * fileRem)
            if !preview.tooLarge {
                Button { download() } label: {
                    // The page's button with an icon pads its sides 0.75rem, where the style gives 1rem.
                    HStack(spacing: 0.5 * fileRem) { PageIcon(.download, size: fileRem); Text("Download") }.padding(.horizontal, -0.25 * fileRem)
                }
                    .buttonStyle(.ghost(.outline)).padding(.top, 0.75 * fileRem)
            }
        }
        .padding(.top, 2.5 * fileRem).padding(.horizontal, 1.5 * fileRem)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func download() {
        #if os(macOS)
        store.download()
        #else
        store.saveToFiles()
        #endif
    }
}

#if os(iOS)
/// The extra space between lines that gives a mono font the page's line height of 1.5em, which Geist Mono's own height of about 1.3em falls short of.
private func monoLeading(size: CGFloat) -> CGFloat {
    GhostFonts.register()
    let natural = UIFont(name: GhostFonts.mono, size: size)?.lineHeight ?? size * 1.3
    return max(0, size * 1.5 - natural)
}
#endif

/// A text file with its line numbers. The line the reply linked is tinted and brought a quarter of the way down.
private struct NumberedText: View {
    let lines: [String]
    let highlight: Int?
    @ScaledMetric(relativeTo: .body) private var glyph: CGFloat = 7.8
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 13
    private static let landing = UnitPoint(x: 0.5, y: 0.25)

    // The page's rows (`.file-lines` in public/app.css): the number is `--digits` wide with 16pt before it and 12pt after, the text has 16pt after it, and a line is 1.5em tall.
    #if os(iOS)
    private var leading: CGFloat { monoLeading(size: size) }
    private let slack: CGFloat = 0
    private let trailing: CGFloat = 16
    private let inset: CGFloat = 12
    #else
    private let leading: CGFloat = 2.5
    private let slack: CGFloat = 4
    private let trailing: CGFloat = 12
    private let inset: CGFloat = 8
    #endif

    var body: some View {
        if lines.isEmpty {
            Text("This file is empty.").font(.geist(14, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let gutter = CGFloat(String(lines.count).count) * glyph + slack
            let gap = leading
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines.indices, id: \.self) { row in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(verbatim: String(row + 1)).font(.geistMono(13, relativeTo: .body))
                                    .lineLimit(1).fixedSize()
                                    .foregroundStyle(highlight == row + 1 ? Color.ghost.foreground : Color.ghost.mutedForeground)
                                    .frame(width: gutter, alignment: .trailing).accessibilityHidden(true)
                                Text(verbatim: lines[row].isEmpty ? " " : lines[row]).font(.geistMono(13, relativeTo: .body))
                                    .foregroundStyle(Color.ghost.foreground)
                                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .lineSpacing(gap)
                            #if os(iOS)
                            // Space between lines only reaches a wrapped row's inner lines, so the row's first and last get their half here.
                            .padding(.vertical, gap / 2)
                            #endif
                            .padding(.leading, 16).padding(.trailing, trailing)
                            .background(highlight == row + 1 ? Color.ghost.foreground.opacity(0.08) : Color.clear)
                            .id(row + 1)
                        }
                    }
                    .padding(.vertical, inset)
                }
                .task {
                    guard let highlight, (1...lines.count).contains(highlight) else { return }
                    // Lazy rows need a pass to lay out before the scroll can find the line.
                    try? await Task.sleep(for: .milliseconds(60))
                    proxy.scrollTo(highlight, anchor: Self.landing)
                }
            }
        }
    }
}

private struct FileEditor: View {
    let store: FilesStore
    #if os(iOS)
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 16
    #endif

    var body: some View {
        let text = Binding(get: { store.edit?.text ?? "" }, set: { store.edit?.text = $0; store.parkDraft() })
        let readOnly = store.edit?.saving ?? false
        #if os(iOS)
        let name = store.file.map { $0.preview?.name.isEmpty == false ? $0.preview!.name : FilesStore.exportName($0.path) } ?? "file"
        #endif
        #if os(macOS)
        CodeTextView(text: text, readOnly: readOnly).padding(.horizontal, 8).padding(.vertical, 6)
        #else
        TextEditor(text: text)
            .font(.geistMono(16, relativeTo: .body))
            .lineSpacing(monoLeading(size: size))
            .foregroundStyle(Color.ghost.foreground)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .disabled(readOnly)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 11).padding(.vertical, 8)
            .accessibilityLabel("Edit \(name)")
        #endif
    }
}

#if os(macOS)
/// A plain text view for code. SwiftUI's TextEditor follows the system's smart quotes, dashes and text replacement, which would change what a person types into a file.
private struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    let readOnly: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        if #available(macOS 15, *) { view.writingToolsBehavior = .none }
        view.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        view.textContainerInset = .zero
        view.drawsBackground = false
        scroll.drawsBackground = false
        view.setAccessibilityLabel("File text")
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        view.isEditable = !readOnly
        // Setting the same string would move the caret.
        if view.string != text { view.string = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        init(_ parent: CodeTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        // The page's editor swallows Esc (public/ui/file-edit.js), so it neither leaves the panel nor beeps.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            selector == #selector(NSResponder.cancelOperation(_:))
        }
    }
}
#endif
