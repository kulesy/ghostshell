import GhostShellKit
import SwiftUI

extension View {
    /// The page's header over a screen, in a Mac's toolbar band or as the chat's head on a phone, with the screen's one action as an ink button.
    /// With no `back` a phone's link goes to the sessions list. `backName` is what it reads out when that says more than `back`.
    func pageHeader(_ title: String, note: String? = nil, back: String? = nil, backName: String? = nil, goBack: @escaping () -> Void = {}, button: String? = nil, perform: @escaping () -> Void = {}) -> some View {
        #if os(macOS)
        navigationTitle(title)
            .toolbar(removing: .title)
            .toolbar { PageToolbar(title: title, note: note, back: back, goBack: goBack, button: button, perform: perform) }
            // The page's header is solid. Left to itself macOS paints it white over a screen that does not scroll and adds its own line over one that does.
            .toolbarBackground(Color.ghost.background, for: .windowToolbar)
            .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
            .safeAreaInset(edge: .top, spacing: 0) { Rule() }
        #else
        modifier(PhonePageHeader(title: title, note: note, back: back, backName: backName, goBack: goBack, button: button, perform: perform))
        #endif
    }
}

#if os(iOS)
/// `pageHeader` on a phone, with the action where the chat has its tools.
private struct PhonePageHeader: ViewModifier {
    @Environment(AppModel.self) private var model
    let title: String
    let note: String?
    let back: String?
    let backName: String?
    let goBack: () -> Void
    let button: String?
    let perform: () -> Void

    func body(content: Content) -> some View {
        let rem = GhostMetrics.current.rem
        // A sibling above the content, not an inset, so no row scrolls under the head.
        VStack(spacing: 0) {
            PhoneHeader(goBack: { if back == nil { model.navigator.clear() } else { goBack() } },
                        back: back ?? "Sessions", backName: backName, backAlways: back != nil) {
                HStack(alignment: .firstTextBaseline, spacing: 0.5 * rem) {
                    PhoneTitle(text: title, identifier: "page-title")
                    // The page's `.chips-total`.
                    if let note { Text(note).font(.geist(0.8125 * rem)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1) }
                }
            } tools: {
                if let button {
                    Button(button, action: perform)
                        .buttonStyle(.ghost(.primary, size: .compact, radius: pageButtonRadius, holdsLayout: true))
                        // The page's `.chat-tools .btn` reaches a little into the margin.
                        .padding(.trailing, -0.25 * rem)
                }
            }
            content
        }
        .navigationTitle(title)
    }
}
#endif

#if os(macOS)
/// The toolbar items of `pageHeader`. macOS 26 wraps each item in a glass capsule, which the page's header does not have.
private struct PageToolbar: ToolbarContent {
    let title: String
    let note: String?
    let back: String?
    let goBack: () -> Void
    let button: String?
    let perform: () -> Void

    private var heading: some View {
        HStack(spacing: 8) {
            if let back {
                // A toolbar draws a Label as its icon alone, and the page's back link has its words.
                Button(action: goBack) { HStack(spacing: 4) { Image(systemName: "chevron.left"); Text(back) } }.buttonStyle(.ghost(.ghost, size: .compact)).accessibilityLabel(back)
            }
            Text(title).font(.geist(16, weight: .semibold)).foregroundStyle(Color.ghost.foreground).lineLimit(1)
            // The page's `.chips-total`: a muted count beside the heading.
            if let note { Text(note).font(.geist(13)).foregroundStyle(Color.ghost.mutedForeground).lineLimit(1) }
        }
        .padding(.leading, 8)
    }

    private var action: some View {
        Button(button ?? "", action: perform).buttonStyle(.ghost(.primary, size: .compact))
    }

    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarItem(placement: .navigation) { heading }.sharedBackgroundVisibility(.hidden)
            // With the title removed nothing stretches between the two, so the action would sit beside the heading.
            ToolbarSpacer(.flexible)
            if button != nil { ToolbarItem(placement: .primaryAction) { action }.sharedBackgroundVisibility(.hidden) }
        }
        if #unavailable(macOS 26) {
            ToolbarItem(placement: .navigation) { heading }
            if button != nil { ToolbarItem(placement: .primaryAction) { action } }
        }
    }
}
#endif
