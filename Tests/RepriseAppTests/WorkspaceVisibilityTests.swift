import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

private struct CommitFailure: Error {}
private struct AppFailure: Error {}

@MainActor
private final class FakeApp {
    var openWindows: Set<UUID> = []
    var hidden = false
    var inView = false
    var ended = false
    var supportsHide = true
    var failingReveals = 0
    var failAfterReveal = false
    var failAfterHide = false
    var manualHideDuringPreflight = false
    var delayNextHide = false
    var pendingHide = false
    /// Taking a hide back does not stop it from landing afterwards.
    var ignoresTakeBack = false
    /// Answers no question and confirms no request, like an app that hangs.
    var silent = false
    var pendingReveal = false
    /// The process check before a reveal fails, so nothing is sent.
    var refusesReveal = false
    var writes: [Bool] = []
    var didWrite: (Bool) -> Void = { _ in }
    /// Full membership checks, including attempts that require the Dock path.
    var hidePreflights = 0

    func landPendingHide() {
        if pendingHide { hidden = true }
        pendingHide = false
    }

    /// The app answers again and carries out what it was sent meanwhile.
    func wake() {
        silent = false
        if pendingReveal { hidden = false }
        pendingReveal = false
    }
}

@MainActor
private final class FakeWindow: WorkspaceAppWindow {
    let id = UUID()
    let app: FakeApp
    var minimized: Bool
    var dockWrites: [Bool] = []

    init(_ app: FakeApp, minimized: Bool) {
        self.app = app
        self.minimized = minimized
        app.openWindows.insert(id)
    }

    var applicationEnded: Bool { app.ended }

    func sameApplication(as other: FakeWindow) -> Bool { app === other.app }

    func applicationHidden() throws -> Bool {
        guard !app.ended, !app.silent else { throw AppFailure() }
        return app.hidden
    }

    /// `inView` is an app that says it is hidden although its windows are shown.
    func applicationConcealed() throws -> Bool { try applicationHidden() && !app.inView }

    private func isEligible(_ candidates: [FakeWindow]) throws -> Bool {
        app.hidePreflights += 1
        guard !app.silent, !app.ended && !app.hidden else { throw VisibilityFailure.notAttempted }
        return app.supportsHide && candidates.allSatisfy { !$0.minimized }
            && Set(candidates.map { $0.id }) == app.openWindows
    }

    func setApplicationHidden(_ hidden: Bool, members: [FakeWindow]) throws {
        if hidden {
            guard try isEligible(members) else { throw VisibilityFailure.ineligible }
            if app.manualHideDuringPreflight { app.hidden = true }
            guard !app.ended && !app.hidden else { throw VisibilityFailure.notAttempted }
            if app.delayNextHide {
                app.delayNextHide = false
                app.pendingHide = true
                app.writes.append(true)
                throw AppFailure()
            }
        } else if app.ended {
            throw AppFailure()
        } else if app.refusesReveal {
            throw UnissuedChange(cause: AppFailure())
        } else if app.silent {
            // The request is sent, but nothing confirms it.
            app.writes.append(false)
            app.pendingReveal = true
            throw AppFailure()
        } else if app.failingReveals > 0 {
            app.failingReveals -= 1
            throw AppFailure()
        }
        if hidden || !app.ignoresTakeBack || app.hidden { app.pendingHide = false }
        app.hidden = hidden
        app.writes.append(hidden)
        app.didWrite(hidden)
        if hidden ? app.failAfterHide : app.failAfterReveal { throw AppFailure() }
    }
}

@MainActor
private final class Fixture {
    let group = WindowGroup<FakeWindow>()
    let visibility: WorkspaceVisibility<FakeWindow>
    let a = UUID()
    let b = UUID()
    var excluded: Set<ObjectIdentifier> = []

    init(grace: Duration = .seconds(1)) { visibility = .init(grace: grace) }

    func remember(_ app: FakeApp, in workspaces: Set<UUID> = []) -> FakeWindow {
        let window = FakeWindow(app, minimized: false)
        group.remember(window, in: workspaces)
        return window
    }

    /// Everything that quitting does.
    func quit() -> Int {
        visibility.release() + group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 })
    }

    @discardableResult
    func open(_ app: FakeApp, in workspace: UUID, minimized: Bool = false) -> FakeWindow {
        let window = FakeWindow(app, minimized: minimized)
        group.bind(window, to: workspace)
        return window
    }

    func go(from source: UUID, to target: UUID, failCommit: Bool = false) throws {
        try visibility.transition(group: group, from: source, to: target) { handles in
            excluded = handles
            try group.transitionBatched(
                to: target, excluding: handles,
                read: { $0.minimized },
                begin: { window, hide in
                    window.minimized = hide
                    window.dockWrites.append(hide)
                    return {}
                },
                write: { window, hide in
                    window.minimized = hide
                    window.dockWrites.append(hide)
                },
                commit: { if failCommit { throw CommitFailure() } }
            )
        }
    }

    /// Fails after the app-level changes, without involving the Dock transaction.
    func failPerform(from source: UUID, to target: UUID) throws {
        try visibility.transition(group: group, from: source, to: target) { _ in
            throw CommitFailure()
        }
    }
}

