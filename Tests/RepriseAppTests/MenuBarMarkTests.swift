import AppKit
import Testing
@testable import RepriseApp

@MainActor
struct MenuBarMarkTests {
    @Test func accessibleTemplate() {
        let image = MenuBarMark.make()
        #expect(image.size == NSSize(width: 18, height: 18))
        #expect(image.isTemplate)
        #expect(image.accessibilityDescription == "Reprise")
    }

    @Test(arguments: [1, 2]) func contrastAndContours(scale: Int) throws {
        let image = MenuBarMark.make()
        let side = 18 * scale
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = image.size
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: image.size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let inside = scale..<(side - scale)
        var alpha: [CGFloat] = []
        var solid = 0
        for y in 0..<side {
            for x in 0..<side {
                let pixel = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                let coverage = pixel.alphaComponent
                alpha.append(coverage)
                if !inside.contains(x) || !inside.contains(y) { #expect(coverage == 0) }
                if coverage > 0.95 {
                    solid += 1
                    #expect(max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.02)
                }
            }
        }
        #expect(solid >= 36 * scale * scale)
        #expect(contours(alpha, side: side) == 7)

        // The bitmap begins at the top left. Sample each arc, its gap and the compass tip.
        func sample(_ angle: CGFloat, _ radius: CGFloat) -> CGFloat {
            let x = Int((9 + radius * cos(angle)) * CGFloat(scale))
            let y = Int((9 + radius * sin(angle)) * CGFloat(scale))
            return alpha[(side - 1 - y) * side + x]
        }
        for index in 0..<6 {
            let angle = CGFloat.pi / 2 - CGFloat(index) * .pi / 3
            #expect(sample(angle, 6.7) > 0.8)
            #expect(sample(angle + .pi / 6, 6.7) < 0.4)
            let tip = sample(angle, 3.4)
            #expect(index == 1 ? tip > 0.6 : tip < 0.5)
        }
    }

    /// Count all ink regions at half coverage, including diagonal contact.
    private func contours(_ alpha: [CGFloat], side: Int) -> Int {
        var ink = Set(alpha.indices.filter { alpha[$0] >= 0.5 })
        var count = 0
        while let seed = ink.popFirst() {
            count += 1
            var queue = [seed]
            while let point = queue.popLast() {
                let x = point % side
                for column in max(0, x - 1)...min(side - 1, x + 1) {
                    for row in (point / side - 1)...(point / side + 1) {
                        if let next = ink.remove(row * side + column) { queue.append(next) }
                    }
                }
            }
        }
        return count
    }
}
