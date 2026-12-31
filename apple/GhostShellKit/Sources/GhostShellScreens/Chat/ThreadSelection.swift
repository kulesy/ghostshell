#if os(macOS)
import AppKit
import GhostShellKit
import SwiftUI

/// What one block of the thread's text holds, as the leaf needs it to copy, to find links and to cut out inline code's padding.
struct LeafSource: Equatable {
    struct Link: Equatable { var range: Range<Int>; var url: URL }

    var text: String
    var links: [Link] = []
    var skips: [Range<Int>] = []
    /// The width each badge gap holds back, which a badge's word changes without changing the text.
    var gaps: [CGFloat] = []
    /// The characters of the link each badge follows, in the order of `gaps`.
    var badged: [Range<Int>] = []

    init(verbatim text: String) { self.text = text }

    init(_ attributed: AttributedString) {
        text = String(attributed.characters)
        var at = 0
        // A link with inline code in it is several runs, and its badge follows all of them.
        var linkStart = 0
        for run in attributed.runs {
            let count = attributed[run.range].characters.count
            if let url = run.link {
                if links.last.map({ $0.range.upperBound != at || $0.url != url }) ?? true { linkStart = at }
                links.append(Link(range: at..<(at + count), url: url))
            }
            // Only inline code's padding and a badge's gap, which is not text on the page either, carry a kern.
            if run.kern != nil || run[BadgeGapKey.self] != nil { skips.append(at..<(at + count)) }
            if run[BadgeGapKey.self] != nil { gaps.append(run.kern ?? 0); badged.append(linkStart..<at) }
            at += count
        }
    }
}

/// One line of a leaf, in the leaf's own space: where it sits, which characters it holds and the x of the edge before each of them.
struct LeafLine {
    var rect: CGRect
    var start: Int
    var end: Int
    /// `end - start + 1` values, the last being where the line's text stops.
    var edges: [CGFloat]
}

/// Where each character of a leaf's text is, read from its `Text.Layout` and counted in Characters.
struct LeafGeometry {
    private(set) var lines: [LeafLine] = []
    private(set) var count: Int

    init(layout: Text.Layout, origin: CGPoint, text: String) {
        typealias Index = Text.Layout.CharacterIndex
        count = text.count
        var smallest: Index?
        var raw: [(bounds: CGRect, glyphs: [(ids: [Index], x0: CGFloat, x1: CGFloat)])] = []
        for line in layout {
            var glyphs: [(ids: [Index], x0: CGFloat, x1: CGFloat)] = []
            for run in line {
                for glyph in run {
                    let ids = glyph.characterIndices
                    guard let low = ids.min() else { continue }
                    let box = glyph.typographicBounds.rect
                    glyphs.append((ids, box.minX, box.maxX))
                    if let current = smallest { if low < current { smallest = low } } else { smallest = low }
                }
            }
            raw.append((line.typographicBounds.rect, glyphs))
        }
        guard let smallest else { return }
        // The layout counts either UTF-16 units or Characters, so a distance past the last Character tells which.
        let widest = raw.flatMap { $0.glyphs.flatMap { $0.ids } }.map { smallest.distance(to: $0) }.max() ?? 0
        let utf16 = widest > count - 1
        let table = SelectionRules.characterOffsets(of: text)
        func character(_ id: Index) -> Int {
            let distance = smallest.distance(to: id)
            return utf16 ? table[min(distance, table.count - 1)] : min(distance, count)
        }
        var spans: [[Int: (CGFloat, CGFloat)]] = []
        for entry in raw {
            var found: [Int: (CGFloat, CGFloat)] = [:]
            for glyph in entry.glyphs {
                let offsets = Array(Set(glyph.ids.map(character))).sorted()
                let width = (glyph.x1 - glyph.x0) / CGFloat(offsets.count)
                for (n, offset) in offsets.enumerated() {
                    let left = glyph.x0 + width * CGFloat(n)
                    if let old = found[offset] { found[offset] = (min(old.0, left), max(old.1, left + width)) } else { found[offset] = (left, left + width) }
                }
            }
            guard let first = found.keys.min() else { continue }
            lines.append(LeafLine(rect: entry.bounds.offsetBy(dx: origin.x, dy: origin.y), start: first, end: first, edges: []))
            spans.append(found)
        }
        for n in lines.indices {
            lines[n].end = n + 1 < lines.count ? max(lines[n + 1].start, lines[n].start) : count
            let found = spans[n]
            var edges: [CGFloat] = []
            var last = (found[lines[n].start]?.0 ?? 0) + origin.x
            for offset in lines[n].start..<lines[n].end {
                if let span = found[offset] { edges.append(span.0 + origin.x); last = span.1 + origin.x } else { edges.append(last) }
            }
            edges.append(found.values.map(\.1).max().map { $0 + origin.x } ?? last)
            lines[n].edges = edges
        }
    }

