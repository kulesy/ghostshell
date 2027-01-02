import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// A place in the sidebar list that takes a drop. An iPhone's list keeps its rows' own targets from hearing a drag, so there a place tells the layer
/// over the list where it is instead (https://github.com/kulesy/ghostshell/issues/593).
struct ListPlace: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    let place: String
    let over: @MainActor (CGPoint) -> DragOver?
    #if os(iOS)
    @State private var zone = DropZone()
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content.onDrop(of: [.json], delegate: SidebarDrop(organise: organise, place: place, over: over))
        #else
        // Each drawing hands over the row and height it has now.
        zone.over = over
        return content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { zone.frame = $0 }
            .onAppear { organise.dropZones[place] = zone }
            // A reused cell can be drawn before the old one goes.
            .onDisappear { if organise.dropZones[place] === zone { organise.dropZones[place] = nil } }
            .background(ListFinder(scroller: organise.scroller))
        #endif
    }
}

#if os(iOS)
/// Where a row or heading is on the screen, and what a drop at a point in it would do.
final class DropZone {
    var frame = CGRect.zero
    var over: @MainActor (CGPoint) -> DragOver? = { _ in nil }
}

extension OrganiseModel {
    /// The drop for the row or heading under a point on the screen, once the hint of the one the finger left is cleared. Between them it takes nothing.
    func listDrop(at point: CGPoint) -> SidebarDrop {
        let found = dropZones.first { $0.value.frame.contains(point) }
        if let last = overPlace, last != found?.key { leave(last) }
        let target = (found?.value).flatMap { $0.over(CGPoint(x: point.x - $0.frame.minX, y: point.y - $0.frame.minY)) }
        return SidebarDrop(organise: self, place: found?.key ?? "list") { _ in target }
    }
}

/// Takes the list's drops while something is carried, and is not there otherwise, so taps and scrolling reach the list.
struct ListDropLayer: ViewModifier {
    @Environment(OrganiseModel.self) private var organise
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .overlay {
                if organise.dragging {
                    Color.clear.contentShape(Rectangle()).onDrop(of: [.json], delegate: ListDrop(organise: organise, frame: frame))
                }
            }
    }
}

private struct ListDrop: DropDelegate {
    let organise: OrganiseModel
    /// The layer's place on the screen.
    let frame: CGRect

    private func point(_ info: DropInfo) -> CGPoint { CGPoint(x: frame.minX + info.location.x, y: frame.minY + info.location.y) }

    private func drop(_ info: DropInfo) -> SidebarDrop { organise.listDrop(at: point(info)) }

    func validateDrop(info: DropInfo) -> Bool { SidebarDrop(organise: organise, place: "list") { _ in nil }.validateDrop(info: info) }

    func dropEntered(info: DropInfo) { drop(info).dropEntered(info: info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        scroll(info)
        return drop(info).dropUpdated(info: info)
    }

    func dropExited(info: DropInfo) {
        organise.scroller.stop()
        if let last = organise.overPlace, organise.dropZones[last] != nil { organise.leave(last) }
    }

    func performDrop(info: DropInfo) -> Bool {
        organise.scroller.stop()
        return drop(info).performDrop(info: info)
    }

    /// The layer has the drag, so the list no longer scrolls for a finger near its top or bottom.
    private func scroll(_ info: DropInfo) {
        let edge: CGFloat = 60
        let step: CGFloat = info.location.y < edge ? -6 : info.location.y > frame.height - edge ? 6 : 0
        let point = point(info)
        organise.scroller.run(step) { [organise] in
            // A still finger sends no word while rows pass under it.
            let drop = organise.listDrop(at: point)
            organise.hover(drop.over(point), at: drop.place)
        }
    }
}

/// Scrolls the list a step at a time while a carried drag rests near its edge.
@MainActor final class DragScroller {
    /// The list's own scroll view, which a probe in its rows finds.
    weak var list: UIScrollView?
    private var step: CGFloat = 0
    private var moved: (@MainActor () -> Void)?
    private var task: Task<Void, Never>?

    /// A step of 0 stops it. `moved` runs after each step that scrolled.
    func run(_ step: CGFloat, moved: @escaping @MainActor () -> Void) {
        guard step != 0, let list else { return stop() }
        self.step = step
        self.moved = moved
        guard task == nil else { return }
        LiveMotion.dragLog?("scroll \(Int(step)) from \(Int(list.contentOffset.y))")
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.nudge()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    func stop() {
        if task != nil, let list { LiveMotion.dragLog?("scrolled to \(Int(list.contentOffset.y))") }
        task?.cancel()
        task = nil
        moved = nil
    }

    private func nudge() {
        guard let list else { return }
        let top = -list.adjustedContentInset.top
        let bottom = max(top, list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height)
        let y = min(bottom, max(top, list.contentOffset.y + step))
        guard y != list.contentOffset.y else { return }
        list.contentOffset.y = y
        moved?()
    }
}

/// Finds the list a row is in.
private struct ListFinder: UIViewRepresentable {
    let scroller: DragScroller

    func makeUIView(context: Context) -> ListFinderView { ListFinderView(scroller: scroller) }
    func updateUIView(_ view: ListFinderView, context: Context) {}
}

private final class ListFinderView: UIView {
    private let scroller: DragScroller

    init(scroller: DragScroller) {
        self.scroller = scroller
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        var view = superview
        while let up = view, !(up is UICollectionView) { view = up.superview }
        if let list = view as? UICollectionView { scroller.list = list }
    }
}
#endif
