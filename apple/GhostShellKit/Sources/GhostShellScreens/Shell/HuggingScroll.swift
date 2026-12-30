import SwiftUI

/// A vertical scroll as tall as its content, held between `minHeight` and `maxHeight`, that scrolls past the top. A stack can squeeze it down to
/// `minHeight`, where `fixedSize` would hold it at its full height. An edge in `fades` that has more to scroll to fades out, as the page's `.ask-body` does.
struct HuggingScroll<Content: View>: View {
    var minHeight: CGFloat = 0
    let maxHeight: CGFloat
    /// Where the scroll rests when its content is taller than the cap; the page's held messages rest at the foot.
    var anchor: UnitPoint?
    var fades: Edge.Set = []
    /// A foot fade of this height, drawn whole while anything is below, for a box where one hidden line must show. Without it the fade builds up.
    var foot: CGFloat?
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat = 0
    @State private var edges = Edges()
    @State private var position = ScrollPosition()

    private struct Edges: Equatable {
        var above: CGFloat = 0
        var below: CGFloat = 0
        var height: CGFloat = 0
    }

    var body: some View {
        let scroll = ScrollView(.vertical) {
            // Read inside the scroll, which offers unlimited height, so the frame set from it never changes it.
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(anchor)
        .scrollPosition($position)
        // The height is set after layout, so the default anchor alone leaves a capped scroll mid-way; the page scrolls to the foot when the content changes.
        .onChange(of: [contentHeight, maxHeight]) { if anchor == .bottom { position.scrollTo(edge: .bottom) } }
        .frame(minHeight: min(contentHeight, minHeight, maxHeight), maxHeight: min(contentHeight, maxHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        if !fades.isEmpty {
            scroll
                .onScrollGeometryChange(for: Edges.self) { geometry in
                    Edges(above: max(0, geometry.visibleRect.minY).rounded(), below: max(0, geometry.contentSize.height - geometry.visibleRect.maxY).rounded(),
                          height: geometry.containerSize.height)
                } action: { _, new in edges = new }
                .mask { fadeMask }
        } else {
            scroll
        }
    }

    private func footHeight(reach: CGFloat) -> CGFloat {
        guard fades.contains(.bottom) else { return 0 }
        if let foot { return edges.below > 0 ? foot : 0 }
        return reach * min(1, edges.below / (4 * GhostMetrics.current.rem))
    }

    /// The page fades the last 12% of the box, at most 2.5rem, building up over the first 4rem of scrolling away from an edge.
    private var fadeMask: some View {
        let rem = GhostMetrics.current.rem
        let reach = min(0.12 * edges.height, 2.5 * rem)
        return VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: fades.contains(.top) ? reach * min(1, edges.above / (4 * rem)) : 0)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: footHeight(reach: reach))
        }
    }
}
