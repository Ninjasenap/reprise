import AppKit
import Foundation
import Testing
@testable import RepriseApp

/// Synthetic approvals in temporary folders. No window, app launch or network is involved.
@MainActor
struct AutoResumeTests {
    private static let target = ResumeTarget(
        url: URL(fileURLWithPath: "/Applications/Synthetic.app"),
        executable: URL(fileURLWithPath: "/Applications/Synthetic.app/Contents/MacOS/Synthetic"),
        stamp: .init(bundleDevice: 1, bundleInode: 2, device: 1, inode: 3, size: 4, seconds: 5, nanoseconds: 6)
    )

    @MainActor
    private final class Probe {
        var opened: [String] = []
        var offered = 0
    }

    private func app(_ id: String = "test.synthetic.one", workspace: UUID = UUID(),
                     team: String = "ABCDE12345") throws -> ResumeApp {
        try #require(ResumeApp(workspace: workspace, bundleID: id, team: team,
                               requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    private func withRoot(_ body: @MainActor (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    // MARK: Withdrawal

    @Test func onlyTheOwnersMatchingApprovalIsRemoved() async throws {
        try await withRoot { root in
            let store = ResumeStore(directory: root)
            let owner = UUID(), other = UUID()
            let detached = try app("test.synthetic.One", workspace: owner)
            let elsewhere = try app("test.synthetic.One", workspace: other)
            let similar = try app("test.synthetic.one.helper", workspace: owner)
            try store.update { $0 = [detached, elsewhere, similar] }

            #expect(try store.withdraw("test.synthetic.one", from: owner))
            let saved = try store.load()
            #expect(saved.count == 2 && saved.contains(elsewhere) && saved.contains(similar))
            #expect(try !store.withdraw("test.synthetic.one", from: owner))
        }
    }

    @Test func withoutApprovalsNothingIsCreated() async throws {
        try await withRoot { root in
            let withdrawn = try ResumeStore(directory: root).withdraw("test.synthetic.one", from: UUID())
            let contents = try FileManager.default.contentsOfDirectory(atPath: root.path)
            #expect(!withdrawn)
            #expect(contents.isEmpty)
        }
    }

    @Test func aMissingMatchLeavesTheDatabaseUntouched() async throws {
        try await withRoot { root in
            let store = ResumeStore(directory: root)
            let saved = try app()
            try store.update { $0 = [saved] }
            let database = root.appendingPathComponent("Resume").appendingPathComponent(ResumeStore.database)
            let before = try Data(contentsOf: database)
            #expect(try !store.withdraw(saved.bundleID, from: UUID()))
            #expect(try !store.withdraw("test.synthetic.two", from: saved.workspace))
            #expect(try Data(contentsOf: database) == before)
        }
    }

    @Test func anUnreadableListIsReportedAndApprovesNothing() async throws {
        try await withRoot { root in
            let store = ResumeStore(directory: root)
            let saved = try app()
            try store.update { $0 = [saved] }
            #expect(store.stillApproves(saved))
            let otherSigner = try app(workspace: saved.workspace, team: "ZYXWV98765")
            #expect(!store.stillApproves(otherSigner))
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: root.appendingPathComponent("Resume").path)
            #expect(throws: ResumeFailure.storage) { try store.withdraw(saved.bundleID, from: saved.workspace) }
            #expect(!store.stillApproves(saved))
        }
    }

    // MARK: In-flight work

    @Test func withdrawalDuringVerificationPreventsOpening() async throws {
        try await withRoot { root in
            let store = ResumeStore(directory: root)
            let workspace = UUID()
            let first = try app("test.synthetic.one", workspace: workspace)
            let second = try app("test.synthetic.two", workspace: workspace)
            try store.update { $0 = [first, second] }
            let probe = Probe()
            let runner = ResumeRunner(running: { _ in false }, verify: { app in
                if app == first { try store.withdraw(app.bundleID, from: workspace) }
                return Self.target
            }, open: { app, _ in probe.opened.append(app.bundleID); return nil })
            let result = await runner.run([first, second], stillCurrent: { true },
                                          approved: { store.stillApproves($0) })
            #expect(probe.opened == [second.bundleID])
            #expect(result == ResumeRunner.Result(opened: ["Synthetic"]))
        }
    }

    @Test func withdrawalDuringLaunchPreventsLinking() async throws {
        try await withRoot { root in
            let store = ResumeStore(directory: root)
            let item = try app()
            try store.update { $0 = [item] }
            let probe = Probe()
            // The test process is only an opaque token here.
            let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _ in
                try store.withdraw(app.bundleID, from: app.workspace)
                return NSRunningApplication.current
            })
            let result = await runner.run([item], stillCurrent: { true }, approved: { store.stillApproves($0) },
                                          prepare: { { _ in probe.offered += 1; return true } })
            #expect(probe.offered == 0)
            #expect(result == ResumeRunner.Result(opened: ["Synthetic"]))
        }
    }

    #if DEBUG
    @Test func aQueuedAppWithdrawnDuringTheVisitIsNotOpened() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let start = desktop.active.id
            let project = try #require(desktop.book.projects.first { $0.id != start }?.id)
            let store = ResumeStore(directory: root)
            let first = try app("test.synthetic.one", workspace: project)
            let second = try app("test.synthetic.two", workspace: project)
            try store.update { $0 = [first, second] }
            let probe = Probe()
            let service = ResumeService(store: store, runner: ResumeRunner(
                running: { _ in false }, verify: { _ in Self.target }, open: { app, _ in
                    probe.opened.append(app.bundleID)
                    try store.withdraw(second.bundleID, from: project)
                    return nil
                }))
            _ = try desktop.select(project)
            delegate.resumeAppsIfNeeded(service: service)
            await service.waitForCurrent()
            #expect(probe.opened == [first.bundleID])
            #expect(try store.load() == [first])
        }
    }
    #endif
}
