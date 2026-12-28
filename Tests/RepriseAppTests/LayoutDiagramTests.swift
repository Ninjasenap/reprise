import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite struct LayoutDiagramTests {
    private func boxes(_ view: NSView) -> [NSBox] {
        view.subviews.compactMap { $0 as? NSBox }
    }

    private func labels(_ view: NSView) -> [NSTextField] {
        view.subviews.compactMap { $0 as? NSTextField }
    }

    private func sixColumns() throws -> ZoneTemplate {
        try ZoneTemplate(name: "Syntetisk", widths: [10, 10, 10, 10, 10, 50], rows: 2)
    }

    @Test func accessibilityDescribesActualWidthsAndRows() throws {
        let view = LayoutDiagram(template: try sixColumns(), width: 5120, height: 1400)
        let text = try #require(view.accessibilityLabel())
        #expect(view.isAccessibilityElement())
        #expect(view.accessibilityRole() == .image)
        #expect(text.contains("5120 punkter"))
        #expect(text.contains("2 rader"))
        #expect(text.components(separatedBy: " 512 punkter").count - 1 == 5)
        #expect(text.contains("2560 punkter"))
        #expect(!text.contains("Syntetisk"))
        #expect(!labels(view).contains { $0.stringValue.contains("Syntetisk") })
    }

    @Test func sharedEdgesDetermineColumnWidths() throws {
        let template = try ZoneTemplate(name: "Fixture", widths: [26, 37, 37], rows: 1)
        let view = LayoutDiagram(template: template, width: 5120, height: 1440)
        let text = try #require(view.accessibilityLabel())
        #expect(text.contains("Kolumn 1 är 1331 punkter"))
        #expect(text.contains("Kolumn 2 är 1895 punkter"))
        #expect(text.contains("Kolumn 3 är 1894 punkter"))
        #expect(view.window == nil)
    }

    @Test func thirdsStayEqual() throws {
        let view = LayoutDiagram(template: .preset(.thirds), width: 3000, height: 1200)
        let text = try #require(view.accessibilityLabel())
        #expect(text.components(separatedBy: "1000 punkter").count - 1 == 3)
        #expect(text.contains("1 rad."))
        #expect(!text.contains("34"))

        let widths = boxes(view).map(\.frame.width)
        #expect(widths.count == 3)
        let narrowest = try #require(widths.min())
        let widest = try #require(widths.max())
        #expect(widest - narrowest <= 1)
    }

    @Test func cellsAreScaledNumberedAndSeparate() throws {
        let view = LayoutDiagram(template: try sixColumns(), width: 5120, height: 1400)
        let frames = boxes(view).map(\.frame)
        try #require(frames.count == 12)
        #expect(view.frame.size == view.intrinsicContentSize)
        #expect(view.frame.width == 440)

        for (index, frame) in frames.enumerated() {
            #expect(view.bounds.contains(frame))
            #expect(!frames.dropFirst(index + 1).contains { $0.intersects(frame) })
            let number = try #require(labels(view).first { $0.stringValue == "\(index + 1)" })
            #expect(frame.contains(CGPoint(x: number.frame.midX, y: number.frame.midY)))
        }
        for column in 0..<6 {
            #expect(frames[column].minY > frames[column + 6].maxY)
            #expect(frames[column].minX == frames[column + 6].minX)
        }
        let ratio = frames[5].width / frames[0].width
        #expect(ratio > 4.5 && ratio < 6)
    }

    @Test func everyLabelFits() throws {
        let templates = [
            try sixColumns(),
            try ZoneTemplate(name: "Bred", widths: [10, 90], rows: 2),
            .preset(.focus), .preset(.halves), .preset(.thirds),
        ]
        for template in templates {
            let view = LayoutDiagram(template: template, width: 5120, height: 1400)
            let percentages = labels(view).filter { $0.stringValue.hasSuffix("%") }
            #expect(percentages.count == template.widths.count)
            for label in labels(view) {
                #expect(view.bounds.contains(label.frame))
                #expect(label.intrinsicContentSize.width <= label.frame.width)
                #expect(label.intrinsicContentSize.height <= label.frame.height + 1)
            }
        }
    }

    @Test(arguments: [
        CGSize(width: 0, height: 900),
        CGSize(width: -100, height: 900),
        CGSize(width: 5, height: 900),
        CGSize(width: 1440, height: 0),
        CGSize(width: 1440, height: -1),
        CGSize(width: CGFloat.nan, height: 900),
        CGSize(width: 1440, height: CGFloat.nan),
        CGSize(width: CGFloat.infinity, height: 900),
    ])
    func invalidGeometryShowsMessage(size: CGSize) throws {
        let view = LayoutDiagram(template: try sixColumns(), width: size.width, height: size.height)
        #expect(boxes(view).isEmpty)
        #expect(view.accessibilityLabel()?.contains("kan inte förhandsvisas") == true)
        let label = try #require(labels(view).first)
        #expect(label.intrinsicContentSize.width <= label.frame.width)
    }

    @Test func hugeFiniteWidthDoesNotTrap() throws {
        let view = LayoutDiagram(template: try sixColumns(), width: 1e300, height: 900)
        #expect(boxes(view).count == 12)
    }

    @Test(arguments: [false, true])
    func cellsHaveContrastInBothAppearances(dark: Bool) throws {
        let view = LayoutDiagram(template: try sixColumns(), width: 5120, height: 1400)
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)

        let cell = try #require(boxes(view).first).frame
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width

        // Bitmap rows start at the top, while view coordinates start at the bottom.
        func brightness(_ x: CGFloat, _ y: CGFloat) -> CGFloat? {
            guard let color = bitmap.colorAt(
                x: Int(x * scale), y: bitmap.pixelsHigh - 1 - Int(y * scale)
            )?.usingColorSpace(.sRGB), color.alphaComponent > 0.9 else { return nil }
            return color.brightnessComponent
        }

        let fill = try #require(brightness(cell.minX + 7, cell.minY + 7))
        #expect(dark ? fill < 0.4 : fill > 0.8)
        // Check the outline separately. The zone number alone can hide a missing border.
        let edge = stride(from: cell.minX, to: cell.minX + 3, by: 0.25)
            .compactMap { brightness($0, cell.midY) }
        #expect(edge.contains { abs($0 - fill) > 0.35 })

        var samples: [CGFloat] = []
        for x in stride(from: cell.minX, to: cell.maxX, by: 0.5) {
            for y in stride(from: cell.minY, to: cell.maxY, by: 0.5) {
                if let value = brightness(x, y) { samples.append(value) }
            }
        }
        let darkest = try #require(samples.min())
        let lightest = try #require(samples.max())
        #expect(lightest - darkest > 0.5)
    }
}