@MainActor
@Suite struct WorkspaceVisibilityTests {
    // MARK: What the app says and what is in view

    /// An app can say that it is hidden although its window is shown. It must leave the screen all the same.
    @Test(arguments: [false, true]) func aWindowInViewIsPutAwayWhateverItsAppSays(linked: Bool) throws {
        let f = Fixture(), app = FakeApp()
        app.hidden = true
        app.inView = true
        let window = linked ? f.open(app, in: f.a) : f.remember(app)
        try f.go(from: f.a, to: f.b)
        #expect(window.minimized && app.writes.isEmpty)
        #expect(f.quit() == 0 && !window.minimized)
    }

    @Test func anAppThatTheUserHidIsLeftAlone() throws {
        let f = Fixture(), app = FakeApp()
        app.hidden = true
        let window = f.remember(app)
        try f.go(from: f.a, to: f.b)
        #expect(!window.minimized && app.writes.isEmpty)
        #expect(f.quit() == 0 && app.hidden)
    }

    @Test(arguments: [false, true]) func aHideWithoutEffectGoesThroughTheDockNextTime(late: Bool) throws {
        let f = Fixture(grace: late ? .seconds(60) : .zero), app = FakeApp()
        let window = f.remember(app)
        try f.go(from: f.a, to: f.b)
        #expect(app.hidden && !window.minimized)
        app.inView = true
        try f.go(from: f.b, to: f.a)
        // Right after the hide, the windows may simply not have left the screen yet.
        #expect(window.minimized == !late && app.hidden == late)
        guard !late else { return }
        app.inView = false
        try f.go(from: f.a, to: f.b)
        #expect(app.writes == [true, false] && window.minimized)
        #expect(f.quit() == 0 && !window.minimized && !app.hidden)
    }

    @Test(arguments: [false, true]) func aHideThatLandsAfterItWasTakenBackIsUndone(quits: Bool) throws {
        let f = Fixture(), app = FakeApp()
        app.delayNextHide = true
        app.ignoresTakeBack = true
        let window = f.remember(app)
        try f.go(from: f.a, to: f.b)
        #expect(window.minimized && !app.hidden)
        app.landPendingHide()
        #expect(app.hidden)
        if !quits {
            try f.go(from: f.b, to: f.a)
            #expect(!app.hidden && window.minimized)
        }
        #expect(f.quit() == 0 && !app.hidden && !window.minimized)
        #expect(app.writes == [true, false, false])
    }

    @Test func aHideThatWorksIsUsedAgain() throws {
        let f = Fixture(grace: .zero), app = FakeApp(), c = UUID()
        let window = f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        try f.go(from: f.b, to: c)
        #expect(app.writes == [true] && app.hidden)
        try f.go(from: c, to: f.a)
        try f.go(from: f.a, to: f.b)
        #expect(app.writes == [true, false, true] && window.dockWrites.isEmpty)
    }

    @Test func anAppThatWasSlowToHideIsNotAskedAgain() throws {
        let f = Fixture(), app = FakeApp()
        app.delayNextHide = true
        let window = f.remember(app)
        try f.go(from: f.a, to: f.b)
        f.group.remember(window, in: [f.a])
        try f.go(from: f.b, to: f.a)
        #expect(!window.minimized)
        try f.go(from: f.a, to: f.b)
        #expect(window.minimized && app.writes == [true, false])
    }

    /// Once the user has brought the window back, the hidden app is the user's own choice.
    @Test func aLaterHideByTheUserIsNotUndoneAtASwitch() throws {
        let f = Fixture(), app = FakeApp()
        app.delayNextHide = true
        let window = f.remember(app)
        try f.go(from: f.a, to: f.b)
        window.minimized = false
        f.group.remember(window, in: [f.a])
        try f.group.settleRestored(window) { $0.minimized }
        app.hidden = true
        try f.go(from: f.b, to: f.a)
        #expect(app.hidden)
    }

    // MARK: Restoring the link of a window that was put away at the start

