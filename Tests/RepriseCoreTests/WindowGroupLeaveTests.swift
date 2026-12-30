import Foundation
import RepriseCore
import Testing

/// A switch degrades window by window. Only a request whose outcome is unknown, or a failed save, stops it.
/// All windows are synthetic.
@MainActor
struct WindowGroupLeaveTests {
    private enum Fault: Error { case read, refused, write, save }

    /// What `begin` does instead of changing the window.
    private enum Refusal {
        /// Nothing was asked of the window.
        case unissued
        /// As `unissued`, for a window that is not in the way as it is.
        case outOfTheWay
        /// The request may have been sent.
        case unknown
    }

    enum Trouble: CaseIterable { case unreadable, refused, refusedOutOfTheWay }

    private final class Window {
        let name: String
        var minimized = false
        /// Its app answers no question about this window.
        var silent = false
        var refusal: Refusal?

        init(_ name: String) { self.name = name }
    }

    @MainActor
    private final class Rig {
        let group = WindowGroup<Window>()
        let a = UUID(), b = UUID(), c = UUID()
        var trace: [String] = []
        var saves = 0
        var failingSave = false
        /// Accepts the request and never confirms it.
        var unconfirmed: Window?

        /// The window linked last is asked first on the way out.
        func link(_ name: String, to id: UUID) -> Window {
            let window = Window(name)
            group.bind(window, to: id)
            return window
        }

        func set(_ trouble: Trouble?, on window: Window) {
            window.silent = trouble == .unreadable
            switch trouble {
            case .refused: window.refusal = .unissued
            case .refusedOutOfTheWay: window.refusal = .outOfTheWay
            case .unreadable, nil: window.refusal = nil
            }
        }

        func read(_ window: Window) throws -> Bool {
            trace.append("read \(window.name)")
            if window.silent { throw Fault.read }
            return window.minimized
        }

        func begin(_ window: Window, _ hide: Bool) throws -> (@MainActor () throws -> Void)? {
            trace.append("begin \(window.name)")
            switch window.refusal {
            case .unissued: throw UnissuedChange(cause: Fault.refused)
            case .outOfTheWay: throw UnissuedChange(cause: Fault.refused, outOfTheWay: true)
            case .unknown: throw Fault.write
            case nil: break
            }
            if window !== unconfirmed { window.minimized = hide }
            return { if window === self.unconfirmed { throw Fault.write } }
        }

        func write(_ window: Window, _ hide: Bool) {
            trace.append("write \(window.name)")
            window.minimized = hide
        }

        func go(to id: UUID) throws {
            try group.transitionBatched(
                to: id, read: { try self.read($0) }, begin: { try self.begin($0, $1) },
                write: { self.write($0, $1) },
                commit: {
                    self.saves += 1
                    if self.failingSave { throw Fault.save }
                })
        }

        func release() -> Int {
            group.releaseAll(read: { try self.read($0) }, write: { self.write($0, $1) })
        }

        func events(for window: Window) -> [String] { trace.filter { $0.hasSuffix(" " + window.name) } }
    }

    // MARK: Windows that were asked nothing

    /// Reported by two reviewers: one linked window that cannot be read stops the whole switch.
    @Test func aLinkedWindowThatCannotBeReadIsLeftAndListed() throws {
        let rig = Rig()
        let other = rig.link("other", to: rig.a), stubborn = rig.link("stubborn", to: rig.a)
        stubborn.silent = true
        try rig.go(to: rig.b)
        #expect(rig.saves == 1 && other.minimized && !stubborn.minimized)
        #expect(rig.group.skipped.count == 1 && rig.group.skipped.first === stubborn)
        // Nothing was asked of it, so Reprise owes it nothing and its link stands.
        #expect(rig.events(for: stubborn) == ["read stubborn"])
        #expect(rig.group.owner(of: stubborn) == rig.a && rig.group.unowned(stubborn))
    }

