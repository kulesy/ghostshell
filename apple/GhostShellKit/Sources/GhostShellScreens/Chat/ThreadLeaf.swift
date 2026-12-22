import SwiftUI

/// How a block is parted from the next one in a copy: a paragraph by a blank line, anything else by a line break.
enum LeafKind: Equatable {
    case paragraph, block, cell
}

extension View {
    /// Makes this text a block the thread's selection reaches. A Mac chat draws the highlight and takes the mouse itself, so a selection runs across
    /// blocks. Outside a chat, and on iOS, the system's own selection stays on a block that had it, which `native` says.
    func threadLeaf(_ text: AttributedString, kind: LeafKind = .block, spacing: CGFloat = 0, native: Bool = false) -> some View {
        #if os(macOS)
        modifier(ThreadLeafModifier(source: LeafSource(text), kind: kind, spacing: spacing, native: native))
        #else
        modifier(NativeLeafModifier(native: native))
        #endif
    }

    func threadLeaf(verbatim text: String, kind: LeafKind = .block, spacing: CGFloat = 0, native: Bool = false) -> some View {
        #if os(macOS)
        modifier(ThreadLeafModifier(source: LeafSource(verbatim: text), kind: kind, spacing: spacing, native: native))
        #else
        modifier(NativeLeafModifier(native: native))
        #endif
    }
}

#if os(macOS)
import AppKit
import GhostShellKit

private struct ThreadLeafModifier: ViewModifier {
    @Environment(\.threadSelection) private var selection
    @Environment(\.threadRow) private var row
    @Environment(\.threadClip) private var clip
    @Environment(\.linkHover) private var linkHover
    @State private var leaf = ThreadLeaf()
    @State private var overLink = false
    let source: LeafSource
    let kind: LeafKind
    let spacing: CGFloat
    let native: Bool

    func body(content: Content) -> some View {
        if let selection {
            // The text's layout comes up as a preference, so the highlight and the mouse use the lines SwiftUI really drew.
            content.backgroundPreferenceValue(Text.LayoutKey.self) { found in
                GeometryReader { geo in
                    let item = found.first
                    let _ = leaf.update(row: row, kind: kind, source: source, spacing: spacing, frame: geo.frame(in: ThreadSelection.space), clip: clip,
                                        layout: item?.layout, origin: item.map { geo[$0.origin] } ?? .zero)
                    ZStack(alignment: .topLeading) {
                        LeafHighlight(selection: selection, leaf: leaf, version: leaf.version)
                        LeafAnchor(selection: selection, leaf: leaf, version: leaf.version).frame(width: 0, height: 0)
                    }
                }
            }
            .onContinuousHover(coordinateSpace: ThreadSelection.space) { phase in
                var under: (link: URL?, badge: Int?) = (nil, nil)
                if case .active(let point) = phase { under = selection.hovered(at: point) }
                overLink = under.link != nil
                linkHover?.move(to: under.badge)
            }
            .pointerStyle(overLink ? .link : .horizontalText)
        } else if native {
            content.textSelection(.enabled)
        } else {
            content
        }
    }
}

/// The page's selection colour behind the selected characters of one leaf, drawn line by line.
private struct LeafHighlight: View {
    let selection: ThreadSelection
    let leaf: ThreadLeaf
    let version: Int

    var body: some View {
        if let span = selection.span(of: leaf), let geometry = leaf.geometry {
            Path { path in
                for rect in geometry.rects(from: span.lowerBound, to: span.upperBound, spacing: leaf.spacing) { path.addRect(rect) }
            }
            .fill(Color.ghost.selection)
            .allowsHitTesting(false)
        }
    }
}

/// Tells the thread's selection when a leaf is on screen and when it has gone, so the selection can keep a leaf's text after the lazy stack drops it.
private struct LeafAnchor: NSViewRepresentable {
    let selection: ThreadSelection
    let leaf: ThreadLeaf
    let version: Int

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.setAccessibilityElement(false)
        view.attach(selection, leaf)
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) { view.attach(selection, leaf) }

    static func dismantleNSView(_ view: AnchorView, coordinator: Coordinator) { view.detach() }
}

final class AnchorView: NSView {
    private var selection: ThreadSelection?
    private var leaf: ThreadLeaf?

    func attach(_ selection: ThreadSelection, _ leaf: ThreadLeaf) {
        self.selection = selection
        self.leaf = leaf
        selection.register(leaf)
    }

    func detach() {
        if let selection, let leaf { selection.retire(leaf) }
    }
}
#else
private struct NativeLeafModifier: ViewModifier {
    let native: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if native { content.textSelection(.enabled) } else { content }
    }
}
#endif