    private func lineContaining(y: CGFloat) -> LeafLine? { lines.last(where: { y >= $0.rect.minY }) ?? lines.first }

    /// The character under `point`, or the nearest one on its line, `0..<count`. A double click picks the word around it.
    func nearestCharacter(at point: CGPoint) -> Int {
        guard let line = lineContaining(y: point.y) else { return 0 }
        let last = max(count - 1, 0)
        guard let index = SelectionRules.characterIndex(edges: line.edges, at: point.x) else { return min(line.start, last) }
        return min(line.start + index, last)
    }

    /// The edge between characters nearest to `point`, `0...count`.
    func offset(at point: CGPoint) -> Int {
        guard let top = lines.first else { return 0 }
        if point.y < top.rect.minY { return 0 }
        guard let line = lineContaining(y: point.y) else { return 0 }
        let steps = line.edges.count - 1
        let step = (0..<steps).first { point.x < (line.edges[$0] + line.edges[$0 + 1]) / 2 } ?? steps
        return min(line.start + step, line.end)
    }

    /// The character under `point`, or nil beside the text.
    func character(at point: CGPoint) -> Int? {
        guard let line = lineContaining(y: point.y), point.y <= line.rect.maxY else { return nil }
        return (0..<(line.edges.count - 1)).first { point.x >= line.edges[$0] && point.x < line.edges[$0 + 1] }.map { line.start + $0 }
    }

    /// One box per line the characters `from..<to` touch, grown by half the line spacing each way so the lines of a block meet.
    func rects(from: Int, to: Int, spacing: CGFloat) -> [CGRect] {
        lines.compactMap { line in
            let low = max(from, line.start)
            let high = min(to, line.end)
            guard low < high else { return nil }
            let left = line.edges[low - line.start]
            return CGRect(x: left, y: line.rect.minY - spacing / 2, width: max(line.edges[high - line.start] - left, 0), height: line.rect.height + spacing)
        }
    }

    /// A zero-width box at the edge before `offset`. `trailing` takes the line that ends there, for the end of a selection.
    func caret(at offset: Int, trailing: Bool) -> CGRect? {
        guard let top = lines.first else { return nil }
        let line = (trailing ? lines.last(where: { $0.start < offset }) : lines.last(where: { $0.start <= offset })) ?? top
        let step = max(0, min(offset - line.start, line.edges.count - 1))
        return CGRect(x: line.edges[step], y: line.rect.minY, width: 0, height: line.rect.height)
    }
}

/// A block of the thread's text the selection can reach: a paragraph, a heading, a list item, a table cell, a code block or a bubble. It is kept after it
/// scrolls out of the lazy stack, so a selection can still be copied.
@MainActor
final class ThreadLeaf {
    var id = 0
    var row = 0
    var kind = LeafKind.block
    var source = LeafSource(verbatim: "")
    var count = 0
    var spacing: CGFloat = 0
    /// In the thread's space.
    var frame = CGRect.zero
    /// The part of `frame` a scroll box around the leaf shows, which is where a press can land.
    var clip = CGRect.infinite
    var live = false
    /// Changes whenever the text or its layout does, so a view drawing from this leaf knows to draw again.
    private(set) var version = 0
    private var layout: Text.Layout?
    private var origin = CGPoint.zero
    private var cached: LeafGeometry?
    private var stamp: LeafLayoutStamp?

    var geometry: LeafGeometry? {
        if cached == nil, let layout { cached = LeafGeometry(layout: layout, origin: origin, text: source.text) }
        return cached
    }

