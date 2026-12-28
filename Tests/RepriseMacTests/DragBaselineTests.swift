import Foundation
import Testing
@testable import RepriseMac

@Suite("Drag baseline")
struct DragBaselineTests {
    private static let start = CGRect(x: 110, y: 100, width: 500, height: 300)
    private static let press = CGPoint(x: 200, y: 390)
    private static let sample = CGPoint(x: 210, y: 390)

    private func baseline(press: CGPoint = Self.press, before: CGPoint = Self.sample,
                          after: CGPoint = Self.sample, held: Bool = true,
                          elapsed: TimeInterval = 0.05) -> DragBaseline? {
        DragBaseline(press: press, start: Self.start, before: before, after: after,
                     held: held, elapsed: elapsed)
    }

    private func moved(_ dx: CGFloat, _ dy: CGFloat = 0) -> CGRect {
        Self.start.offsetBy(dx: dx, dy: dy)
    }

    @Test("A late first frame read still recognizes a strict translation")
    func lateFirstRead() throws {
        let end = moved(50)
        let release = CGPoint(x: 260, y: 390)

        #expect(!DragSafety.translated(from: Self.start, to: end, anchor: Self.press, point: release))
        #expect(DragSafety.lagging(from: Self.start, to: end, anchor: Self.press, point: release))
        let proof = try #require(baseline())
        #expect(proof.translated(to: end, point: release))
    }

    @Test("Mouse-up needs a second identical frame and strict translation")
    func releaseRequiresConfirmation() throws {
        let proof = try #require(baseline())
        let end = moved(50)
        let release = CGPoint(x: 260, y: 390)
        #expect(!proof.confirmed(to: end, point: release, previous: nil, attempt: DragSafety.settleAttempts))
        #expect(!proof.confirmed(to: end, point: release, previous: moved(49.75), attempt: DragSafety.settleAttempts))
        for attempt in 0..<DragSafety.settleAttempts {
            #expect(!proof.confirmed(to: end, point: release, previous: end, attempt: attempt))
        }
        #expect(proof.confirmed(to: end, point: release, previous: end, attempt: DragSafety.settleAttempts))
        let lagging = moved(30)
        #expect(!proof.confirmed(to: lagging, point: release, previous: lagging, attempt: DragSafety.settleAttempts))
    }

    @Test("The second sample anchors the strict comparison")
    func usesAfterSample() throws {
        let proof = try #require(baseline(before: CGPoint(x: 209, y: 390)))
        // The release differs from the frame delta by 3 points after the read and 4 before it.
        #expect(proof.translated(to: moved(50), point: CGPoint(x: 263, y: 390)))
    }

    // MARK: - Capturing the baseline

    @Test("Pointer samples must agree within 1 pt", arguments: [
        (CGPoint(x: 209, y: 390), true),
        (CGPoint(x: 208.5, y: 390), false),
        (CGPoint(x: 210, y: 391), true),
        (CGPoint(x: 210, y: 391.5), false),
        (CGPoint(x: 209.25, y: 390.75), false),
    ])
    func stableSamples(before: CGPoint, accepted: Bool) {
        #expect((baseline(before: before) != nil) == accepted)
    }

    @Test("Press and both samples must be inside the start frame", arguments: [
        // Press outside
        (CGPoint(x: 105, y: 200), CGPoint(x: 112, y: 200), CGPoint(x: 112, y: 200)),
        // Before outside
        (CGPoint(x: 120, y: 200), CGPoint(x: 109.5, y: 200), CGPoint(x: 110.5, y: 200)),
        // After outside
        (CGPoint(x: 120, y: 200), CGPoint(x: 110.5, y: 200), CGPoint(x: 109.5, y: 200)),
    ])
    func pointsInsideStart(press: CGPoint, before: CGPoint, after: CGPoint) {
        #expect(baseline(press: press, before: before, after: after) == nil)
    }

