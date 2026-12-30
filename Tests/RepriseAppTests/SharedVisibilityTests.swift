import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
private final class SyntheticApp {
    var hidden = false
    var writes: [Bool] = []
    var refusal: (any Error)?
    var refusesOnce = false
}

@MainActor
private final class SyntheticWindow: WorkspaceAppWindow, MenuSnapshotWindow {
    let app: SyntheticApp
    let appName = "Chat"
    let closed = false
    let applicationEnded = false
    var minimized = false

    init(_ app: SyntheticApp) { self.app = app }

    func sameApplication(as other: SyntheticWindow) -> Bool { app === other.app }
    func applicationHidden() throws -> Bool { app.hidden }
    func applicationConcealed() throws -> Bool { app.hidden }
    func setApplicationHidden(_ hidden: Bool, members: [SyntheticWindow]) throws {
        if let refusal = app.refusal {
            if app.refusesOnce { app.refusal = nil }
            throw refusal
        }
        app.hidden = hidden
        app.writes.append(hidden)
    }
}

@MainActor
struct SharedVisibilityTests {
    private let group = WindowGroup<SyntheticWindow>()
    private let visibility = WorkspaceVisibility<SyntheticWindow>()
    private let a = UUID(), b = UUID(), c = UUID()

    private func go(from source: UUID, to target: UUID) throws {
        try visibility.transition(group: group, from: source, to: target) { excluded in
            try group.transitionBatched(to: target, excluding: excluded, read: { $0.minimized },
                                        begin: { window, hide in
                window.minimized = hide
                return {}
            }, write: { $0.minimized = $1 }, commit: {})
        }
    }

    private func pair() throws -> (app: SyntheticApp, shared: SyntheticWindow, sibling: SyntheticWindow) {
        let app = SyntheticApp()
        let shared = SyntheticWindow(app), sibling = SyntheticWindow(app)
        group.bind(shared, to: a)
        group.bind(sibling, to: a)
        try group.setShared(shared, with: b, true, in: a)
        return (app, shared, sibling)
    }

    @Test func appWithASharedDestinationWindowIsNotHidden() throws {
        let (app, shared, sibling) = try pair()
        try go(from: a, to: b)
        #expect(app.writes.isEmpty && !shared.minimized && sibling.minimized)
        try go(from: b, to: a)
        #expect(app.writes.isEmpty && !shared.minimized && !sibling.minimized)
    }

    @Test func appHiddenElsewhereIsRevealedForTheSharedWorkspace() throws {
        let (app, shared, sibling) = try pair()
        try go(from: a, to: c)
        #expect(app.hidden && !shared.minimized && !sibling.minimized)
        try go(from: c, to: b)
        #expect(!app.hidden && app.writes == [true, false])
        #expect(!shared.minimized && sibling.minimized)
        #expect(visibility.release() == 0)
    }

    @Test func leavingASharedWorkspaceUsesTheDock() throws {
        let (app, shared, _) = try pair()
        try go(from: a, to: b)
        try go(from: b, to: c)
        #expect(app.writes.isEmpty && shared.minimized)
        try go(from: c, to: b)
        #expect(!shared.minimized)
    }

    private enum Fault: Error { case commit, restore }

    /// Fails the commit, then every rollback write for the stuck window.
    private func failSwitch(from source: UUID, to target: UUID, stuck: SyntheticWindow) throws {
        try visibility.transition(group: group, from: source, to: target) { excluded in
            try group.transitionBatched(to: target, excluding: excluded, read: { $0.minimized },
                                        begin: { window, hide in
                window.minimized = hide
                return {}
            }, write: { window, hide in
                if window === stuck { throw Fault.restore }
                window.minimized = hide
            }, commit: { throw Fault.commit })
        }
    }

