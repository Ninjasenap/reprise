import AppKit
import RepriseCore

/// Pure keyboard state machine for picking a zone in a small, possibly uneven grid.
struct ZonePickerKeys {
    enum Result: Equatable {
        case ignored, preview(Int), clear, cancel, confirm(Int)
    }

    private struct Cell {
        let column: Int
        /// Vertical interval in percent, measured from the top.
        let top: Int
        let bottom: Int

        /// Lowest is best: greatest overlap, then closest center (doubled to stay integral), then uppermost.
        func rank(from origin: Cell) -> (Int, Int, Int) {
            let overlap = min(bottom, origin.bottom) - max(top, origin.top)
            return (-overlap, abs(top + bottom - origin.top - origin.bottom), top)
        }
    }

    private static let digits: [UInt16: Int] = [
        // Physical ANSI row
        29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
        // Keypad
        82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9,
    ]

    /// Zone positions in row-major order, without entries for gaps.
    private let cells: [Cell]
    private let columnCount: Int
    private var selection: DialSelection<Int>
    private var acceptsUnits = false
    private var isFinished = false

    private var count: Int { cells.count }
    var selected: Int? { selection.candidate }

    /// Creates a picker for a legacy uniform grid.
    init?(columns: Int, rows: Int) {
        guard ZoneTemplate.columnRange.contains(columns), ZoneTemplate.rowRange.contains(rows) else { return nil }
        let heights = Array(repeating: 100 / rows, count: rows)
        self.init(columnIndices: (0..<rows).flatMap { _ in 0..<columns },
                  heights: Array(repeating: heights, count: columns))
    }

    /// Creates a picker for any template, including independent column splits.
    init?(template: ZoneTemplate) {
        let columnIndices = template.columnIndices
        guard (1...ZoneTemplate.maximumZones).contains(columnIndices.count) else { return nil }
        self.init(columnIndices: columnIndices, heights: template.heights)
    }

    private init(columnIndices: [Int], heights: [[Int]]) {
        columnCount = heights.count
        // Zones are listed level by level, so the nth occurrence of a column is its nth row.
        var depths: [Int: Int] = [:]
        cells = columnIndices.map { column -> Cell in
            let row = depths[column, default: 0]
            depths[column] = row + 1
            let top = heights[column].prefix(row).reduce(0, +)
            return Cell(column: column, top: top, bottom: top + heights[column][row])
        }
        selection = DialSelection(actions: Array(columnIndices.indices))
    }

    mutating func key(_ code: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool) -> Result {
        guard !isFinished else { return .ignored }

        // Escape wins regardless of modifiers and repeats.
        if code == 53 {
            isFinished = true
            acceptsUnits = false
            selection.cancel()
            return .cancel
        }

        let unexpected = modifiers
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .function, .numericPad])
        guard !isRepeat, unexpected.isEmpty else { return .ignored }

        if let digit = Self.digits[code] { return enter(digit) }

        switch code {
        case 123: return move(-1, vertical: false)
        case 124: return move(1, vertical: false)
        case 125: return move(1, vertical: true)
        case 126: return move(-1, vertical: true)
        case 51, 117: return clear()
        case 36, 76: return confirm()
        default: return .ignored
        }
    }

    private mutating func enter(_ digit: Int) -> Result {
        // Only a freshly typed 1 can start 10, 11 or 12. An invalid pair
        // clears the preview instead of silently selecting its last digit.
        let number = acceptsUnits ? 10 + digit : digit
        guard (1...count).contains(number) else { return clear() }
        acceptsUnits = count >= 10 && number == 1
        return preview(number - 1)
    }

    private mutating func move(_ step: Int, vertical: Bool) -> Result {
        acceptsUnits = false
        guard let current = selected else {
            return preview(step > 0 ? 0 : count - 1)
        }
        let origin = cells[current]
        let column = vertical ? origin.column : (origin.column + step + columnCount) % columnCount
        // Row-major order keeps each column sorted top to bottom.
        let line = cells.indices.filter { cells[$0].column == column }
        if vertical {
            guard let position = line.firstIndex(of: current) else { return .ignored }
            return preview(line[(position + step + line.count) % line.count])
        }
        guard let target = line.min(by: {
            cells[$0].rank(from: origin) < cells[$1].rank(from: origin)
        }) else { return .ignored }
        return preview(target)
    }

    private mutating func preview(_ index: Int) -> Result {
        selection.highlight(index)
        return .preview(index)
    }

    private mutating func clear() -> Result {
        acceptsUnits = false
        selection.highlight(nil)
        return .clear
    }

    private mutating func confirm() -> Result {
        // confirm() consumes even when empty, so check first.
        guard selected != nil, let index = selection.confirm() else { return .ignored }
        acceptsUnits = false
        isFinished = true
        return .confirm(index)
    }
}