    @Test("Movement before the read must be over 3 pt and at most 64 pt", arguments: [
        (CGFloat(3), false),
        (CGFloat(3.5), true),
        (CGFloat(64), true),
        (CGFloat(64.5), false),
    ])
    func initialMovement(distance: CGFloat, accepted: Bool) {
        let point = CGPoint(x: Self.press.x + distance, y: Self.press.y)
        #expect((baseline(before: point, after: point) != nil) == accepted)
    }

    @Test("The button must still be held")
    func buttonHeld() {
        #expect(baseline(held: false) == nil)
    }

    @Test("The read must be fresh", arguments: [
        (-0.001, false),
        (0.0, true),
        (0.1, true),
        (0.101, false),
        (Double.nan, false),
        (Double.infinity, false),
    ])
    func freshRead(elapsed: TimeInterval, accepted: Bool) {
        #expect((baseline(elapsed: elapsed) != nil) == accepted)
    }

    // MARK: - Matching the translation

    @Test("Each axis must match within 3 pt", arguments: [
        (CGPoint(x: 263, y: 390), true),
        (CGPoint(x: 264, y: 390), false),
        (CGPoint(x: 260, y: 393), true),
        (CGPoint(x: 260, y: 394), false),
    ])
    func strictTolerance(point: CGPoint, accepted: Bool) throws {
        let proof = try #require(baseline())
        #expect(proof.translated(to: moved(50), point: point) == accepted)
    }

    @Test("Frame and pointer must each move at least 10 pt after the read", arguments: [
        (CGSize(width: 10, height: 0), CGSize(width: 10, height: 0), true),
        (CGSize(width: 6, height: 8), CGSize(width: 6, height: 8), true),
        (CGSize(width: 9, height: 0), CGSize(width: 10, height: 0), false),
        (CGSize(width: 10, height: 0), CGSize(width: 9, height: 0), false),
    ])
    func minimumDeltas(frame: CGSize, pointer: CGSize, accepted: Bool) throws {
        let point = CGPoint(x: Self.sample.x + pointer.width, y: Self.sample.y + pointer.height)
        let end = moved(frame.width, frame.height)
        let proof = try #require(baseline())
        #expect(proof.translated(to: end, point: point) == accepted)
    }

    @Test("The pointer must end at least 10 pt from the press", arguments: [
        (CGFloat(-10), true),
        (CGFloat(-9), false),
    ])
    func movementFromPress(dy: CGFloat, accepted: Bool) throws {
        // x returns to the press position, so only dy separates release from press.
        let point = CGPoint(x: Self.press.x, y: Self.press.y + dy)
        let proof = try #require(baseline())
        #expect(proof.translated(to: moved(-10, dy), point: point) == accepted)
    }

    @Test("Resizing is rejected", arguments: [
        CGRect(x: 160, y: 100, width: 501, height: 300),
        CGRect(x: 160, y: 100, width: 500, height: 301),
    ])
    func resized(end: CGRect) throws {
        let proof = try #require(baseline())
        #expect(!proof.translated(to: end, point: CGPoint(x: 260, y: 390)))
    }

    @Test("A frame that only trails the pointer is rejected")
    func lagOnly() throws {
        let end = moved(30)
        let point = CGPoint(x: 260, y: 390)

        #expect(DragSafety.lagging(from: Self.start, to: end, anchor: Self.press, point: point))
        let proof = try #require(baseline())
        #expect(!proof.translated(to: end, point: point))
    }

    @Test("An edge-limited move is rejected")
    func edgeOnly() throws {
        // X follows both anchors. Y stops at the visible edge.
        let after = CGPoint(x: 200, y: 380)
        let end = moved(50, -20)
        let point = CGPoint(x: 250, y: 330)
        let visible = CGRect(x: 0, y: 80, width: 1440, height: 820)

        #expect(DragSafety.edgeLimited(from: Self.start, to: end, anchor: Self.press,
                                       point: point, visible: visible))
        let proof = try #require(baseline(before: after, after: after))
        #expect(!proof.translated(to: end, point: point))
        #expect(!proof.confirmed(to: end, point: point, previous: end, attempt: DragSafety.settleAttempts))
    }
}