    @Test(arguments: [false, true]) func aPutAwayWindowGetsItsLinks(inDock: Bool) throws {
        let f = Fixture(), app = FakeApp(), c = UUID()
        app.supportsHide = !inDock
        let window = f.remember(app)
        try f.go(from: UUID(), to: f.a)
        #expect(window.minimized == inDock && app.hidden == !inDock)
        try Desktop.adoptAway(window, plan: .init(workspaces: [f.b, c], zones: [:]), active: f.a, group: f.group)
        #expect(f.group.owner(of: window) != nil && f.group.isMember(window, of: f.b) && f.group.isMember(window, of: c))
        #expect(!f.group.isMember(window, of: f.a))
        #expect(window.minimized == inDock && app.hidden == !inDock)
        try f.go(from: f.a, to: c)
        #expect(!window.minimized && !app.hidden)
        #expect(throws: (any Error).self) {
            try Desktop.adoptAway(window, plan: .init(workspaces: [f.a], zones: [:]), active: f.a, group: f.group)
        }
    }

    @Test(arguments: [false, true]) func aPutAwayWindowThatBelongsHereComesBack(inDock: Bool) throws {
        let f = Fixture(), app = FakeApp(), other = FakeApp()
        app.supportsHide = !inDock
        let window = f.remember(app), stray = f.remember(other)
        try f.go(from: UUID(), to: f.a)
        stray.minimized = false
        other.hidden = false
        try Desktop.adoptAway(window, plan: .init(workspaces: [f.a, f.b], zones: [:]), active: f.a, group: f.group)
        try Desktop.showHere(window, in: f.a, group: f.group, visibility: f.visibility) { only, excluded in
            try f.group.transitionBatched(to: f.a, excluding: excluded, only: only, read: { $0.minimized },
                                          begin: { window, hide in window.minimized = hide; return {} },
                                          write: { $0.minimized = $1 }, commit: {})
        }
        #expect(!window.minimized && !app.hidden)
        #expect(!stray.minimized && !other.hidden)
    }

    /// A switch hid both windows as unlinked before their app's saved link had been looked at. The link names one
    /// workspace, so both belong there. They stay away until that workspace is chosen, and quitting shows them.
    @Test(arguments: [false, true]) func severalPutAwayWindowsGetTheirLinksAndComeBack(inDock: Bool) throws {
        let f = Fixture(), app = FakeApp()
        app.supportsHide = !inDock
        let first = f.remember(app), second = f.remember(app)
        try f.go(from: UUID(), to: f.a)
        #expect(first.minimized == inDock && second.minimized == inDock && app.hidden == !inDock)
        let zone = try #require(SharedZone(display: UUID().uuidString, template: .preset(.thirds), index: 1, fixed: false))
        try Desktop.adoptAway([first, second], plan: .init(workspaces: [f.b], zones: [f.b: zone]), active: f.a,
                              group: f.group)
        #expect(f.group.isMember(first, of: f.b) && f.group.isMember(second, of: f.b))
        #expect(f.group.zone(of: first, in: f.b) == zone && f.group.zone(of: second, in: f.b) == nil)
        #expect(first.minimized == inDock && second.minimized == inDock && app.hidden == !inDock)
        try f.go(from: f.a, to: f.b)
        #expect(!first.minimized && !second.minimized && !app.hidden)
        try f.go(from: f.b, to: f.a)
        #expect(first.minimized == inDock && second.minimized == inDock && app.hidden == !inDock)
        #expect(f.quit() == 0 && !first.minimized && !second.minimized && !app.hidden)
    }

    @Test func returnRestoresDestinationWithoutDockWrites() throws {
        let f = Fixture(), appA = FakeApp(), appB = FakeApp()
        let windows = [f.open(appA, in: f.a), f.open(appA, in: f.a), f.open(appB, in: f.b)]
        try f.go(from: f.a, to: f.b)
        #expect(appA.hidden)
        #expect(!appB.hidden)
        try f.go(from: f.b, to: f.a)
        #expect(!appA.hidden)
        #expect(appB.hidden)
        #expect(appA.writes == [true, false])
        #expect(windows.allSatisfy { $0.dockWrites.isEmpty })
    }

    @Test func exclusiveAppsArePreflightedOnceRegardlessOfWindowCount() throws {
        let f = Fixture(), appA = FakeApp(), appB = FakeApp()
        let windows = [
            f.open(appA, in: f.a), f.open(appB, in: f.a), f.open(appA, in: f.a),
            f.open(appB, in: f.a), f.open(appA, in: f.a),
        ]
        try f.go(from: f.a, to: f.b)
        #expect(appA.hidePreflights == 1)
        #expect(appB.hidePreflights == 1)
        #expect(appA.writes == [true] && appB.writes == [true])
        #expect(f.excluded == Set(windows.map { ObjectIdentifier($0) }))
    }

    @Test(arguments: [false, true])
    func ineligibleAppUsesDockAndIsNeverRevealedLater(unsupported: Bool) throws {
        let f = Fixture(), app = FakeApp()
        let window = f.open(app, in: f.a)
        let sibling = f.open(app, in: f.a)
        if unsupported { app.supportsHide = false } else { app.openWindows.insert(UUID()) }
        #expect(throws: CommitFailure.self) { try f.go(from: f.a, to: f.b, failCommit: true) }
        #expect(app.hidePreflights == 1)
        #expect(app.writes.isEmpty)
        #expect(window.dockWrites == [true, false])
        try f.go(from: f.a, to: f.b)
        #expect(app.hidePreflights == 2)
        #expect(f.excluded.isEmpty)
        #expect(window.minimized)
        app.hidden = true // Hidden by the user, so it is not ours to reveal.
        try f.go(from: f.b, to: f.a)
        #expect(f.visibility.release() == 0)
        #expect(app.hidden && app.writes.isEmpty)
        #expect(window.dockWrites == [true, false, true, false])
        #expect(sibling.dockWrites == window.dockWrites)
    }

    @Test func excludesOnlyExactSetsAndSparesUnrelatedWindows() throws {
        let f = Fixture(), exact = FakeApp(), partial = FakeApp()
        let first = f.open(exact, in: f.a), second = f.open(exact, in: f.a)
        let tracked = f.open(partial, in: f.a)
        partial.openWindows.insert(UUID())
        try f.go(from: f.a, to: f.b)
        #expect(f.excluded == [ObjectIdentifier(first), ObjectIdentifier(second)])
        #expect(exact.writes == [true])
        #expect(partial.writes.isEmpty)
        #expect(tracked.dockWrites == [true])
    }

    @Test func sharedAppUsesIndividualWindowsAcrossProjects() throws {
        let f = Fixture(), app = FakeApp()
        let first = f.open(app, in: f.a), second = f.open(app, in: f.b)
        try f.go(from: f.a, to: f.b)
        #expect(f.excluded.isEmpty)
        #expect(first.minimized)
        #expect(!second.minimized)
        try f.go(from: f.b, to: f.a)
        #expect(!first.minimized)
        #expect(second.minimized)
        #expect(app.writes.isEmpty)
        #expect(app.hidePreflights == 0)
    }

    @Test func pinnedAndManuallyMinimizedWindowsStayUntouched() throws {
        let f = Fixture(), pinApp = FakeApp(), manualApp = FakeApp()
        let pinned = f.open(pinApp, in: f.a), sibling = f.open(pinApp, in: f.a)
        let manual = f.open(manualApp, in: f.a, minimized: true)
        try f.group.setPinned(pinned, true, in: f.a)
        try f.go(from: f.a, to: f.b)
        #expect(f.excluded.isEmpty)
        #expect(sibling.minimized)
        try f.go(from: f.b, to: f.a)
        #expect(!sibling.minimized)
        #expect(manual.minimized)
        #expect(pinned.dockWrites.isEmpty && manual.dockWrites.isEmpty)
        #expect(pinApp.writes.isEmpty && manualApp.writes.isEmpty)
        #expect(pinApp.hidePreflights == 0)
        #expect(manualApp.hidePreflights == 1)
    }

    @Test func timingIncludesRollbackAndSeparatesFailedStorage() throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        var clock = ContinuousClock.now
        let timing = SwitchTiming(now: { clock })
        app.didWrite = { hide in clock += .milliseconds(hide ? 7 : 12) }
        #expect(throws: CommitFailure.self) {
            try f.visibility.transition(group: f.group, from: f.a, to: f.b, timing: timing) { _ in
                try timing.measure(.storage) {
                    clock += .milliseconds(5)
                    throw CommitFailure()
                }
            }
        }
        let report = timing.report(.failed)
        #expect(report.total == .milliseconds(24))
        #expect(report.applications == .milliseconds(19))
        #expect(report.storage == .milliseconds(5))
        #expect(report.dockRequests == 0 && report.dock == .zero)
        #expect(!app.hidden && app.writes == [true, false])
    }

    @Test func failedCommitRollsBackBothDirections() throws {
        let f = Fixture(), appA = FakeApp(), appB = FakeApp(), shared = FakeApp()
        f.open(appA, in: f.a)
        f.open(appB, in: f.b)
        let individual = f.open(shared, in: f.a)
        f.open(shared, in: f.b)
        #expect(throws: CommitFailure.self) { try f.go(from: f.a, to: f.b, failCommit: true) }
        #expect(appA.writes == [true, false])
        #expect(individual.dockWrites == [true, false])
        try f.go(from: f.a, to: f.b)
        #expect(throws: CommitFailure.self) { try f.go(from: f.b, to: f.a, failCommit: true) }
        #expect(appA.hidden)
        #expect(!appB.hidden)
        #expect(individual.minimized)
        #expect(f.visibility.release() == 0)
        #expect(!appA.hidden)
    }

    @Test func releaseRetainsFailedRevealForRetry() throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.failingReveals = 1
        #expect(f.visibility.release() == 1)
        #expect(app.hidden)
        #expect(f.visibility.release() == 0)
        #expect(!app.hidden)
    }

    @Test func failedReleaseAfterMutationNeedsExplicitConfirmation() throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.failAfterReveal = true
        #expect(f.visibility.release() == 1)
        #expect(!app.hidden)
        app.failAfterReveal = false
        #expect(f.visibility.release() == 0)
        #expect(app.writes == [true, false, false])
    }

    @Test func revealThatSucceedsBeforeThrowingIsRolledBack() throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.failAfterReveal = true
        #expect(throws: AppFailure.self) { try f.go(from: f.b, to: f.a) }
        #expect(app.hidden && app.writes == [true, false, true])
        app.failAfterReveal = false
        #expect(f.visibility.release() == 0 && !app.hidden)
    }

    @Test(arguments: [false, true]) func deadProcessIsForgottenWithoutWrites(returning: Bool) throws {
        let f = Fixture(), dead = FakeApp(), alive = FakeApp()
        f.open(dead, in: f.a)
        f.open(alive, in: f.a)
        try f.go(from: f.a, to: f.b)
        dead.ended = true
        if returning { try f.go(from: f.b, to: f.a) }
        #expect(f.visibility.release() == 0)
        #expect(dead.writes == [true])
        #expect(alive.writes == [true, false])
    }

    @Test(arguments: [false, true])
    func anAppTheUserHidIsLeftAloneWithoutStoppingTheSwitch(supportsHide: Bool) throws {
        let f = Fixture(), app = FakeApp()
        app.supportsHide = supportsHide
        app.hidden = true
        let window = f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        try f.go(from: f.b, to: f.a)
        #expect(f.visibility.release() == 0)
        #expect(app.hidden && app.writes.isEmpty && window.dockWrites.isEmpty)
    }

    /// The user hid the app between Reprise's check and its request. Nothing was sent, so the switch goes on
    /// and the app stays as the user left it. This used to stop the whole switch.
    @Test func manualHideDuringPreflightIsLeftAloneWithoutRevealingIt() throws {
        let f = Fixture(), manual = FakeApp(), prior = FakeApp()
        let window = f.open(manual, in: f.a)
        f.open(prior, in: f.a) // Most recently bound, so hidden first.
        manual.manualHideDuringPreflight = true
        try f.go(from: f.a, to: f.b)
        #expect(manual.hidePreflights == 1)
        #expect(window.dockWrites.isEmpty && f.excluded.contains(ObjectIdentifier(window)))
        #expect(prior.hidden && prior.writes == [true])
        #expect(!f.visibility.claims(window) && f.group.unowned(window))
        // The way back shows the others and asks nothing of the app that the user hid.
        try f.go(from: f.b, to: f.a)
        #expect(prior.writes == [true, false])
        #expect(f.visibility.release() == 0)
        #expect(manual.hidden && manual.writes.isEmpty && window.dockWrites.isEmpty)
    }

    @Test(arguments: [false, true])
    func uncertainHideIsRolledBackWithEarlierHides(delayed: Bool) throws {
        let f = Fixture(), uncertain = FakeApp(), prior = FakeApp()
        let window = f.open(uncertain, in: f.a)
        f.open(prior, in: f.a) // Most recently bound, so hidden first.
        uncertain.delayNextHide = delayed
        uncertain.failAfterHide = !delayed
        #expect(throws: AppFailure.self) { try f.go(from: f.a, to: f.b) }
        uncertain.landPendingHide()
        #expect(!uncertain.hidden && uncertain.writes == [true, false])
        #expect(!prior.hidden && prior.writes == [true, false])
        #expect(uncertain.hidePreflights == 1 && prior.hidePreflights == 1)
        #expect(window.dockWrites.isEmpty)
        #expect(f.visibility.release() == 0)
    }

    @Test(arguments: [false, true])
    func delayedUnconfirmedHideIsRevealedOnRelease(landsBeforeRetry: Bool) throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        app.delayNextHide = true
        app.failingReveals = 2
        #expect(throws: Desktop.Problem.incomplete) { try f.go(from: f.a, to: f.b) }
        #expect(!app.hidden && app.pendingHide)
        #expect(f.visibility.release() == 1)
        if landsBeforeRetry { app.landPendingHide() }
        #expect(f.visibility.release() == 0)
        app.landPendingHide()
        #expect(!app.hidden && app.writes == [true, false])
    }

    @Test func uncertainHideIsReconciledBeforeNextTransition() throws {
        let f = Fixture(), app = FakeApp()
        let window = f.open(app, in: f.a)
        app.delayNextHide = true
        app.failingReveals = 1
        #expect(throws: Desktop.Problem.incomplete) { try f.go(from: f.a, to: f.b) }
        try f.go(from: f.a, to: f.b)
        #expect(app.hidden && app.writes == [true, false, true])
        #expect(f.excluded == [ObjectIdentifier(window)])
    }

    @Test(arguments: [false, true])
    func failedRevealDuringRollbackKeepsReceipt(afterMutation: Bool) throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        app.failingReveals = afterMutation ? 0 : 1
        app.failAfterReveal = afterMutation
        #expect(throws: Desktop.Problem.incomplete) { try f.failPerform(from: f.a, to: f.b) }
        #expect(app.hidden == !afterMutation)
        app.failAfterReveal = false
        #expect(f.visibility.release() == 0)
        #expect(!app.hidden)
        #expect(app.writes == (afterMutation ? [true, false, false] : [true, false]))
    }

    @Test(arguments: [false, true]) func failedRehideKeepsOnlyIssuedClaims(issued: Bool) throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.delayNextHide = issued
        app.manualHideDuringPreflight = !issued
        #expect(throws: Desktop.Problem.incomplete) { try f.failPerform(from: f.b, to: f.a) }
        #expect(f.visibility.release() == 0)
        app.landPendingHide()
        #expect(app.hidden == !issued)
        #expect(app.writes == (issued ? [true, false, true, false] : [true, false]))
    }

    @Test func ineligibleRehideIsIncompleteAndLeavesNoClaim() throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.openWindows.insert(UUID()) // An untracked window makes the rehide unsafe.
        #expect(throws: Desktop.Problem.incomplete) { try f.failPerform(from: f.b, to: f.a) }
        #expect(app.hidePreflights == 2)
        #expect(!app.hidden && app.writes == [true, false])
        app.hidden = true // A later manual hide must survive release.
        #expect(f.visibility.release() == 0)
        #expect(app.hidden && app.writes == [true, false])
    }

    @Test func manuallyRevealedReceiptIsForgotten() throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.hidden = false
        #expect(f.visibility.release() == 0)
        #expect(app.writes == [true])
    }
}

