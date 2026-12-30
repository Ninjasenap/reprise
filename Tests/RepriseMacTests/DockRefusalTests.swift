import ApplicationServices
import RepriseCore
@testable import RepriseMac
import Testing

/// A linked window that the Dock cannot take must not stop a switch. The windows answer as a live app would,
/// through the same preflight, queue and group as a real switch. Nothing here is a real window.
@MainActor
struct DockRefusalTests {
    private struct Lost: Error {}

    @MainActor
    private final class Clock {
        var now = ContinuousClock.now
    }

    @MainActor
    private final class Window {
        var minimized = false
        var fullScreen = false
        var settable = true
        /// Accepts a request and never carries it out.
        var ignoresWrites = false
        /// The process behind the handle is gone.
        var lost = false
        var writes = 0

        private func copy(_ names: [String]) -> (AXError, CFArray?) {
            let values: [String: Any] = [
                kAXRoleAttribute: kAXWindowRole, kAXMinimizedAttribute: minimized,
                kAXSubroleAttribute: kAXStandardWindowSubrole, "AXFullScreen": fullScreen,
            ]
            return (.success, names.map { values[$0]! } as CFArray)
        }

        private func legacy(_ name: String) -> (AXError, CFTypeRef?) {
            let (status, values) = copy([name])
            return (status, values.map { ($0 as NSArray)[0] as AnyObject })
        }

        func read() throws -> Bool {
            try DockReadback.observe(verify: {}, copy: copy, legacy: legacy)
        }

        /// The same entry point as the live adapter.
        func begin(_ value: Bool, _ queue: DockConfirmationQueue) throws -> (@MainActor () throws -> Void)? {
            guard let finish = try queue.begin(to: value, preflight: {
                try DockPreflight.needsWrite(value, policy: DockPolicy(), verify: {},
                                             copy: { copy(DockPreflight.attributes) }, legacy: legacy,
                                             writable: { settable })
            }, verifyOwner: { if self.lost { throw Lost() } }, write: {
                writes += 1
                if !ignoresWrites { minimized = value }
                return .success
            }, read: { try DockReadback.read(restoring: !value, copy: self.copy, legacy: self.legacy) })
            else { return nil }
            return { try finish.run() }
        }
    }

    @MainActor
    private final class Desk {
        let group = WindowGroup<Window>()
        let queue: DockConfirmationQueue
        let home = UUID(), away = UUID()
        var saves = 0

        init() {
            let clock = Clock()
            queue = DockConfirmationQueue(now: { clock.now }, pause: { clock.now += .milliseconds(6) })
        }

        func link(_ window: Window) -> Window {
            group.bind(window, to: home)
            return window
        }

        func go(to id: UUID) throws {
            try group.transitionBatched(
                to: id, read: { try $0.read() }, begin: { try $0.begin($1, self.queue) },
                write: { window, value in try window.begin(value, self.queue)?() }, commit: { self.saves += 1 })
        }
    }

    /// Reported by two reviewers. After the green button on a linked window, no switch away worked.
    @Test func aLinkedWindowInFullScreenIsLeftInItsSpaceWithoutAReport() throws {
        let desk = Desk()
        let sibling = desk.link(Window()), full = desk.link(Window())
        full.fullScreen = true
        try desk.go(to: desk.away)
        #expect(desk.saves == 1 && sibling.minimized)
        #expect(full.writes == 0 && !full.minimized)
        // It is not in the way, so nothing is reported. The link stands and Reprise owes the window nothing.
        #expect(desk.group.skipped.isEmpty)
        #expect(desk.group.owner(of: full) == desk.home && desk.group.unowned(full))

        // The way back asks nothing of it. Once it has left full screen, it is put away like any other window.
        try desk.go(to: desk.home)
        #expect(full.writes == 0 && !sibling.minimized)
        full.fullScreen = false
        try desk.go(to: desk.away)
        #expect(full.minimized && full.writes == 1 && desk.group.skipped.isEmpty)
        try desk.go(to: desk.home)
        #expect(!full.minimized && desk.saves == 4)
    }