    /// Reported by two reviewers: a refusal before the request, as for a window that cannot be minimized, stops
    /// the whole switch.
    @Test func aLinkedWindowWhoseChangeIsRefusedIsLeftAndListed() throws {
        let rig = Rig()
        let other = rig.link("other", to: rig.a), stubborn = rig.link("stubborn", to: rig.a)
        stubborn.refusal = .unissued
        try rig.go(to: rig.b)
        #expect(rig.saves == 1 && other.minimized && !stubborn.minimized)
        #expect(rig.group.skipped.count == 1 && rig.group.skipped.first === stubborn)
        // No request was sent, so there is none to confirm and none to take back.
        #expect(rig.events(for: stubborn) == ["read stubborn", "begin stubborn"])
        #expect(rig.group.owner(of: stubborn) == rig.a && rig.group.unowned(stubborn))
    }

    /// A window in a Space of its own is not in the way. Leaving it there is no failure.
    @Test func aWindowThatIsOutOfTheWayIsLeftWithoutAReport() throws {
        let rig = Rig()
        let other = rig.link("other", to: rig.a), full = rig.link("full", to: rig.a)
        full.refusal = .outOfTheWay
        try rig.go(to: rig.b)
        #expect(rig.saves == 1 && other.minimized && !full.minimized && rig.group.skipped.isEmpty)
        #expect(rig.events(for: full) == ["read full", "begin full"])
        #expect(rig.group.owner(of: full) == rig.a && rig.group.unowned(full))
    }

    /// The same holds when each window is written and confirmed in turn.
    @Test func aRefusalIsLeftAloneWithoutBatchingToo() throws {
        let group = WindowGroup<Window>(), home = UUID()
        let other = Window("other"), stubborn = Window("stubborn")
        group.bind(other, to: home)
        group.bind(stubborn, to: home)
        var saved = false
        try group.transition(to: UUID(), read: { $0.minimized }, write: { window, hide in
            if window === stubborn { throw UnissuedChange(cause: Fault.refused) }
            window.minimized = hide
        }, commit: { saved = true })
        #expect(saved && other.minimized && !stubborn.minimized)
        #expect(group.skipped.first === stubborn && group.unowned(stubborn))
    }

    // MARK: The way back

    /// The window is still in view when the user comes back, and may have been changed meanwhile. The switch
    /// back neither fails nor undoes what the user did.
    @Test(arguments: [false, true]) func theWayBackAsksNothingOfAWindowThatWasLeft(minimizedByUser: Bool) throws {
        let rig = Rig()
        let other = rig.link("other", to: rig.a), stubborn = rig.link("stubborn", to: rig.a)
        stubborn.refusal = .unissued
        try rig.go(to: rig.b)
        stubborn.minimized = minimizedByUser
        rig.trace = []
        try rig.go(to: rig.a)
        #expect(rig.saves == 2 && !other.minimized && rig.group.skipped.isEmpty)
        #expect(rig.events(for: stubborn).isEmpty && stubborn.minimized == minimizedByUser)
        // Quitting owes it nothing either.
        #expect(rig.release() == 0 && rig.events(for: stubborn).isEmpty)
        #expect(stubborn.minimized == minimizedByUser)
    }

    /// Unlike an unlinked window, a linked one is asked again at every switch.
    @Test func aWindowThatWasLeftIsPutAwayOnceItAnswers() throws {
        let rig = Rig()
        let stubborn = rig.link("stubborn", to: rig.a)
        stubborn.silent = true
        try rig.go(to: rig.b)
        try rig.go(to: rig.c)
        #expect(rig.events(for: stubborn) == ["read stubborn", "read stubborn"])
        #expect(rig.group.skipped.first === stubborn)
        stubborn.silent = false
        try rig.go(to: rig.b)
        #expect(stubborn.minimized && rig.group.skipped.isEmpty && !rig.group.unowned(stubborn))
        try rig.go(to: rig.a)
        #expect(!stubborn.minimized && rig.group.unowned(stubborn))
    }

