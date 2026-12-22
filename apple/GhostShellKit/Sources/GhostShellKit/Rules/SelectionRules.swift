import CoreGraphics
import Foundation

/// How text selected across the thread's blocks is cut, joined and cleaned for a quote or a copy. Every offset counts Characters, so an emoji is one.
public enum SelectionRules {
    /// The selected part of one block, with the line breaks the browser's `innerText` puts around that kind of block: 2 either side of a paragraph, 1
    /// around a heading, a list item or a code block. `sameRow` joins a table cell to the cell before it with a tab.
    public struct Piece: Equatable, Sendable {
        public var text: String
        public var before: Int
        public var after: Int
        public var sameRow: Bool

        public init(_ text: String, before: Int = 1, after: Int = 1, sameRow: Bool = false) {
            (self.text, self.before, self.after, self.sameRow) = (text, before, after, sameRow)
        }
    }

    /// The pieces as the page's quote would hold them: two blocks are parted by the larger of what the first wants after it and the second before it.
    public static func text(_ pieces: [Piece]) -> String {
        var out = ""
        var previous: Piece?
        for piece in pieces where !piece.text.isEmpty {
            if let previous {
                out += piece.sameRow ? "\t" : String(repeating: "\n", count: max(previous.after, piece.before, 1))
            }
            out += piece.text
            previous = piece
        }
        return QuoteRules.clean(out)
    }

    /// Characters `from..<to` of `text` without those inside `skipping`, which is where inline code's padding sits.
    public static func slice(_ text: String, from: Int, to: Int, skipping: [Range<Int>] = []) -> String {
        let characters = Array(text)
        let low = max(0, min(from, characters.count))
        let high = max(low, min(to, characters.count))
        var out = ""
        for n in low..<high where !skipping.contains(where: { $0.contains(n) }) { out.append(characters[n]) }
        return out
    }

    /// For each UTF-16 offset of `text`, the offset of the Character it falls in, and one entry more for the end.
    public static func characterOffsets(of text: String) -> [Int] {
        var out: [Int] = []
        for (n, character) in text.enumerated() { out.append(contentsOf: repeatElement(n, count: character.utf16.count)) }
        out.append(text.count)
        return out
    }

    /// The part of a block's `frame` that its enclosing scroll box shows, or nil when the box hides all of it.
    public static func visiblePart(of frame: CGRect, clippedBy clip: CGRect) -> CGRect? {
        let part = frame.intersection(clip)
        return part.isNull ? nil : part
    }

    /// The index of the rect nearest `point`, zero away when the point is inside it. A null rect, which is a block with nothing showing, is skipped.
    public static func nearest(_ rects: [CGRect], to point: CGPoint) -> Int? {
        var best: (index: Int, gap: CGFloat)?
        for (n, rect) in rects.enumerated() where !rect.isNull {
            let gap = hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
            if best == nil || gap < best!.gap { best = (n, gap) }
        }
        return best?.index
    }

    /// Whether the block at `a` in message `rowA` reads before the one at `b`: by message, then top, then left.
    public static func reads(_ rowA: Int, _ a: CGRect, before rowB: Int, _ b: CGRect) -> Bool {
        (rowA, a.minY, a.minX) < (rowB, b.minY, b.minX)
    }

    /// The character a pointer at `x` is on, given the `count + 1` edges of a line's characters. Left of the line it is the first and past its end the
    /// last, as a browser picks the word under a double click. Nil when the line holds no character.
    public static func characterIndex(edges: [CGFloat], at x: CGFloat) -> Int? {
        let count = edges.count - 1
        guard count > 0 else { return nil }
        return (0..<count).first { x < edges[$0 + 1] } ?? count - 1
    }

    /// The word, the run of spaces or the one mark at `offset`, as a double click picks it.
    public static func word(in text: String, at offset: Int) -> Range<Int> {
        let characters = Array(text)
        guard !characters.isEmpty else { return 0..<0 }
        func kind(_ character: Character) -> Int { character.isLetter || character.isNumber || character == "_" ? 0 : (character.isWhitespace ? 1 : 2) }
        let at = max(0, min(offset, characters.count - 1))
        let wanted = kind(characters[at])
        if wanted == 2 { return at..<(at + 1) }
        var low = at
        var high = at + 1
        while low > 0, kind(characters[low - 1]) == wanted { low -= 1 }
        while high < characters.count, kind(characters[high]) == wanted { high += 1 }
        return low..<high
    }
}

/// What a leaf's stored layout was made from. Two stamps differing means the layout is replaced, so a badge whose word changes width, which moves the
/// words after it and nothing else, cannot leave the old line breaks behind.
public struct LeafLayoutStamp: Equatable, Sendable {
    public var text: String
    /// The width the line holds back for each badge, in order.
    public var gaps: [CGFloat]
    public var lines: Int?
    public var size: CGSize
    public var origin: CGPoint

    public init(text: String, gaps: [CGFloat], lines: Int?, size: CGSize, origin: CGPoint) {
        self.text = text
        self.gaps = gaps
        self.lines = lines
        self.size = size
        self.origin = origin
    }
}
