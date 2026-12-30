import ApplicationServices
import RepriseCore
@testable import RepriseMac
import Testing

/// One app answers no question while it animates a window into the Dock, as Edge does for about half a
/// second. A switch may need to hide another of its windows meanwhile.
@MainActor
struct BusyAppSwitchTests {
    private static let animation = Duration.milliseconds(520)
    private static let messagingTimeout = Duration.milliseconds(500)

    @MainActor
    private final class Clock {
        var now = ContinuousClock.now
    }

    @MainActor
    private final class App {
        var freeAt: ContinuousClock.Instant
        var answers = true
        init(_ clock: Clock) { freeAt = clock.now }
    }

    @MainActor
    private final class Window {
        let app: App
        let clock: Clock
        var minimized = false
        var writes = 0
        private var busy = false

        init(_ app: App, _ clock: Clock) {
            self.app = app
            self.clock = clock
        }

        private func copy(_ names: [String]) -> (AXError, CFArray?) {
            // A waiting question is answered as soon as the app is free, unless that takes too long.
            guard app.answers, app.freeAt - clock.now < BusyAppSwitchTests.messagingTimeout else {
                clock.now += BusyAppSwitchTests.messagingTimeout
                busy = true
                return (.cannotComplete, nil)
            }
            clock.now = max(clock.now, app.freeAt)
            let values: [String: Any] = [
                kAXRoleAttribute: kAXWindowRole, kAXMinimizedAttribute: minimized,
                kAXSubroleAttribute: kAXStandardWindowSubrole, "AXFullScreen": false,
            ]
            return (.success, names.map { values[$0]! } as CFArray)
        }

        private func legacy(_ name: String) -> (AXError, CFTypeRef?) {
            let (status, values) = copy([name])
            return (status, values.map { ($0 as NSArray)[0] as AnyObject })
        }

        func read(_ queue: DockConfirmationQueue) throws -> Bool {
            busy = false
            return try queue.retryingWhileBusy(busy: { busy }) {
                try DockReadback.observe(verify: {}, copy: copy, legacy: legacy)
            }
        }

        /// The same entry point as the live adapter, so that a refusal before the write is told apart.
        func begin(_ value: Bool, _ queue: DockConfirmationQueue) throws -> (@MainActor () throws -> Void)? {
            busy = false
            guard let finish = try queue.begin(to: value, preflight: {
                try queue.retryingWhileBusy(busy: { busy }, {
                    try DockPreflight.needsWrite(value, policy: DockPolicy(), verify: {},
                                                 copy: { copy(DockPreflight.attributes) }, legacy: legacy,
                                                 writable: { true })
                })
            }, verifyOwner: {}, write: {
                writes += 1
                minimized = value
                app.freeAt = clock.now + BusyAppSwitchTests.animation
                return .success
            }, read: { try DockReadback.read(restoring: !value, copy: self.copy, legacy: self.legacy) })
            else { return nil }
            return { try finish.run() }
        }
    }

    /// Returns the windows that the switch left as they were.
    @discardableResult
    private func leave(_ windows: [Window], _ clock: Clock, home: UUID, away: UUID,
                       elsewhere: Set<ObjectIdentifier> = []) throws -> [Window] {
        let group = WindowGroup<Window>()
        for window in windows.reversed() {
            group.bind(window, to: elsewhere.contains(ObjectIdentifier(window)) ? UUID() : home)
        }
        let queue = DockConfirmationQueue(now: { clock.now }, pause: { clock.now += .milliseconds(6) })
        try group.transitionBatched(
            to: away, read: { try $0.read(queue) }, begin: { try $0.begin($1, queue) },
            write: { window, value in try window.begin(value, queue)?() }, commit: {})
        return group.skipped
    }

    /// The observed case. One window of the app belongs here and another to a third workspace.
    @Test func hidesTwoWindowsOfAnAppThatIsBusyWithTheFirst() throws {
        let clock = Clock()
        let edge = App(clock), first = App(clock), second = App(clock)
        let here = Window(edge, clock), third = Window(edge, clock)
        let windows = [here, Window(first, clock), Window(second, clock), third]
        let start = clock.now
        try leave(windows, clock, home: UUID(), away: UUID(), elsewhere: [ObjectIdentifier(third)])
        #expect(windows.allSatisfy { $0.minimized && $0.writes == 1 })
        #expect(clock.now - start < .milliseconds(2500))
    }

    @Test func hidesFourWindowsOfOneBusyApp() throws {
        let clock = Clock()
        let app = App(clock)
        let windows = (0..<4).map { _ in Window(app, clock) }
        try leave(windows, clock, home: UUID(), away: UUID())
        #expect(windows.allSatisfy { $0.minimized && $0.writes == 1 })
    }

    /// It used to stop the whole switch and bring the healthy window back.
    @Test func anAppThatNeverAnswersIsLeftWithoutAWrite() throws {
        let clock = Clock()
        let healthy = App(clock), hung = App(clock)
        hung.answers = false
        let window = Window(healthy, clock), stuck = Window(hung, clock)
        let start = clock.now
        let left = try leave([window, stuck], clock, home: UUID(), away: UUID())
        #expect(stuck.writes == 0 && !stuck.minimized)
        #expect(left.count == 1 && left.first === stuck)
        // The healthy window is put away all the same.
        #expect(window.minimized && window.writes == 1)
        #expect(clock.now - start < .seconds(4))
    }

    @Test func nothingIsRepeatedWithoutAPendingChangeOrABusyReply() throws {
        struct Problem: Error {}
        let queue = DockConfirmationQueue(pause: {})
        var calls = 0
        func check() throws { calls += 1; throw Problem() }
        #expect(throws: Problem.self) { try queue.retryingWhileBusy(busy: { true }, check) }
        #expect(calls == 1)
        let pending = try queue.begin(to: true, verifyOwner: {}, write: { .success }, read: { true })
        #expect(throws: Problem.self) { try queue.retryingWhileBusy(busy: { false }, check) }
        #expect(calls == 2)
        #expect(throws: Problem.self) { try queue.retryingWhileBusy(busy: { true }, check) }
        #expect(calls == 4)
        try pending.run()
    }

    /// Dock can finish the first of several requests last. A late first sample must not shorten its deadline.
    @Test func requestsIssuedTogetherShareTheDeadlineWhenSampledLate() throws {
        let clock = Clock()
        let start = clock.now
        let queue = DockConfirmationQueue(now: { clock.now }, pause: { clock.now += .milliseconds(10) })
        let first = try queue.begin(to: true, verifyOwner: {}, write: { .success },
                                    read: { clock.now >= start + .milliseconds(1180) })
        let second = try queue.begin(to: true, verifyOwner: {}, write: { .success },
                                     read: { clock.now >= start + .milliseconds(590) })
        clock.now += .milliseconds(500)
        try first.run()
        try second.run()
    }
}
