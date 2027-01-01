import GhostShellKit
import SwiftUI

#if os(macOS)
import AppKit

/// The message box. A SwiftUI text field cannot tell Enter from Shift+Enter, give the caret to the slash list, or take a pasted picture, so this is an
/// `NSTextView`. It grows with its text up to `maxHeight` and scrolls past that.
struct ComposerTextView: NSViewRepresentable {
    let model: ComposerModel
    /// Read here so SwiftUI draws this again when the text, a settled caret or a focus request changes.
    let text: String
    let settle: ComposerModel.Settle
    let focusRequests: Int
    let autofocus: Bool
    /// A `!` command, which the page sets in mono.
    let mono: Bool

    /// Geist at the page's 0.875rem, or the system font if the bundled files did not load.
    static let font = named(GhostFonts.sans)
    static let monoFont = named(GhostFonts.mono)
    private static func named(_ name: String) -> NSFont {
        let size = 14 * GhostMetrics.current.scale
        GhostFonts.register()
        return NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: name]), size: size) ?? .systemFont(ofSize: size)
    }
    static let maxHeight: CGFloat = 220
    /// The page's line height in the box, the same in both faces.
    static let line = 1.25 * GhostMetrics.current.rem
    private static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        (style.minimumLineHeight, style.maximumLineHeight) = (line, line)
        return style
    }()

    /// Gives the text in `view`, and what is typed next, the box's face and line height.
    static func dress(_ view: NSTextView, mono: Bool = false) {
        view.font = mono ? monoFont : font
        view.defaultParagraphStyle = paragraph
        view.typingAttributes[.paragraphStyle] = paragraph
        if let text = view.textStorage { text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length)) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        // The page draws the ring, so AppKit draws none of its own.
        scroll.focusRingType = .none
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let view = ComposerNSTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.focusRingType = .none
        view.drawsBackground = false
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.textColor = .labelColor
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        // The text is code and commands as often as prose, so it is not rewritten as it is typed.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        // NOTE: [2 Jan 2027] EK - Inline prediction is marked text in the box, so a send took the suggested word with the typed ones.
        // See https://github.com/kulesy/ghostshell/issues/589.
        view.inlinePredictionType = .no
        view.setAccessibilityLabel("Message")
        view.string = text
        Self.dress(view)
        view.onFiles = { [weak model] in model?.attach(urls: $0) }
        view.onData = { [weak model] in model?.attach($0) }
        view.onFocus = { [weak model] in model?.focused = $0 }
        view.onOver = { ComposerStore.shared.overText = $0 }
        #if DEBUG
        NotificationCenter.default.addObserver(view, selector: #selector(ComposerNSTextView.debugMark(_:)), name: Notification.Name("GSDebugMark"), object: nil)
        #endif
        scroll.documentView = view
        view.takesFocus = autofocus
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ComposerNSTextView else { return }
        context.coordinator.model = model
        // `view.font` is the first character's font, which is a fallback for an emoji or CJK one, so the mode decides and never that.
        if context.coordinator.mono != mono, !view.hasMarkedText() {
            context.coordinator.mono = mono
            Self.dress(view, mono: mono)
        }
        view.setAccessibilityHelp(mono ? model.bangHint : nil)
        // `text` can be a keystroke behind the box, so the model's own value decides, or the box would drop what was typed since.
        let current = model.text
        // Text typed through an input method is the box's until it commits, except a box cleared by Send, which must not get the old text back.
        if view.string != current, !view.hasMarkedText() || current.isEmpty {
            // Ending the composition can report a change, which would put the sent text back in the model.
            context.coordinator.applying = true
            view.unmarkText()
            view.inputContext?.discardMarkedText()
            view.string = current
            Self.dress(view, mono: mono)
            view.setSelectedRange(NSRange(location: (current as NSString).length, length: 0))
            context.coordinator.applying = false
        }
        if context.coordinator.settled != settle.serial {
            context.coordinator.settled = settle.serial
            view.setSelectedRange(NSRange(location: min(settle.at, (view.string as NSString).length), length: 0))
        }
        if context.coordinator.focusRequests != focusRequests {
            context.coordinator.focusRequests = focusRequests
            view.window?.makeFirstResponder(view)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let view = scroll.documentView as? NSTextView, let text = view.textStorage else { return nil }
        let width = proposal.width ?? 400
        let full = Self.height(of: text, width: width)
        // Shrinks to the room offered, down to one line, and scrolls inside, so chips and prompts above can't squeeze the box away.
        guard let offered = proposal.height, offered.isFinite else { return CGSize(width: width, height: full) }
        return CGSize(width: width, height: max(ceil(Self.line), min(full, offered)))
    }

    /// The box's height for `text` laid out at `width`, from one line up to `maxHeight`.
    // NOTE: [21 Nov 2026] EK - Measure a copy, never the box's own text container. Sizing the live container at SwiftUI's trial widths made the
    // text view resize itself while drawing, which asked for another layout without end, and AppKit crashed the app. See https://github.com/kulesy/ghostshell/issues/198.
    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return min(max(ceil(layout.usedRect(for: container).height), ceil(line)), maxHeight)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var model: ComposerModel
        var focusRequests = 0
        var settled = 0
        var mono = false
        /// True while `updateNSView` writes the model's text into the box.
        var applying = false

        init(_ model: ComposerModel) { self.model = model }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            if !applying { model.text = view.string }
            model.composing = view.hasMarkedText()
            track(view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            // Marking text can send no `textDidChange`, only this. Without it a send leaves the marked words out, and a cancelled composition comes back.
            if !applying, model.text != view.string { model.text = view.string }
            model.composing = view.hasMarkedText()
            track(view)
        }

        private func track(_ view: NSTextView) {
            let range = view.selectedRange()
            model.caret = range.length == 0 ? range.location : nil
        }

        // Enter sends and Shift+Enter is a new line. With the slash list open the arrows and Tab drive it, and Escape closes it or stops the chat.
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            if view.hasMarkedText() { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    view.insertText("\n", replacementRange: view.selectedRange())
                } else if !model.slashKey(.accept) {
                    Task { await model.send() }
                }
                return true
            case #selector(NSResponder.moveUp(_:)): return model.slashKey(.up)
            case #selector(NSResponder.moveDown(_:)): return model.slashKey(.down)
            case #selector(NSResponder.insertTab(_:)):
                if !model.slashKey(.accept) { view.window?.selectNextKeyView(nil) }
                return true
            case #selector(NSResponder.cancelOperation(_:)): return EscapeStop.pressesButton(in: view.window) || model.escape()
            default: return false
            }
        }
    }
}

