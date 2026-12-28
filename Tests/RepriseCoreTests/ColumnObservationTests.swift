import CoreGraphics
import Foundation
import RepriseCore
import Testing

private let area = CGRect(x: -1440.5, y: -200.25, width: 1440, height: 900)

/// Builds a frame offset from the area's origin, full height by default.
private func column(
    _ x: CGFloat, _ width: CGFloat, y: CGFloat = 0, height: CGFloat = 900
) -> CGRect {
    CGRect(x: area.origin.x + x, y: area.origin.y + y, width: width, height: height)
}

private func observe(_ rects: [CGRect], in area: CGRect = area) -> ColumnObservation? {
    ColumnObservation(
        frames: Dictionary(uniqueKeysWithValues: rects.map { (UUID(), $0) }), in: area)
}

struct ColumnObservationTests {
    @Test func thirdsRoundTripIntoLearning() throws {
        let (left, middle, right) = (UUID(), UUID(), UUID())
        let frames = [right: column(960, 480), left: column(0, 480), middle: column(480, 480)]
        let observation = try #require(ColumnObservation(frames: frames, in: area))
        #expect(observation.roles == [left, middle, right])
        #expect(observation.widths == [33, 34, 33])

        var learning = ZoneLearning()
        try learning.record(
            display: UUID(), roles: observation.roles, visit: UUID(), widths: observation.widths)
        #expect(learning.observationCount == 1)
    }

    @Test(arguments: 2...6) func equalColumnsSumToOneHundred(count: Int) throws {
        let width = area.size.width / CGFloat(count)
        let rects = (0..<count).map { column(CGFloat($0) * width, width) }
        let observation = try #require(observe(rects))
        #expect(observation.widths.count == count)
        #expect(observation.widths.reduce(0, +) == 100)
    }

    @Test func toleratesSubpointRounding() {
        let rects = [column(0, 480), column(480.5, 480, y: 0.5), column(960, 479.5)]
        #expect(observe(rects)?.widths == [33, 34, 33])
    }

    @Test(arguments: [
        [],
        [column(0, 1440)],
        (0..<7).map { column(CGFloat($0) * 1440 / 7, 1440 / 7) },
        [column(0, 700), column(720, 720)],                  // gap
        [column(0, 740), column(720, 720)],                  // overlap
        [column(0, 720), column(0, 720)],                    // stacked
        [column(-20, 740), column(720, 720)],                // off-screen left
        [column(0, 720), column(720, 740)],                  // off-screen right
        [column(0, 720), column(720, 700)],                  // short of right edge
        [column(0, 720), column(720, 720, height: 450)],     // not full height
        [column(0, 720), column(720, 720, y: 20)],           // shifted vertically
        [column(0, 139), column(139, 1301)],               // 9.65 percent is too narrow despite rounding
        [column(0, 72), column(72, 1368)],                   // below minimum width
        [column(720, -720), column(720, 720)],               // negative width
        [column(0, 720, y: 900, height: -900), column(720, 720)],
        [column(0, 720), column(720, 0)],
        [column(0, .nan), column(720, 720)],
        [column(.nan, 720), column(720, 720)],
        [column(0, 720), column(720, .infinity)],
        [column(0, 720), column(720, .greatestFiniteMagnitude)],
        [column(0, 720), .null],
        [column(0, 720), .infinite],
    ] as [[CGRect]])
    func rejectsMalformedFrames(rects: [CGRect]) {
        #expect(observe(rects) == nil)
    }

    @Test(arguments: [
        .zero, .null, .infinite,
        CGRect(x: 0, y: 0, width: 1e-9, height: 1e-9),
        CGRect(x: 0, y: 0, width: 1e300, height: 900),
        CGRect(x: 1e300, y: 0, width: 1440, height: 900),
        CGRect(x: 1440, y: 0, width: -1440, height: 900),
        CGRect(x: CGFloat.nan, y: 0, width: 1440, height: 900),
    ] as [CGRect])
    func rejectsMalformedAreas(badArea: CGRect) {
        let half = badArea.size.width / 2
        let rects = [CGFloat(0), half].map {
            CGRect(x: badArea.origin.x + $0, y: badArea.origin.y,
                   width: half, height: badArea.size.height)
        }
        #expect(observe(rects, in: badArea) == nil)
    }

    @Test func acceptsOnePointDriftButRejectsLargerGapsAndOffscreenRows() {
        #expect(observe([column(0, 143), column(144, 1296)])?.widths == [10, 90])
        #expect(observe([column(0, 720), column(721.01, 718.99)]) == nil)
        let tiny = CGRect(x: 0, y: 0, width: 4, height: 1)
        let outside = [CGRect(x: 0, y: 1, width: 2, height: 1), CGRect(x: 2, y: 1, width: 2, height: 1)]
        #expect(observe(outside, in: tiny) == nil)
    }
}
