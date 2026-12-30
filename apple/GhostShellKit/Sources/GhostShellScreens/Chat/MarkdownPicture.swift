import GhostShellKit
import SwiftUI

/// A run of inline Markdown cut at its pictures: text runs with their style kept either side, and each picture on its own line.
enum MarkdownPieces {
    enum Piece: Equatable {
        case text([MDInline])
        case picture(alt: String, path: String)
    }

    static func hasPicture(_ inlines: [MDInline]) -> Bool {
        inlines.contains { inline in
            switch inline {
            case .image: true
            case .strong(let inner), .em(let inner), .del(let inner), .link(let inner, _), .file(let inner, _, _): hasPicture(inner)
            case .text, .code, .lineBreak: false
            }
        }
    }

    static func split(_ inlines: [MDInline]) -> [Piece] {
        var out: [Piece] = []
        var run: [MDInline] = []
        func flush() { if !run.isEmpty { out.append(.text(run)); run = [] } }
        func wrap(_ inner: [MDInline], _ make: ([MDInline]) -> MDInline) {
            guard hasPicture(inner) else { run.append(make(inner)); return }
            for piece in split(inner) {
                switch piece {
                case .text(let text): run.append(make(text))
                case .picture: flush(); out.append(piece)
                }
            }
        }
        for inline in inlines {
            switch inline {
            case .image(let alt, let path): flush(); out.append(.picture(alt: alt, path: path))
            case .strong(let inner): wrap(inner, MDInline.strong)
            case .em(let inner): wrap(inner, MDInline.em)
            case .del(let inner): wrap(inner, MDInline.del)
            case .link(let text, let url): wrap(text) { .link(text: $0, url: url) }
            case .file(let text, let path, let line): wrap(text) { .file(text: $0, path: path, line: line) }
            case .text, .code, .lineBreak: run.append(inline)
            }
        }
        flush()
        return trimmed(out)
    }

    /// The same run with these pictures put back as the file links they would have been.
    static func linking(_ refused: Set<String>, in inlines: [MDInline]) -> [MDInline] {
        inlines.map { inline in
            switch inline {
            case .image(let alt, let path): refused.contains(path) ? .file(text: [.text(alt)], path: path, line: nil) : inline
            case .strong(let inner): .strong(linking(refused, in: inner))
            case .em(let inner): .em(linking(refused, in: inner))
            case .del(let inner): .del(linking(refused, in: inner))
            case .link(let text, let url): .link(text: linking(refused, in: text), url: url)
            case .file(let text, let path, let line): .file(text: linking(refused, in: text), path: path, line: line)
            case .text, .code, .lineBreak: inline
            }
        }
    }

    /// Whitespace and line breaks beside a picture are dropped, and so is a run left with nothing to show.
    private static func trimmed(_ pieces: [Piece]) -> [Piece] {
        var out: [Piece] = []
        for (n, piece) in pieces.enumerated() {
            guard case .text(var run) = piece else { out.append(piece); continue }
            if n > 0, case .picture = pieces[n - 1] { while let first = run.first, isBlank(first) { run.removeFirst() }; trimStart(&run) }
            if n + 1 < pieces.count, case .picture = pieces[n + 1] { while let last = run.last, isBlank(last) { run.removeLast() }; trimEnd(&run) }
            if !run.isEmpty { out.append(.text(run)) }
        }
        return out
    }

    private static func isBlank(_ inline: MDInline) -> Bool {
        switch inline {
        case .lineBreak: true
        case .text(let text): text.allSatisfy(\.isWhitespace)
        default: false
        }
    }

    private static func trimStart(_ run: inout [MDInline]) {
        if case .text(let text)? = run.first {
            let rest = String(text.drop(while: \.isWhitespace))
            if rest.isEmpty { run.removeFirst() } else { run[0] = .text(rest) }
        }
    }

    private static func trimEnd(_ run: inout [MDInline]) {
        if case .text(let text)? = run.last {
            var rest = text
            while rest.last?.isWhitespace == true { rest.removeLast() }
            if rest.isEmpty { run.removeLast() } else { run[run.count - 1] = .text(rest) }
        }
    }

    /// The addresses of the pull request and issue links of these blocks in document order, once each, which are the ones that get a badge.
    static func linkURLs(_ blocks: [MDBlock]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        func inlines(_ list: [MDInline]) {
            for inline in list {
                switch inline {
                case .link(_, let url):
                    let address = url.absoluteString
                    if LinkRules.isLinkURL(address), seen.insert(address).inserted { out.append(address) }
                case .strong(let inner), .em(let inner), .del(let inner), .file(let inner, _, _): inlines(inner)
                case .text, .code, .image, .lineBreak: break
                }
            }
        }
        func walk(_ list: [MDBlock]) {
            for block in list {
                switch block {
                case .paragraph(let text), .heading(_, let text): inlines(text)
                case .list(_, _, let items): for item in items { inlines(item.text); walk(item.children) }
                case .quote(let inner): walk(inner)
                case .table(let head, let rows): head.forEach(inlines); rows.forEach { $0.forEach(inlines) }
                case .code, .rule: break
                }
            }
        }
        walk(blocks)
        return out
    }

    /// Every picture of these blocks in document order, once each, without those that would not load.
    static func gallery(_ blocks: [MDBlock], without refused: Set<String> = []) -> [ChatPicture] {
        var seen = Set<String>()
        var out: [ChatPicture] = []
        func inlines(_ list: [MDInline]) {
            for inline in list {
                switch inline {
                case .image(let alt, let path):
                    let picture = ChatPicture.file(path: path, alt: alt)
                    if !refused.contains(path), seen.insert(picture.id).inserted { out.append(picture) }
                case .strong(let inner), .em(let inner), .del(let inner), .link(let inner, _), .file(let inner, _, _): inlines(inner)
                case .text, .code, .lineBreak: break
                }
            }
        }
        func walk(_ list: [MDBlock]) {
            for block in list {
                switch block {
                case .paragraph(let text), .heading(_, let text): inlines(text)
                case .list(_, _, let items): for item in items { inlines(item.text); walk(item.children) }
                case .quote(let inner): walk(inner)
                case .table(let head, let rows): head.forEach(inlines); rows.forEach { $0.forEach(inlines) }
                case .code, .rule: break
                }
            }
        }
        walk(blocks)
        return out
    }
}

