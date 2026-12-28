import Foundation
import RepriseCore
import Testing

@MainActor
struct WindowGroupTests {
    private enum Fault: Error { case read, write, commit }

    private final class Window: Equatable {
        let number: Int
        var minimized: Bool

        init(_ number: Int, minimized: Bool = false) {
            self.number = number
            self.minimized = minimized
        }

        // All windows compare equal by value. Only their identities distinguish them.
        static func == (_ lhs: Window, _ rhs: Window) -> Bool { true }
    }

    private let group = WindowGroup<Window>()
    private let source = UUID()
    private let target = UUID()

    @Test func identityAndRecencySurviveRebinding() {
        let a = Window(1), b = Window(2), c = Window(3)
        group.bind(a, to: source)
        group.bind(b, to: source)
        group.bind(a, to: source)
        group.touch(c)
        #expect(group.windows(in: source).map(\.number) == [2, 1])
        group.touch(a)
        #expect(group.all.map(\.number) == [1, 2])
        group.bind(b, to: target)
        #expect(group.owner(of: a) == source)
        #expect(group.owner(of: b) == target)
        #expect(group.owner(of: c) == nil)
        #expect(group.windows(in: source).map(\.number) == [1])
        group.detach(a)
        #expect(group.owner(of: a) == nil)
        #expect(group.all.map(\.number) == [2])
    }

    @Test func moveTransfersOnlyOneWindowAfterReadback() throws {
        let moving = Window(1), other = Window(2), manual = Window(3, minimized: true)
        group.bind(moving, to: source)
        group.bind(other, to: source)
        group.bind(manual, to: target)
        var writes: [Bool] = []
        func write(_ window: Window, _ hidden: Bool) {
            #expect(window === moving)
            writes.append(hidden)
            window.minimized = hidden
        }
        try group.move(moving, from: source, to: target, read: {
            #expect($0 === moving && group.owner(of: moving) == source)
            return $0.minimized
        }, write: write)
        #expect(writes == [true])
        #expect(moving.minimized && !other.minimized && manual.minimized)
        #expect(group.windows(in: source).map(\.number) == [2])
        #expect(group.windows(in: target).map(\.number) == [1, 3])
        #expect(group.releaseAll(read: { $0.minimized }, write: write) == 0)
        #expect(writes == [true, false])
        #expect(!moving.minimized && manual.minimized)
    }

    @Test func invalidMovesHaveNoEffect() throws {
        let bound = Window(1), missing = Window(2), manual = Window(3, minimized: true)
        group.bind(bound, to: source)
        group.bind(manual, to: source)
        for (window, from, to) in [(missing, source, target), (bound, target, source),
                                   (bound, source, source), (manual, source, target)] {
            do {
                try group.move(window, from: from, to: to, read: {
                    #expect($0 === manual)
                    return $0.minimized
                }, write: { _, _ in Issue.record("Unexpected write") })
                Issue.record("Expected an invalid move")
            } catch WindowGroup<Window>.Failure.invalidMove {}
        }
        #expect(group.windows(in: source).map(\.number) == [3, 1])
        #expect(group.windows(in: target).isEmpty)
        #expect(group.releaseAll(read: { $0.minimized }, write: { _, _ in Issue.record("Unexpected release") }) == 0)
    }

    @Test func moveBlocksReentryAndRequiresReadback() throws {
        let window = Window(1)
        group.bind(window, to: source)
        do {
            try group.move(window, from: source, to: target, read: { $0.minimized }, write: { _, _ in
                do {
                    try group.move(window, from: source, to: target, read: { $0.minimized },
                                   write: { _, _ in Issue.record("Unexpected nested write") })
                    Issue.record("Expected a busy group")
                } catch WindowGroup<Window>.Failure.busy {}
            })
            Issue.record("Expected failed readback")
        } catch WindowGroup<Window>.Failure.unconfirmedWrite {}
        #expect(group.owner(of: window) == source && !window.minimized)
        window.minimized = true
        #expect(group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(window.minimized)
    }