extension WorkspaceVisibilityTests {
    @Test func routesCountHiddenAndRevealedAppsOncePerGroup() throws {
        let f = Fixture(), appA = FakeApp(), appB = FakeApp()
        f.open(appA, in: f.a)
        f.open(appA, in: f.a)
        f.open(appB, in: f.b)
        f.open(appB, in: f.b)

        let away = SwitchTiming()
        try f.visibility.transition(group: f.group, from: f.a, to: f.b, timing: away) { _ in }
        let first = away.report(.completed).routes
        #expect(first.hidden == 1 && first.revealed == 0)
        #expect(first.shared == 0 && first.ineligible == 0)

        let back = SwitchTiming()
        try f.visibility.transition(group: f.group, from: f.b, to: f.a, timing: back) { _ in }
        let second = back.report(.completed).routes
        #expect(second.hidden == 1 && second.revealed == 1)
        #expect(second.shared == 0 && second.ineligible == 0)

        // Only four aggregate integers, with no names, identifiers or titles.
        let fields = Array(Mirror(reflecting: second).children)
        #expect(fields.count == 4)
        #expect(Set(fields.compactMap { $0.label }) == ["hidden", "revealed", "shared", "ineligible"])
        #expect(fields.allSatisfy { $0.value is Int })
    }