    /// A window that Reprise put in the Dock and cannot bring back now is listed, and is still owed its return.
    /// The next visit tries again, and so does quitting.
    @Test(arguments: Trouble.allCases, [false, true])
    func aWindowThatCannotComeBackIsListedAndStillOwed(trouble: Trouble, quits: Bool) throws {
        let rig = Rig()
        let window = rig.link("window", to: rig.a), other = rig.link("other", to: rig.a)
        try rig.go(to: rig.b)
        #expect(window.minimized && other.minimized)
        rig.set(trouble, on: window)
        try rig.go(to: rig.a)
        #expect(rig.saves == 2 && !other.minimized && window.minimized)
        #expect(rig.group.skipped.count == 1 && rig.group.skipped.first === window)
        #expect(!rig.group.unowned(window) && !rig.events(for: window).contains("write window"))

        rig.set(nil, on: window)
        if quits {
            #expect(rig.release() == 0)
        } else {
            try rig.go(to: rig.b)
            try rig.go(to: rig.a)
            #expect(rig.group.skipped.isEmpty)
        }
        #expect(!window.minimized && rig.group.unowned(window))
    }

    /// While it still cannot be asked, quitting keeps count of it.
    @Test func quittingCountsAWindowThatStillCannotComeBack() throws {
        let rig = Rig()
        let window = rig.link("window", to: rig.a)
        try rig.go(to: rig.b)
        window.silent = true
        try rig.go(to: rig.a)
        #expect(rig.release() == 1 && window.minimized)
    }

    // MARK: What still stops a switch

    /// A request that may have been sent still stops the switch. Everything that was changed is taken back,
    /// and a window that was left is asked nothing more.
    @Test(arguments: [false, true])
    func anUnknownOutcomeStillStopsTheSwitchAndRollsItBack(atConfirmation: Bool) throws {
        let rig = Rig()
        let doubtful = rig.link("doubtful", to: rig.a), left = rig.link("left", to: rig.a)
        let other = rig.link("other", to: rig.a)
        left.refusal = .unissued
        if atConfirmation { rig.unconfirmed = doubtful } else { doubtful.refusal = .unknown }
        #expect(throws: Fault.write) { try rig.go(to: rig.b) }
        #expect(rig.saves == 0 && !other.minimized && !doubtful.minimized && !left.minimized)
        #expect(rig.events(for: other).contains("write other"))
        #expect(rig.events(for: left) == ["read left", "begin left"])
        // The request may still land, so Reprise keeps that window in mind. The others are nobody's to restore.
        #expect(!rig.group.unowned(doubtful) && rig.group.unowned(left) && rig.group.unowned(other))
        #expect(rig.release() == 0)
    }

    /// A failed save still takes everything back.
    @Test func aFailedSaveStillRollsEverythingBack() throws {
        let rig = Rig()
        let left = rig.link("left", to: rig.a), other = rig.link("other", to: rig.a)
        left.silent = true
        rig.failingSave = true
        #expect(throws: Fault.save) { try rig.go(to: rig.b) }
        #expect(rig.saves == 1 && !other.minimized && rig.events(for: other).contains("write other"))
        #expect(rig.events(for: left) == ["read left"])
        #expect(rig.group.unowned(other) && rig.group.unowned(left))
    }

    // MARK: Unlinked windows and the caller's own list

    /// An unlinked window that was asked nothing gets no request either, and is not asked again at every switch.
    @Test func anUnlinkedWindowThatIsRefusedGetsNoRequest() throws {
        let rig = Rig()
        let guest = Window("guest")
        rig.group.remember(guest, in: [rig.a])
        guest.refusal = .unissued
        try rig.go(to: rig.b)
        #expect(rig.group.skipped.first === guest && rig.events(for: guest) == ["read guest", "begin guest"])
        try rig.go(to: rig.c)
        #expect(rig.group.skipped.isEmpty && rig.events(for: guest).count == 2)
    }

    @Test func theCallerCanListWindowsThatItLeftItself() throws {
        let rig = Rig()
        let window = rig.link("window", to: rig.a), stubborn = rig.link("stubborn", to: rig.a)
        stubborn.silent = true
        try rig.go(to: rig.b)
        // Each window once, and only those that the group knows.
        rig.group.noteSkipped([window, stubborn, window, Window("unknown")])
        #expect(rig.group.skipped.count == 2 && rig.group.skipped.contains { $0 === window })
        // The list describes one switch only.
        stubborn.silent = false
        try rig.go(to: rig.a)
        #expect(rig.group.skipped.isEmpty)
    }
}