    @Test(arguments: [true, false])
    func partiallyAppliedMoveRestoresNowOrOnRelease(offline: Bool) throws {
        let window = Window(1)
        group.bind(window, to: source)
        var unavailable = false
        func read(_ handle: Window) throws -> Bool {
            if unavailable { throw Fault.read }
            return handle.minimized
        }
        do {
            try group.move(window, from: source, to: target, read: read, write: {
                $0.minimized = $1
                if $1 {
                    unavailable = offline
                    throw Fault.write
                }
            })
            Issue.record("Expected a failed move")
        } catch Fault.write {}
        #expect(group.owner(of: window) == source)
        #expect(window.minimized == offline)
        #expect(group.releaseAll(read: read, write: { _, _ in Issue.record("Unexpected write") }) == (offline ? 1 : 0))
        unavailable = false
        #expect(group.releaseAll(read: read, write: { $0.minimized = $1 }) == 0)
        #expect(!window.minimized)
    }

    @Test func failedMoveCanStillMinimizeLate() throws {
        let window = Window(1)
        group.bind(window, to: source)
        var finish: (() -> Void)?
        do {
            try group.move(window, from: source, to: target, read: { $0.minimized }, write: { handle, value in
                finish = { handle.minimized = value }
                throw Fault.write
            })
            Issue.record("Expected a failed move")
        } catch Fault.write {}
        #expect(group.owner(of: window) == source && !window.minimized)
        let complete = try #require(finish)
        complete()
        #expect(window.minimized)
        try group.transition(to: source, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        #expect(!window.minimized && group.owner(of: window) == source)
    }

    @Test func roundTripRestoresMostRecentLastAndRespectsUserMinimization() throws {
        let a = Window(1), b = Window(2), c = Window(3), user = Window(4, minimized: true)
        for window in [a, b, user] { group.bind(window, to: source) }
        group.bind(c, to: target)
        group.touch(a)
        var writes: [Int] = []
        func write(_ window: Window, _ minimized: Bool) {
            writes.append(minimized ? window.number : -window.number)
            window.minimized = minimized
        }
        for destination in [target, target, source] {
            try group.transition(to: destination, read: { $0.minimized }, write: write, commit: {})
        }
        #expect(writes == [1, 2, 3, -2, -1])
        #expect(!a.minimized && !b.minimized && c.minimized && user.minimized)
        #expect(group.releaseAll(read: { $0.minimized }, write: write) == 0)
        #expect(!c.minimized && user.minimized)
        #expect(writes == [1, 2, 3, -2, -1, -3])
    }

    @Test(arguments: [true, false])
    func throwingSetterMayHaveChangedState(loseRead: Bool) throws {
        let window = Window(1)
        group.bind(window, to: source)
        var offline = false
        func read(_ window: Window) throws -> Bool {
            if offline { throw Fault.read }
            return window.minimized
        }
        do {
            try group.transition(to: target, read: read, write: {
                $0.minimized = $1
                if $1 {
                    offline = loseRead
                    throw Fault.write
                }
            }, commit: { Issue.record("Unexpected commit") })
            Issue.record("Missing setter failure")
        } catch Fault.write {}
        #expect(window.minimized == loseRead)
        #expect(group.releaseAll(read: read, write: { _, _ in Issue.record("Unexpected write") }) == (loseRead ? 1 : 0))
        offline = false
        #expect(group.releaseAll(read: read, write: { $0.minimized = $1 }) == 0)
        #expect(!window.minimized)
    }

    @Test func rollbackContinuesAfterPartialFailure() throws {
        let a = Window(1), b = Window(2), c = Window(3)
        group.bind(c, to: target)
        group.bind(b, to: source)
        group.bind(a, to: source)
        try group.transition(to: source, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        var writes: [Int] = []
        do {
            try group.transition(to: target, read: { $0.minimized }, write: {
                writes.append($1 ? $0.number : -$0.number)
                if $0 === b && !$1 { throw Fault.write }
                $0.minimized = $1
            }, commit: { throw Fault.commit })
            Issue.record("Missing commit failure")
        } catch Fault.commit {}
        #expect(writes == [1, 2, -3, 3, -2, -1])
        #expect(!a.minimized && b.minimized && c.minimized)
        #expect(group.owner(of: b) == source)
        #expect(group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(!b.minimized && !c.minimized)
    }

    @Test(arguments: [true, false])
    func delayedMinimizationAfterThrowIsReconciled(onRelease: Bool) throws {
        let window = Window(1), manual = Window(2, minimized: true)
        group.bind(window, to: source)
        group.bind(manual, to: source)
        var delayed: (() -> Void)?
        do {
            try group.transition(to: target, read: { $0.minimized }, write: { handle, value in
                #expect(handle === window && value)
                delayed = { handle.minimized = value }
                throw Fault.write
            }, commit: { Issue.record("Unexpected commit") })
            Issue.record("Missing setter failure")
        } catch Fault.write {}
        #expect(!window.minimized)
        let finish = try #require(delayed)
        finish()
        #expect(window.minimized)
        func restore(_ handle: Window, _ value: Bool) {
            #expect(handle === window && !value)
            handle.minimized = value
        }
        if onRelease {
            #expect(group.releaseAll(read: { $0.minimized }, write: restore) == 0)
        } else {
            try group.transition(to: source, read: { $0.minimized }, write: restore, commit: {})
        }
        #expect(!window.minimized && manual.minimized)
    }

    @Test func delayedRollbackMinimizationIsReconciled() throws {
        let window = Window(1)
        group.bind(window, to: source)
        try group.transition(to: target, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        var delayed: (() -> Void)?
        do {
            try group.transition(to: source, read: { $0.minimized }, write: { handle, value in
                if value {
                    delayed = { handle.minimized = true }
                    throw Fault.write
                }
                handle.minimized = false
            }, commit: { throw Fault.commit })
            Issue.record("Missing commit failure")
        } catch Fault.commit {}
        #expect(!window.minimized)
        let finish = try #require(delayed)
        finish()
        #expect(window.minimized)
        #expect(group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(!window.minimized)
    }

    @Test func laterVisibleReadClearsFailedAttempt() throws {
        let window = Window(1)
        group.bind(window, to: source)
        do {
            try group.transition(to: target, read: { $0.minimized }, write: { _, _ in throw Fault.write },
                                 commit: { Issue.record("Unexpected commit") })
            Issue.record("Missing setter failure")
        } catch Fault.write {}
        try group.transition(to: source, read: { $0.minimized }, write: { _, _ in Issue.record("Unexpected write") }, commit: {})
        window.minimized = true
        #expect(group.releaseAll(read: { $0.minimized }, write: { _, _ in Issue.record("Unexpected write") }) == 0)
        #expect(window.minimized)
    }

    @Test func ignoredWriteDoesNotClaimUserMinimization() throws {
        let a = Window(1)
        group.bind(a, to: source)
        do {
            try group.transition(to: target, read: { $0.minimized }, write: { _, _ in },
                                 commit: { Issue.record("Unexpected commit") })
            Issue.record("Missing readback failure")
        } catch WindowGroup<Window>.Failure.unconfirmedWrite {}
        a.minimized = true
        #expect(group.releaseAll(read: { $0.minimized }, write: { _, _ in Issue.record("Unexpected write") }) == 0)
        #expect(a.minimized)
    }

    @Test func observedManualRestoreClearsOwnership() throws {
        let window = Window(1)
        group.bind(window, to: source)
        try group.transition(to: target, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        window.minimized = false
        try group.transition(to: source, read: { $0.minimized }, write: { _, _ in Issue.record("Unexpected write") }, commit: {})
        window.minimized = true
        #expect(group.releaseAll(read: { $0.minimized }, write: { _, _ in Issue.record("Unexpected write") }) == 0)
        #expect(window.minimized)
    }

    @Test func retryOnlyUnresolvedHandlesAfterRelease() throws {
        let a = Window(1), b = Window(2), c = Window(3)
        for window in [a, b, c] { group.bind(window, to: source) }
        try group.transition(to: target, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        group.bind(c, to: target)
        let unresolved = group.releaseAll(read: {
            if $0 === c { throw Fault.read }
            return $0.minimized
        }, write: {
            $0.minimized = $1
            if $0 === b { throw Fault.write }
        })
        #expect(unresolved == 1)
        #expect(!a.minimized && !b.minimized && c.minimized)
        var retried: [Int] = []
        let remaining = group.releaseAll(read: { $0.minimized }, write: {
            retried.append($0.number)
            $0.minimized = $1
        })
        #expect(remaining == 0 && !c.minimized)
        #expect(retried == [3])
    }
}
