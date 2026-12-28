import AppKit
import RepriseCore
import Testing
@testable import RepriseMac

struct DragPressTests {
    private let anchor = CGPoint(x: -50, y: 30)
    private let tiny = CGPoint(x: -49, y: 30)
    private let away = CGPoint(x: -48.99, y: 30)

    private func press(_ clicks: Int = 1, now: TimeInterval = 0.01) -> DragPress? {
        DragPress(clickCount: clicks, input: 5, number: 86, timestamp: 0, now: now, anchor: anchor)
    }

    @Test(arguments: [2, 3, 4])
    func repeatedClickAllowsLateShiftAndShortcutsButNeverLearning(clicks: Int) throws {
        let start = try #require(press(clicks))
        let excluded = start.excludesAdjustment(flags: [], modifier: .shift)
        #expect(excluded)
        #expect(!start.canProbe(flags: [], modifier: .shift))
        #expect(start.canProbe(flags: [.shift, .capsLock], modifier: .shift))
        #expect(!start.canProbe(flags: [.shift, .command], modifier: .shift))
        #expect(DragSafety.completion(flags: [], latched: false, excluded: excluded) == .ignore)
        #expect(DragSafety.completion(flags: .shift, latched: false, excluded: excluded) == .snap)
        #expect(DragSafety.completion(flags: [], latched: true, excluded: excluded, modifier: .disabled) == .snap)
    }

    @Test func waitingForLateShiftDoesNotSpendTheRecoveryProbe() throws {
        let start = try #require(press(2))
        var recovery = FocusRecovery(anchor: anchor, startedAt: 0)
        var input = FocusRecovery.Input(now: 0.02, pointer: tiny, leftDown: true, escape: false)
        let skipped = recovery.due(input, enabled: start.canProbe(flags: [], modifier: .shift))
        input.now = 0.03
        let first = recovery.due(input, enabled: start.canProbe(flags: .shift, modifier: .shift))
        #expect(!skipped && first)
        input.pointer = away
        _ = recovery.due(input, enabled: false)
        #expect(!recovery.open)
    }

    @Test func ordinarySingleDragStillAllowsLearning() throws {
        let start = try #require(press())
        #expect(!start.excludesAdjustment(flags: [], modifier: .shift))
        #expect(start.canProbe(flags: [], modifier: .shift))
        #expect(start.excludesAdjustment(flags: .option, modifier: .controlOption))
        #expect(start.excludesAdjustment(flags: .shift, modifier: .disabled))
    }

    @Test func onlyFreshRetriesAndMatchingPressEventsQualify() throws {
        #expect(press(0) == nil)
        #expect(press(-1) == nil)
        #expect(press(2, now: -0.01) == nil)
        #expect(press(2, now: .nan) == nil)
        #expect(press(2, now: FocusRecovery.duration) == nil)
        let start = try #require(press(2, now: 0.099))
        #expect(start.canRelease(number: 86, time: 3, current: 5))
        #expect(!start.canRelease(number: 85, time: 3, current: 5))
        #expect(!start.canRelease(number: 86, time: 3, current: 6))
        #expect(!start.matches(time: -0.01, current: 5))
        #expect(!start.matches(time: .nan, current: 5))
        #expect(!start.matches(time: 0.03, current: 6))
    }

    @Test func queuedPressCannotReuseAnOlderCallbackEvenWithTheSameEventFields() throws {
        var first = try #require(press())
        let before = first.id
        _ = first.moved(event: tiny, live: tiny)
        let second = try #require(press(2))
        #expect(first.id == before)
        #expect(first.input == second.input)
        #expect(first.number == second.number)
        #expect(first.timestamp == second.timestamp)
        #expect(first.id != second.id)
        #expect(second.excludesAdjustment(flags: [], modifier: .shift))
    }

    @Test func jitterAllowsOneEarlyReplacement() throws {
        var start = try #require(press())
        var recovery = FocusRecovery(anchor: anchor, startedAt: 0)
        let input = FocusRecovery.Input(now: 0.02, pointer: tiny, leftDown: true, escape: false)
        let jitter = start.moved(event: tiny, live: anchor)
        #expect(!jitter)
        let due = recovery.due(input)
        #expect(due)
        let frame = CGRect(x: -100, y: 0, width: 200, height: 100)
        let acquired = recovery.acquire(2, replacing: 1, same: ==, frame: { _ in frame }, live: { input })
        #expect(acquired == frame)
        #expect(!recovery.open)
    }

    @Test func eitherPointerSampleCanFreezeTheHandle() throws {
        for (event, live): (CGPoint?, CGPoint) in [
            (away, tiny), (tiny, away), (nil, tiny), (CGPoint(x: -49, y: 31), anchor)
        ] {
            var start = try #require(press())
            let moved = start.moved(event: event, live: live)
            #expect(moved)
        }
    }

    @Test func jitterCannotExtendOrReopenRecovery() {
        for (now, down, escape, point) in [
            (0.1, true, false, tiny), (0.02, false, false, tiny),
            (0.02, true, true, tiny), (0.02, true, false, away)
        ] {
            var recovery = FocusRecovery(anchor: anchor, startedAt: 0)
            recovery.valid(.init(now: now, pointer: point, leftDown: down, escape: escape))
            let due = recovery.due(.init(now: 0.06, pointer: tiny, leftDown: true, escape: false))
            #expect(!due && !recovery.open)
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
