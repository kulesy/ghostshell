import SwiftUI

extension EnvironmentValues {
    /// The words selected inside the message being drawn, nil when none are. A message's menu quotes these in place of the whole message.
    @Entry var selectedWords: @MainActor () -> String? = { nil }
}

extension View {
    /// On the thread's scroll view: opens the thread's selection on a Mac chat. iPhone keeps the system's selection.
    func threadSelecting(position: Binding<ScrollPosition>) -> some View {
        #if os(macOS)
        modifier(ThreadScope(position: position))
        #else
        self
        #endif
    }

    /// On the thread's content: draws the highlight, takes the mouse and floats the Quote button.
    func threadContent() -> some View {
        #if os(macOS)
        modifier(ThreadContent())
        #else
        self
        #endif
    }

    /// On a box that scrolls its own text: text scrolled out of the box takes no press.
    func threadClipped() -> some View {
        #if os(macOS)
        modifier(ThreadClipped())
        #else
        self
        #endif
    }

    /// On each row: the number that keeps a message's blocks together when the selection is read per message.
    func threadRowIndex(_ index: Int) -> some View {
        #if os(macOS)
        modifier(ThreadRowIndex(index: index))
        #else
        self
        #endif
    }
}

#if os(macOS)
import GhostShellKit

private struct ThreadScope: ViewModifier {
    @Environment(ChatModel.self) private var model
    // Optional so a thread hosted without the app, as in the scroll tests, still draws.
    @Environment(AppModel.self) private var app: AppModel?
    @State private var selection = ThreadSelection()
    @Binding var position: ScrollPosition

    func body(content: Content) -> some View {
        content
            .environment(\.threadSelection, selection)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, new in selection.viewport = new }
            .onChange(of: model.earlierCount) { selection.clear() }
            .onAppear {
                selection.scrollTo = { y in position.scrollTo(y: y) }
                selection.onQuote = { [model, app] text in
                    ComposerStore.shared.addQuote(text, fromID: model.chat.sessionID, fromTitle: model.chat.session.title)
                    ComposerModel.of(model.chat) { [app] in await app?.refreshIndex() }.requestFocus()
                }
            }
    }
}

private struct ThreadContent: ViewModifier {
    @Environment(\.threadSelection) private var selection

    func body(content: Content) -> some View {
        if let selection {
            content
                .coordinateSpace(ThreadSelection.space)
                .overlay { ThreadMouseLayer(selection: selection) }
                .overlay(alignment: .topLeading) { QuoteFloat(selection: selection) }
        } else {
            content
        }
    }
}

private struct ThreadClipped: ViewModifier {
    @State private var clip = CGRect.infinite

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: ThreadSelection.space) } action: { clip = $0 }
            .environment(\.threadClip, clip)
    }
}

private struct ThreadRowIndex: ViewModifier {
    @Environment(\.threadSelection) private var selection
    let index: Int

    func body(content: Content) -> some View {
        content
            .environment(\.threadRow, index)
            .environment(\.selectedWords, { [weak selection] in selection?.text(inRow: index) })
    }
}

/// The page's Quote button, floated over the thread beside the selection and placed by the same rules.
private struct QuoteFloat: View {
    let selection: ThreadSelection
    @State private var size = CGSize.zero

    var body: some View {
        if let offer = selection.offer {
            let origin = QuoteRules.placeButton(first: offer.first, last: offer.last, view: offer.view, size: size)
            Button { selection.quote() } label: {
                HStack(spacing: 6) {
                    PageIcon(.quote)
                    Text("Quote")
                }
            }
            .buttonStyle(.ghost(.outline, size: .compact))
            .shadow(color: .black.opacity(0.1), radius: 6, y: 4)
            .help("Add to your message (\u{2318}')")
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .opacity(size == .zero ? 0 : 1)
            .offset(x: origin.x, y: origin.y)
            .onChange(of: origin, initial: true) { selection.buttonFrame = CGRect(origin: origin, size: size) }
            .onChange(of: size) { selection.buttonFrame = CGRect(origin: origin, size: size) }
        }
    }
}
#endif