    /// The same stop was reported for a window that says it cannot be minimized. That one is reported.
    @Test func aLinkedWindowThatCannotBeMinimizedIsLeftAndListed() throws {
        let desk = Desk()
        let sibling = desk.link(Window()), fixed = desk.link(Window())
        fixed.settable = false
        try desk.go(to: desk.away)
        #expect(desk.saves == 1 && sibling.minimized)
        #expect(fixed.writes == 0 && !fixed.minimized)
        #expect(desk.group.skipped.count == 1 && desk.group.skipped.first === fixed)
        #expect(desk.group.owner(of: fixed) == desk.home && desk.group.unowned(fixed))
    }

    /// A window that Reprise put in the Dock and that cannot come out stays owed, also if it claims full screen.
    @Test(arguments: [false, true])
    func aWindowThatCannotComeBackIsListedAndStillOwed(fullScreen: Bool) throws {
        let desk = Desk()
        let window = desk.link(Window())
        try desk.go(to: desk.away)
        #expect(window.minimized)
        window.fullScreen = fullScreen
        window.settable = fullScreen
        try desk.go(to: desk.home)
        #expect(desk.saves == 2 && window.minimized && window.writes == 1)
        #expect(desk.group.skipped.first === window && !desk.group.unowned(window))
        window.fullScreen = false
        window.settable = true
        #expect(desk.group.releaseAll(read: { try $0.read() },
                                      write: { window, value in try window.begin(value, desk.queue)?() }) == 0)
        #expect(!window.minimized)
    }

    /// The stop and the rollback remain for a request that was sent and never confirmed.
    @Test func anUnconfirmedRequestStillStopsTheSwitchAndIsTakenBack() throws {
        let desk = Desk()
        let sibling = desk.link(Window()), stuck = desk.link(Window()), full = desk.link(Window())
        full.fullScreen = true
        stuck.ignoresWrites = true
        #expect(throws: DockConfirmation.Failure.timeout) { try desk.go(to: desk.away) }
        #expect(desk.saves == 0 && stuck.writes == 1)
        // The window that did go to the Dock is brought back. The one that was left is still untouched.
        #expect(!sibling.minimized && sibling.writes == 2 && full.writes == 0)
        // The request may still land, so Reprise keeps the window in mind.
        #expect(!desk.group.unowned(stuck) && desk.group.unowned(full) && desk.group.unowned(sibling))
    }

    // MARK: What counts as sent

    private func begin(
        on queue: DockConfirmationQueue = .init(pause: {}), preflight: () throws -> Bool = { true },
        owner: @escaping @MainActor () throws -> Void = {}, write: () -> AXError = { .success }
    ) throws -> DockFinish? {
        try queue.begin(to: true, preflight: preflight, verifyOwner: owner, write: write, read: { true })
    }

    @Test func aFailedCheckBeforeTheWriteProvesThatNothingWasAsked() throws {
        var writes = 0
        func write() -> AXError { writes += 1; return .success }
        let invalid = DockConfirmation.Failure.invalidValue
        let causes: [(DockConfirmation.Failure, Bool)] = [(invalid, false), (.timeout, false), (.fullScreen, true)]
        for (cause, outOfTheWay) in causes {
            do {
                _ = try begin(preflight: { throw cause }, write: write)
                Issue.record("A failed check must refuse the change")
            } catch let refusal as UnissuedChange {
                #expect(refusal.cause as? DockConfirmation.Failure == cause && refusal.outOfTheWay == outOfTheWay)
                // The reason keeps its wording wherever it is shown.
                #expect(refusal.localizedDescription == invalid.localizedDescription)
            }
        }
        // The owner is checked once more immediately before the setter.
        do {
            _ = try begin(owner: { throw Lost() }, write: write)
            Issue.record("A lost owner must refuse the change")
        } catch let refusal as UnissuedChange {
            #expect(refusal.cause is Lost && !refusal.outOfTheWay)
        }
        #expect(writes == 0)
        #expect(try begin(preflight: { false }, write: write) == nil && writes == 0)
    }

    @Test func fromTheSetterOnTheOutcomeIsUnknown() throws {
        // A rejected setter has still been called.
        #expect(throws: DockConfirmation.Failure.write(AXError.failure.rawValue)) {
            _ = try begin(write: { .failure })
        }
        // A busy reply is accepted, and the confirmation decides.
        let finish = try #require(try begin(write: { .cannotComplete }))
        try finish.run()
    }
}