extension EnvironmentValues {
    /// The pictures of the message being drawn, so a tap opens the viewer on all of them.
    @Entry var pictureGallery: [ChatPicture] = []
    /// The paths of that message's pictures that would not load.
    @Entry var refusedPictures: Set<String> = []
    @Entry var refusePicture: @MainActor @Sendable (String) -> Void = { _ in }
    /// The page's `max-width: 47.99rem`, which is the window and not the pane.
    @Entry var narrowWindow = false
}

/// Inline Markdown drawn as one `Text`, or, when it holds a picture, as text runs and pictures stacked.
/// A picture that will not load goes back into the text as its link.
struct InlineRuns: View {
    @Environment(\.refusedPictures) private var refused
    let inlines: [MDInline]
    let face: GhostFace
    var lineSpacing: CGFloat = 0
    var kind = LeafKind.block

    var body: some View {
        let runs = refused.isEmpty ? inlines : MarkdownPieces.linking(refused, in: inlines)
        if MarkdownPieces.hasPicture(runs) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(MarkdownPieces.split(runs).enumerated()), id: \.offset) { _, piece in
                    switch piece {
                    case .text(let run): text(run)
                    case .picture(let alt, let path): MarkdownPicture(alt: alt, path: path).id(path)
                    }
                }
            }
        } else {
            text(runs)
        }
    }

    private func text(_ run: [MDInline]) -> some View { InlineText(inlines: run, face: face, lineSpacing: lineSpacing, kind: kind) }
}

struct InlineText: View {
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(\.linkBadges) private var badges
    @State private var hover = LinkHover()
    let inlines: [MDInline]
    let face: GhostFace
    var lineSpacing: CGFloat = 0
    var kind = LeafKind.block

    /// The room a link's badge takes in the line, and none for a link the server has said nothing of.
    private func room(_ url: String) -> CGFloat? {
        guard let link = app?.links.link(url), let badge = LinkRules.badge(link) else { return nil }
        return LinkBadgeSize.room(badge, rem: GhostMetrics.current.rem)
    }

    var body: some View {
        let text = MarkdownText.attributed(inlines, face: face, room: badges ? { room($0) } : nil)
        // The overlay reads the text's layout before the thread's leaf does, and both still get it.
        Text.badged(text).lineSpacing(lineSpacing).fixedSize(horizontal: false, vertical: true).linkBadgeOverlay().linkActions(text).threadLeaf(text, kind: kind, spacing: lineSpacing).padding(.vertical, lineSpacing / 2)
            .environment(\.linkHover, hover)
    }
}

/// A picture file from a reply: a button that opens the viewer. It reads its bytes only through the chat's `PictureCache`, so the server's rule that
/// the chat's replies must link the file holds.
struct MarkdownPicture: View {
    @Environment(ChatModel.self) private var model: ChatModel?
    @Environment(\.pictureGallery) private var gallery
    @Environment(\.refusePicture) private var refuse
    @Environment(\.narrowWindow) private var narrow
    @State private var image: PlatformImage?
    @State private var hovering = false
    @State private var opened = false
    @FocusState private var focused: Bool
    let alt: String
    let path: String

    private var picture: ChatPicture { .file(path: path, alt: alt) }
    private static let shape = GhostCorner(GhostMetrics.current.lg)
    private var tallest: CGFloat { (narrow ? 10 : 15) * GhostMetrics.current.rem }

    var body: some View {
        Button(action: open) { content }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .focused($focused)
            .focusEffectDisabled()
            .accessibilityLabel(alt)
            .onChange(of: model.map { FilesSlot.store($0.chat).focusTurn }) {
                guard opened else { return }
                opened = false
                // The viewer's layer hands focus back to the window as it goes, so this waits for that.
                Task { try? await Task.sleep(for: .milliseconds(100)); focused = true }
            }
            .task(id: picture.id) {
                guard let model else { return refuse(path) }
                let pictures = FilesSlot.store(model.chat).pictures
                image = pictures.cached(picture.id)
                guard image == nil else { return }
                image = await pictures.image(picture)
                if image == nil { refuse(path) }
            }
    }

    private var content: some View {
        Group {
            if let image {
                // Only the width is capped, so the box is never wider or taller than the picture.
                let width = image.size.width * min(1, tallest / image.size.height)
                Image(platform: image).resizable().scaledToFit()
                    .frame(idealWidth: width, maxWidth: width).fixedSize(horizontal: false, vertical: true)
            } else {
                Image(systemName: "photo").foregroundStyle(.tertiary).frame(width: 64, height: 48)
            }
        }
        .background(Color.ghost.muted)
        .clipShape(Self.shape)
        // The page's see-through border sits on the muted box, not on the picture.
        .overlay(Self.shape.strokeBorder(Color.ghost.muted))
        .overlay(Self.shape.strokeBorder(hovering ? Color.ghost.ring : Color.ghost.border))
        .overlay { if focused { PictureRing(shape: Self.shape) } }
        .contentShape(Self.shape)
    }

    private func open() {
        guard let model else { return }
        opened = true
        FilesSlot.store(model.chat).show(gallery, at: gallery.firstIndex { $0.id == picture.id } ?? 0, widen: nil)
    }
}