    @Test func routesSeparateSharedFromIneligibleGroups() throws {
        let f = Fixture(), foreign = FakeApp(), pinnedApp = FakeApp()
        let partial = FakeApp(), incoming = FakeApp()
        f.open(foreign, in: f.a)
        f.open(foreign, in: f.a)
        f.open(foreign, in: f.b)
        let pinned = f.open(pinnedApp, in: f.a)
        f.open(pinnedApp, in: f.a)
        f.open(pinnedApp, in: f.a)
        try f.group.setPinned(pinned, true, in: f.a)
        f.open(partial, in: f.a)
        f.open(partial, in: f.a)
        partial.openWindows.insert(UUID())
        f.open(incoming, in: f.b) // Not outgoing, so it is never counted.

        let timing = SwitchTiming()
        try f.visibility.transition(group: f.group, from: f.a, to: f.b, timing: timing) { _ in }
        let routes = timing.report(.completed).routes
        #expect(routes.shared == 2)
        #expect(routes.ineligible == 1)
        #expect(routes.hidden == 0 && routes.revealed == 0)
        #expect(foreign.hidePreflights == 0 && pinnedApp.hidePreflights == 0)
        #expect(partial.hidePreflights == 1)
    }

    @Test(arguments: [false, true])
    func routesIgnoreRollback(ineligibleRehide: Bool) throws {
        let f = Fixture(), appA = FakeApp(), appB = FakeApp()
        f.open(appA, in: f.a)
        f.open(appB, in: f.b)
        try f.go(from: f.a, to: f.b)

        let timing = SwitchTiming()
        #expect(throws: (any Error).self) {
            try f.visibility.transition(group: f.group, from: f.b, to: f.a, timing: timing) { _ in
                if ineligibleRehide { appA.openWindows.insert(UUID()) }
                throw CommitFailure()
            }
        }
        #expect(appA.writes == (ineligibleRehide ? [true, false] : [true, false, true]))
        #expect(appB.writes == [true, false])
        // Only the forward hide and reveal count, not their reversals.
        let routes = timing.report(.failed).routes
        #expect(routes.hidden == 1 && routes.revealed == 1)
        #expect(routes.shared == 0 && routes.ineligible == 0)
    }

    @Test func routesIgnoreUncertainRevealReconciliation() throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        app.delayNextHide = true
        app.failingReveals = 1
        #expect(throws: Desktop.Problem.incomplete) { try f.go(from: f.a, to: f.b) }

        let timing = SwitchTiming()
        try f.visibility.transition(group: f.group, from: f.a, to: f.b, timing: timing) { _ in }
        #expect(app.hidden && app.writes == [true, false, true])
        let routes = timing.report(.completed).routes
        #expect(routes.hidden == 1 && routes.revealed == 0)
        #expect(routes.shared == 0 && routes.ineligible == 0)
    }

    @Test func reportsDecisionsSeparatelyFromIndividualDockWritesOnlyAfterCommit() {
        let timing = SwitchTiming()
        timing.count(.shared)
        timing.count(.ineligible)
        timing.count(.revealed)
        timing.count(.hidden)
        timing.count(.hidden)
        for outcome in [SwitchReport.Outcome.completed, .focusFailed] {
            let details = timing.report(outcome).details
            #expect(details.contains("Hela appar · 2 doldes · 1 visades"))
            #expect(details.contains("fästa fönster eller fönster i andra arbetsytor · 1"))
            #expect(details.contains("inte kunde döljas i sin helhet · 1"))
            #expect(details.contains("via Dock · 0"))
            #expect(!details.contains("gå snabbare"))
        }
        for outcome in [SwitchReport.Outcome.failed, .incomplete] {
            #expect(!timing.report(outcome).details.contains("Hela appar"))
        }
    }
}

