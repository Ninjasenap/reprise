#if DEBUG
import AppKit
import RepriseMac
import Testing
@testable import RepriseApp

/// Detached menus, a temporary store and a synthetic launcher. Edge is never consulted.
@MainActor
struct ProfileMenuTests {
    @MainActor
    private final class Edge {
        var running = false
        var opened: [[String]] = []
    }

    private func withApp(_ test: @MainActor (AppDelegate, ProfileStore, Edge) async throws -> Void) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppDelegate(testing: Desktop(directory: root))
        let edge = Edge()
        let store = ProfileStore(directory: root)
        app.profileController = ProfileController(store: store, launcher: ProfileLauncher(
            isRunning: { edge.running }, verify: {}, requireDirectory: { _ in },
            open: { edge.opened.append($0); edge.running = true }))
        try await test(app, store, edge)
    }

    private func link(_ app: AppDelegate, _ store: ProfileStore, reopen: Bool) throws {
        let before = try store.load()
        var book = before
        let profile = try book.add(label: "Arbete", directory: "Profile 2")
        try book.link(app.desktop.active.id, to: profile.id)
        try book.setReopen(reopen, for: app.desktop.active.id)
        try store.save(book, expected: before)
    }

    @Test func menuShowsLinkAndOptInState() async throws {
        try await withApp { app, store, _ in
            let empty = NSMenu()
            app.addProfileMenu(to: empty)
            let before = try #require(empty.items.first?.submenu)
            #expect(before.items.first?.title == "Ingen profil kopplad")
            #expect(before.item(withTitle: "Öppna nytt Edge-fönster")?.isEnabled == false)
            #expect(before.item(withTitle: "Lägg till profil…")?.isEnabled == true)

            try link(app, store, reopen: true)
            let menu = NSMenu()
            app.addProfileMenu(to: menu)
            let after = try #require(menu.items.first?.submenu)
            #expect(after.items.first?.title == "Kopplad · Arbete (Profile 2)")
            #expect(after.item(withTitle: "Öppna nytt Edge-fönster")?.isEnabled == true)
            #expect(after.item(withTitle: "Öppna vid byte hit om Edge är stängt")?.state == .on)
        }
    }

    @Test func overviewShowsReadOnlyLabelForEveryCurrentProject() async throws {
        try await withApp { app, store, _ in
            try link(app, store, reopen: false)
            // A reference left by a removed workspace must not appear.
            let saved = try store.load()
            let profile = try #require(saved.profiles.first)
            try app.profileController.edit(saved) { try $0.link(UUID(), to: profile.id) }

            let menu = NSMenu()
            app.addProfileMenu(to: menu)
            let section = try #require(menu.items.first?.submenu)
            let overview = try #require(section.item(withTitle: "Profiler per arbetsyta")?.submenu)
            let active = app.desktop.active.id
            let expected = app.desktop.book.projects.map {
                "\($0.name): " + ($0.id == active ? "Arbete" : "Ingen profil")
            }
            #expect(expected.count > 1)
            #expect(overview.items.map(\.title) == expected)
            #expect(overview.items.allSatisfy { !$0.isEnabled })
        }
    }

    @Test func reopeningRequiresOptInAndAbsentEdge() async throws {
        try await withApp { app, store, edge in
            app.reopenProfileIfNeeded()
            await app.profileController.waitForCurrent()
            #expect(edge.opened.isEmpty)

            try link(app, store, reopen: false)
            app.reopenProfileIfNeeded()
            await app.profileController.waitForCurrent()
            #expect(edge.opened.isEmpty)

            let saved = try store.load()
            try app.profileController.edit(saved) { try $0.setReopen(true, for: app.desktop.active.id) }
            // Repeated selections before the first task runs must still produce one window.
            app.reopenProfileIfNeeded()
            app.reopenProfileIfNeeded()
            await app.profileController.waitForCurrent()
            #expect(edge.opened == [["--profile-directory=Profile 2", "--new-window"]])

            app.reopenProfileIfNeeded()
            await app.profileController.waitForCurrent()
            #expect(edge.opened.count == 1)
            edge.running = false
            app.reopenProfileIfNeeded()
            await app.profileController.waitForCurrent()
            #expect(edge.opened.count == 2)
        }
    }
}
#endif
