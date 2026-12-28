import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
private final class SyntheticApp {
    var hidden = false
    var writes: [Bool] = []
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
    func setApplicationHidden(_ hidden: Bool, members: [SyntheticWindow]) throws {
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
        #expect(rows.map(\.label) == ["1. Chat · Delat"])
    }
}
