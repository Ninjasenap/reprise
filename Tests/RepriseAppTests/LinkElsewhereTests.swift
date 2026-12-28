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

    @discardableResult
    private func change(_ window: Window, joining: Bool, in active: UUID,
                        confirm: () throws -> Void = {}) throws -> UUID {
        try Desktop.changeMembership(window, joining: joining, in: active, group: group, minimized: {
            $0.reads += 1
            return $0.minimized || $0.appHidden
        }, confirm: confirm)
    }

    private func linked(to id: UUID) -> Window {
        let window = Window()
        group.bind(window, to: id)
        return window
    }

    @Test func theCommandDependsOnOwnerAndMembership() throws {
        let window = Window()
        #expect(try Desktop.linkAction(for: window, in: a, group: group) == .link)
        group.bind(window, to: a)
        #expect(try Desktop.linkAction(for: window, in: a, group: group) == .unlink)
        #expect(try Desktop.linkAction(for: window, in: b, group: group) == .join(owner: a))
        try change(window, joining: true, in: b)
        #expect(try Desktop.linkAction(for: window, in: a, group: group) == .unlink)
        #expect(try Desktop.linkAction(for: window, in: b, group: group) == .leave(owner: a))
        #expect(try Desktop.linkAction(for: window, in: c, group: group) == .join(owner: a))
    }

    @Test func aPinnedWindowIsAlreadyEverywhere() throws {
        let window = linked(to: a)
        try group.setPinned(window, true, in: a)
        #expect(throws: Desktop.Problem.pinnedEverywhere) { try Desktop.linkAction(for: window, in: b, group: group) }
        #expect(throws: Desktop.Problem.pinned) { try Desktop.linkAction(for: window, in: a, group: group) }
        #expect(throws: Desktop.Problem.pinnedEverywhere) { try change(window, joining: true, in: b) }
        #expect(Desktop.Problem.pinnedEverywhere.rawValue.contains("redan på alla arbetsytor"))
    }

    @Test func endingOneShareKeepsTheOwnerAndTheOthers() throws {
        let window = linked(to: a)
        #expect(try change(window, joining: true, in: b) == a)
        #expect(try change(window, joining: true, in: c) == a)
        #expect(group.owner(of: window) == a && group.shares(of: window) == [b, c])
        #expect(try change(window, joining: false, in: b) == a)
        #expect(group.owner(of: window) == a && group.shares(of: window) == [c])
        #expect(!window.minimized)
    }

    /// Reprise minimized the window on a switch and the user brought it back from the Dock.
    @Test func aWindowRestoredFromTheDockCanBeLinkedHere() throws {
        let window = linked(to: a)
        try go(to: b)
        #expect(window.minimized && !group.unowned(window))
        window.minimized = false
        #expect(try change(window, joining: true, in: b) == a)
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
        #expect(throws: Desktop.Problem.notVisible) { try change(window, joining: true, in: b) }
        window.minimized = false
        window.appHidden = true
        #expect(throws: Desktop.Problem.notVisible) { try change(window, joining: true, in: b) }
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
        #expect(throws: Desktop.Problem.notVisible) { try change(window, joining: true, in: b) }
        #expect(group.shares(of: window).isEmpty && !group.unowned(window) && window.reads == 0)
    }

    @Test func aFailedOrStaleConfirmationChangesNothing() throws {
        let window = linked(to: a)
        #expect(throws: Fault.focus) { try change(window, joining: true, in: b) { throw Fault.focus } }
        // The window was pinned while the checks ran.
        #expect(throws: Desktop.Problem.pinnedEverywhere) {
            try change(window, joining: true, in: b) { try group.setPinned(window, true, in: a) }
        }
        try group.setPinned(window, false, in: a)
        #expect(group.shares(of: window).isEmpty)
        // The command never turns into its opposite.
        #expect(throws: Desktop.Problem.changed) { try change(window, joining: false, in: b) }
        #expect(throws: Desktop.Problem.changed) { try change(window, joining: true, in: a) }
        try change(window, joining: true, in: b)
        #expect(throws: Desktop.Problem.changed) { try change(window, joining: true, in: b) }
        #expect(group.shares(of: window) == [b])
    }

    @Test func messagesNameTheAppAndEveryWorkspaceAffected() {
        let joined = Desktop.joinedMessage(app: "Chat", owner: "Alfa", here: "Beta", saved: true)
        #expect(joined == "Chat är nu kopplat till både Alfa och Beta. Det är samma fönster med samma innehåll och konto.")
        #expect(Desktop.joinedMessage(app: "Chat", owner: "Alfa", here: "Beta", saved: false)
            == joined + " Delningen gäller tills Reprise avslutas.")
        #expect(Desktop.leftMessage(app: "Chat", owner: "Alfa", here: "Beta")
            == "Chat är inte längre kopplat till Beta. Fönstret är fortfarande öppet och tillhör Alfa.")
        #expect(Desktop.unlinkedMessage(app: "Chat", owner: "Alfa", shared: ["Beta", "Gamma"], removed: true)
            == "Chat har kopplats loss från Alfa och alla arbetsytor som delade fönstret: Beta, Gamma. "
                + "Den sparade kopplingen är borttagen.")
        #expect(Desktop.unlinkedMessage(app: "Chat", owner: "Alfa", shared: [], removed: true)
            == "Chat har kopplats loss och den sparade kopplingen är borttagen")
    }

    // MARK: Saved rule

    private func rule(shares: Set<UUID> = []) throws -> DurableLink {
        let id = "test.synthetic.chat"
        let app = try #require(ResumeApp(workspace: a, bundleID: id, team: "ABCDE12345",
                                         requirement: "identifier \"\(id)\" and anchor apple generic"))
        return try #require(DurableLink(app: app, shares: shares, zones: [:]))
    }

    private func withStore(_ body: (URL, DurableStore) throws -> Void) throws {
        let temporary = FileManager.default.temporaryDirectory.path
        let base = temporary.hasPrefix("/var/") ? "/private" + temporary : temporary
        let root = URL(fileURLWithPath: base, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root, DurableStore(directory: root))
    }

    private func follow(_ window: Window, owner: UUID, store: DurableStore, several: Bool = false) throws -> Bool {
        try AutoLink(store: store).followLive(
            "test.synthetic.chat", from: owner, to: owner,
            live: .init(shares: group.shares(of: window), zones: [:]), several: { several })
    }

    @Test func theSavedRuleFollowsWithTheRealOwner() throws {
        try withStore { _, store in
            try store.save([try rule()], replacing: [])
            let window = linked(to: a)
            for joining in [true, false] {
                let owner = try change(window, joining: joining, in: b)
                #expect(try follow(window, owner: owner, store: store))
                #expect(try store.load() == [try rule(shares: joining ? [b] : [])])
            }
        }
    }

    @Test func aFailedSaveKeepsTheLiveShareAndSaysSo() throws {
        try withStore { root, store in
            let window = linked(to: a)
            let owner = try change(window, joining: true, in: b)
            // Without a rule there is nothing to save.
            #expect(try !follow(window, owner: owner, store: store))
            try store.save([try rule()], replacing: [])
            #expect(throws: AutoLinkFailure.severalWindows) {
                try follow(window, owner: owner, store: store, several: true)
            }
            // The store refuses a folder that others can read.
            let folder = root.appendingPathComponent("Durable").path
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
            #expect(throws: AutoLinkFailure.notUpdated) { try follow(window, owner: owner, store: store) }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            #expect(try store.load() == [try rule()])
            #expect(owner == a && group.shares(of: window) == [b])
        }
        for failure in [AutoLinkFailure.notUpdated, .severalWindows] {
            #expect(failure.rawValue.hasPrefix("Ändringen gäller nu"))
        }
    }
}
