import CoreGraphics
import Foundation
import RepriseCore
import Testing

struct ZoneTemplateTests {
    private let screen = CGRect(x: -1222.75, y: -610.25, width: 1141.5, height: 763.5)
    private let original = CGRect(x: -820, y: -20, width: 420, height: 300)

    private func roundTrip(_ template: ZoneTemplate) throws -> ZoneTemplate {
        try JSONDecoder().decode(ZoneTemplate.self, from: JSONEncoder().encode(template))
    }

    @Test func parsesSlashAndCommaWidths() {
        let accepted: [(String, [Int])] = [
            ("26/37/37", [26, 37, 37]),
            ("26,37,37", [26, 37, 37]),
            ("26 / 37 / 37", [26, 37, 37]),
            ("26, 37, 37", [26, 37, 37]),
            ("26  /37/  37", [26, 37, 37]),
            ("10/90", [10, 90]),
            ("10,10,10,10,10,50", [10, 10, 10, 10, 10, 50])
        ]
        for (raw, widths) in accepted {
            #expect(ZoneTemplate.parseWidths(raw) == widths, "\(raw)")
        }
    }

    @Test func rejectsMalformedWidths() {
        let malformed = [
            // Separators and empty segments
            "", " ", "/", ",", "26/37,37", "26 37 37", "26//74", "/50/50", "50/50/", "50/ /50",
            // Whitespace and control characters
            " 50/50", "50/50 ", "50\t/50", "50/\t50", "50/50\n", "50\r\n/50", "50/5\u{0}0", "5 0/50",
            "50\u{A0}/50",
            // Number format
            "050/50", "50/050", "+50/50", "50/-50", "50%/50%", "50.0/50", "5e1/50", "0x32/50", "a/b",
            "\u{0665}\u{0660}/50", "\u{FF15}\u{FF10}/50", "50/\u{301}50", "50/50\u{301}",
            // Overflow
            "99999999999999999999999999/50", "18446744073709551666/50",
            // Geometry
            "100", "0/100", "9/91", "50/49", "50/51", "10/10/10/10/10/10/40"
        ]
        for raw in malformed {
            #expect(ZoneTemplate.parseWidths(raw) == nil, "\(raw.debugDescription)")
        }
    }

