import AppKit
import RepriseCore

/// Pure keyboard state machine for picking a zone in a small grid.
struct ZonePickerKeys {
    enum Result: Equatable {
        case ignored, preview(Int), clear, cancel, confirm(Int)
    }

    private static let digits: [UInt16: Int] = [
        // Physical ANSI row
        29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
        // Keypad
        82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9,
    ]

    private let columns: Int
    private let rows: Int
    private var selection: DialSelection<Int>
    private var acceptsUnits = false
    private var isFinished = false

    private var count: Int { columns * rows }
    var selected: Int? { selection.candidate }

    init?(columns: Int, rows: Int) {
        guard ZoneTemplate.columnRange.contains(columns), ZoneTemplate.rowRange.contains(rows) else { return nil }
        self.columns = columns
        self.rows = rows
        selection = DialSelection(actions: Array(0..<(columns * rows)))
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
        var row = current / columns
        var column = current % columns
        if vertical {
            row = (row + step + rows) % rows
        } else {
            column = (column + step + columns) % columns
        }
        return preview(row * columns + column)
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
