import AppKit
import Testing
@testable import RepriseApp

struct ZonePickerKeysTests {
    // Key codes indexed by digit.
    private static let ansi: [UInt16] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]
    private static let keypad: [UInt16] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
    private let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
    private let enter: UInt16 = 36, keypadEnter: UInt16 = 76, escape: UInt16 = 53

    private func press(
        _ codes: [UInt16], columns: Int = 6, rows: Int = 2
    ) throws -> [ZonePickerKeys.Result] {
        var keys = try #require(ZonePickerKeys(columns: columns, rows: rows))
        return codes.map { keys.key($0, modifiers: [], isRepeat: false) }
    }

    @Test func validatesGridSize() throws {
        for (columns, rows) in [(1, 1), (7, 1), (2, 0), (2, 3), (Int.max, Int.max)] {
            #expect(ZonePickerKeys(columns: columns, rows: rows) == nil)
        }
        for columns in 2...6 {
            for rows in 1...2 {
                let initial = try #require(ZonePickerKeys(columns: columns, rows: rows))
                #expect(initial.selected == nil)
            }
        }
    }

    @Test(arguments: [ansi, keypad])
    func mapsDigits(codes: [UInt16]) throws {
        for digit in 1...9 {
            #expect(try press([codes[digit]]) == [.preview(digit - 1)])
        }
        #expect(try press([codes[0]]) == [.clear])
        for digit in 0...2 {
            #expect(try press([codes[1], codes[digit]]) == [.preview(0), .preview(9 + digit)])
        }
    }

    @Test func invalidNumbersClearAndResetPrefix() throws {
        let d = Self.ansi
        for columns in [5, 6] {
            for invalid in (columns * 2 + 1)...19 {
                let input = [d[1], d[invalid % 10], enter, d[2]]
                #expect(try press(input, columns: columns) == [.preview(0), .clear, .ignored, .preview(1)])
            }
        }
        #expect(try press([d[2], d[1], d[1]]) == [.preview(1), .preview(0), .preview(10)])
        #expect(try press([d[1], d[0], enter], columns: 5) == [.preview(0), .preview(9), .confirm(9)])
        #expect(try press([d[1], d[1]], columns: 5) == [.preview(0), .clear])
        #expect(try press([d[1], d[2], d[3]]) == [.preview(0), .preview(11), .preview(2)])
    }

    @Test func singleDigitGridReplaces() throws {
        let d = Self.ansi
        #expect(try press([d[1], d[2], d[5]], columns: 4, rows: 1)
            == [.preview(0), .preview(1), .clear])
    }

    @Test func arrowsMoveAndWrap() throws {
        #expect(try press([right, left, down, right, up])
            == [.preview(0), .preview(5), .preview(11), .preview(6), .preview(0)])
        #expect(try press([down]) == [.preview(0)])
        #expect(try press([left]) == [.preview(11)])
        #expect(try press([up]) == [.preview(11)])
        #expect(try press([right, down], rows: 1) == [.preview(0), .preview(0)])
    }

    @Test func arrowsAndDeleteResetPrefix() throws {
        let d = Self.ansi
        #expect(try press([d[1], right, d[0]]) == [.preview(0), .preview(1), .clear])
        for delete: UInt16 in [51, 117] {
            #expect(try press([d[1], delete, d[2], delete, enter])
                == [.preview(0), .clear, .preview(1), .clear, .ignored])
        }
    }

    @Test func confirmsOnceWithSelection() throws {
        for code in [enter, keypadEnter] {
            #expect(try press([code, right, code, code, right, escape])
                == [.ignored, .preview(0), .confirm(0), .ignored, .ignored, .ignored])
        }
    }

    @Test func ignoredKeysNeverConfirmOrConsumeThePrefix() throws {
        var keys = try #require(ZonePickerKeys(columns: 6, rows: 2))
        let first = keys.key(Self.ansi[1], modifiers: [], isRepeat: false)
        let modified = keys.key(enter, modifiers: [.control, .option], isRepeat: false)
        let repeated = keys.key(enter, modifiers: [], isRepeat: true)
        #expect([first, modified, repeated] == [.preview(0), .ignored, .ignored])
        #expect(keys.selected == 0)
        let next = keys.key(Self.keypad[2], modifiers: .numericPad, isRepeat: false)
        let done = keys.key(keypadEnter, modifiers: .numericPad, isRepeat: false)
        let again = keys.key(enter, modifiers: [], isRepeat: false)
        #expect([next, done, again] == [.preview(11), .confirm(11), .ignored])
        #expect(keys.selected == nil)
    }

    @Test func escapeAlwaysCancelsOnce() throws {
        var keys = try #require(ZonePickerKeys(columns: 3, rows: 1))
        let selected = keys.key(right, modifiers: [], isRepeat: false)
        #expect(selected == .preview(0))
        let first = keys.key(escape, modifiers: [.command, .shift], isRepeat: true)
        let second = keys.key(escape, modifiers: [], isRepeat: false)
        let third = keys.key(right, modifiers: [], isRepeat: false)
        #expect(keys.selected == nil)
        #expect([first, second, third] == [.cancel, .ignored, .ignored])
    }

    @Test func filtersRepeatsModifiersAndUnknownKeys() throws {
        var keys = try #require(ZonePickerKeys(columns: 3, rows: 1))
        let blocked: [NSEvent.ModifierFlags] = [.command, .shift, .option, .control]
        for flags in blocked {
            let result = keys.key(right, modifiers: flags, isRepeat: false)
            #expect(result == .ignored)
        }
        let repeated = keys.key(right, modifiers: [], isRepeat: true)
        let unknown = keys.key(0, modifiers: [], isRepeat: false)
        #expect([repeated, unknown] == [.ignored, .ignored])
        #expect(keys.selected == nil)

        let allowed = keys.key(
            right, modifiers: [.capsLock, .function, .numericPad], isRepeat: false)
        #expect(allowed == .preview(0))
        #expect(keys.selected == 0)
    }
}