    func update(row: Int, kind: LeafKind, source: LeafSource, spacing: CGFloat, frame: CGRect, clip: CGRect, layout: Text.Layout?, origin: CGPoint) {
        self.row = row
        self.clip = clip
        self.kind = kind
        self.spacing = spacing
        self.frame = frame
        if source != self.source { self.source = source; count = source.text.count; cached = nil; version += 1 }
        // Text.Layout is not compared directly: a new layout of the same lines changes only with the text, a gap's width or the size.
        let next = LeafLayoutStamp(text: source.text, gaps: source.gaps, lines: layout?.count, size: frame.size, origin: origin)
        if next != stamp {
            stamp = next
            self.layout = layout
            self.origin = origin
            cached = nil
            version += 1
        }
    }

    /// Keeps the geometry, which a copy and the Quote button's place still need, and lets go of the layout.
    func retire(keeping: Bool) {
        live = false
        if keeping { _ = geometry }
        layout = nil
        stamp = nil
    }
}

/// Where a selection starts or ends: a leaf and a Character offset in it.
struct ThreadPosition: Equatable {
    var leaf: Int
    var offset: Int
}

/// The Quote button on offer: the selected words and where the selection's first and last lines are, in the thread's space.
struct QuoteOffer: Equatable {
    var text: String
    var first: CGRect
    var last: CGRect
    var view: CGRect
}

/// The text selected in one open chat's thread, across paragraphs, bubbles and tool output, as the page's selection runs across the transcript.
@MainActor @Observable
final class ThreadSelection {
    static let space = NamedCoordinateSpace.named("thread")
    /// How long a selection holds still before the button follows it, as on the page.
    private static let settle = Duration.milliseconds(150)

    private(set) var anchor: ThreadPosition?
    private(set) var focus: ThreadPosition?
    private(set) var offer: QuoteOffer?

    @ObservationIgnored private var leaves: [Int: ThreadLeaf] = [:]
    @ObservationIgnored private var lastID = 0
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored var dragging = false
    /// The part of the thread on show, in the thread's space.
    @ObservationIgnored var viewport = CGRect.zero
    /// Scrolls the thread to a top edge, in the thread's space.
    @ObservationIgnored var scrollTo: @MainActor (CGFloat) -> Void = { _ in }
    @ObservationIgnored var onQuote: @MainActor (String) -> Void = { _ in }
    @ObservationIgnored var openLink: @MainActor (URL) -> Void = { _ in }

    var hasSelection: Bool { anchor != nil && anchor != focus }

    // MARK: Leaves

    /// A leaf seen again after it was scrolled away takes back the id it had, so a selection through it still holds.
    func register(_ leaf: ThreadLeaf) {
        if leaf.id == 0 {
            let stale = leaves.values.filter { !$0.live && $0.row == leaf.row && $0.source.text == leaf.source.text }
                .min { distance($0.frame, leaf.frame) < distance($1.frame, leaf.frame) }
            if let stale { leaf.id = stale.id } else { lastID += 1; leaf.id = lastID }
        }
        leaves[leaf.id] = leaf
        leaf.live = true
    }

    /// A block that goes while nothing is selected is forgotten. One scrolled out of the lazy stack keeps its text for a selection through it.
    func retire(_ leaf: ThreadLeaf) {
        leaf.retire(keeping: anchor != nil)
        guard anchor != nil else { leaves[leaf.id] = nil; return }
        // Deferred, because a view being dismantled must not change what other views draw from, and a jump moves the viewport after its rows go.
        Task { [weak self] in self?.clearIfReplaced(leaf) }
    }

    /// A selected block that went while on screen is text that was replaced, such as a reply that finished, so its kept copy would be quoted twice.
    private func clearIfReplaced(_ leaf: ThreadLeaf) {
        guard !leaf.live, leaves[leaf.id] === leaf, span(of: leaf) != nil || anchor?.leaf == leaf.id || focus?.leaf == leaf.id,
              let shown = SelectionRules.visiblePart(of: leaf.frame, clippedBy: leaf.clip), shown.intersects(viewport) else { return }
        clear()
    }

    private func distance(_ a: CGRect, _ b: CGRect) -> CGFloat { abs(a.minX - b.minX) + abs(a.minY - b.minY) }