/// Windows left in view by a restart of Reprise. All windows are synthetic.
@MainActor
struct HideAgainTests {
    private func hide(_ windows: [FakeWindow], _ fixture: Fixture, failing: FakeWindow? = nil) {
        let group = fixture.group
        for window in windows { Desktop.remember(window, session: nil, group: group) }
        for app in Desktop.byApplication(windows) {
            Desktop.hide(app, in: fixture.a, group: group, visibility: fixture.visibility) { only, excluded in
                try group.transitionBatched(
                    to: fixture.a, excluding: excluded, only: only, read: { $0.minimized },
                    begin: { window, hide in
                        if window === failing { throw CommitFailure() }
                        window.minimized = hide
                        return {}
                    }, write: { $0.minimized = $1 }, commit: {})
            }
        }
    }

    @Test func onlyTheGivenWindowsAreHiddenAndQuittingBringsThemBack() {
        let fixture = Fixture(), app = FakeApp(), other = FakeApp()
        let here = fixture.open(app, in: fixture.a), elsewhere = fixture.open(app, in: fixture.b)
        let loose = FakeWindow(other, minimized: false), untouched = FakeWindow(FakeApp(), minimized: false)
        hide([elsewhere, loose, here], fixture)
        #expect(elsewhere.minimized && !here.minimized && !app.hidden)
        #expect(other.hidden && !untouched.minimized && !untouched.app.hidden)
        #expect(!fixture.group.isTracked(untouched) && fixture.group.owner(of: loose) == nil)
        #expect(fixture.visibility.release() == 0)
        #expect(fixture.group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(!elsewhere.minimized && !other.hidden)
    }

