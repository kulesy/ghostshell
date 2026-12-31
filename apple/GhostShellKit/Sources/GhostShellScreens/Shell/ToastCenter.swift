import GhostShellKit
import Observation
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// What a note's button does, such as Undo.
struct ToastAction {
    var label: String
    var run: @MainActor () -> Void
}

/// The page's one toast at a time (`public/ui/toast.js`). Every screen says its note here, `RootView` draws it in the page's corner, and the note
/// is kept while the pointer or focus is on it and while the window is hidden, as the page keeps it. Call `say` from a view through the environment.
@Observable @MainActor
final class ToastCenter {
    struct Note: Identifiable {
        let id = UUID()
        var text: String
        var problem = false
        var action: ToastAction?
    }

    private(set) var note: Note?
    /// How much of the window's foot the drawn note covers, for `toastRoom`.
    var covers: CGFloat = 0
    /// The pointer or the keyboard focus is on the note.
    var pointer = false { didSet { sync() } }
    var focus = false { didSet { sync() } }
    /// False while the window is hidden, which is the page's `document.hidden`.
    var visible = true { didSet { sync() } }
    @ObservationIgnored private var time = ToastTime(hasAction: false)
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Shows `text`, replacing any note on screen and starting its time again. A note with an action lasts longer so the person can reach it.
    func say(_ text: String, problem: Bool = false, action: ToastAction? = nil, lasts: TimeInterval? = nil) {
        note = Note(text: text, problem: problem, action: action)
        time = ToastTime(hasAction: action != nil, lasts: lasts)
        AccessibilityNotification.Announcement(text).post()
        sync()
    }

    func dismiss() {
        let hadFocus = focus
        task?.cancel()
        note = nil
        (pointer, focus) = (false, false)
        #if os(macOS)
        if hadFocus { giveFocusBack() }
        #endif
    }

    #if os(macOS)
    @ObservationIgnored private weak var back: NSView?

    /// Notes where the keyboard was before Option+T takes it, so that it goes back there when the note goes, as `toast.js:51` does.
    func remember() {
        let responder = NSApp.keyWindow?.firstResponder
        if let text = responder as? NSTextView, text.isFieldEditor, let field = text.delegate as? NSView { back = field } else { back = responder as? NSView }
    }

    private func giveFocusBack() {
        Task { [weak self] in
            guard let back = self?.back, let window = back.window, !(window.firstResponder is NSTextView) else { return }
            window.makeFirstResponder(back)
            self?.back = nil
        }
    }
    #endif

    private func sync() {
        guard let id = note?.id else { return }
        time.set(held: pointer || focus || !visible, at: Date())
        task?.cancel()
        guard !time.held else { return }
        task = Task { [weak self, left = self.time.left] in
            try? await Task.sleep(for: .seconds(left))
            if !Task.isCancelled, self?.note?.id == id { self?.dismiss() }
        }
    }
}

/// Draws the note at the page's place: 356 wide at the window's bottom right corner, 24 in from the edges, and across the foot of a phone 16 in.
/// `room` is the width right of the sidebar, because the sidebar's list draws above this view and would cut a note that reached under it.
struct ToastRegion: View {
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let room: CGFloat

    var body: some View {
        Group {
            if let note = toasts.note {
                OrganiseToast(note: note, width: Self.width(room: room)) { toasts.dismiss() }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { toasts.covers = $0 + Self.inset }
                    .padding(Self.inset)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : toasts.note == nil ? Self.leave : Self.enter, value: toasts.note != nil)
    }

    /// The page's `transition: transform 400ms, opacity 400ms`, and the 200ms it waits before it takes a removed note out.
    static let enter = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4)
    private static let leave = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.2)

    #if os(macOS)
    static let corner = Alignment.bottomTrailing
    private static let inset: CGFloat = 24
    private static func width(room: CGFloat) -> CGFloat? { min(356, max(0, room - inset)) }
    #else
    static let corner = Alignment.bottom
    private static let inset: CGFloat = 16
    private static func width(room: CGFloat) -> CGFloat? { nil }
    #endif
}

private struct ToastRoom: ViewModifier {
    @Environment(ToastCenter.self) private var toasts

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            Color.clear.frame(height: toasts.note == nil ? 0 : toasts.covers)
        }
    }
}

extension View {
    /// Ends a form above the note while one shows, so it never covers Save, as the page's `--toast-room` does.
    func toastRoom() -> some View { modifier(ToastRoom()) }
}
