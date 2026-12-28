import CoreGraphics
import RepriseCore
import Testing
@testable import RepriseMac

struct DragShortcutTests {
    private let original = CGRect(x: 40, y: 50, width: 420, height: 310)
    private let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
    private let point = CGPoint(x: 100, y: 320)
    private let anchor = CGPoint(x: 80, y: 340)

    @Test func laggedRequestSurvivesKeyReleaseAndDropsOnceAfterMotion() throws {
        var shortcut = DragShortcut()
        var drag = ZoneDrag(originalFrame: original)
        shortcut.request(.preset(.halves))
        #expect(shortcut.pending == .preset(.halves))
        #expect(shortcut.active == nil)
        #expect(drag.preview(at: point, in: screen, modifierOnly: false) == nil)

        // The next sample confirms the frame has caught up with the pointer.
        let moved = original.offsetBy(dx: 20, dy: -20)
        try #require(DragSafety.translated(from: original, to: moved, anchor: anchor, point: point))
        let promoted = shortcut.promote()
        drag.latch(try #require(promoted))
        #expect(shortcut.pending == nil)
        #expect(shortcut.promote() == nil)
        #expect(shortcut.active == .preset(.halves))

        let expected = CGRect(x: 0, y: 0, width: 600, height: 800)
        #expect(drag.preview(at: point, in: screen, modifierOnly: false) == expected)
        let first = drag.drop(at: point, in: screen, modifierOnly: false)
        #expect(first?.destination == expected)
        #expect(first?.undoFrame == original)
        #expect(drag.drop(at: point, in: screen, modifierOnly: false) == nil)
    }

    @Test func requestWithoutMotionNeverSnapsOrBecomesALesson() {
        var shortcut = DragShortcut()
        var drag = ZoneDrag(originalFrame: original)
        shortcut.request(.preset(.halves))
        #expect(!DragSafety.translated(from: original, to: original, anchor: anchor, point: point))
        #expect(DragSafety.completion(flags: [], latched: shortcut.active != nil, excluded: true) == .ignore)
        #expect(drag.drop(at: point, in: screen, modifierOnly: false) == nil)
    }

    @Test func newerRequestWins() throws {
        let custom = try ZoneTemplate(name: "Wide", widths: [20, 80], rows: 1)
        var shortcut = DragShortcut()
        shortcut.request(.preset(.thirds))
        shortcut.request(custom)

        let promoted = shortcut.promote()
        let leftover = shortcut.promote()

        #expect(promoted == custom)
        #expect(leftover == nil)
        #expect(shortcut.active == custom)
    }

    @Test func firstProbeIsImmediateAndRetriesAreBounded() {
        var shortcut = DragShortcut()
        let start = ContinuousClock.now
        let before = shortcut.probeDue(at: start)
        shortcut.request(.preset(.thirds))
        let first = shortcut.probeDue(at: start)
        let skipped = shortcut.probeDue(at: start + .milliseconds(16))
        let next = shortcut.probeDue(at: start + .milliseconds(32))
        shortcut.request(.preset(.halves))
        let updated = shortcut.probeDue(at: start + .milliseconds(36))
        _ = shortcut.promote()
        let after = shortcut.probeDue(at: start + .seconds(1))
        #expect([before, first, skipped, next, updated, after] == [false, true, false, true, true, false])
    }

    @Test func activeStaysUntilVerifiedReplacement() throws {
        var shortcut = DragShortcut()
        var drag = ZoneDrag(originalFrame: original)

        shortcut.request(.preset(.thirds))
        let first = shortcut.promote()
        drag.latch(try #require(first))
        let thirds = CGRect(x: 0, y: 0, width: 400, height: 800)
        let halves = CGRect(x: 0, y: 0, width: 600, height: 800)

        shortcut.request(.preset(.halves))
        #expect(shortcut.active == .preset(.thirds))
        #expect(drag.preview(at: point, in: screen, modifierOnly: false) == thirds)

        let second = shortcut.promote()
        drag.latch(try #require(second))
        #expect(shortcut.active == .preset(.halves))
        #expect(drag.preview(at: point, in: screen, modifierOnly: false) == halves)
    }

    @Test func recreationDropsPendingAndActive() {
        var shortcut = DragShortcut()
        var drag = ZoneDrag(originalFrame: original)
        shortcut.request(.preset(.thirds))
        if let promoted = shortcut.promote() { drag.latch(promoted) }
        shortcut.request(.preset(.halves))

        // Cancellation discards the shortcut together with the gesture.
        drag.cancel()
        shortcut = DragShortcut()
        let promoted = shortcut.promote()
        let placement = drag.drop(at: point, in: screen, modifierOnly: false)

        #expect(promoted == nil)
        #expect(shortcut.pending == nil)
        #expect(shortcut.active == nil)
        #expect(placement == nil)
    }
}