    /// The app's other window is linked to Beta too, but the user brought it forward before the quit.
    @Test func aSiblingThatWasInViewIsNotTakenAlong() {
        let fixture = Fixture(), app = FakeApp()
        let hidden = fixture.open(app, in: fixture.b), visible = fixture.open(app, in: fixture.b)
        hide([hidden], fixture)
        #expect(hidden.minimized && !visible.minimized && !app.hidden)
    }

    @Test func nothingHappensWhenAllBelongHere() {
        let fixture = Fixture(), window = fixture.open(FakeApp(), in: fixture.a)
        Desktop.hide([window], in: fixture.a, group: fixture.group, visibility: fixture.visibility) { _, _ in
            Issue.record("No window should be hidden")
        }
        #expect(!window.minimized && !window.app.hidden)
    }

    @Test func anAppThatRefusesDoesNotKeepTheOthersInView() {
        let fixture = Fixture(), refusing = FakeApp(), other = FakeApp()
        refusing.supportsHide = false
        let stuck = fixture.open(refusing, in: fixture.b), fine = fixture.open(other, in: fixture.b)
        hide([stuck, fine], fixture, failing: stuck)
        #expect(!stuck.minimized && other.hidden && !fine.minimized)
        #expect(fixture.visibility.claims(fine) && !fixture.visibility.claims(stuck))
    }
}

/// One app that does not answer must not stop a switch. All apps and windows are synthetic.
@MainActor
struct SilentAppTests {
    // MARK: An app that Reprise has hidden

    /// Reported by two reviewers: a hidden app that is slow to say so stopped every switch.
    @Test func aSilentAppThatRepriseHidDoesNotStopOtherSwitches() throws {
        let f = Fixture(), app = FakeApp(), c = UUID()
        let window = f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        #expect(app.hidden)
        app.silent = true
        try f.go(from: f.b, to: c)
        // No answer is not a reveal: the claim stands and nothing is sent.
        #expect(app.writes == [true] && f.visibility.claims(window))
        // As far as Reprise knows it is out of view, which is where it belongs here.
        #expect(f.group.skipped.isEmpty)
    }

