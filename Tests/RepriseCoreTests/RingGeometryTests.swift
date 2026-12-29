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
}
