#if os(iOS)
import GhostShellKit
import SwiftUI
import UIKit

/// The page's header at phone width, drawn in place of the system bar: Back and the tools on one row, then the title and a line of mono.
struct PhoneHeader<Title: View, Tools: View, Below: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    private let goBack: () -> Void
    private let back: String
    private let backName: String?
    private let backAlways: Bool
    private let meta: String
    private let metaID: String
    private let swipesBack: Bool
    private let title: Title
    private let tools: Tools
    private let below: Below

    /// `back` is the link's words, and `backName` the place it names aloud when that says more. A form sets `backAlways`, as the page's `back-always` does.
    /// `swipesBack` is off while something covers the screen, which has its own way out.
    init(goBack: @escaping () -> Void, back: String = "Sessions", backName: String? = nil, backAlways: Bool = false, meta: String = "", metaID: String = "",
         swipesBack: Bool = true, @ViewBuilder title: () -> Title, @ViewBuilder tools: () -> Tools, @ViewBuilder below: () -> Below) {
        (self.goBack, self.back, self.backName, self.backAlways) = (goBack, back, backName, backAlways)
        (self.meta, self.metaID, self.swipesBack) = (meta, metaID, swipesBack)
        (self.title, self.tools, self.below) = (title(), tools(), below())
    }

    private var rem: CGFloat { GhostMetrics.current.rem }
    private var compact: Bool { sizeClass == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 0.4 * rem) {
            HStack(spacing: 0.75 * rem) {
                // A wide phone on its side is not a stack, so it has the bar's sidebar button in place of Back.
                if compact || backAlways { backLink }
                Spacer(minLength: 0)
                // The page's coarse pointer gap, so each 2rem button has a 44pt target of its own.
                HStack(spacing: 0.75 * rem) { tools }
            }
            .frame(minHeight: 2 * rem)
            VStack(alignment: .leading, spacing: 0) {
                title
                if !meta.isEmpty {
                    Text(verbatim: meta).font(.geistMono(0.75 * rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1)
                        .accessibilityIdentifier(metaID)
                }
                below
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, rem).padding(.vertical, 0.65 * rem)
        .background(Color.ghost.background)
        .overlay(alignment: .bottom) { Hairline() }
        .background { SwipeBack(allowed: swipesBack) }
        // NOTE: [23 Dec 2026] EK - The bar is hidden from the header, a leaf. Hidden on the chat itself it cost a widget's long press its Copy callout.
        .toolbar(compact ? Visibility.hidden : .automatic, for: .navigationBar)
        // NOTE: [24 Dec 2026] EK - A wide phone's split can hide the list, and only the bar's sidebar button brings it back, so there the bar stays.
        .toolbar(removing: compact ? nil : ToolbarDefaultItemKind.title)
    }

    private var backLink: some View {
        Button(action: goBack) {
            HStack(spacing: 0.375 * rem) {
                PageIcon(.chevronLeft, size: rem)
                Text(back)
            }
        }
        .buttonStyle(.ghost(.ghost, size: .compact))
        // The chevron sits on the header's margin, and the 44pt touch height hangs outside the 2rem row.
        .padding(.leading, -0.75 * rem).padding(.vertical, -(44 - 2 * rem) / 2)
        .accessibilityLabel("Back to \(backName ?? back.lowercased())")
    }
}

extension PhoneHeader where Below == EmptyView {
    init(goBack: @escaping () -> Void, back: String = "Sessions", backName: String? = nil, backAlways: Bool = false, meta: String = "", metaID: String = "",
         swipesBack: Bool = true, @ViewBuilder title: () -> Title, @ViewBuilder tools: () -> Tools) {
        self.init(goBack: goBack, back: back, backName: backName, backAlways: backAlways, meta: meta, metaID: metaID, swipesBack: swipesBack,
                  title: title, tools: tools, below: { EmptyView() })
    }
}

/// The header's title, with the page's pencil after it when it can be renamed. A tap on either starts the rename.
struct PhoneTitle: View {
    let text: String
    var identifier = ""
    var renameLabel = ""
    var rename: (() -> Void)?

    private var rem: CGFloat { GhostMetrics.current.rem }