    /// Its own workspace opens without it. Reprise says so, and shows it at a later visit or when it quits.
    @Test func aSilentAppStaysHiddenInItsOwnWorkspaceUntilItAnswers() throws {
        let f = Fixture(), app = FakeApp(), other = FakeApp()
        let window = f.open(app, in: f.a)
        f.open(other, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.silent = true
        try f.go(from: f.b, to: f.a)
        #expect(!other.hidden && app.hidden && app.writes == [true] && f.visibility.claims(window))
        #expect(f.group.skipped.count == 1 && f.group.skipped.first === window)
        // Quitting cannot ask it either. It sends nothing and keeps count of the app.
        #expect(f.visibility.release() == 1 && app.writes == [true])
        app.wake()
        try f.go(from: f.a, to: f.b)
        try f.go(from: f.b, to: f.a)
        #expect(!app.hidden && app.writes == [true, false] && f.group.skipped.isEmpty)
        #expect(f.quit() == 0)
    }

    /// A reveal that was refused before anything was sent leaves the claim for the next visit.
    @Test func aRevealThatWasNeverSentDoesNotStopTheSwitch() throws {
        let f = Fixture(), app = FakeApp(), other = FakeApp()
        let window = f.open(app, in: f.a)
        f.open(other, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.refusesReveal = true
        try f.go(from: f.b, to: f.a)
        #expect(!other.hidden && app.hidden && app.writes == [true] && f.visibility.claims(window))
        #expect(f.group.skipped.count == 1 && f.group.skipped.first === window)
        app.refusesReveal = false
        #expect(f.quit() == 0 && !app.hidden)
    }

    /// A hide in doubt cannot be settled while the app is silent. For a linked app that used to stop every switch.
    @Test func aHideInDoubtDoesNotStopSwitchesWhileTheAppIsSilent() throws {
        let f = Fixture(), app = FakeApp()
        let window = f.open(app, in: f.a)
        app.delayNextHide = true
        app.failingReveals = 1
        #expect(throws: Desktop.Problem.incomplete) { try f.go(from: f.a, to: f.b) }
        app.silent = true
        try f.go(from: f.a, to: f.b)
        // The hide may still land, so the claim stays until a reveal has been confirmed.
        #expect(f.visibility.claims(window) && f.excluded.contains(ObjectIdentifier(window)))
        #expect(f.group.skipped.first === window && window.dockWrites.isEmpty)
        #expect(f.visibility.release() == 1)
        app.landPendingHide()
        app.wake()
        #expect(f.visibility.release() == 0 && !app.hidden)
    }

    /// A claim in doubt is not dropped because the app reads as visible. The hide may land afterwards.
    @Test func aClaimInDoubtOutlivesAVisibleRead() throws {
        let f = Fixture(), app = FakeApp()
        let window = f.remember(app, in: [f.a])
        app.delayNextHide = true
        app.failingReveals = 2
        try f.go(from: f.a, to: f.b)
        #expect(!app.hidden && app.pendingHide && f.visibility.claims(window))
        try f.go(from: f.b, to: f.a)
        #expect(f.visibility.claims(window))
        app.landPendingHide()
        #expect(app.hidden && f.quit() == 0 && !app.hidden)
    }

    /// The user showed the app again and minimized its window before the app went silent. The claim cannot be
    /// checked, and must not stop the switch because of what Reprise owes that window.
    @Test func aStaleClaimOfASilentAppDoesNotStopTheSwitch() throws {
        let f = Fixture(), app = FakeApp(), c = UUID()
        let window = f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.hidden = false
        window.minimized = true
        f.group.claimMinimized(window)
        app.silent = true
        try f.go(from: f.b, to: c)
        #expect(f.visibility.claims(window) && !f.excluded.contains(ObjectIdentifier(window)))
        #expect(app.writes == [true] && window.minimized && !f.group.unowned(window))
    }

    // MARK: An app that is in view

    /// Reported by two reviewers: an app with a linked window that hangs made it impossible to leave its workspace.
    @Test func aLinkedAppThatDoesNotAnswerIsLeftInView() throws {
        let f = Fixture(), app = FakeApp(), other = FakeApp()
        let window = f.open(app, in: f.a)
        f.open(other, in: f.a)
        app.silent = true
        try f.go(from: f.a, to: f.b)
        // Nothing was sent, neither to the app nor to its window.
        #expect(app.writes.isEmpty && window.dockWrites.isEmpty && !window.minimized)
        #expect(other.hidden && !f.visibility.claims(window))
        #expect(f.group.skipped.count == 1 && f.group.skipped.first === window)
        #expect(f.group.owner(of: window) == f.a && f.group.unowned(window))

        // The way back finds it where it was and asks nothing of it.
        let asked = app.hidePreflights
        try f.go(from: f.b, to: f.a)
        #expect(!other.hidden && app.writes.isEmpty && window.dockWrites.isEmpty)
        #expect(app.hidePreflights == asked && f.group.skipped.isEmpty)

        // Once it answers, it is hidden and shown like any other app.
        app.wake()
        try f.go(from: f.a, to: f.b)
        #expect(app.hidden && f.group.skipped.isEmpty)
        try f.go(from: f.b, to: f.a)
        #expect(!app.hidden && f.quit() == 0)
    }

    /// The user may deal with what was left in view. The way back does not undo that, and quitting does not either.
    @Test(arguments: [false, true]) func theWayBackKeepsWhatTheUserDidToAnAppThatWasLeft(hidApp: Bool) throws {
        let f = Fixture(), app = FakeApp()
        let window = f.open(app, in: f.a)
        app.silent = true
        try f.go(from: f.a, to: f.b)
        app.wake()
        if hidApp { app.hidden = true } else { window.minimized = true }
        try f.go(from: f.b, to: f.a)
        #expect(app.writes.isEmpty && window.dockWrites.isEmpty && f.group.skipped.isEmpty)
        #expect(f.quit() == 0 && app.hidden == hidApp && window.minimized == !hidApp)
    }

    /// A request that was sent and not confirmed still stops the switch for a linked app, and is taken back.
    @Test func anUnconfirmedHideStillStopsTheSwitch() throws {
        let f = Fixture(), app = FakeApp(), left = FakeApp(), prior = FakeApp()
        f.open(app, in: f.a)
        let window = f.open(left, in: f.a)
        f.open(prior, in: f.a) // Most recently bound, so hidden first.
        left.silent = true
        app.failAfterHide = true
        #expect(throws: AppFailure.self) { try f.go(from: f.a, to: f.b) }
        #expect(!app.hidden && app.writes == [true, false] && !prior.hidden && prior.writes == [true, false])
        // The app that was left got nothing, also during the rollback.
        #expect(left.writes.isEmpty && window.dockWrites.isEmpty && f.visibility.release() == 0)
    }
}