    /// What the leaf shows of itself, which a scroll box around it can cut short of its frame.
    private func visible(_ leaf: ThreadLeaf) -> CGRect { SelectionRules.visiblePart(of: leaf.frame, clippedBy: leaf.clip) ?? leaf.frame }

    private func before(_ a: ThreadLeaf, _ b: ThreadLeaf) -> Bool { SelectionRules.reads(a.row, visible(a), before: b.row, visible(b)) }

    private var ordered: [ThreadLeaf] { leaves.values.sorted { before($0, $1) } }

    // MARK: Reading the selection

    /// The first and last positions, in reading order.
    private var ends: (start: ThreadPosition, end: ThreadPosition)? {
        guard let anchor, let focus, let a = leaves[anchor.leaf], let f = leaves[focus.leaf] else { return nil }
        let flipped = a === f ? focus.offset < anchor.offset : before(f, a)
        return flipped ? (start: focus, end: anchor) : (start: anchor, end: focus)
    }

    /// The characters of `leaf` that are selected.
    func span(of leaf: ThreadLeaf) -> Range<Int>? {
        guard let (start, end) = ends, let first = leaves[start.leaf], let last = leaves[end.leaf], leaf.id != 0 else { return nil }
        if leaf.id != first.id, before(leaf, first) { return nil }
        if leaf.id != last.id, before(last, leaf) { return nil }
        let low = leaf.id == first.id ? start.offset : 0
        let high = leaf.id == last.id ? end.offset : leaf.count
        return low < high ? low..<high : nil
    }

    /// The selected words as the page would quote them. With `row`, only when the whole selection lies in that message.
    func text(inRow row: Int? = nil) -> String? {
        var pieces: [SelectionRules.Piece] = []
        var previous: ThreadLeaf?
        for leaf in ordered {
            guard let span = span(of: leaf) else { continue }
            if let row, leaf.row != row { return nil }
            let cells = leaf.kind == .cell && previous?.kind == .cell && previous?.row == leaf.row && abs((previous?.frame.minY ?? 0) - leaf.frame.minY) < 2
            let wide = leaf.kind == .paragraph ? 2 : 1
            pieces.append(.init(SelectionRules.slice(leaf.source.text, from: span.lowerBound, to: span.upperBound, skipping: leaf.source.skips), before: wide, after: wide, sameRow: cells))
            previous = leaf
        }
        let text = SelectionRules.text(pieces)
        return text.isEmpty ? nil : text
    }

    // MARK: Changing the selection

    private func set(anchor: ThreadPosition?, focus: ThreadPosition?) {
        self.anchor = anchor
        self.focus = focus
        changed()
    }

