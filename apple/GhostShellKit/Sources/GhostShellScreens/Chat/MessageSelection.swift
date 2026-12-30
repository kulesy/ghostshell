#if os(iOS)
import GhostShellKit
import SwiftUI
import UIKit

/// Which message of a chat is open for picking part of its text to quote, and what is picked. It sits in the chat's `store`.
/// A message is not selectable until "Select text" asks, because selectable text on iOS 27 spends a tap on itself. See https://github.com/kulesy/ghostshell/issues/148.
@Observable @MainActor
final class MessageSelection {
    private(set) var key: String?
    /// What is selected in the message now.
    private(set) var text = ""

    /// The selection, or nil while nothing is picked, so the Quote button shows only for a selection.
    var picked: String? { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text }

    static func of(_ chat: ChatContext) -> MessageSelection { chat.store(MessageSelection.self) { MessageSelection() } }

    func begin(_ key: String) { self.key = key; text = "" }
    func end() { if key != nil { key = nil }; if !text.isEmpty { text = "" } }
    func select(_ now: String) { if text != now { text = now } }
}

/// A read-only text view over one message with all of it selected to start, so the handles are there to narrow it.
struct SelectableMessage: UIViewRepresentable {
    let text: NSAttributedString
    let selection: MessageSelection

    func makeCoordinator() -> Coordinator { Coordinator(selection) }

    func makeUIView(context: Context) -> SelectableTextView {
        let view = SelectableTextView()
        view.delegate = context.coordinator
        view.onResign = { [weak selection] in selection?.end() }
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: ChatStyle.lineSpacing / 2, left: 0, bottom: ChatStyle.lineSpacing / 2, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.attributedText = text
        view.accessibilityIdentifier = "selectable-message"
        return view
    }

    func updateUIView(_ view: SelectableTextView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: SelectableTextView, context: Context) -> CGSize? {
        let fitted = view.sizeThatFits(CGSize(width: proposal.width ?? .greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        return CGSize(width: proposal.width ?? ceil(fitted.width), height: ceil(fitted.height))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        let selection: MessageSelection
        init(_ selection: MessageSelection) { self.selection = selection }

        func textViewDidChangeSelection(_ view: UITextView) {
            let range = view.selectedRange
            guard range.location != NSNotFound, NSMaxRange(range) <= (view.text as NSString).length else { return }
            // A tap in the text drops the selection, which is the same as tapping away from it.
            if range.length == 0, selection.picked != nil { return selection.end() }
            selection.select((view.text as NSString).substring(with: range))
        }
    }
}

final class SelectableTextView: UITextView {
    var onResign: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.selectAll(tries: 5) }
    }

    /// The menu that offered "Select text" can still be closing and refuse the focus, so a refusal is tried again a moment later.
    private func selectAll(tries: Int) {
        guard window != nil else { return }
        if !becomeFirstResponder(), tries > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.selectAll(tries: tries - 1) }
            return
        }
        selectedRange = NSRange(location: 0, length: attributedText.length)
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onResign?() }
        return ok
    }
}

/// A message as attributed text for the selection view: the Markdown's bold, italic, code and links, and the blocks one under another.
@MainActor
enum SelectableText {
    private static let base = ComposerTextView.font

    private static var attributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = ChatStyle.lineSpacing
        return [.font: base, .foregroundColor: UIColor(Color.ghost.foreground), .paragraphStyle: style]
    }

    static func plain(_ text: String) -> NSAttributedString { NSAttributedString(string: text, attributes: attributes) }

    static func make(_ blocks: [MDBlock]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        append(blocks, to: out)
        return out
    }

    private static func append(_ blocks: [MDBlock], to out: NSMutableAttributedString) {
        for (n, block) in blocks.enumerated() {
            if n > 0 { out.append(plain("\n\n")) }
            switch block {
            case .paragraph(let inlines): append(inlines, to: out, traits: [])
            case .heading(_, let inlines): append(inlines, to: out, traits: .traitBold)
            case .code(_, let text): out.append(NSAttributedString(string: text, attributes: attributes.merging([.font: mono(base.pointSize)]) { $1 }))
            case .rule: out.append(plain("---"))
            case .quote(let inner): append(inner, to: out)
            case .list(let ordered, let start, let items):
                for (i, item) in items.enumerated() {
                    if i > 0 { out.append(plain("\n")) }
                    out.append(plain(ordered ? "\(start + i). " : "\u{2022} "))
                    append(item.text, to: out, traits: [])
                    if !item.children.isEmpty { out.append(plain("\n")); append(item.children, to: out) }
                }
            case .table(let head, let rows):
                for (i, row) in ([head] + rows).enumerated() {
                    if i > 0 { out.append(plain("\n")) }
                    for (c, cell) in row.enumerated() {
                        if c > 0 { out.append(plain("\t")) }
                        append(cell, to: out, traits: i == 0 ? .traitBold : [])
                    }
                }
            }
        }
    }

    private static func append(_ inlines: [MDInline], to out: NSMutableAttributedString, traits: UIFontDescriptor.SymbolicTraits, link: URL? = nil) {
        for inline in inlines {
            switch inline {
            case .text(let text): out.append(run(text, traits: traits, link: link))
            case .code(let text): out.append(run(text, traits: traits, link: link, code: true))
            case .strong(let inner): append(inner, to: out, traits: traits.union(.traitBold), link: link)
            case .em(let inner): append(inner, to: out, traits: traits.union(.traitItalic), link: link)
            case .del(let inner): append(inner, to: out, traits: traits, link: link)
            case .link(let text, let url): append(text, to: out, traits: traits, link: url)
            case .file(let text, let path, let line): append(text, to: out, traits: traits, link: ChatLink.file(path: path, line: line).url)
            case .image(let alt, _): out.append(run(alt, traits: traits, link: link))
            case .lineBreak: out.append(plain("\n"))
            }
        }
    }

    private static func run(_ text: String, traits: UIFontDescriptor.SymbolicTraits, link: URL?, code: Bool = false) -> NSAttributedString {
        var found = attributes
        let font = code ? mono(base.pointSize) : base
        found[.font] = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits)).map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
        if let link { found[.link] = link; found[.foregroundColor] = UIColor(Color.ghost.primary) }
        return NSAttributedString(string: text, attributes: found)
    }

    private static func mono(_ size: CGFloat) -> UIFont { UIFont(name: GhostFonts.mono, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular) }
}
#endif
