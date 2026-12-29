import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// The link command on a window that belongs to another workspace. Synthetic windows only.
@MainActor
struct LinkElsewhereTests {
    private final class Window {
        var minimized = false
        var appHidden = false
        var reads = 0
    }
    private enum Fault: Error { case hide, unreadable, focus }

    private let group = WindowGroup<Window>()
    private let a = UUID(), b = UUID(), c = UUID()

    private func go(to id: UUID) throws {
        try group.transitionBatched(to: id, read: { $0.minimized }, begin: { window, hide in
            window.minimized = hide
            return {}
        }, write: { $0.minimized = $1 }, commit: {})
    }

    private func join(_ window: Window, in active: UUID, confirm: () throws -> Void = {}) throws {
        try Desktop.join(window, in: active, group: group, minimized: {
            $0.reads += 1
            return $0.minimized || $0.appHidden
        }, confirm: confirm)
    }

    private func linked(to id: UUID) -> Window {
        let window = Window()
        group.bind(window, to: id)
        return window
    }

    @Test func theCommandDependsOnlyOnMembership() throws {
        let window = Window()
        #expect(try Desktop.linkAction(for: window, in: a, group: group) == .link)
        group.bind(window, to: a)
        #expect(try Desktop.linkAction(for: window, in: a, group: group) == .unlink)
        #expect(try Desktop.linkAction(for: window, in: b, group: group) == .join)
        try join(window, in: b)
        #expect(try Desktop.linkAction(for: window, in: a, group: group) == .unlink)
        #expect(try Desktop.linkAction(for: window, in: b, group: group) == .unlink)
        #expect(try Desktop.linkAction(for: window, in: c, group: group) == .join)
    }

    @Test func aPinnedWindowIsAlreadyEverywhere() throws {
        let window = linked(to: a)
        try group.setPinned(window, true, in: a)
        #expect(throws: Desktop.Problem.pinnedEverywhere) { try Desktop.linkAction(for: window, in: b, group: group) }
        #expect(throws: Desktop.Problem.pinned) { try Desktop.linkAction(for: window, in: a, group: group) }
        #expect(throws: Desktop.Problem.pinnedEverywhere) { try join(window, in: b) }
        #expect(Desktop.Problem.pinnedEverywhere.rawValue.contains("redan på alla arbetsytor"))
    }

    /// Reprise minimized the window on a switch and the user brought it back from the Dock.
    @Test func aWindowRestoredFromTheDockCanBeLinkedHere() throws {
        let window = linked(to: a)
        try go(to: b)
        #expect(window.minimized && !group.unowned(window))
        window.minimized = false
        try join(window, in: b)
        #expect(group.shares(of: window) == [b] && group.unowned(window) && window.reads == 1)

        try go(to: a)
        #expect(!window.minimized)
        try go(to: c)
        #expect(window.minimized)
        try go(to: b)
        #expect(!window.minimized)
    }

    @Test func aHiddenWindowIsNeverSettledOrShared() throws {
        let window = linked(to: a)
        try go(to: b)
        #expect(throws: Desktop.Problem.notVisible) { try join(window, in: b) }
        window.minimized = false
        window.appHidden = true
        #expect(throws: Desktop.Problem.notVisible) { try join(window, in: b) }
        #expect(group.shares(of: window).isEmpty && !group.unowned(window))
    }

    @Test func anUncertainWindowIsNeverSettled() throws {
        let window = linked(to: a)
        // The hide throws and the rollback cannot read the window, so it may still disappear later.
        #expect(throws: Fault.self) {
            var broken = false
            try group.transition(to: b, read: { window in
                if broken { throw Fault.unreadable }
                return window.minimized
            }, write: { _, _ in
                broken = true
                throw Fault.hide
            }, commit: {})
        }
        #expect(!group.unowned(window))
        #expect(throws: Desktop.Problem.notVisible) { try join(window, in: b) }
        #expect(group.shares(of: window).isEmpty && !group.unowned(window) && window.reads == 0)
    }

    @Test func aFailedOrStaleConfirmationChangesNothing() throws {
        let window = linked(to: a)
        #expect(throws: Fault.focus) { try join(window, in: b) { throw Fault.focus } }
        // The window was pinned while the checks ran.
        #expect(throws: Desktop.Problem.pinnedEverywhere) {
            try join(window, in: b) { try group.setPinned(window, true, in: a) }
        }
        try group.setPinned(window, false, in: a)
        #expect(group.shares(of: window).isEmpty)
        #expect(throws: Desktop.Problem.changed) { try join(window, in: a) }
        try join(window, in: b)
        #expect(throws: Desktop.Problem.changed) { try join(window, in: b) }
        #expect(group.shares(of: window) == [b])
    }

    @Test func messagesNameTheAppAndWhatRemains() {
        #expect(Desktop.listed(["Alfa"]) == "Alfa" && Desktop.listed(["Alfa", "Beta", "Gamma"]) == "Alfa, Beta och Gamma")
        #expect(Desktop.unlinkedMessage(app: "Chat", here: "Beta", siblings: false, others: "")
            == "Chat är inte längre kopplat till Beta.")
        #expect(Desktop.unlinkedMessage(app: "Chat", here: "Beta", siblings: true, others: "Alfa")
            == "Chat är inte längre kopplat till Beta. Det finns kvar på Alfa. "
                + "Appens andra fönster är fortfarande kopplade här.")
    }

    @Test func aRememberedWindowCanBeLinkedLikeANewOne() throws {
        let window = Window()
        group.remember(window, in: [a])
        #expect(try Desktop.linkAction(for: window, in: b, group: group) == .link)
        try Desktop.adopt(window, plan: .init(workspaces: [b], zones: [:]), active: b, group: group)
        #expect(group.owner(of: window) == b && !group.isMember(window, of: a))
    }
}
