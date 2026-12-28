import AppKit
import RepriseCore
import Testing
@testable import RepriseMac

struct DragPressTests {
    private let anchor = CGPoint(x: -50, y: 30)
    private let tiny = CGPoint(x: -49, y: 30)
    private let away = CGPoint(x: -48.99, y: 30)

    private func press(_ clicks: Int = 1, now: TimeInterval = 0.01) -> DragPress? {
        DragPress(clickCount: clicks, counter: 5, number: 86, timestamp: 0, now: now, anchor: anchor)
    }

    @Test(arguments: [2, 3, 4])
    func repeatedClickAllowsLateShiftAndShortcutsButNeverLearning(clicks: Int) throws {
        let start = try #require(press(clicks))
        let excluded = start.excludesAdjustment(flags: [], modifier: .shift)
        #expect(excluded)
        #expect(DragSafety.completion(flags: [], latched: false, excluded: excluded) == .ignore)
        #expect(DragSafety.completion(flags: .shift, latched: false, excluded: excluded) == .snap)
        #expect(DragSafety.completion(flags: [], latched: true, excluded: excluded, modifier: .disabled) == .snap)
    }

    @Test func ordinarySingleDragStillAllowsLearning() throws {
        let start = try #require(press())
        #expect(!start.excludesAdjustment(flags: [], modifier: .shift))
        #expect(start.excludesAdjustment(flags: .option, modifier: .controlOption))
        #expect(start.excludesAdjustment(flags: .shift, modifier: .disabled))
    }

    @Test func onlyFreshRetriesAndMatchingPressEventsQualify() throws {
        #expect(press(0) == nil)
        #expect(press(-1) == nil)
        #expect(press(2, now: -0.01) == nil)
        #expect(press(2, now: .nan) == nil)
        #expect(press(2, now: DragPress.freshness) == nil)
        let start = try #require(press(2, now: 0.099))
        #expect(start.canRelease(number: 86, time: 3))
        #expect(!start.canRelease(number: 85, time: 3))
        #expect(!start.canRelease(number: 86, time: -0.01))
        #expect(!start.matches(time: -0.01))
        #expect(!start.matches(time: .nan))
    }

    @Test func queuedPressCannotReuseAnOlderCallbackEvenWithTheSameEventFields() throws {
        var first = try #require(press())
        let before = first.id
        _ = first.moved(event: tiny, live: tiny)
        let second = try #require(press(2))
        #expect(first.id == before)
        #expect(first.number == second.number)
        #expect(first.timestamp == second.timestamp)
        #expect(first.id != second.id)
        #expect(second.excludesAdjustment(flags: [], modifier: .shift))
    }

    /// The counter once ended every drag within half a second, because it reports the press itself late.
    @Test func aQuickDropWaitsForTheCounterOnlyUntilItReportsThePress() throws {
        let start = try #require(press())
        #expect(start.awaitsCounter(5, now: 0.2))
        #expect(!start.awaitsCounter(6, now: 0.2))
        #expect(!start.awaitsCounter(5, now: DragPress.counterDelay))
        #expect(!start.awaitsCounter(5, now: -0.1))
    }

    /// The counter may first report only the earlier click. Taking that for the drag's own press
    /// would make the later update look like a new click and lose the drop.
    @Test func aDragRightAfterAClickWaitsOutTheWholeCounterDelay() throws {
        func press(after previous: TimeInterval) throws -> DragPress {
            try #require(DragPress(clickCount: 1, counter: 5, number: 86, timestamp: 0, now: 0.01,
                                   anchor: anchor, previous: previous))
        }
        let quick = try press(after: -0.3)
        #expect(quick.awaitsCounter(6, now: 0.2))
        #expect(!quick.awaitsCounter(6, now: DragPress.counterDelay))
        #expect(try !press(after: -DragPress.counterDelay).awaitsCounter(6, now: 0.2))
    }

    /// A lost mouse-up and a lost mouse-down leave the old drag open. The new release must not finish it.
    @Test func theReleaseOfAnUnseenPressCannotFinishAnOlderDrag() throws {
        let start = try #require(press())
        #expect(!start.canRelease(number: 87, time: 1))
    }

    @Test func eitherPointerSampleCanStartTheDrag() throws {
        for (event, live): (CGPoint?, CGPoint) in [
            (away, tiny), (tiny, away), (nil, tiny), (CGPoint(x: -49, y: 31), anchor)
        ] {
            var start = try #require(press())
            let moved = start.moved(event: event, live: live)
            #expect(moved)
        }
    }

    @Test func tinyEventCanKeepAShortcutPendingWithoutProvingMotion() throws {
        var start = try #require(press())
        #expect(!start.canRequest(at: tiny))
        let moved = start.moved(event: tiny, live: tiny)
        #expect(!moved && start.canRequest(at: tiny))
        var shortcut = DragShortcut()
        shortcut.request(.preset(.halves))
        #expect(shortcut.active == nil)
        #expect(shortcut.pending == .preset(.halves))
        let moving = start.moved(event: away, live: tiny)
        #expect(moving && shortcut.active == nil)
        // The layout key can also precede a delayed monitor notification.
        let other = try #require(press())
        #expect(other.canRequest(at: away))
        #expect(!other.canRequest(at: anchor))
    }
}
