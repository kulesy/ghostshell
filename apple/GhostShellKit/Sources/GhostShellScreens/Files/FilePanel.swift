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
                FileNotes(store: store, file: file)
                FileBody(store: store, file: file)
                    // A new file or line starts a fresh view, so the text scrolls to its own line. Clips share one, so their list stays where it was.
                    .id(file.preview?.kind == .audio ? "audio" : "\(file.path)\u{0}\(file.line ?? 0)")
                    .clipped()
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
            if url == openInNewTabLink { store.openInNewTab(); return .handled }
            guard let link = ChatLink(url: url) else { return .discarded }
            return FilesSlot.openLink(link, chat) ? .handled : .discarded
        })
        .alert(store.alert?.title ?? "", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } }), presenting: store.alert) { alert in
            Button("OK", role: .cancel) {}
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

/// The link at the end of the truncated note. The panel's openURL takes it before any chat link.
private let openInNewTabLink = URL(string: "ghostshell-file:open-in-new-tab")!

/// The page's toast (public/app.css `[data-sonner-toast]`): a card at the foot of a phone, 16pt in from the sides and the bottom, or at the window's bottom right, 356pt wide and 24pt in. A problem has the warning icon.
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
                #if os(macOS)
                .frame(width: 356).padding(24)
                #else
                .padding(16)
                #endif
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
                    .buttonStyle(.ghost(.outline, size: .compact))
                Button(store.edit?.saving == true ? "Saving" : "Save") { dismissKeyboard(); store.save() }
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
                    .buttonStyle(.ghost(.outline, size: .compact))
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

/// The notes the page draws over the text (public/ui/file-edit.js:126, file-view.js:180): why a file is read-only, a draft restored, a save that failed, and a change on disk.
/// A save that went well is a toast on a phone and a band on a Mac.
private struct FileNotes: View {
    let store: FilesStore
    let file: FilesStore.Opened

    var body: some View {
        if let edit = store.edit {
            if edit.conflict { conflict }
            if let error = edit.error { alert { Text(verbatim: error) } }
            if edit.restored { FileHint(words: restoredWords) }
            if store.unstored { FileHint(words: "GhostShell would not keep a draft of your text, so save or copy it before you leave.") }
        } else if let why = file.preview?.readOnly {
            FileHint(words: why)
        }
        #if os(macOS)
        if let saved = store.saved { savedBand(saved) }
        #endif
    }

    private var conflict: some View {
        alert {
            Text("This file changed on disk after you opened it, so nothing was saved. Your text is still here.")
            HStack(spacing: 0.5 * fileRem) {
                Button("Copy text") { store.copyEdit() }.buttonStyle(.ghost(.outline, size: .compact))
                Button("Open the new version") { store.openInNewTab() }.buttonStyle(.ghost(.outline, size: .compact))
            }
            .padding(.top, 0.5 * fileRem)
        }
    }

    /// The page's `.file-alert`: the destructive colour on a faint wash, announced as an alert.
    private func alert<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) { content() }
                .font(.geist(0.8125 * fileRem, relativeTo: .subheadline)).lineSpacing(0.1875 * fileRem).foregroundStyle(Color.ghost.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, fileRem).padding(.vertical, 0.75 * fileRem)
                .background(Color.ghost.destructive.opacity(0.08))
            Rectangle().fill(Color.ghost.destructive).frame(height: 1)
        }
    }

    #if os(macOS)
    private func savedBand(_ words: String) -> some View {
        VStack(spacing: 0) {
            Label { Text(verbatim: words) } icon: { Image(systemName: "checkmark.circle") }
                .font(.geist(0.8125 * fileRem, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, fileRem).padding(.vertical, 0.5 * fileRem)
                .background(Color.ghost.muted)
            Rule()
        }
    }
    #endif
}

/// The page's `.file-end`: where a truncated file stops, ending the scrolling text, with a link to the whole file.
private struct FileEnd: View {
    let lines: Int
    let size: Int

    var body: some View {
        VStack(spacing: 0) {
            Rule()
            words.font(.geist(0.8125 * fileRem, relativeTo: .subheadline)).lineSpacing(0.1875 * fileRem).foregroundStyle(Color.ghost.mutedForeground)
                .tint(Color.ghost.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 0.75 * fileRem).padding(.horizontal, fileRem).padding(.bottom, fileRem)
        }
    }

    // The link reaches the panel's openURL, which fetches and previews the whole file.
    private var words: Text {
        var text = AttributedString("Showing the first \(grouped(lines)) lines of \(ChatFiles.fileSize(size)). ")
        var link = AttributedString("Open in new tab")
        link.link = openInNewTabLink
        link.underlineStyle = .single
        text.append(link)
        return Text(text)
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
                        VStack(spacing: 0) {
                            MarkdownView(blocks: file.blocks ?? [])
                                .padding(Self.documentPadding).frame(maxWidth: .infinity, alignment: .leading)
                            end(preview, file)
                        }
                    }
                case .markdown, .text:
                    if let lines = file.lines { NumberedText(lines: lines, highlight: file.line, end: end(preview, file)) } else { FileCard(store: store, preview: preview) }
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

