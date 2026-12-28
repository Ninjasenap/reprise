import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct TransitionPruningTests {
    private final class Handle {
        var closed = false
        var checks = 0
        var minimized = false
    }

    private let group = WindowGroup<Handle>()

    private func link(_ owner: UUID, closed: Bool = false) -> Handle {
        let window = Handle()
        window.closed = closed
        group.bind(window, to: owner)
        return window
    }

    @Test func removingScansEveryHandleOnceIncludingPinsAndRestoredWindows() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta", "Gamma"])
        let target = book.projects[1].id
        let other = book.projects[2].id
        let restored = link(other)
        try group.transition(to: book.active, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        #expect(restored.minimized)
        restored.minimized = false
        let retired = link(book.active, closed: true)
        let gone = link(other, closed: true)
        let pinned = link(other)
        try group.setPinned(pinned, true, in: other)
        let manual = link(other)
        manual.minimized = true
        let incoming = link(target)
        let original = group.all
        var now = ContinuousClock.now
        let timing = SwitchTiming(now: { now })
        let next = try Desktop.prepareTransition(book, removing: book.active, group: group, timing: timing,
                                                 closed: { handle in
            now += .milliseconds(1)
            handle.checks += 1
            return handle.closed
        }, current: { true })

        #expect(original.count == 6 && original.allSatisfy { $0.checks == 1 })
        #expect(timing.report(.completed).preparation == .milliseconds(6))
        #expect(next.active == target && next.projects.count == 2)
        #expect(group.owner(of: retired) == nil && group.owner(of: gone) == nil)
        #expect(group.owner(of: incoming) == target && group.isPinned(pinned))

        var requests: [Handle] = []
        try group.transitionBatched(to: next.active, read: { $0.minimized }, begin: { handle, hide in
            requests.append(handle)
            handle.minimized = hide
            return {}
        }, write: { _, _ in Issue.record("Unexpected rollback") }, commit: {})
        #expect(requests.count == 1 && requests.first === restored)
        #expect(restored.minimized && manual.minimized && !pinned.minimized && !incoming.minimized)
        #expect(group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(!restored.minimized && manual.minimized)
    }

    @Test func pinnedOwnerBlocksRemovalBeforeLastWorkspaceError() throws {
        let book = try ProjectBook(names: ["Alpha"])
        let pin = link(book.active)
        try group.setPinned(pin, true, in: book.active)
        func remove() throws -> ProjectBook {
            try Desktop.prepareTransition(book, removing: book.active, group: group, timing: SwitchTiming(),
                                          closed: { handle in
                handle.checks += 1
                return handle.closed
            }, current: { true })
        }
        #expect(throws: Desktop.Problem.inUse) { try remove() }
        #expect(pin.checks == 1 && group.isPinned(pin))
        pin.closed = true
        #expect(throws: ProjectBook.Failure.empty) { try remove() }
        #expect(pin.checks == 2 && group.all.isEmpty)
    }

    @Test func catalogueChangeDuringTheScanRefusesRemoval() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let other = link(book.projects[1].id)
        var current = true
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.prepareTransition(book, removing: book.active, group: group, timing: SwitchTiming(),
                                          closed: { handle in
                handle.checks += 1
                current = false
                return handle.closed
            }, current: { current })
        }
        #expect(other.checks == 1 && group.owner(of: other) == book.projects[1].id)
    }

    @Test func normalSwitchRefusesAChangeDuringClosureCheck() throws {
        var next = try ProjectBook(names: ["Alpha", "Beta"])
        let source = link(next.active)
        try next.select(next.projects[1].id)
        var current = true
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.prepareTransition(next, removing: nil, group: group, timing: SwitchTiming(),
                                          closed: { handle in
                handle.checks += 1
                current = false
                return handle.closed
            }, current: { current })
        }
        #expect(source.checks == 1 && !source.minimized)
    }

    @Test func ordinarySelectionStillPrunesAllOwnersOnce() throws {
        var next = try ProjectBook(names: ["Alpha", "Beta", "Gamma"])
        let source = link(next.active)
        let target = link(next.projects[1].id)
        let other = link(next.projects[2].id, closed: true)
        try group.setPinned(other, true, in: next.projects[2].id)
        try next.select(next.projects[1].id)
        let prepared = try Desktop.prepareTransition(next, removing: nil, group: group, timing: SwitchTiming(),
                                                     closed: { handle in
            handle.checks += 1
            return handle.closed
        }, current: { true })
        #expect(prepared == next && group.owner(of: other) == nil)
        #expect([source, target, other].allSatisfy { $0.checks == 1 })
    }
}
