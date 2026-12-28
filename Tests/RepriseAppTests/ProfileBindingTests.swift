#if DEBUG
import AppKit
import RepriseMac
import Testing
@testable import RepriseApp

/// Synthetic handles, detached menus and a temporary store. No window or Edge process is read.
@MainActor
struct ProfileBindingTests {
    private final class Handle {}

    private let home = UUID()
    private let other = UUID()

    private func linkedBook(_ workspace: UUID) throws -> (book: ProfileBook, profile: ProfileBook.Profile) {
        var book = ProfileBook()
        let profile = try book.add(label: "Arbete", directory: "Profile 2")
        try book.link(workspace, to: profile.id)
        return (book, profile)
    }

    @Test func onlyOrdinaryEdgeInTheActiveWorkspaceIsAccepted() throws {
        #expect(try ProfileBindingTarget.assess(owner: nil, member: false, session: nil, ordinaryEdge: true) == .unlinked)
        #expect(try ProfileBindingTarget.assess(owner: home, member: true, session: nil, ordinaryEdge: true) == .linked)
        // Shared with the active workspace by another owner.
        #expect(try ProfileBindingTarget.assess(owner: other, member: true, session: nil, ordinaryEdge: true) == .linked)
        #expect(throws: ProfileBindingFailure.elsewhere) {
            try ProfileBindingTarget.assess(owner: other, member: false, session: nil, ordinaryEdge: true)
        }
        #expect(throws: ProfileBindingFailure.notEdge) {
            try ProfileBindingTarget.assess(owner: nil, member: false, session: nil, ordinaryEdge: false)
        }
        // A dedicated browser is refused even in its own workspace.
        for session in [home, other] {
            #expect(throws: Desktop.Problem.protectedProfile) {
                try ProfileBindingTarget.assess(owner: home, member: true, session: session, ordinaryEdge: false)
            }
        }
    }

    @Test func confirmationAppliesOnlyToTheExactHandle() throws {
        let (book, profile) = try linkedBook(home)
        let log = ProfileBindingLog<Handle>()
        let window = Handle(), sibling = Handle()
        log.record(window, workspace: home, profile: profile)
        #expect(log.confirmed(for: sibling, workspace: home, in: book) { home == $1 } == nil)
        #expect(log.confirmed(for: window, workspace: home, in: book) { home == $1 } == profile)
    }

    @Test func lostOrMovedLinkDropsTheConfirmationForGood() throws {
        let (book, profile) = try linkedBook(home)
        for owner in [nil, other] {
            let log = ProfileBindingLog<Handle>()
            let window = Handle()
            log.record(window, workspace: home, profile: profile)
            #expect(log.confirmed(for: window, workspace: home, in: book) { owner == $1 } == nil)
            #expect(log.confirmed(for: window, workspace: home, in: book) { home == $1 } == nil)
        }
    }

    @Test func aSharedWindowIsConfirmedPerWorkspace() throws {
        var (book, profile) = try linkedBook(home)
        let second = try book.add(label: "Privat", directory: "Default")
        try book.link(other, to: second.id)
        let log = ProfileBindingLog<Handle>()
        let window = Handle()
        log.record(window, workspace: home, profile: profile)
        #expect(log.confirmed(for: window, workspace: other, in: book) { _, _ in true } == nil)
        log.record(window, workspace: other, profile: second)
        #expect(log.confirmed(for: window, workspace: home, in: book) { _, _ in true } == profile)
        #expect(log.confirmed(for: window, workspace: other, in: book) { _, _ in true } == second)
        // Ending one share drops only that confirmation.
        #expect(log.confirmed(for: window, workspace: other, in: book) { $1 == home } == nil)
        #expect(log.confirmed(for: window, workspace: home, in: book) { $1 == home } == profile)
    }

    @Test func changedMappingDropsTheConfirmation() throws {
        let (original, profile) = try linkedBook(home)
        var switched = original
        let second = try switched.add(label: "Privat", directory: "Default")
        try switched.link(home, to: second.id)
        var unlinked = original
        unlinked.unlink(home)
        var removed = original
        try removed.remove(profile.id)

        for book in [switched, unlinked, removed] {
            let log = ProfileBindingLog<Handle>()
            let window = Handle()
            log.record(window, workspace: home, profile: profile)
            #expect(log.confirmed(for: window, workspace: home, in: book) { home == $1 } == nil)
            #expect(log.confirmed(for: window, workspace: home, in: original) { home == $1 } == nil)
        }
    }

    @Test func messageNamesTheProfileFolderAndLimitation() throws {
        let message = AppDelegate.profileBindingMessage(try linkedBook(home).profile)
        #expect(message.contains("Sparat namn: Arbete"))
        #expect(message.contains("Profilmapp: Profile 2"))
        #expect(message.contains("Reprise kan inte avgöra vilken profil fönstret använder"))
    }

    @Test func menuNeedsBothAMappingAndAWindow() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppDelegate(testing: Desktop(directory: root))
        let store = ProfileStore(directory: root)
        app.profileController = ProfileController(store: store, launcher: ProfileLauncher(
            processes: { [] }, verify: {}, requireDirectory: { _ in },
            open: { _ in Issue.record("The menu must never start Edge") }))

        func rows() throws -> [NSMenuItem] {
            let menu = NSMenu()
            app.addProfileBinding(to: menu, front: nil)
            return try #require(menu.items.first?.submenu).items
        }
        let unmapped = try rows()
        #expect(unmapped.map(\.title) == ["Välj först en Edge-profil för arbetsytan"])
        #expect(unmapped.allSatisfy { !$0.isEnabled })

        try store.save(linkedBook(app.desktop.active.id).book, expected: ProfileBook())
        let mapped = try rows()
        #expect(mapped.map(\.title) == [ProfileBindingFailure.notEdge.rawValue])
        #expect(mapped.allSatisfy { !$0.isEnabled })
    }
}
#endif
