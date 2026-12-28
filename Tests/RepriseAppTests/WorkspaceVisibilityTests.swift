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
    var ended = false
    var failingReveals = 0
    var failAfterReveal = false
    var manualHideDuringPreflight = false
    var delayNextHide = false
    var pendingHide = false
    var writes: [Bool] = []

    func landPendingHide() {
        if pendingHide { hidden = true }
        pendingHide = false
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
        guard !app.ended else { throw AppFailure() }
        return app.hidden
    }

    func canHideTogether(_ candidates: [FakeWindow]) -> Bool {
        !app.ended && !app.hidden && candidates.allSatisfy { !$0.minimized }
            && Set(candidates.map { $0.id }) == app.openWindows
    }

    func setApplicationHidden(_ hidden: Bool, members: [FakeWindow]) throws {
        guard !app.ended else { throw VisibilityFailure.notAttempted }
        if hidden {
            if app.manualHideDuringPreflight { app.hidden = true }
            guard canHideTogether(members) else { throw VisibilityFailure.notAttempted }
            if app.delayNextHide {
                app.delayNextHide = false
                app.pendingHide = true
                app.writes.append(true)
                throw AppFailure()
            }
        } else if app.failingReveals > 0 {
            app.failingReveals -= 1
            throw AppFailure()
        }
        app.pendingHide = false
        app.hidden = hidden
        app.writes.append(hidden)
        if !hidden && app.failAfterReveal { throw AppFailure() }
    }
}

@MainActor
private final class Fixture {
    let group = WindowGroup<FakeWindow>()
    let visibility = WorkspaceVisibility<FakeWindow>()
    let a = UUID()
    let b = UUID()
    var excluded: Set<ObjectIdentifier> = []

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

    @Test func manualHideDuringPreflightAbortsWithoutRevealingIt() throws {
        let f = Fixture(), manual = FakeApp(), prior = FakeApp()
        f.open(manual, in: f.a)
        f.open(prior, in: f.a) // Most recently bound, so hidden first.
        manual.manualHideDuringPreflight = true
        #expect(throws: VisibilityFailure.self) { try f.go(from: f.a, to: f.b) }
        #expect(prior.writes == [true, false])
        #expect(f.visibility.release() == 0)
        #expect(manual.hidden && manual.writes.isEmpty)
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

    @Test func manuallyRevealedReceiptIsForgotten() throws {
        let f = Fixture(), app = FakeApp()
        f.open(app, in: f.a)
        try f.go(from: f.a, to: f.b)
        app.hidden = false
        #expect(f.visibility.release() == 0)
        #expect(app.writes == [true])
    }
}
