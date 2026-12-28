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
        var processes: Set<ProfileLauncher.Running> = []
        var opened: [[String]] = []
        var failure: ProfileLauncher.Failure?
        var checked = 0
        var refusal: ProfileLauncher.Failure?
        private var next: pid_t = 100

        var running: Bool { !processes.isEmpty }
        func start() { next += 1; processes = [.init(pid: next, launched: nil)] }
        func quit() { processes = [] }
        /// Edge keeps one process for all ordinary profiles and only starts one if none exists.
        func open(_ arguments: [String]) throws {
            opened.append(arguments)
            if !running { start() }
            if let failure { throw failure }
        }
    }

    private func withApp(alreadyRunning: Bool = false, access: EdgeFolderAccess = EdgeFolderAccess(),
                         _ test: @MainActor (AppDelegate, ProfileStore, Edge) async throws -> Void) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppDelegate(testing: Desktop(directory: root))
        let edge = Edge()
        if alreadyRunning { edge.start() }
        let store = ProfileStore(directory: root)
        app.profileController = ProfileController(store: store, launcher: ProfileLauncher(
            processes: { edge.processes }, verify: {},
            requireDirectory: { _ in
                edge.checked += 1
                if let refusal = edge.refusal { throw refusal }
            },
            open: { try edge.open($0) }), access: access)
        try await test(app, store, edge)
    }

    private func link(_ app: AppDelegate, _ store: ProfileStore, reopen: Bool, alongside: Bool = false) throws {
        let before = try store.load()
        var book = before
        let profile = try book.add(label: "Arbete", directory: "Profile 2")
        try book.link(app.desktop.active.id, to: profile.id)
        try book.setReopen(reopen, for: app.desktop.active.id)
        try book.setAlongside(alongside, for: app.desktop.active.id)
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
            edge.quit()
            app.reopenProfileIfNeeded()
            await app.profileController.waitForCurrent()
            #expect(edge.opened.count == 2)
        }
    }

    private func visit(_ app: AppDelegate, linked: Bool = false) async {
        app.reopenProfileIfNeeded(linkedEdge: { _ in linked })
        await app.profileController.waitForCurrent()
    }

    @Test func runningEdgeStillPreventsTheEarlierChoice() async throws {
        try await withApp { app, store, edge in
            try link(app, store, reopen: true)
            edge.start()
            await visit(app)
            #expect(edge.opened.isEmpty)
        }
    }

    @Test func opensNextToASecondUnlinkedProfileOncePerEdgeProcess() async throws {
        try await withApp { app, store, edge in
            try link(app, store, reopen: false, alongside: true)
            edge.start()
            // The second request starts while the first is still pending.
            app.reopenProfileIfNeeded(linkedEdge: { _ in false })
            await visit(app)
            #expect(edge.opened == [["--profile-directory=Profile 2", "--new-window"]])
            await visit(app)
            #expect(edge.opened.count == 1)
            // A new Edge process allows one more.
            edge.start()
            await visit(app)
            await visit(app)
            #expect(edge.opened.count == 2)
            // It also covers the case where Edge is closed.
            edge.quit()
            await visit(app)
            await visit(app)
            #expect(edge.opened.count == 3)
        }
    }

    @Test func linkedWindowPreventsOpeningUntilItCloses() async throws {
        try await withApp { app, store, edge in
            try link(app, store, reopen: false, alongside: true)
            edge.start()
            await visit(app, linked: true)
            #expect(edge.opened.isEmpty)
            await visit(app, linked: false)
            #expect(edge.opened.count == 1)
            // Closing that window too does not lead to another one from the same Edge.
            await visit(app, linked: false)
            #expect(edge.opened.count == 1)
        }
    }

    @Test func windowLinkedDuringVerificationPreventsOpening() async throws {
        try await withApp { app, store, edge in
            try link(app, store, reopen: false, alongside: true)
            edge.start()
            var checks = 0
            app.reopenProfileIfNeeded(linkedEdge: { _ in checks += 1; return checks > 2 })
            await app.profileController.waitForCurrent()
            #expect(checks == 3 && edge.opened.isEmpty)
        }
    }

    @Test func edgeFromBeforeRepriseOpensNothingUntilItRestarts() async throws {
        try await withApp(alreadyRunning: true) { app, store, edge in
            try link(app, store, reopen: true, alongside: true)
            let workspace = app.desktop.active.id
            #expect(app.profileController.alongside(workspace, isolated: []) == .unknown)
            await visit(app)
            #expect(edge.opened.isEmpty)
            // The notice for this workspace is used up, but not for others.
            #expect(!app.profileController.shouldNotice(workspace))
            #expect(app.profileController.shouldNotice(UUID()))
            await visit(app)
            #expect(edge.opened.isEmpty)
            edge.start()
            await visit(app)
            #expect(edge.opened.count == 1)
        }
    }

    @Test func linkedWindowNeedsNoNoticeAfterRestart() async throws {
        try await withApp(alreadyRunning: true) { app, store, edge in
            try link(app, store, reopen: false, alongside: true)
            await visit(app, linked: true)
            #expect(edge.opened.isEmpty)
            #expect(app.profileController.shouldNotice(app.desktop.active.id))
        }
    }

    @Test func sharedProfileOpensForEachWorkspaceAndNoneWithoutAProfile() async throws {
        try await withApp { app, store, edge in
            try link(app, store, reopen: false, alongside: true)
            let first = app.desktop.active.id
            let others = app.desktop.book.projects.map(\.id).filter { $0 != first }
            let saved = try store.load()
            let profile = try #require(saved.profiles.first)
            try app.profileController.edit(saved) {
                try $0.link(others[0], to: profile.id)
                try $0.setAlongside(true, for: others[0])
            }
            edge.start()
            await visit(app)
            for (id, count) in [(others[0], 2), (others[1], 2), (first, 2), (others[0], 2)] {
                _ = try app.desktop.select(id)
                #expect(app.desktop.active.id == id)
                await visit(app)
                #expect(edge.opened.count == count)
            }
        }
    }

    @Test func explicitRequestAndUncertainLaunchCountAsOpened() async throws {
        try await withApp { app, store, edge in
            try link(app, store, reopen: false, alongside: true)
            edge.start()
            edge.failure = .launch
            await visit(app)
            edge.failure = nil
            await visit(app)
            #expect(edge.opened.count == 1)
        }
        try await withApp { app, store, edge in
            try link(app, store, reopen: false, alongside: true)
            edge.start()
            let directory = try #require(ProfileDirectory("Profile 2"))
            app.profileController.launch(directory, mode: .explicit, workspace: app.desktop.active.id,
                                         isolated: [], stillCurrent: { true }, report: { _ in })
            await visit(app)
            #expect(edge.opened.count == 1)
        }
    }

    @Test func isolatedProjectBrowserIsNotAnOrdinaryEdge() async throws {
        try await withApp(alreadyRunning: true) { app, _, edge in
            let pid = try #require(edge.processes.first?.pid)
            #expect(app.profileController.alongside(UUID(), isolated: [pid]) == .allowed)
            #expect(app.profileController.alongside(UUID(), isolated: []) == .unknown)
        }
    }

    @Test func aSwitchNeverMakesTheFirstAccess() async throws {
        let name = "test.reprise." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let access = EdgeFolderAccess(defaults: defaults)
        try await withApp(access: access) { app, store, edge in
            try link(app, store, reopen: true, alongside: true)
            await visit(app)
            #expect(edge.checked == 0 && edge.opened.isEmpty)
            access.explained()
            await visit(app)
            #expect(edge.checked == 1 && edge.opened.count == 1)
        }
    }

    // MARK: Edge as a linked app

    @Test func aLinkedEdgeOpensWithTheChosenProfile() async throws {
        try await withApp { app, store, edge in
            let here = app.desktop.active.id
            @MainActor func launch() throws -> ResumeRunner.Launch {
                try AppDelegate.browserLaunch(in: here, controller: app.profileController)
            }
            #expect(try launch() == .init(arguments: [], note: AppDelegate.profileNotChosen))
            #expect(edge.checked == 0)
            try link(app, store, reopen: false)
            #expect(try launch() == .init(arguments: ["--profile-directory=Profile 2", "--new-window"]))
            #expect(edge.checked == 1 && edge.opened.isEmpty)
            #expect(try AppDelegate.browserLaunch(in: UUID(), controller: app.profileController).arguments.isEmpty)
        }
    }

    /// Another profile would be worse than no window.
    @Test func aChosenProfileThatCannotBeConfirmedOpensNothing() async throws {
        try await withApp { app, store, edge in
            try link(app, store, reopen: false)
            edge.refusal = .blocked
            #expect(throws: ResumeRunner.Refusal.self) {
                try AppDelegate.browserLaunch(in: app.desktop.active.id, controller: app.profileController)
            }
            #expect(app.profileController.access.blocked)
        }
        let name = "test.reprise." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        // A switch never makes the first access.
        try await withApp(access: EdgeFolderAccess(defaults: defaults)) { app, store, edge in
            try link(app, store, reopen: false)
            #expect(throws: ResumeRunner.Refusal.self) {
                try AppDelegate.browserLaunch(in: app.desktop.active.id, controller: app.profileController)
            }
            #expect(edge.checked == 0)
        }
    }

    @Test func aLinkedEdgeIsNotOpenedTwice() async throws {
        let name = "test.reprise." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try await withApp { app, _, _ in
            let here = app.desktop.active.id, saved = RestoreService(store: DurableStore(directory: root))
            let service = ResumeService(runner: ResumeRunner(running: { _ in false }, verify: { _ in throw CancellationError() },
                                                             open: { _, _, _ in nil }), defaults: defaults)
            @MainActor func opens(_ id: UUID, running: Bool = false) -> Bool {
                app.opensLinkedBrowser(in: id, service: service, saved: saved, running: { _ in running })
            }
            #expect(!opens(here))
            let edge = try #require(LinkApp(bundleID: LinkPolicy.browser, team: "ABCDE12345", requirement: "anchor apple"))
            try saved.store.save([try #require(DurableLink(app: edge, workspaces: [here], zones: [:], excluded: []))],
                                 replacing: [])
            #expect(opens(here) && !opens(here, running: true) && !opens(UUID()))
            service.setEnabled(false)
            #expect(!opens(here))
        }
    }

    @Test func aDenialAddsAMenuRowUntilAccessWorks() async throws {
        try await withApp { app, store, edge in
            try link(app, store, reopen: true)
            @MainActor func row() throws -> NSMenuItem? {
                let menu = NSMenu()
                app.addProfileMenu(to: menu)
                return try #require(menu.items.first?.submenu).item(withTitle: "macOS hindrar läsning av Edges mapp…")
            }
            #expect(try row() == nil)
            edge.refusal = .blocked
            await visit(app)
            #expect(try row() != nil && edge.opened.isEmpty)
            edge.refusal = nil
            await visit(app)
            #expect(try row() == nil && edge.opened.count == 1)
        }
    }

    @Test func menuExplainsTheLimitOfTheSecondChoice() async throws {
        try await withApp { app, store, _ in
            try link(app, store, reopen: false, alongside: true)
            let menu = NSMenu()
            app.addProfileMenu(to: menu)
            let section = try #require(menu.items.first?.submenu)
            #expect(section.item(withTitle: "Öppna vid byte hit om Edge är stängt")?.state == .off)
            #expect(section.item(withTitle: "Öppna vid byte hit även om Edge är igång")?.state == .on)
            #expect(AppDelegate.alongsideMessage.contains("kan inte se vilken profil"))
            #expect(AppDelegate.alongsideMessage.contains("extra fönster"))
        }
    }
}
#endif