    var body: some View {
        HStack(spacing: 0.25 * rem) {
            Text(verbatim: text).font(.geist(rem, weight: .bold)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(identifier)
                .onTapGesture { rename?() }
            if let rename {
                Button(action: rename) {
                    PageIcon(.pencil, size: 0.75 * rem).foregroundStyle(Color.ghost.foreground).phoneIconTouch(drawn: 1.5 * rem)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(renameLabel)
            }
        }
        .frame(minHeight: rename == nil ? nil : 1.75 * rem)
    }
}

/// The page's inline name form, in the title's place. Return saves, and so does leaving the field. Escape cancels.
struct PhoneRenameField: View {
    let label: String
    let limit: Int
    @Binding var text: String
    let save: () -> Void
    let cancel: () -> Void
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    private var rem: CGFloat { GhostMetrics.current.rem }

    // The page's `.name-form .input` on a phone: 1rem regular text, a 2px ring, radius-md corners and in dark its input colour at 30%.
    var body: some View {
        let box = GhostShape(GhostRadius.md)
        TextField(label, text: $text, selection: $selection)
            .focused($focused)
            .font(.geist(rem)).foregroundStyle(Color.ghost.foreground)
            .textFieldStyle(.plain)
            .submitLabel(.done)
            .onSubmit(save)
            .onKeyPress(.escape) { cancel(); return .handled }
            .onChange(of: text) { _, new in if new.count > limit { text = String(new.prefix(limit)) } }
            .onChange(of: focused) { was, now in if was && !now { save() } }
            .padding(.horizontal, 0.375 * rem)
            .frame(height: 1.75 * rem)
            .background(scheme == .dark ? Color.ghost.input.opacity(0.3) : .clear, in: box)
            .overlay(box.strokeBorder(Color.ghost.ring, lineWidth: 2))
            .padding(.leading, -0.375 * rem)
            .accessibilityLabel(label)
            .onAppear { focused = true }
            // Back takes the field away without it losing focus first.
            .onDisappear(perform: save)
            .task {
                // The selection is ignored until the field has taken focus, so it is set a beat later.
                try? await Task.sleep(for: .milliseconds(200))
                selection = TextSelection(range: text.startIndex..<text.endIndex)
            }
    }
}

extension View {
    /// For a panel's head that covers a screen and has its own way out: no swipe back while it is up.
    func swipeBackOff() -> some View { background { SwipeBack(allowed: false) }.navigationBarBackButtonHidden(true) }
}

// NOTE: [23 Dec 2026] EK - UIKit can turn the left-edge swipe off when the bar is hidden, so its delegate asks only whether there is somewhere to go.
// See https://github.com/kulesy/ghostshell/issues/262.
private struct SwipeBack: UIViewControllerRepresentable {
    let allowed: Bool

    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ controller: Finder, context: Context) { PopGate.shared.block(controller, !allowed) }
    static func dismantleUIViewController(_ controller: Finder, coordinator: ()) { PopGate.shared.block(controller, false) }

    final class Finder: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            var next: UIViewController? = self
            while let current = next {
                if let navigation = current as? UINavigationController { navigation.interactivePopGestureRecognizer?.delegate = PopGate.shared }
                next = current.parent
            }
        }
    }
}

@MainActor private final class PopGate: NSObject, UIGestureRecognizerDelegate {
    static let shared = PopGate()
    /// Kept by who asks, because a panel's head can come up before the header it replaces is gone.
    private var blockers: Set<ObjectIdentifier> = []

    func block(_ asker: AnyObject, _ blocked: Bool) {
        if blocked { blockers.insert(ObjectIdentifier(asker)) } else { blockers.remove(ObjectIdentifier(asker)) }
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard blockers.isEmpty, let navigation = recognizer.view?.next as? UINavigationController else { return false }
        // A drag down the margin scrolls the thread, so only a sideways swipe goes back.
        if let pan = recognizer as? UIPanGestureRecognizer {
            let velocity = pan.velocity(in: pan.view)
            guard abs(velocity.x) > abs(velocity.y) else { return false }
        }
        return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
    }
}
#endif
