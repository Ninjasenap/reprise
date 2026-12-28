import Foundation
import RepriseCore
import Testing

@MainActor
struct RememberFocusTests {
    private final class Window {
        let pid: Int
        init(_ pid: Int) { self.pid = pid }
    }

    enum Phase: CaseIterable { case filter, lookup, finalCheck }
    enum Change: CaseIterable { case touchOther, roundTrip, detachAndRecover, leave, pin, switchWorkspace }

    private let home = UUID()
    private let other = UUID()

    private func ids(_ group: WindowGroup<Window>) -> [ObjectIdentifier] {
        group.all.map { ObjectIdentifier($0) }
    }

    private func makeGroup(_ items: [(Window, UUID, Bool)]) throws -> WindowGroup<Window> {
        let group = WindowGroup<Window>()
        for (window, workspace, pin) in items {
            try group.recover(window, in: workspace, pin: pin)
        }
        return group
    }

    /// Cover every combination of owners, process assignments, pins and focus,
    /// including an unlinked window of the active process and no focus at all.
    @Test(arguments: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]])
    func matchesDirectTouch(order: [Int]) throws {
        for owners in 0..<8 {
            for pids in 0..<8 {
                for pins in 0..<8 {
                    for front in 0...1 {
                        let windows = (0..<3).map { Window((pids >> $0) & 1) }
                        let items = order.map { index in
                            (windows[index], (owners >> index) & 1 == 0 ? home : other,
                             (pins >> index) & 1 == 1)
                        }
                        let eligible = items.dropFirst().contains {
                            $0.1 == home && $0.0.pid == front
                        }
                        let untracked = Window(front)
                        let candidates: [Window?] =
                            [nil, untracked] + windows.filter { $0.pid == front }

                        for current in candidates {
                            let old = try makeGroup(items)
                            let new = try makeGroup(items)
                            if let current, old.owner(of: current) == home {
                                old.touch(current)
                            }
                            var lookups = 0
                            new.rememberFocus(in: home, belongs: { $0.pid == front }) {
                                lookups += 1
                                return current
                            }
                            #expect(ids(new) == ids(old))
                            #expect(lookups == (eligible ? 1 : 0))
                            #expect(items.allSatisfy { new.owner(of: $0.0) == $0.1 && new.isPinned($0.0) == $0.2 })
                        }
                    }
                }
            }
        }
    }

    @Test func emptyOrSingleWindowNeverNeedsAProcessCheck() {
        let group = WindowGroup<Window>()
        var queries = 0
        for count in 0...1 {
            if count == 1 { group.bind(Window(1), to: home) }
            group.rememberFocus(in: home, belongs: { _ in
                queries += 1
                return true
            }, focused: {
                queries += 1
                return nil
            })
        }
        #expect(queries == 0)
    }

    @Test func firstLocalPinnedHandleBelowAnotherOwnerStillMovesUp() throws {
        let first = Window(1), foreign = Window(1), target = Window(1), last = Window(1)
        let group = try makeGroup([
            (first, other, false), (foreign, other, true),
            (target, home, true), (last, home, false),
        ])
        var checked: [ObjectIdentifier] = []
        var lookups = 0
        group.rememberFocus(in: home, belongs: {
            checked.append(ObjectIdentifier($0))
            return true
        }, focused: {
            lookups += 1
            return target
        })
        // One filter hit, then one final check. First and foreign are never checked.
        #expect(checked == [ObjectIdentifier(target), ObjectIdentifier(target)])
        #expect(lookups == 1)
        #expect(group.all.first === target)
    }

    @Test func checksTheReturnedHandleEvenIfAnotherWindowMatched() throws {
        let first = Window(1), match = Window(1), wrong = Window(2)
        let group = try makeGroup([(first, home, false), (match, home, false), (wrong, home, false)])
        var checked: [Int] = []
        group.rememberFocus(in: home, belongs: {
            checked.append($0.pid)
            return $0.pid == 1
        }, focused: { wrong })
        #expect(checked == [1, 2])
        #expect(group.all.first === first)
    }

    @Test func transitionInProgressSkipsBothCallbacks() throws {
        let first = Window(1), second = Window(1)
        let group = try makeGroup([(first, home, false), (second, home, false)])
        try group.transition(to: other, read: { _ in true }, write: { _, _ in }, commit: {
            group.rememberFocus(in: home, belongs: { _ in
                Issue.record("Unexpected process check during a transition")
                return true
            }, focused: {
                Issue.record("Unexpected focus check during a transition")
                return second
            })
        })
        #expect(group.all.first === first)
    }

    @Test func rejectsHandleFailingFinalCheck() throws {
        let a = Window(1), b = Window(1)
        let group = try makeGroup([(a, home, false), (b, home, false)])
        var calls = 0
        group.rememberFocus(in: home, belongs: { _ in
            calls += 1
            return calls == 1
        }, focused: { b })
        #expect(calls == 2)
        #expect(group.all.first === a)
    }

    @Test(arguments: Phase.allCases, Change.allCases)
    func reentrantChangeCancelsTouch(phase: Phase, change: Change) throws {
        let a = Window(1), b = Window(1), c = Window(1)
        let items = [(a, home, false), (b, home, false), (c, other, false)]
        let group = try makeGroup(items)
        let expected = try makeGroup(items)

        func apply(to group: WindowGroup<Window>) {
            switch change {
            case .touchOther:
                group.touch(c)
            case .roundTrip:
                group.bind(b, to: other)
                group.bind(b, to: home)
                group.touch(a)
            case .detachAndRecover:
                group.detach(b)
                #expect(throws: Never.self) {
                    try group.recover(b, in: home, pin: false)
                }
            case .pin:
                #expect(throws: Never.self) { try group.setPinned(b, true, in: home) }
            case .switchWorkspace:
                #expect(throws: Never.self) {
                    try group.transition(to: other, read: { _ in true }, write: { _, _ in }, commit: {})
                }
            case .leave:
                group.bind(b, to: other)
                group.touch(a)
            }
        }

        apply(to: expected)
        var checks = 0
        var lookups = 0
        group.rememberFocus(in: home, belongs: { _ in
            checks += 1
            if (phase == .filter && checks == 1) || (phase == .finalCheck && checks == 2) {
                apply(to: group)
            }
            return true
        }, focused: {
            lookups += 1
            if phase == .lookup { apply(to: group) }
            return b
        })
        #expect(ids(group) == ids(expected))
        #expect(group.owner(of: b) == expected.owner(of: b))
        #expect(lookups == (phase == .filter ? 0 : 1))
        #expect(checks == (phase == .finalCheck ? 2 : 1))
    }

    @Test func rebindFromOtherWorkspaceDuringLookupIsNotAuthorized() throws {
        let a = Window(1), b = Window(1), c = Window(1)
        let group = try makeGroup([(a, home, false), (b, home, false), (c, other, false)])
        group.rememberFocus(in: home, belongs: { _ in true }, focused: {
            group.bind(c, to: home)
            group.touch(a)
            return c
        })
        #expect(ids(group) == [a, c, b].map { ObjectIdentifier($0) })
        #expect(group.owner(of: c) == home)
    }
}