    @ViewBuilder private func end(_ preview: FilePreview, _ file: FilesStore.Opened) -> some View {
        if preview.truncated, let lines = file.lines { FileEnd(lines: lines.count, size: preview.size) }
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

/// The page's code text.
private let codeSize = 0.8125 * fileRem

/// The extra space between lines that gives a mono font the page's line height of 1.5em, which Geist Mono's own height of about 1.3em falls short of.
private func monoLeading(size: CGFloat) -> CGFloat {
    GhostFonts.register()
    #if os(iOS)
    let natural = UIFont(name: GhostFonts.mono, size: size)?.lineHeight ?? size * 1.3
    #else
    let font = codeFont(size: size)
    let natural = font.ascender - font.descender + font.leading
    #endif
    return max(0, size * 1.5 - natural)
}

#if os(macOS)
private func codeFont(size: CGFloat) -> NSFont {
    GhostFonts.register()
    return NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: GhostFonts.mono]), size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
}
#endif

/// A text file with its line numbers. The line the reply linked is tinted and brought to where the page puts it.
private struct NumberedText<End: View>: View {
    let lines: [String]
    let highlight: Int?
    let end: End
    @ScaledMetric(relativeTo: .body) private var glyph: CGFloat = 0.6 * codeSize
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = codeSize
    #if os(macOS)
    @Environment(\.narrowWindow) private var narrow
    @State private var height: CGFloat = 0

    // NOTE: [15 Dec 2026] EK - The page centres the line while its panel still sits under the chat's header and dock, so its body is 155pt (191pt below 768pt wide) shorter than it ends up.
    // See https://github.com/kulesy/ghostshell/issues/299.
    private var landing: UnitPoint {
        let row = 1.5 * codeSize
        return UnitPoint(x: 0.5, y: height > row ? max(0, (height - (narrow ? 191 : 155) - row) / (2 * (height - row))) : 0.25)
    }
    #else
    private let landing = UnitPoint(x: 0.5, y: 0.25)
    #endif

    // The page's rows (`.file-lines` in public/app.css): the number is `--digits` wide with 1rem before it and 0.75rem after, the text has 1rem after it, and a line is 1.5em tall.
    private let edge = fileRem
    private let inset = 0.75 * fileRem

    var body: some View {
        if lines.isEmpty {
            Text("This file is empty.").font(.geist(0.875 * fileRem, relativeTo: .subheadline)).foregroundStyle(Color.ghost.mutedForeground)
                .padding(.horizontal, fileRem).padding(.vertical, 2 * fileRem)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            let gutter = CGFloat(String(lines.count).count) * glyph
            let gap = monoLeading(size: size)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines.indices, id: \.self) { row in
                                HStack(alignment: .firstTextBaseline, spacing: inset) {
                                    Text(verbatim: String(row + 1)).font(.geistMono(codeSize, relativeTo: .body))
                                        .lineLimit(1).fixedSize()
                                        .foregroundStyle(highlight == row + 1 ? Color.ghost.foreground : Color.ghost.mutedForeground)
                                        .frame(width: gutter, alignment: .trailing).accessibilityHidden(true)
                                    Text(verbatim: lines[row].isEmpty ? " " : lines[row]).font(.geistMono(codeSize, relativeTo: .body))
                                        .foregroundStyle(Color.ghost.foreground)
                                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .lineSpacing(gap)
                                // Space between lines only reaches a wrapped row's inner lines, so the row's first and last get their half here.
                                .padding(.vertical, gap / 2)
                                .padding(.horizontal, edge)
                                .background(highlight == row + 1 ? Color.ghost.foreground.opacity(0.08) : Color.clear)
                                .id(row + 1)
                            }
                        }
                        .padding(.vertical, inset)
                        end
                    }
                }
                #if os(macOS)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                #endif
                .task {
                    guard let highlight, (1...lines.count).contains(highlight) else { return }
                    // Lazy rows need a pass to lay out before the scroll can find the line, and a second once the rows around it have their real heights.
                    for _ in 0..<2 {
                        try? await Task.sleep(for: .milliseconds(60))
                        if Task.isCancelled { return }
                        proxy.scrollTo(highlight, anchor: landing)
                    }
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
        CodeTextView(text: text, readOnly: readOnly)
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
        // The page's `.file-editor`: the code text in lines 1.5em tall, 1rem in from the sides and 0.75rem from the top.
        let gap = monoLeading(size: codeSize)
        let lines = NSMutableParagraphStyle()
        lines.lineSpacing = gap
        view.font = codeFont(size: codeSize)
        view.defaultParagraphStyle = lines
        view.typingAttributes[.paragraphStyle] = lines
        view.textContainer?.lineFragmentPadding = 0
        view.textContainerInset = NSSize(width: fileRem, height: 0.75 * fileRem + gap / 2)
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