    @Test func failedDockRollbackInTheSourceIsIncomplete() throws {
        let (_, _, sibling) = try pair()
        #expect(throws: Desktop.Problem.incomplete) { try failSwitch(from: a, to: b, stuck: sibling) }
        #expect(sibling.minimized && !group.unowned(sibling))
        // An earlier failure must not relabel a later, unrelated error.
        #expect(throws: Fault.commit) {
            try visibility.transition(group: group, from: a, to: b) { _ in throw Fault.commit }
        }
        try go(from: b, to: a)
        #expect(!sibling.minimized && group.unowned(sibling))
    }

    @Test func failedDockRollbackInTheDestinationIsIncomplete() throws {
        let app = SyntheticApp()
        let first = SyntheticWindow(app), second = SyntheticWindow(app)
        group.bind(first, to: a)
        group.bind(second, to: b)
        try go(from: a, to: b)
        #expect(first.minimized && !second.minimized)
        #expect(throws: Desktop.Problem.incomplete) { try failSwitch(from: b, to: a, stuck: first) }
        #expect(!first.minimized && !second.minimized && group.unowned(second))
    }

    @Test func completeDockRollbackKeepsTheOriginalError() throws {
        let (app, _, sibling) = try pair()
        #expect(throws: Fault.commit) {
            try failSwitch(from: a, to: b, stuck: SyntheticWindow(app))
        }
        #expect(!sibling.minimized && group.unowned(sibling))
    }

    @Test func workspaceWithASharedWindowCannotBeRemoved() throws {
        var book = try ProjectBook(names: ["Alpha", "Beta"])
        let owner = book.projects[0].id, other = book.projects[1].id
        let window = SyntheticWindow(SyntheticApp())
        group.bind(window, to: owner)
        try group.setShared(window, with: other, true, in: owner)
        try book.select(other)
        #expect(throws: Desktop.Problem.inUse) {
            try Desktop.prepareTransition(book, removing: other, group: group, timing: SwitchTiming(),
                                          closed: { $0.closed }, current: { true })
        }
        try group.setShared(window, with: other, false, in: owner)
        let next = try Desktop.prepareTransition(book, removing: other, group: group, timing: SwitchTiming(),
                                                 closed: { $0.closed }, current: { true })
        #expect(next.projects.map(\.id) == [owner])
    }

    @Test func menuListsASharedWindowOncePerChosenWorkspace() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta", "Gamma"])
        let window = SyntheticWindow(SyntheticApp())
        group.bind(window, to: book.active)
        try group.setShared(window, with: book.projects[1].id, true, in: book.active)
        let (items, rows) = group.menuSnapshot(book: book, display: nil, refresh: true)
        #expect(items.map(\.apps) == [["Delat · Chat"], ["Delat · Chat"], []])
        #expect(rows.map(\.label) == ["Chat · Delas med Beta"])
    }

    // MARK: Unlinked windows

    @Test func unlinkedWindowsAreHiddenWithTheirAppAndReturn() throws {
        let app = SyntheticApp()
        let windows = [SyntheticWindow(app), SyntheticWindow(app)]
        for window in windows { group.remember(window, in: [a]) }
        try go(from: a, to: b)
        #expect(app.hidden && windows.allSatisfy { !$0.minimized })
        try go(from: b, to: c)
        #expect(app.hidden)
        try go(from: c, to: a)
        #expect(!app.hidden && app.writes == [true, false])
        try go(from: a, to: b)
        #expect(visibility.release() == 0 && !app.hidden)
    }

    /// One window is linked to B, the other was only open in A.
    @Test func anUnlinkedSiblingIsNotDraggedAlong() throws {
        let app = SyntheticApp()
        let linked = SyntheticWindow(app), loose = SyntheticWindow(app)
        group.bind(linked, to: b)
        group.remember(loose, in: [a])
        try go(from: a, to: b)
        #expect(app.writes.isEmpty && !linked.minimized && loose.minimized)
        try go(from: b, to: a)
        #expect(linked.minimized && !loose.minimized)
    }

    @Test func anAppThatRefusesToHideUsesTheDockWhenNothingIsLinked() throws {
        let app = SyntheticApp()
        app.refusal = Fault.restore
        app.refusesOnce = true
        let loose = SyntheticWindow(app)
        group.remember(loose, in: [a])
        try go(from: a, to: b)
        #expect(!app.hidden && loose.minimized)
        #expect(visibility.release() == 0)

        // A linked window still stops the switch.
        let other = SyntheticApp()
        other.refusal = Fault.restore
        other.refusesOnce = true
        group.bind(SyntheticWindow(other), to: b)
        #expect(throws: Fault.restore) { try go(from: b, to: c) }
    }

    @Test func anUnlinkedAppThatNeverAnswersDoesNotStopAnySwitch() throws {
        let app = SyntheticApp()
        app.refusal = Fault.restore
        let loose = SyntheticWindow(app)
        group.remember(loose, in: [a])
        for (source, target) in [(a, b), (b, c), (c, a)] { try go(from: source, to: target) }
        #expect(!app.hidden && !loose.minimized)
        app.refusal = nil
        #expect(visibility.release() == 0)
    }

    @Test func anUnlinkedAppThatDidNotAnswerIsLeftAloneInThatSwitchOnly() throws {
        let app = SyntheticApp(), linkedApp = SyntheticApp()
        let loose = SyntheticWindow(app), linked = SyntheticWindow(linkedApp)
        group.remember(loose, in: [a])
        group.bind(linked, to: a)
        group.setAside { _ in true }
        try go(from: a, to: b)
        #expect(app.writes.isEmpty && !loose.minimized)
        // A linked window is never set aside.
        #expect(linkedApp.hidden)
        #expect(group.isSetAside(loose) && !group.isSetAside(linked))
        // The app answers again before the next switch.
        group.setAside { _ in false }
        try go(from: b, to: c)
        #expect(app.hidden)
        #expect(visibility.release() == 0)
    }

    @Test func anUnlinkedAppThatCannotReturnDoesNotStopTheSwitch() throws {
        let app = SyntheticApp()
        group.remember(SyntheticWindow(app), in: [a])
        try go(from: a, to: b)
        app.refusal = Fault.restore
        try go(from: b, to: a)
        #expect(app.hidden)
        app.refusal = nil
        try go(from: a, to: b)
        #expect(visibility.release() == 0 && !app.hidden)
    }

    // MARK: Windows without a link

    /// What a switch does with each window in view before it hides anything.
    private func leave(_ source: UUID, for target: UUID, open: [SyntheticWindow], session: UUID? = nil) throws {
        for window in open where !window.minimized && !window.app.hidden {
            Desktop.remember(window, session: session, group: group)
        }
        try go(from: source, to: target)
    }

    /// Brought forward by the user: visible again, and linked unless they leave first.
    private func bringForward(_ window: SyntheticWindow, in id: UUID, link: Bool) throws {
        window.app.hidden = false
        window.minimized = false
        guard link else { return }
        try Desktop.adopt(window, plan: RestoreRules.joining(nil, active: id, sole: true, known: [a, b, c]),
                          active: id, group: group)
    }

    /// A has linked windows and X in view. X is brought forward in the empty B.
    @Test(arguments: [true, false])
    func aWindowBroughtForwardElsewhereIsHiddenOnReturn(_ linked: Bool) throws {
        let own = SyntheticWindow(SyntheticApp()), x = SyntheticWindow(SyntheticApp())
        group.bind(own, to: a)
        try leave(a, for: b, open: [own, x])
        #expect(own.app.hidden && x.app.hidden)
        try bringForward(x, in: b, link: linked)
        try leave(b, for: a, open: [x])
        #expect(!own.app.hidden && x.app.hidden)
        for _ in 0..<3 {
            try leave(a, for: b, open: [own])
            #expect(x.app.hidden != linked && own.app.hidden)
            try leave(b, for: a, open: [x])
            #expect(x.app.hidden && !own.app.hidden)
        }
        #expect(!group.isMember(x, of: a) && group.isMember(x, of: b) == linked)
        #expect(visibility.release() == 0 && !x.app.hidden)
    }

    /// The whole chain. Presses and focus changes are synthetic.
    @Test func aWindowIsLinkedOnlyWhereTheUserBringsItForward() throws {
        let own = SyntheticWindow(SyntheticApp()), x = SyntheticWindow(SyntheticApp())
        var gate = AutomaticLinkGate(), standing = StandingWindow<SyntheticWindow>()
        var presses: UInt32 = 0, now = ContinuousClock.now, active = a, saved: [ObjectIdentifier: Set<UUID>] = [:]
        func pid(_ window: SyntheticWindow) -> pid_t { window === x ? 2 : 1 }
        func focus(_ window: SyntheticWindow, activated: Bool = true) throws {
            if activated { standing.activated(pid(window)) }
            guard gate.verdict(event: now, launching: false, input: .init(presses: presses, secondsSince: 0),
                               now: now) == .accept,
                  standing.isPassed(by: window, same: { $0 === $1 }), !group.isMember(window, of: active),
                  !window.app.hidden else { return }
            try Desktop.adopt(window, plan: RestoreRules.joining(nil, active: active, sole: true, known: [a, b, c]),
                              active: active, group: group)
            saved[ObjectIdentifier(window), default: []].insert(active)
        }
        func change(to target: UUID, front: SyntheticWindow?) throws {
            presses += 1
            try leave(active, for: target, open: [own, x])
            active = target
            gate.mark(.init(presses: presses, secondsSince: 0), now: now)
            // The shortcut repeats, and both apps report focus late.
            presses += 1
            for window in [x, own] { try focus(window) }
            now += .seconds(1)
            standing.set(front, pid: front.map(pid))
        }
        group.bind(own, to: a)
        try change(to: b, front: nil)
        presses += 1
        x.app.hidden = false
        try focus(x)
        #expect(saved == [ObjectIdentifier(x): [b]])
        for _ in 0..<4 {
            try change(to: a, front: own)
            // Past the dwell time, with typing and clicks in the window that is there.
            now += .seconds(5)
            presses += 3
            try focus(own, activated: false)
            #expect(x.app.hidden)
            try change(to: b, front: x)
            now += .seconds(5)
            presses += 1
            try focus(x, activated: false)
            #expect(own.app.hidden && !x.app.hidden)
        }
        #expect(saved == [ObjectIdentifier(x): [b]] && group.owner(of: x) == b && group.shares(of: x).isEmpty)
    }

    /// Hidden unlinked windows stay tracked until Reprise quits. They must not cost a request at every switch.
    @Test func onlyUnlinkedWindowsInViewAreAskedInASwitch() throws {
        let docked = SyntheticWindow(SyntheticApp()), silent = SyntheticWindow(SyntheticApp())
        let visible = SyntheticWindow(SyntheticApp())
        for window in [docked, silent, visible] {
            window.app.refusal = VisibilityFailure.ineligible
            group.remember(window, in: [])
        }
        docked.minimized = true
        Desktop.leaveAlone(allBut: [visible, silent], group: group) { $0 === silent }
        var asked: [SyntheticWindow] = []
        try visibility.transition(group: group, from: a, to: b) { excluded in
            try group.transitionBatched(to: b, excluding: excluded, read: { asked.append($0); return $0.minimized },
                                        begin: { window, hide in
                window.minimized = hide
                return {}
            }, write: { $0.minimized = $1 }, commit: {})
        }
        #expect(!asked.isEmpty && asked.allSatisfy { $0 === visible })
        #expect(visible.minimized && !silent.minimized && docked.minimized)
    }

    /// Finder is never hidden as an app. Its unlinked windows stay in view instead of going to the Dock one by one.
    @Test func aSwitchLeavesUnlinkedWindowsOfAnAppThatIsNeverHidden() throws {
        let finder = SyntheticWindow(SyntheticApp()), linked = SyntheticWindow(SyntheticApp())
        let other = SyntheticWindow(SyntheticApp())
        for window in [finder, linked, other] { window.app.refusal = VisibilityFailure.ineligible }
        group.bind(linked, to: a)
        group.remember(finder, in: [])
        let found = Desktop.takenAlong([finder, linked, other], group: group) { $0 === other }
        #expect(found.count == 2 && found.first === linked && found.last === other)
        Desktop.leaveAlone(allBut: found, group: group) { _ in false }
        for window in found { Desktop.remember(window, session: nil, group: group) }
        try go(from: a, to: b)
        #expect(!finder.minimized && linked.minimized && other.minimized)
        try go(from: b, to: a)
        #expect(!finder.minimized && !linked.minimized)
    }

    /// A quick restart puts the noted windows away again. An unlinked Finder window would go to the Dock by itself,
    /// and no workspace would bring it back, so it stays in view as it does in a switch.
    @Test func aQuickRestartLeavesUnlinkedWindowsOfAnAppThatIsNeverHidden() throws {
        let finder = SyntheticWindow(SyntheticApp()), away = SyntheticWindow(SyntheticApp())
        let here = SyntheticWindow(SyntheticApp()), other = SyntheticWindow(SyntheticApp())
        let placed = SyntheticWindow(SyntheticApp())
        for window in [finder, away, here, other, placed] { window.app.refusal = VisibilityFailure.ineligible }
        group.bind(away, to: b)
        group.bind(here, to: a)
        // An unlinked window that already has a workspace in this run returns with it.
        group.remember(placed, in: [b])
        let found = Desktop.putAwayAgain([finder, away, here, other, placed], active: a, group: group) { $0 === other }
        #expect(found.count == 3 && found[0] === away && found[1] === other && found[2] === placed)
        for window in found { Desktop.remember(window, session: nil, group: group) }
        Desktop.hide(found, in: a, group: group, visibility: visibility) { only, excluded in
            try group.transitionBatched(to: a, excluding: excluded, only: only, read: { $0.minimized },
                                        begin: { window, hide in
                window.minimized = hide
                return {}
            }, write: { $0.minimized = $1 }, commit: {})
        }
        #expect(!finder.minimized && !here.minimized && away.minimized && other.minimized && placed.minimized)
        #expect(!group.isTracked(finder))
        try go(from: a, to: b)
        #expect(!finder.minimized && !away.minimized && !placed.minimized && other.minimized)
    }

    /// A window that could not be hidden is in front when the workspace becomes active.
    @Test func typingInAWindowThatWasAlreadyThereLinksNothing() {
        let x = SyntheticWindow(SyntheticApp()), other = SyntheticWindow(SyntheticApp())
        var standing = StandingWindow<SyntheticWindow>()
        standing.set(x, pid: 2)
        func passes(_ window: SyntheticWindow) -> Bool { standing.isPassed(by: window, same: { $0 === $1 }) }
        for _ in 0..<3 { #expect(!passes(x)) }
        #expect(passes(other))
        #expect(passes(x))
    }

    // MARK: Apps that Reprise opens

    private func arrive(_ windows: [SyntheticWindow], home: UUID, active: UUID,
                        saved: Set<UUID>? = nil) throws -> SyntheticWindow {
        try Desktop.takeHome(windows, plan: .init(workspaces: saved ?? [home], zones: [:]), home: home, active: active,
                             group: group, visibility: visibility) { only, excluded in
            try group.transitionBatched(to: active, excluding: excluded, only: only, read: { $0.minimized },
                                        begin: { window, hide in
                window.minimized = hide
                return {}
            }, write: { $0.minimized = $1 }, commit: {})
        }
    }

    /// The app was started for A. Its windows appear in B, next to a linked and an unlinked window there.
    @Test func anAppStartedForAnotherWorkspaceIsLinkedThereAndHidden() throws {
        let here = SyntheticWindow(SyntheticApp()), loose = SyntheticWindow(SyntheticApp())
        let glance = SyntheticWindow(SyntheticApp()), x = SyntheticApp()
        let main = SyntheticWindow(x), other = SyntheticWindow(x)
        group.bind(here, to: b)
        group.bind(glance, to: c)
        group.remember(loose, in: [])
        #expect(try arrive([main, other], home: a, active: b) === main)
        #expect(x.hidden && !main.minimized && !other.minimized)
        #expect(group.owner(of: main) == a && group.owner(of: other) == a && !group.isMember(main, of: b))
        // Nothing else in view is touched.
        for window in [here, loose, glance] { #expect(!window.app.hidden && !window.minimized) }
        try go(from: b, to: a)
        #expect(!x.hidden)
        try go(from: a, to: b)
        #expect(x.hidden && visibility.release() == 0 && !x.hidden)
    }

    @Test func aHiddenArrivalComesBackWhenRepriseQuits() throws {
        let x = SyntheticApp(), docked = SyntheticApp()
        docked.refusal = VisibilityFailure.ineligible
        let window = SyntheticWindow(x), other = SyntheticWindow(docked)
        _ = try arrive([window], home: a, active: b)
        _ = try arrive([other], home: a, active: b)
        #expect(x.hidden && other.minimized)
        #expect(visibility.release() == 0)
        #expect(group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(!x.hidden && !other.minimized)
    }

    @Test func anArrivalStaysInViewWhereItBelongs() throws {
        let x = SyntheticApp(), y = SyntheticApp()
        // Back in A by the time the window appears.
        _ = try arrive([SyntheticWindow(x)], home: a, active: a)
        // Saved in both workspaces. Only the second window has to go.
        let main = SyntheticWindow(y), other = SyntheticWindow(y)
        _ = try arrive([main, other], home: a, active: b, saved: [a, b])
        #expect(!x.hidden && !y.hidden && !main.minimized && other.minimized)
    }

    /// An app that is already hidden waits for the next switch, even if it has been linked here meanwhile.
    @Test func anArrivalRevealsNothing() throws {
        let hidden = SyntheticWindow(SyntheticApp()), x = SyntheticApp()
        group.bind(hidden, to: a)
        try go(from: a, to: b)
        try group.setShared(hidden, with: b, true, in: a)
        #expect(hidden.app.hidden)
        _ = try arrive([SyntheticWindow(x)], home: a, active: b)
        #expect(x.hidden && hidden.app.hidden)
    }

    /// The user linked one of the windows while the app was starting.
    @Test func anArrivalThatTheUserLinkedIsLeftAlone() throws {
        let x = SyntheticApp(), main = SyntheticWindow(x), other = SyntheticWindow(x)
        group.bind(other, to: b)
        #expect(throws: (any Error).self) { try arrive([main, other], home: a, active: b) }
        #expect(!x.hidden && group.owner(of: main) == nil && group.owner(of: other) == b)
    }

    /// A project's own Edge from before a restart. It cannot be linked until it is reconnected, but it follows its project.
    @Test func aProjectBrowserFollowsItsProjectWithoutALink() throws {
        let edge = SyntheticWindow(SyntheticApp())
        try leave(a, for: b, open: [edge])
        #expect(edge.app.hidden)
        edge.app.hidden = false
        group.remember(edge, in: [b])
        try leave(b, for: a, open: [edge])
        #expect(edge.app.hidden)
        try leave(a, for: b, open: [])
        #expect(!edge.app.hidden)
        // A glance in another workspace is not enough to move it.
        Desktop.remember(edge, session: nil, group: group)
        #expect(group.isPresent(edge, in: b) && !group.isPresent(edge, in: a))
        // An isolated project window follows its own project.
        let isolated = SyntheticWindow(SyntheticApp())
        Desktop.remember(isolated, session: c, group: group)
        #expect(group.isPresent(isolated, in: c) && !group.isPresent(isolated, in: a))
    }

    @Test func turningTheSettingOffShowsEveryHiddenWindow() throws {
        let app = SyntheticApp(), mixed = SyntheticApp()
        let loose = SyntheticWindow(app), linked = SyntheticWindow(mixed), sibling = SyntheticWindow(mixed)
        let docked = SyntheticWindow(SyntheticApp())
        docked.app.refusal = VisibilityFailure.ineligible
        group.bind(linked, to: c)
        try leave(a, for: b, open: [loose, linked, sibling, docked])
        #expect(app.hidden && mixed.hidden && docked.minimized)
        try Desktop.reveal(in: b, group: group) { try go(from: b, to: b) }
        group.forgetRemembered()
        #expect(!app.hidden && !mixed.hidden && !sibling.minimized && !docked.minimized && linked.minimized)
        #expect(group.all.count == 1 && visibility.release() == 0)
    }
}