    @Test func parsedWidthsGiveExactNamedGeometry() throws {
        let widths = try #require(ZoneTemplate.parseWidths("26, 37, 37"))
        let name = widths.map(String.init).joined(separator: "/")
        let grid = try ZoneTemplate(name: name, widths: widths, rows: 1)
        #expect(grid.name == "26/37/37")
        #expect(grid.presetLayout == nil)
        #expect(grid.frames(in: CGRect(x: 0, y: 0, width: 5120, height: 1440)) == [
            CGRect(x: 0, y: 0, width: 1331, height: 1440),
            CGRect(x: 1331, y: 0, width: 1895, height: 1440),
            CGRect(x: 3226, y: 0, width: 1894, height: 1440)
        ])
        #expect(try roundTrip(grid) == grid)
    }

    @Test func validatesVisibleNamesAndTrimsWhitespace() throws {
        let name = String(repeating: "e\u{301}", count: 32)
        let grid = try ZoneTemplate(name: "  " + name + " ", widths: [10, 90], rows: 1)
        #expect(grid.name == name)
        #expect(try roundTrip(grid) == grid)
        let limit = String(repeating: "🌊", count: 32)
        #expect(try ZoneTemplate(name: limit, widths: [50, 50], rows: 1).name == limit)
        let heavy = String(repeating: "a\u{301}\u{301}", count: 26)
        for label in ["", "  ", "\u{301}", "A\nB", "A\tB", "\u{200B}", "A\u{202E}B", name + "a", heavy] {
            #expect(throws: ZoneTemplate.Failure.invalidName) {
                try ZoneTemplate(name: label, widths: [10, 90], rows: 1)
            }
        }
    }

    @Test func rejectsInvalidSizesWithoutIntegerOverflow() {
        for percentages in [[], [100], [10, 10, 10, 10, 10, 10, 40], [9, 91], [50, 49], [51, 50],
                            [Int.max, Int.max], [Int.min, 90]] {
            #expect(throws: ZoneTemplate.Failure.invalidWidths) {
                try ZoneTemplate(name: "Test", widths: percentages, rows: 1)
            }
        }
        for rows in [-1, 0, 3, Int.max] {
            #expect(throws: ZoneTemplate.Failure.invalidRows) {
                try ZoneTemplate(name: "Test", widths: [50, 50], rows: rows)
            }
        }
    }

    @Test func decodingRechecksConstraintsIncludingPresetIdentity() throws {
        for raw in [
            #"{"name":" ","widths":[50,50],"rows":1}"#,
            #"{"name":"A","widths":[5,95],"rows":1}"#,
            #"{"name":"A","widths":[50,50],"rows":3}"#,
            #"{"name":"Tredjedelar","widths":[30,40,30],"rows":1,"presetLayout":"thirds"}"#,
            #"{"name":"Fake","widths":[50,50],"rows":1,"presetLayout":"halves"}"#
        ] {
            #expect(throws: (any Error).self) { try JSONDecoder().decode(ZoneTemplate.self, from: Data(raw.utf8)) }
        }
        for layout in ZoneLayout.allCases {
            let preset = ZoneTemplate.preset(layout)
            #expect(try roundTrip(preset) == preset)
            #expect(preset.presetLayout == layout)
            #expect(preset.frames(in: screen) == layout.frames(in: screen))
        }
    }

    @Test func thirdsStayExactAndCustomPercentagesStayLiteral() throws {
        let frame = CGRect(x: -1000, y: 1, width: 1000, height: 720)
        let preset = try roundTrip(.preset(.thirds))
        let custom = try ZoneTemplate(name: preset.name, widths: [33, 34, 33], rows: 1)
        #expect(preset.frames(in: frame).map(\.width) == [333, 334, 333])
        #expect(custom.frames(in: frame).map(\.width) == [330, 340, 330])
        #expect(preset != custom)
        #expect(try roundTrip(custom).presetLayout == nil)
    }

    @Test func fractionalNegativeDisplayProducesUpperRowFirst() throws {
        let template = try ZoneTemplate(name: "Grid", widths: [10, 20, 30, 40], rows: 2)
        let frames = template.frames(in: screen)
        try #require(frames.count == 8)
        #expect(frames.prefix(4).map(\.width) == [114, 228, 343, 456.5])
        #expect(frames.prefix(4).allSatisfy { $0.maxY == screen.maxY && $0.minY == screen.midY })
        #expect(frames.suffix(4).allSatisfy { $0.minY == screen.minY && $0.maxY == screen.midY })
        for (index, rect) in frames.enumerated() {
            #expect(rect.height == screen.height / 2)
            if index % 4 == 0 { #expect(rect.minX == screen.minX) }
            else { #expect(rect.minX == frames[index - 1].maxX) }
            if index % 4 == 3 { #expect(rect.maxX == screen.maxX) }
            let point = CGPoint(x: rect.minX, y: rect.minY)
            #expect(template.target(at: point, in: screen) == rect)
            #expect(frames.filter { $0.contains(point) }.count == 1)
        }
        for outside in [CGPoint(x: screen.maxX, y: screen.midY), CGPoint(x: screen.midX, y: screen.maxY),
                        CGPoint(x: screen.minX - 1, y: screen.midY), CGPoint(x: CGFloat.nan, y: 0)] {
            #expect(template.target(at: outside, in: screen) == nil)
        }
    }

    @Test func maximumGridAndUnusableDisplays() throws {
        let grid = try ZoneTemplate(name: "Six", widths: [10, 10, 10, 10, 10, 50], rows: 2)
        #expect(grid.frames(in: screen).count == 12)
        for frame in [CGRect.null, .zero, .infinite, CGRect(x: 0, y: 0, width: 6, height: 2),
                      CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 2)] {
            #expect(grid.frames(in: frame).isEmpty)
            #expect(grid.target(at: .zero, in: frame) == nil)
        }
    }

    @Test func templateAndShortcutShareOneDropAndUndo() throws {
        let template = try ZoneTemplate(name: "Custom", widths: [20, 80], rows: 2)
        let point = CGPoint(x: screen.midX, y: screen.midY)
        let expected = try #require(template.target(at: point, in: screen))
        var drag = ZoneDrag(originalFrame: original, template: template)
        #expect(drag.preview(at: point, in: screen, modifierOnly: false) == nil)
        #expect(drag.preview(at: point, in: screen, modifierOnly: true) == expected)
        drag.latch(.thirds)
        #expect(drag.preview(at: point, in: screen, modifierOnly: false) == ZoneLayout.thirds.target(at: point, in: screen))
        drag.latch(template)
        let drop = drag.drop(at: point, in: screen, modifierOnly: false)
        #expect(drop?.destination == expected)
        #expect(drop?.undoFrame == original)
        drag.latch(template)
        #expect(drag.drop(at: point, in: screen, modifierOnly: true) == nil)
        var cancelled = ZoneDrag(originalFrame: original)
        cancelled.latch(template)
        cancelled.cancel()
        #expect(cancelled.drop(at: point, in: screen, modifierOnly: true) == nil)
    }
}
