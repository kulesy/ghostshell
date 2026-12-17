import Foundation

/// The page's `.sub-lines` grid (`public/group.css`): `repeat(auto-fill, minmax(min(100%, 18rem), 1fr))`, where a card that is open or has its reply box open takes the whole row.
public enum CardGridRules {
    /// Where one card sits: its row, its first column and how many columns it spans.
    public struct Cell: Equatable, Sendable {
        public var row: Int, column: Int, span: Int
    }

    /// The columns that fit `width`, as `auto-fill` counts them: as many minimums and gaps as fit, and one when the width is under the minimum.
    public static func columns(width: Double, minimum: Double, gap: Double) -> Int {
        guard width > 0 else { return 1 }
        return max(1, Int(((width + gap) / (min(width, minimum) + gap)).rounded(.down)))
    }

    /// Each card's cell, in source order with no dense packing: a full row card starts a new row and the card after it does too, so a row can be left short.
    public static func cells(full: [Bool], columns: Int) -> [Cell] {
        let count = max(1, columns)
        var row = 0, column = 0
        return full.map { whole in
            if whole {
                if column > 0 { row += 1 }
                defer { row += 1; column = 0 }
                return Cell(row: row, column: 0, span: count)
            }
            defer { column += 1; if column == count { row += 1; column = 0 } }
            return Cell(row: row, column: column, span: 1)
        }
    }

    /// One column's width when `columns` share `width` with `gap` between them.
    public static func columnWidth(width: Double, columns: Int, gap: Double) -> Double {
        (width - gap * Double(columns - 1)) / Double(columns)
    }
}
