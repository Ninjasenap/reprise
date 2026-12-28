import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite struct CompactDiagramTests {
    private func boxes(_ view: NSView) -> [NSBox] {
        view.subviews.compactMap { $0 as? NSBox }
    }

    private func labels(_ view: NSView) -> [NSTextField] {
        view.subviews.compactMap { $0 as? NSTextField }
    }

    /// Checks that all text fits its label, and that shapes and labels stay inside the diagram.
    private func expectNoClipping(_ diagram: LayoutDiagram) {
        #expect(diagram.window == nil)
        #expect(diagram.frame.size == NSSize(width: 440, height: 92))
        #expect(diagram.intrinsicContentSize == diagram.frame.size)
        let text = labels(diagram)
        for label in text {
            let needed = label.intrinsicContentSize
            #expect(needed.width <= label.frame.width, "\(label.stringValue) is too wide")
            #expect(needed.height <= label.frame.height, "\(label.stringValue) is too tall")
            #expect(diagram.bounds.contains(label.frame))
        }

        let shapes = boxes(diagram)
        for (box, number) in zip(shapes, text) {
            #expect(diagram.bounds.contains(box.frame))
            #expect(number.intrinsicContentSize.width <= box.frame.width)
            #expect(number.frame.midX == box.frame.midX)
            #expect(number.frame.midY == box.frame.midY)
            #expect(number.frame.minY >= box.frame.minY)
            #expect(number.frame.maxY <= box.frame.maxY)
        }
        for percentage in text.dropFirst(shapes.count) {
            #expect(!shapes.contains { $0.frame.intersects(percentage.frame) })
        }
        for (index, box) in shapes.enumerated() {
            for other in shapes.dropFirst(index + 1) {
                #expect(!box.frame.intersects(other.frame))
            }
        }
    }

    @Test func customColumnsKeepScaleAndAccessibleWidths() throws {
        let template = try ZoneTemplate(name: "Test", widths: [26, 37, 37], rows: 1)
        let regular = LayoutDiagram(template: template, width: 5120, height: 1440)
        let compact = LayoutDiagram(template: template, width: 5120, height: 1440, compact: true)

        #expect(labels(compact).map(\.stringValue) == ["1", "2", "3", "26\u{a0}%", "37\u{a0}%", "37\u{a0}%"])
        #expect(boxes(compact).map(\.frame.minX) == boxes(regular).map(\.frame.minX))
        #expect(boxes(compact).map(\.frame.width) == boxes(regular).map(\.frame.width))
        #expect(compact.isAccessibilityElement())
        #expect(compact.accessibilityRole() == .image)
        #expect(compact.accessibilityLabel() == regular.accessibilityLabel())
        #expect(compact.accessibilityLabel() ==
            "Zondiagram. Användbar bredd 5120 punkter · 1 rad. "
            + "Kolumn 1 är 1331 punkter bred (26\u{a0}%). "
            + "Kolumn 2 är 1895 punkter bred (37\u{a0}%). "
            + "Kolumn 3 är 1894 punkter bred (37\u{a0}%).")
        expectNoClipping(compact)
    }

    @Test func equalThirdsShowExactShares() throws {
        let diagram = LayoutDiagram(template: .preset(.thirds), width: 3000, height: 1200, compact: true)

        #expect(labels(diagram).suffix(3).map(\.stringValue) == Array(repeating: "33,3\u{a0}%", count: 3))
        #expect(Set(boxes(diagram).map(\.frame.width)).count == 1)
        let description = try #require(diagram.accessibilityLabel())
        for column in 1...3 {
            #expect(description.contains("Kolumn \(column) är 1000 punkter bred (33,3\u{a0}%)"))
        }
        expectNoClipping(diagram)
    }

    @Test(arguments: [false, true])
    func twelveZonesFitInNarrowColumns(dark: Bool) throws {
        // Zones 10, 11 and 12 land in 10% columns.
        let template = try ZoneTemplate(name: "Tolv", widths: [50, 10, 10, 10, 10, 10], rows: 2)
        let diagram = LayoutDiagram(template: template, width: 2000, height: 1200, compact: true)

        #expect(boxes(diagram).count == 12)
        let numbers = (1...12).map { String($0) }
        let shares = ["50\u{a0}%"] + Array(repeating: "10\u{a0}%", count: 5)
        let expected = numbers + shares
        let actual = labels(diagram).map(\.stringValue)
        #expect(actual == expected)
        let description = try #require(diagram.accessibilityLabel())
        #expect(description.contains("2 rader"))
        #expect(description.contains("Kolumn 6 är 200 punkter bred (10\u{a0}%)"))
        #expect(description.contains("Kolumn 1 är 1000 punkter bred (50\u{a0}%)"))
        expectNoClipping(diagram)

        // Check the outline and number separately on a detached rendering of zone 12.
        diagram.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let bitmap = try #require(diagram.bitmapImageRepForCachingDisplay(in: diagram.bounds))
        diagram.cacheDisplay(in: diagram.bounds, to: bitmap)
        let cell = try #require(boxes(diagram).last).frame
        let scale = CGFloat(bitmap.pixelsWide) / diagram.bounds.width
        func brightness(_ x: CGFloat, _ y: CGFloat) -> CGFloat? {
            guard let color = bitmap.colorAt(
                x: Int(x * scale), y: bitmap.pixelsHigh - 1 - Int(y * scale)
            )?.usingColorSpace(.sRGB), color.alphaComponent > 0.9 else { return nil }
            return color.brightnessComponent
        }
        let fill = try #require(brightness(cell.minX + 5, cell.midY))
        let edge = stride(from: cell.minX, to: cell.minX + 3, by: 0.5)
            .compactMap { brightness($0, cell.midY) }
        #expect(edge.contains { abs($0 - fill) > 0.35 })
        let digits = stride(from: cell.minX + 5, to: cell.maxX - 5, by: 0.5)
            .compactMap { brightness($0, cell.midY) }
        #expect(digits.contains { abs($0 - fill) > 0.5 })
    }

    @Test(arguments: [
        CGSize(width: 0, height: 900),
        CGSize(width: 1440, height: -1),
        CGSize(width: CGFloat.nan, height: 900),
        CGSize(width: 1440, height: CGFloat.infinity),
    ])
    func invalidSizeShowsMessage(size: CGSize) {
        let diagram = LayoutDiagram(template: .preset(.thirds), width: size.width, height: size.height, compact: true)
        let message = "Layouten kan inte förhandsvisas med skärmens mått"

        #expect(boxes(diagram).isEmpty)
        #expect(labels(diagram).map(\.stringValue) == [message])
        #expect(diagram.accessibilityLabel() == "Zondiagram. \(message).")
        expectNoClipping(diagram)
    }

    @Test func compactIsOptIn() {
        let regular = LayoutDiagram(template: .preset(.thirds), width: 3000, height: 1200)
        let compact = LayoutDiagram(template: .preset(.thirds), width: 3000, height: 1200, compact: true)

        #expect(regular.frame.size == NSSize(width: 440, height: 145))
        #expect(regular.intrinsicContentSize == NSSize(width: 440, height: 145))
        #expect(labels(regular).contains { $0.stringValue == "Användbar bredd 3000 punkter · 1 rad" })
        #expect(!labels(compact).contains { $0.stringValue.hasPrefix("Användbar bredd") })
    }
}