/// An `NSTextView` that takes pictures and files from a paste or a drop as attachments, and everything else as plain text.
final class ComposerNSTextView: NSTextView {
    var onFiles: (([URL]) -> Void)?
    var onData: (([Incoming]) -> Void)?
    var onFocus: ((Bool) -> Void)?
    /// This view takes a drag over its own text itself, so it tells the box to light.
    var onOver: ((Bool) -> Void)?
    /// Takes the focus when the box first gets a window, which can be some time after SwiftUI makes it.
    var takesFocus = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard takesFocus, window != nil else { return }
        takesFocus = false
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(self) }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocus?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocus?(false) }
        return ok
    }

    private static func fileURLs(_ board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// A picture on the clipboard, such as a screenshot, unless the text beside it is several lines like the page.
    private static func picture(_ board: NSPasteboard) -> Incoming? {
        guard PasteRules.attaches(files: 1, text: board.string(forType: .string) ?? "") else { return nil }
        for (type, name) in [(NSPasteboard.PasteboardType.png, "Pasted image.png"), (.tiff, "Pasted image.tiff")] {
            if let data = board.data(forType: type) { return Incoming(name: name, data: data) }
        }
        return nil
    }

    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        let urls = Self.fileURLs(board)
        if !urls.isEmpty { onFiles?(urls) } else if let image = Self.picture(board) { onData?([image]) } else { pasteAsPlainText(sender) }
    }

    // Paste is greyed out for a clipboard with only a picture on it unless the box says it can take one.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)) {
            let board = NSPasteboard.general
            if !Self.fileURLs(board).isEmpty || Self.picture(board) != nil { return true }
        }
        return super.validateUserInterfaceItem(item)
    }

    #if DEBUG
    /// The test run's stand-in for marked text: `prediction <words>` as an inline prediction, with the caret before it, or `composing <words>` as an input method's.
    @objc func debugMark(_ note: Notification) {
        guard let request = note.object as? String, let space = request.firstIndex(of: " ") else { return }
        let words = String(request[request.index(after: space)...])
        let prediction = request[..<space] == "prediction"
        // The system offers an inline prediction only to a box that takes them.
        if prediction, inlinePredictionType == .no { return }
        // The words follow the typed ones, wherever setting the box through accessibility left the caret.
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        setMarkedText(words, selectedRange: NSRange(location: prediction ? 0 : (words as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    #endif

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if Self.fileURLs(sender.draggingPasteboard).isEmpty { return super.draggingEntered(sender) }
        onOver?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        Self.fileURLs(sender.draggingPasteboard).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onOver?(false)
        super.draggingExited(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = Self.fileURLs(sender.draggingPasteboard)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onOver?(false)
        onFiles?(urls)
        return true
    }
}
#else
import UIKit
import UniformTypeIdentifiers

/// On iPhone a growing `UITextView`, so a pasted picture can be taken as an attachment and the caret is the real one, which the slash list reads.
/// Return makes a new line, because there is no Shift key to tell a send from one, and Send is the button beside it.
struct ComposerTextView: UIViewRepresentable {
    let model: ComposerModel
    let text: String
    let settle: ComposerModel.Settle
    let focusRequests: Int
    /// Only the New Session box takes focus on its own. A chat opens with the keyboard down so it does not cover the thread.
    let autofocus: Bool
    /// A `!` command, which the page sets in mono.
    let mono: Bool

    static let minHeight: CGFloat = 44
    /// The page's padding, more when a line is short, so one line sits in the middle of the 44pt row.
    static var inset: CGFloat { max(10, (minHeight - ceil(font.lineHeight)) / 2) }

    /// Geist at the page's 0.875rem, scaled with Dynamic Type.
    static let font = named(GhostFonts.sans)
    static let monoFont = named(GhostFonts.mono)
    private static func named(_ name: String) -> UIFont {
        GhostFonts.register()
        let family = UIFontDescriptor(fontAttributes: [.family: name])
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(descriptor: family, size: 14 * GhostMetrics.current.scale))
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeUIView(context: Context) -> ComposerUITextView {
        let view = ComposerUITextView()
        view.delegate = context.coordinator
        view.model = model
        view.focusOnMount = autofocus && model.chat == nil
        view.backgroundColor = .clear
        view.font = mono ? Self.monoFont : Self.font
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.textContainerInset = UIEdgeInsets(top: Self.inset, left: 0, bottom: Self.inset, right: 0)
        view.textContainer.lineFragmentPadding = 0
        // The text is code and commands as often as prose, so it is not rewritten as it is typed.
        view.smartQuotesType = .no
        view.smartDashesType = .no
        // NOTE: [1 Jan 2027] EK - The keyboard's inline prediction is marked text in the box, so a send took the suggested word with the typed ones.
        // The suggestion bar still offers words. See https://github.com/kulesy/ghostshell/issues/575.
        view.inlinePredictionType = .no
        view.accessibilityLabel = "Message"
        view.text = model.text
        // The cap in `sizeThatFits` follows the keyboard, and nothing else measures the box again once the keyboard has settled.
        NotificationCenter.default.addObserver(view, selector: #selector(UIView.invalidateIntrinsicContentSize), name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
        #if DEBUG
        NotificationCenter.default.addObserver(view, selector: #selector(ComposerUITextView.debugMark(_:)), name: Notification.Name("GSDebugMark"), object: nil)
        #endif
        context.coordinator.settled = settle.serial
        context.coordinator.focusRequests = focusRequests
        context.coordinator.mono = mono
        return view
    }

    func updateUIView(_ view: ComposerUITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.model = model
        view.model = model
        // The model's own value decides because `text` can be a keystroke behind.
        let current = model.text
        // Text typed through an input method is the box's until it commits, except a box cleared by Send, which must not get the old text back.
        if view.text != current, view.markedTextRange == nil || current.isEmpty {
            // `unmarkText()` reports a change, which would put the sent text back in the model.
            coordinator.applying = true
            view.unmarkText()
            view.text = current
            view.selectedRange = NSRange(location: (current as NSString).length, length: 0)
            coordinator.applying = false
        }
        if coordinator.settled != settle.serial {
            coordinator.settled = settle.serial
            view.selectedRange = NSRange(location: min(settle.at, (view.text as NSString).length), length: 0)
        }
        // Set only when the mode changes, so Dynamic Type's own rescaling of the font is kept.
        if coordinator.mono != mono {
            coordinator.mono = mono
            view.font = mono ? Self.monoFont : Self.font
        }
        view.accessibilityHint = mono ? model.bangHint : nil
        let correction: UITextAutocorrectionType = current.hasPrefix("/") ? .no : .default
        if view.autocorrectionType != correction {
            view.autocorrectionType = correction
            if view.isFirstResponder { view.reloadInputViews() }
        }
        if coordinator.focusRequests != focusRequests {
            coordinator.focusRequests = focusRequests
            // Deferred, because raising the keyboard inside an update resizes the screen mid-layout and can hang the app.
            DispatchQueue.main.async { [weak view] in _ = view?.becomeFirstResponder() }
        }
    }

    // NOTE: [3 Dec 2026] EK - Measure a copy of the text, never the live `UITextView`. Sizing it at SwiftUI's trial widths resizes its own container while a layout runs,
    // which asks for another layout without end, as on the Mac. See https://github.com/kulesy/ghostshell/issues/198.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: ComposerUITextView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 320
        let font = view.font ?? Self.font
        // A trailing new line opens an empty last line, which the measure only counts when something follows it.
        let current: String = view.text ?? ""
        let text = current.hasSuffix("\n") ? current + " " : current
        let box = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        // The page stops the box growing at 40% of the window. Here that is what the keyboard leaves, or Send and the pickers go under it.
        let keyboardTop = view.window?.keyboardLayoutGuide.layoutFrame.minY ?? 0
        let most = (keyboardTop > 0 ? keyboardTop : view.window?.bounds.height ?? UIScreen.main.bounds.height) * 0.4
        // And to the room offered, as on the Mac, scrolling inside.
        let offered = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? most
        return CGSize(width: width, height: max(Self.minHeight, min(ceil(box.height) + 2 * Self.inset, most, offered)))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var model: ComposerModel
        var focusRequests = 0
        var settled = 0
        var mono = false
        /// True while `updateUIView` writes the model's text into the box.
        var applying = false

        init(_ model: ComposerModel) { self.model = model }

        func textViewDidChange(_ view: UITextView) {
            if !applying, model.text != view.text { model.text = view.text }
            track(view)
        }

        func textViewDidChangeSelection(_ view: UITextView) { track(view) }
        func textViewDidBeginEditing(_ view: UITextView) { model.focused = true }
        func textViewDidEndEditing(_ view: UITextView) { model.focused = false }

        private func track(_ view: UITextView) {
            let composing = view.markedTextRange != nil
            if model.composing != composing { model.composing = composing }
            let range = view.selectedRange
            let caret: Int? = range.length == 0 ? range.location : nil
            if model.caret != caret { model.caret = caret }
        }
    }
}

/// A `UITextView` that takes pictures and files from a paste as attachments, and everything else as plain text.
final class ComposerUITextView: UITextView {
    var model: ComposerModel?
    var focusOnMount = false
    /// When a box that held the keyboard left the screen, so the next one to mount within a second takes it over, as the page's `keepFocus` does.
    private static var leftWithFocus: Date?

    override func willMove(toWindow window: UIWindow?) {
        super.willMove(toWindow: window)
        if window == nil, isFirstResponder { Self.leftWithFocus = Date() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        let handedOver = Self.leftWithFocus.map { Date().timeIntervalSince($0) < 1 } ?? false
        Self.leftWithFocus = nil
        if focusOnMount || handedOver { DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() } }
    }

    #if DEBUG
    /// The test run's stand-in for marked text: `prediction <words>` as the keyboard's inline prediction, with the caret before it, or `composing <words>` as an input method's.
    @objc func debugMark(_ note: Notification) {
        guard let request = note.object as? String, let space = request.firstIndex(of: " ") else { return }
        let words = String(request[request.index(after: space)...])
        let prediction = request[..<space] == "prediction"
        // The keyboard offers an inline prediction only to a box that takes them.
        if prediction, inlinePredictionType == .no { return }
        setMarkedText(words, selectedRange: NSRange(location: prediction ? 0 : (words as NSString).length, length: 0))
    }
    #endif

    /// The clipboard's pictures and files, which are the items that carry no text or link. Reads the items, so only a paste may call it: iOS asks "Allow Paste" on that read.
    private var attachable: [NSItemProvider] {
        UIPasteboard.general.itemProviders.filter { provider in
            let types = provider.registeredContentTypes
            return types.contains { $0.conforms(to: .data) } && !types.contains { $0.conforms(to: .text) || $0.conforms(to: .url) }
        }
    }

    // Paste is hidden for a clipboard with only a picture on it unless the box says it can take one. Only the detection calls are safe here, because they raise no "Allow Paste" prompt.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let board = UIPasteboard.general
        if action == #selector(UIResponder.paste(_:)), board.hasImages || board.contains(pasteboardTypes: [UTType.data.identifier]) { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        let found = attachable
        guard !found.isEmpty, PasteRules.attaches(files: found.count, text: UIPasteboard.general.string ?? "") else { return super.paste(sender) }
        guard let model else { return }
        Task { @MainActor in
            var items: [Incoming] = []
            for provider in found { if let item = await Self.read(provider) { items.append(item) } }
            if items.count < found.count { model.notice = "Some of that could not be pasted." }
            if !items.isEmpty { model.attach(items) }
        }
    }

    private static func read(_ provider: NSItemProvider) async -> Incoming? {
        let types = provider.registeredContentTypes
        // A PNG or JPEG is what the upload takes from a picture, so it is preferred to the clipboard's first format.
        guard let type = types.first(where: { $0.conforms(to: .png) || $0.conforms(to: .jpeg) }) ?? types.first(where: { $0.conforms(to: .data) }) else { return nil }
        let data: Data? = await withCheckedContinuation { go in
            _ = provider.loadDataRepresentation(for: type) { data, _ in go.resume(returning: data) }
        }
        guard let data else { return nil }
        let base = provider.suggestedName ?? (type.conforms(to: .image) ? "Pasted image" : "Pasted file")
        let ext = type.preferredFilenameExtension.map { ".\($0)" } ?? ""
        return Incoming(name: (base as NSString).pathExtension.isEmpty ? base + ext : base, data: data)
    }
}
#endif