    private func changed() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            guard !Task.isCancelled else { return }
            self?.settleOffer()
        }
    }

    /// The button waits until the selection holds still and no drag is choosing it, then follows the selection's first and last lines.
    private func settleOffer() {
        guard !dragging, let (start, end) = ends, let text = text(),
              let first = leaves[start.leaf], let last = leaves[end.leaf],
              let from = first.geometry?.caret(at: start.offset, trailing: false), let to = last.geometry?.caret(at: end.offset, trailing: true) else {
            offer = nil
            return
        }
        offer = QuoteOffer(text: text, first: from.offsetBy(dx: first.frame.minX, dy: first.frame.minY), last: to.offsetBy(dx: last.frame.minX, dy: last.frame.minY), view: viewport)
    }

    func clear() {
        guard anchor != nil || offer != nil else { return }
        settling?.cancel()
        anchor = nil
        focus = nil
        offer = nil
        leaves = leaves.filter { $0.value.live }
    }

    /// A press on text: it starts a selection, or with shift pulls the end of the one there is.
    func press(at point: CGPoint, extend: Bool) {
        guard let position = position(at: point) else { return }
        offer = nil
        if extend, anchor != nil { set(anchor: anchor, focus: position) } else { set(anchor: position, focus: position) }
    }

    func selectWord(at point: CGPoint) {
        guard let (leaf, geometry, _) = target(at: point) else { return }
        let character = geometry.nearestCharacter(at: CGPoint(x: point.x - leaf.frame.minX, y: point.y - leaf.frame.minY))
        let word = SelectionRules.word(in: leaf.source.text, at: character)
        set(anchor: .init(leaf: leaf.id, offset: word.lowerBound), focus: .init(leaf: leaf.id, offset: word.upperBound))
    }

    func selectBlock(at point: CGPoint) {
        guard let position = position(at: point), let leaf = leaves[position.leaf] else { return }
        set(anchor: .init(leaf: leaf.id, offset: 0), focus: .init(leaf: leaf.id, offset: leaf.count))
    }

    func drag(to point: CGPoint) {
        guard let position = position(at: point), position != focus else { return }
        set(anchor: anchor, focus: position)
    }

    /// A press that moved nothing leaves no selection, as a click in a page does.
    func release() {
        dragging = false
        if hasSelection { changed() } else { clear() }
    }

    // MARK: Finding text

    /// The live leaf drawn at `point`.
    func leaf(at point: CGPoint) -> ThreadLeaf? { leaves.values.first { $0.live && $0.frame.intersection($0.clip).contains(point) } }

    /// The live leaf nearest `point` by what it shows, so a block scrolled out of the lazy stack or hidden by a scroll box is never picked.
    private func target(at point: CGPoint) -> (leaf: ThreadLeaf, geometry: LeafGeometry, visible: CGRect)? {
        let live = leaves.values.filter { $0.live && $0.geometry != nil }
        let rects = live.map { SelectionRules.visiblePart(of: $0.frame, clippedBy: $0.clip) ?? .null }
        guard let n = SelectionRules.nearest(rects, to: point), let geometry = live[n].geometry else { return nil }
        return (live[n], geometry, rects[n])
    }

    /// The leaf nearest `point`, and the edge in it the pointer is at, so a drag past the end of a block lands on the next one.
    private func position(at point: CGPoint) -> ThreadPosition? {
        guard let (leaf, geometry, shown) = target(at: point) else { return nil }
        let offset: Int
        if point.y < shown.minY { offset = 0 } else if point.y > shown.maxY { offset = leaf.count } else {
            offset = geometry.offset(at: CGPoint(x: point.x - leaf.frame.minX, y: point.y - leaf.frame.minY))
        }
        return ThreadPosition(leaf: leaf.id, offset: offset)
    }

    /// The link under `point`, if there is one.
    func link(at point: CGPoint) -> URL? { hovered(at: point).link }

    /// The link under `point`, and which of its block's badges follows it.
    func hovered(at point: CGPoint) -> (link: URL?, badge: Int?) {
        guard let leaf = leaf(at: point), let character = leaf.geometry?.character(at: CGPoint(x: point.x - leaf.frame.minX, y: point.y - leaf.frame.minY)) else { return (nil, nil) }
        return (leaf.source.links.first { $0.range.contains(character) }?.url, leaf.source.badged.firstIndex { $0.contains(character) })
    }

    // MARK: Using the selection

    /// Where the button sits, so a press on it is not taken for a press on the text beneath.
    @ObservationIgnored var buttonFrame = CGRect.zero

    func overButton(_ point: CGPoint) -> Bool { offer != nil && buttonFrame.contains(point) }

    /// Where each link badge drawn in the thread is, in the thread's space.
    @ObservationIgnored private var badgeFrames: [UUID: CGRect] = [:]

    func setBadge(_ id: UUID, _ frame: CGRect?) { badgeFrames[id] = frame }

    /// A press on a badge is the badge's, not the text's.
    func overBadge(_ point: CGPoint) -> Bool { badgeFrames.values.contains { $0.contains(point) } }

    func copy() {
        guard let text = text() else { return }
        ChatLinks.copy(text)
    }

    /// Sends the selection to the composer as a quote and clears it.
    func quote() {
        guard let text = text() else { return }
        onQuote(text)
        clear()
    }
}

extension EnvironmentValues {
    /// The selection of the thread this view is drawn in, nil outside a thread, where the system's own selection stays.
    @Entry var threadSelection: ThreadSelection?
    /// The index of the row being drawn, which keeps a message's blocks together when the selection is read per message.
    @Entry var threadRow = 0
    /// Where the scroll box around this view sits in the thread's space, so text scrolled out of the box takes no press.
    @Entry var threadClip = CGRect.infinite
}
#endif
