import SwiftUI

/// A vertical scroll as tall as its content, held between `minHeight` and `maxHeight`, that scrolls past the top. A stack can squeeze it down to
/// `minHeight`, where `fixedSize` would hold it at its full height. With `fades` an edge that has more to scroll to fades out, as the page's `.ask-body` does.
struct HuggingScroll<Content: View>: View {
    var minHeight: CGFloat = 0
    let maxHeight: CGFloat
    /// Rests at the foot when the content is taller than the cap, as the page's held messages do.
    var atFoot = false
    var fades = false
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat = 0
    @State private var edges = Edges()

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
        .frame(minHeight: min(contentHeight, minHeight, maxHeight), maxHeight: min(contentHeight, maxHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        if fades {
            scroll
                .onScrollGeometryChange(for: Edges.self) { geometry in
                    Edges(above: max(0, geometry.visibleRect.minY).rounded(), below: max(0, geometry.contentSize.height - geometry.visibleRect.maxY).rounded(),
                          height: geometry.containerSize.height)
                } action: { _, new in edges = new }
                .mask { fadeMask }
        } else if atFoot {
            scroll.modifier(FootRest())
        } else {
            scroll
        }
    }

    /// The page fades the last 12% of the box, at most 2.5rem, building up over the first 4rem of scrolling away from an edge.
    private var fadeMask: some View {
        let rem = GhostMetrics.current.rem
        let reach = min(0.12 * edges.height, 2.5 * rem)
        return VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: reach * min(1, edges.above / (4 * rem)))
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: reach * min(1, edges.below / (4 * rem)))
        }
    }
}

/// Scrolls to the foot each time the content or the box changes height. An anchor alone settles before the cap does, which left the last card cut off.
private struct FootRest: ViewModifier {
    private struct Heights: Equatable {
        let content: CGFloat
        let box: CGFloat
    }

    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: Heights.self) { Heights(content: $0.contentSize.height, box: $0.containerSize.height) } action: { _, new in
                if new.content > new.box { position.scrollTo(edge: .bottom) }
            }
    }
}
