import AppKit
import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
private final class Window {
    var minimized = false
}

/// Windows that leave a workspace because the user unlinks or minimizes them. No real window or input is used.
@MainActor
struct MinimizedLinksTests {
    private struct Refusal: Error {}
    private let group = WindowGroup<Window>()
    private let a = UUID(), b = UUID()
    private func zone(_ index: Int) throws -> SharedZone {
        try #require(SharedZone(display: "D", template: ZoneTemplate(name: "Test", widths: [50, 50], rows: 1), index: index))
    }
    private func input(_ presses: UInt32, _ seconds: Double = 0) -> InputCount {
        InputCount(presses: presses, secondsSince: seconds)
    }
    private func outcome(_ window: Window, reserved: Bool = false, ended: Bool = false,
                         minimized: Bool? = true, hidden: Bool? = false) -> Desktop.MinimizedOutcome? {
        Desktop.minimizedOutcome(of: window, in: a, group: group, reserved: reserved, ended: ended,
                                 minimized: { minimized }, hidden: { hidden })
    }
    private func go(to id: UUID) throws {
        try group.transition(to: id, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
    }
    private func release() -> Int { group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) }

    // MARK: Unlinking minimizes

    @Test func anUnlinkedWindowGoesToTheDockAndBelongsToTheUser() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.unlink(window, from: a)
        try group.putAway(window, read: { $0.minimized }, write: { $0.minimized = $1 })
        #expect(window.minimized && !group.isTracked(window))
        // Quitting Reprise must not bring back what the user put away.
        #expect(release() == 0 && window.minimized)
    }

    @Test func aWindowLinkedElsewhereIsShownThereAgain() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.setShared(window, with: b, true, in: a)
        try group.unlink(window, from: a)
        try group.putAway(window, read: { $0.minimized }, write: { $0.minimized = $1 })
        #expect(window.minimized && !group.unowned(window))
        try go(to: b)
        #expect(!window.minimized)
    }

    /// Unlinked from the menu while it is in the Dock.
    @Test func aWindowAlreadyInTheDockIsStillShownElsewhere() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.setShared(window, with: b, true, in: a)
        window.minimized = true
        try group.unlink(window, from: a)
        try group.putAway(window, read: { $0.minimized }, write: { _, _ in Issue.record("Already minimized") })
        try go(to: b)
        #expect(!window.minimized)
    }

    @Test func aWindowThatCannotBeMinimizedStaysUnlinked() throws {
        let window = Window(), shared = Window()
        group.bind(window, to: a)
        group.bind(shared, to: a)
        try group.setShared(shared, with: b, true, in: a)
        for window in [window, shared] {
            try group.unlink(window, from: a)
            #expect(throws: Refusal.self) {
                try group.putAway(window, read: { $0.minimized }, write: { _, _ in throw Refusal() })
            }
            #expect(throws: (any Error).self) {
                try group.putAway(window, read: { $0.minimized }, write: { _, _ in })
            }
            #expect(!group.isMember(window, of: a) && !window.minimized)
        }
        #expect(group.isMember(shared, of: b))
        // The group accepts new work afterwards.
        try go(to: b)
        let text = Desktop.unlinkedMessage(app: "App", here: "Alfa", siblings: false, others: "", minimized: false)
        #expect(text == "App är inte längre kopplat till Alfa. Fönstret kunde inte minimeras.")
    }

    // MARK: Minimizing unlinks

    @Test func onlyNewInputWellAfterRepriseHasActedCounts() {
        var gate = MinimizeGate()
        let start = ContinuousClock.now, later = start + MinimizeGate.quiet
        #expect(gate.accepts(input(1), now: start))
        gate.mark(input(5), now: start)
        // A late answer from a window that Reprise minimized, also when the user has clicked since.
        #expect(!gate.accepts(input(6), now: start + .milliseconds(1999)))
        #expect(gate.accepts(input(6), now: later))
        // Nobody has touched the Mac since.
        #expect(!gate.accepts(input(5), now: later))
        #expect(gate.accepts(input(6, MinimizeGate.recent), now: later))
        #expect(!gate.accepts(input(6, MinimizeGate.recent + 0.1), now: later))
        let before = gate.generation
        gate.mark(input(6), now: later)
        #expect(gate.generation != before)
    }

    @Test func onlyAVisibleWindowLinkedHereCounts() throws {
        let window = Window()
        #expect(outcome(window) == .ignored)
        group.bind(window, to: b)
        #expect(outcome(window) == .ignored)
        // Not even a second look.
        #expect(outcome(window, minimized: false) == .ignored)
        try group.setShared(window, with: a, true, in: b)
        #expect(outcome(window) == nil)
        #expect(outcome(window, reserved: true) == .ignored)
        #expect(outcome(window, ended: true) == .ignored)
        // The app is hidden as a whole, or does not say.
        #expect(outcome(window, hidden: true) == .ignored)
        #expect(outcome(window, hidden: nil) == .ignored)
        // Not minimized yet, or already brought back. The caller looks once more.
        #expect(outcome(window, minimized: false) == .waiting)
        #expect(outcome(window, minimized: nil) == .waiting)
    }

    @Test func pinnedWindowsAndThoseRepriseMinimizedAreLeftAlone() throws {
        let pinned = Window(), hidden = Window()
        group.bind(pinned, to: a)
        try group.setPinned(pinned, true, in: a)
        #expect(outcome(pinned) == .ignored)
        group.bind(hidden, to: a)
        try go(to: b)
        #expect(hidden.minimized && outcome(hidden) == .ignored)
        // Brought back from the Dock before Reprise has seen it.
        #expect(outcome(hidden, minimized: false) == .ignored)
    }

    @Test func aChangeDuringTheReadsStopsIt() throws {
        let window = Window()
        group.bind(window, to: a)
        let result = Desktop.minimizedOutcome(of: window, in: a, group: group, reserved: false, ended: false,
                                              minimized: { true }, hidden: {
            group.detach(window)
            return false
        })
        #expect(result == .ignored)
    }

    @Test func minimizingEndsOnlyThisLink() throws {
        let window = Window(), single = Window()
        group.bind(window, to: a)
        group.bind(single, to: a)
        try group.setShared(window, with: b, true, in: a)
        try group.setZone(zone(1), for: window, in: a)
        for each in [window, single] { each.minimized = true }
        #expect(try Desktop.unlinkMinimized(window, from: a, group: group) == zone(1))
        #expect(try Desktop.unlinkMinimized(single, from: a, group: group) == nil)
        #expect(!group.isMember(window, of: a) && group.isMember(window, of: b))
        try go(to: b)
        #expect(!window.minimized)
        #expect(!group.isTracked(single) && single.minimized)
        #expect(throws: (any Error).self) { try Desktop.unlinkMinimized(single, from: a, group: group) }
    }

    @Test func theZoneComesBackOnceUnlessSomethingElseWasChosen() throws {
        var zones = MinimizedZones<Int>(same: ==)
        zones.keep(try zone(0), of: 1, in: a, saved: nil)
        zones.keep(try zone(1), of: 1, in: b, saved: nil)
        #expect(zones.take(2, in: a, saved: nil) == nil)
        #expect(try zones.take(1, in: a, saved: nil) == zone(0))
        #expect(zones.take(1, in: a, saved: nil) == nil)
        #expect(try zones.take(1, in: b, saved: zone(0)) == nil)
        // The app's other window is placed there meanwhile.
        zones.keep(try zone(0), of: 1, in: a, saved: try zone(0))
        #expect(try zones.take(1, in: a, saved: zone(1)) == nil)
        zones.keep(try zone(0), of: 1, in: a, saved: nil)
        zones.forget(1, in: a)
        #expect(zones.take(1, in: a, saved: nil) == nil)
        // The latest state counts, also without a zone.
        zones.keep(try zone(0), of: 1, in: a, saved: nil)
        zones.keep(nil, of: 1, in: a, saved: nil)
        #expect(zones.take(1, in: a, saved: nil) == nil)
        zones.keep(try zone(0), of: 1, in: a, saved: nil)
        zones.prune { $0 == 1 }
        #expect(zones.take(1, in: a, saved: nil) == nil)
    }

    @Test func aPendingSaveEndsWithTheLastLink() {
        let pending = AutoLinkPending<Window>(), window = Window()
        let token = pending.begin(window)
        pending.cancel(window)
        #expect(!pending.contains(window) && !pending.finish(window, token))
    }

    @Test func linkChangesAreAnnounced() throws {
        var count = 0
        group.changed = { count += 1 }
        let window = Window()
        group.bind(window, to: a)
        #expect(count > 0)
        count = 0
        try group.unlink(window, from: a)
        #expect(count > 0)
    }

    // MARK: Out of view before an interruption

    /// With unlinking off, a minimized window stays linked. Sleep, a lock or a change of displays must not bring
    /// it back: only what was in view before is brought out.
    @Test func whatTheUserHadPutAwayIsNotBroughtOutAfterAnInterruption() {
        typealias Service = MinimizedLinkService
        for unlinks in [true, false] {
            #expect(Service.fate(arriving: false, protected: true, unlinks: unlinks, kept: true) == .keep)
            #expect(Service.fate(arriving: false, protected: true, unlinks: unlinks, kept: false) == .show)
            #expect(Service.fate(arriving: true, protected: true, unlinks: unlinks, kept: true) == .later)
        }
        // Without an interruption the setting decides, as before.
        #expect(Service.fate(arriving: false, protected: false, unlinks: true, kept: true) == .unlink)
        #expect(Service.fate(arriving: false, protected: false, unlinks: false, kept: true) == .keep)
    }

    @Test func aWindowIsRememberedAsPutAwayUntilItIsSeenInViewOrTheWorkspaceChanges() {
        var kept = KeptWindows<Window>(same: ===)
        let visit = UUID(), first = Window(), second = Window(), third = Window()
        #expect(!kept.contains(first, in: visit))
        kept.update([first, second], in: visit, unread: { _ in false })
        #expect(kept.contains(first, in: visit) && kept.contains(second, in: visit) && !kept.contains(third, in: visit))
        // The next look finds only the second one out of view. The first one has come back.
        kept.update([second], in: visit, unread: { _ in false })
        #expect(!kept.contains(first, in: visit) && kept.contains(second, in: visit))
        // An app that did not answer says nothing about its window, which is still taken as put away.
        kept.update([third], in: visit, unread: { $0 === second })
        #expect(kept.contains(second, in: visit) && kept.contains(third, in: visit))
        kept.update([third, third], in: visit, unread: { _ in false })
        #expect(!kept.contains(second, in: visit) && kept.contains(third, in: visit))
        // A switch brings every linked window out, so nothing is remembered from an earlier visit.
        let next = UUID()
        #expect(!kept.contains(third, in: next))
        kept.update([first], in: next, unread: { _ in true })
        #expect(kept.contains(first, in: next) && !kept.contains(third, in: next) && !kept.contains(first, in: visit))
    }

    // MARK: While the user is away

    private static let locked = Notification.Name("com.apple.screenIsLocked")
    private static let unlocked = Notification.Name("com.apple.screenIsUnlocked")

    @Test func aLockCountsLikeSleepAndAnotherUsersSession() {
        let service = MinimizedLinkService()
        service.note(Self.locked)
        #expect(service.isSuspended)
        service.note(NSWorkspace.screensDidSleepNotification)
        service.note(NSWorkspace.screensDidWakeNotification)
        #expect(service.isSuspended)
        service.note(Self.unlocked)
        #expect(!service.isSuspended)
        service.note(Notification.Name("test.reprise.other"))
        #expect(!service.isSuspended)
    }

    /// The system does not always say that the user is back. What it once said is then checked against what can
    /// be read, so that the look for windows out of view is not held for good.
    @Test func aReturnThatWasNeverToldDoesNotHoldTheLookForGood() {
        let service = MinimizedLinkService()
        let start = SuspendingClock.now, soon = start + .seconds(5)
        let late = start + MinimizedLinkService.grace + .seconds(1)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification, Self.locked] {
            service.note(name, now: start)
        }
        // A fresh notice stands whatever is read. The system may say it before it is so.
        service.confirmAway(now: soon) { _ in false }
        #expect(service.isSuspended)
        // Later, each one stands only while it can still be read.
        var asked: [MinimizedLinkService.Absence] = []
        service.confirmAway(now: late) { kind in
            asked.append(kind)
            return kind == .session
        }
        #expect(Set(asked) == [.screens, .session, .lock])
        #expect(service.isSuspended)
        service.confirmAway(now: late) { _ in false }
        #expect(!service.isSuspended)
        // A notice that the Mac will sleep cannot be read. It ends by itself, in time awake.
        service.note(NSWorkspace.willSleepNotification, now: start)
        service.confirmAway(now: soon) { _ in true }
        #expect(service.isSuspended)
        service.confirmAway(now: late) { _ in true }
        #expect(!service.isSuspended)
        // The first notice counts. One repeated later does not start the time over.
        service.note(Self.locked, now: start)
        service.note(Self.locked, now: late)
        service.confirmAway(now: late) { _ in false }
        #expect(!service.isSuspended)
    }

    @Test func theSettingIsOnUntilTurnedOffAndUpdatesAreMerged() async throws {
        let name = "test.reprise.minimized." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let service = MinimizedLinkService(defaults: defaults)
        #expect(service.enabled)
        service.setEnabled(false)
        #expect(!MinimizedLinkService(defaults: defaults).enabled)
        var runs = 0
        for _ in 0..<3 { service.schedule { runs += 1 } }
        await service.waitForUpdate()
        #expect(runs == 1)
        service.schedule { runs += 1 }
        await service.waitForUpdate()
        #expect(runs == 2)
    }
}
