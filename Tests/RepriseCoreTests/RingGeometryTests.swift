import CoreGraphics
import Foundation
import RepriseCore
import Testing

struct RingGeometryTests {
    @Test(arguments: 1...8)
    func clockwiseFromTwelve(count: Int) {
        let ring = RingGeometry(count: count, diameter: 400)
        for index in 0..<count {
            let angle = CGFloat(index) * 2 * .pi / CGFloat(count)
            let point = CGPoint(x: 200 + 140 * sin(angle), y: 200 - 140 * cos(angle))
            #expect(ring.sector(at: point) == index)
        }
    }

    @Test func clockwiseAtSeamsAndNeutralElsewhere() {
        let ring = RingGeometry(count: 4, diameter: 1000)
        #expect(ring.sector(at: CGPoint(x: 250, y: 249)) == 0)
        #expect(ring.sector(at: CGPoint(x: 250, y: 250)) == 0)
        #expect(ring.sector(at: CGPoint(x: 250, y: 251)) == 3)
        #expect(ring.sector(at: CGPoint(x: 750, y: 249)) == 0)
        #expect(ring.sector(at: CGPoint(x: 750, y: 250)) == 1)
        #expect(ring.sector(at: CGPoint(x: 750, y: 251)) == 1)
        #expect(ring.sector(at: CGPoint(x: 500, y: 500)) == nil)
        #expect(ring.sector(at: CGPoint(x: 500, y: 287)) == nil)
        #expect(ring.sector(at: CGPoint(x: 500, y: 286)) == 0)
        #expect(ring.sector(at: CGPoint(x: 500, y: 10)) == 0)
        #expect(ring.sector(at: CGPoint(x: 500, y: 9)) == nil)
        #expect(ring.sector(at: .zero) == nil)
        for count in [0, 9] {
            let invalid = RingGeometry(count: count, diameter: 1000)
            #expect(invalid.sector(at: CGPoint(x: 500, y: 100)) == nil)
        }
    }

    @Test func cornersStayOnDisplayAndKeepStableRingPlacement() throws {
        let screen = CGRect(x: -1600, y: -710, width: 1300, height: 900)
        let bounds = screen.insetBy(dx: 12, dy: 12)
        for x in [screen.minX, screen.midX, screen.maxX] {
            for y in [screen.minY, screen.midY, screen.maxY] {
                let p = CGPoint(x: x, y: y)
                let shown = RingGeometry.placement(near: p, in: screen, diameter: 200, previewWidth: 230)
                let hidden = RingGeometry.placement(near: p, in: screen, diameter: 200, previewWidth: 0)
                let preview = try #require(shown.preview)
                #expect(preview.size == CGSize(width: 230, height: 236))
                #expect(bounds.contains(preview))
                #expect(bounds.contains(shown.ring))
                #expect(hidden.ring == shown.ring)
                #expect(hidden.preview == nil)
                if x == screen.maxX {
                    #expect(preview.maxX + 12 == shown.ring.minX)
                } else {
                    #expect(preview.minX == shown.ring.maxX + 12)
                }
                if y == screen.midY { #expect(preview.midY == y) }
            }
        }
    }

    @Test func previewRequiresRoomAndOnlyRingScalesDown() {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let center = CGPoint(x: 400, y: 300)
        let tight = RingGeometry.placement(near: center, in: screen, diameter: 300, previewWidth: 230)
        #expect(tight.preview == nil)
        #expect(tight.ring == CGRect(x: 250, y: 150, width: 300, height: 300))
        let exact = RingGeometry.placement(near: center, in: screen, diameter: 300, previewWidth: 226)
        #expect(exact.preview?.maxX == 788)
        let small = CGRect(x: -100, y: 42, width: 900, height: 250)
        let result = RingGeometry.placement(near: center, in: small, diameter: 400, previewWidth: 180)
        #expect(result.ring == CGRect(x: 287, y: 54, width: 226, height: 226))
        #expect(result.preview == nil)
    }
}
