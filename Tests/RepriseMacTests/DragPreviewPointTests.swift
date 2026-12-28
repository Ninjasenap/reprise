import Foundation
import Testing
@testable import RepriseMac

@Suite struct DragPreviewPointTests {
    private static let start = CGRect(x: 100, y: 100, width: 400, height: 300)
    private static let frame = start.offsetBy(dx: 24, dy: 0)
    private static let anchor = CGPoint(x: 200, y: 380)
    private static let sample = CGPoint(x: 224, y: 380)
    private static let current = CGPoint(x: 236, y: 364)

    private func supports(
        start: CGRect = Self.start, frame: CGRect = Self.frame,
        anchor: CGPoint = Self.anchor, sample: CGPoint = Self.sample,
        current: CGPoint = Self.current, time: TimeInterval = 10, now: TimeInterval = 10.02
    ) -> Bool {
        DragPreviewPoint(point: sample, time: time)
            .supportsPreview(from: start, to: frame, anchor: anchor, current: current, now: now)
    }

    @Test func acceptsCurveThatCurrentPointerAloneRejects() {
        #expect(!DragSafety.translated(
            from: Self.start, to: Self.frame, anchor: Self.anchor, point: Self.current))
        #expect(!DragSafety.lagging(
            from: Self.start, to: Self.frame, anchor: Self.anchor, point: Self.current))
        #expect(supports())
    }

    @Test func acceptsNegativeOrigins() {
        let start = CGRect(x: -900, y: -700, width: 400, height: 300)
        #expect(supports(
            start: start, frame: start.offsetBy(dx: 24, dy: 0),
            anchor: CGPoint(x: -800, y: -420), sample: CGPoint(x: -776, y: -420),
            current: CGPoint(x: -764, y: -436)))
    }

    @Test func boundsSampleAge() {
        #expect(supports(now: 10))
        #expect(supports(now: 10 + 0.05))
        #expect(!supports(now: 10.05.nextUp))
        #expect(!supports(now: 10.0.nextDown))
        #expect(supports(time: 0, now: 0.05))
    }

    @Test func boundsPointerDistance() {
        #expect(supports(current: CGPoint(x: 205, y: 380)))
        #expect(supports(current: CGPoint(x: 203, y: 376)))
        #expect(!supports(current: CGPoint(x: 204.5, y: 380)))
        #expect(!supports(current: CGPoint(x: 203, y: 377)))
        #expect(supports(current: CGPoint(x: 288, y: 380)))
        #expect(!supports(current: CGPoint(x: 288, y: 379)))
    }

    @Test func requiresStrictTranslationAtSample() {
        #expect(supports(sample: CGPoint(x: 227, y: 380)))
        #expect(!supports(sample: CGPoint(x: 228, y: 380)))
        // A trailing but mismatched frame fails strict translation.
        #expect(!supports(frame: Self.start.offsetBy(dx: 20, dy: 0)))
        #expect(!supports(frame: Self.start))
        var resized = Self.frame
        resized.size.width += 1
        #expect(!supports(frame: resized))
    }

    @Test func requiresContainment() {
        #expect(supports(current: CGPoint(x: 224, y: 399)))
        #expect(!supports(current: CGPoint(x: 224, y: 400)))
        #expect(!supports(anchor: CGPoint(x: 200, y: 399), sample: CGPoint(x: 224, y: 401)))
        #expect(!supports(anchor: CGPoint(x: 200, y: 400), sample: CGPoint(x: 224, y: 398)))
    }

    @Test(arguments: [
        CGRect.null, .infinite, .zero,
        CGRect(x: 500, y: 400, width: -400, height: -300),
        CGRect(x: CGFloat.nan, y: 100, width: 400, height: 300),
    ])
    func rejectsInvalidFrames(_ invalid: CGRect) {
        #expect(!supports(start: invalid))
        #expect(!supports(frame: invalid))
        #expect(!supports(start: invalid, frame: invalid.offsetBy(dx: 24, dy: 0)))
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func rejectsNonFiniteInputs(_ value: Double) {
        let point = CGPoint(x: value, y: 380)
        #expect(!supports(anchor: point))
        #expect(!supports(sample: point))
        #expect(!supports(current: point))
        #expect(!supports(time: value))
        #expect(!supports(now: value))
        #expect(!supports(time: value, now: value))
    }
}
