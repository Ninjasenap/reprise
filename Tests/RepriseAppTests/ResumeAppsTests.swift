import AppKit
import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
struct ResumeAppsTests {
    private static let target = ResumeTarget(
        url: URL(fileURLWithPath: "/Applications/Synthetic.app"),
        executable: URL(fileURLWithPath: "/Applications/Synthetic.app/Contents/MacOS/Synthetic"),
        stamp: .init(bundleDevice: 1, bundleInode: 2, device: 1, inode: 3, size: 4, seconds: 5, nanoseconds: 6)
    )

    private func app(_ id: String = "test.synthetic.one", workspace: UUID = UUID()) throws -> ResumeApp {
        try #require(ResumeApp(workspace: workspace, bundleID: id, team: "ABCDE12345",
                               requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    /// Shared by the runner's callbacks without capturing mutable local variables.
    @MainActor
    private final class Probe {
        var running = false
        var current = true
        var opened: [String] = []
        var checks = 0
        var looks = 0
        var offered = 0
        var overlap: ResumeRunner.Result?
        var runner: ResumeRunner?
    }

    private func withRoot(_ body: @MainActor (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    // MARK: Storage

    @Test func approvalsSurviveInPrivateStorage() async throws {
        try await withRoot { root in
            let folder = root.appendingPathComponent("Resume", isDirectory: true)
            let store = ResumeStore(folder: folder)
            #expect(try store.load().isEmpty)
            #expect(!FileManager.default.fileExists(atPath: folder.path))

            let first = try app(), second = try app("test.synthetic.two")
            try store.update { $0 = [first, second] }
            let saved = try ResumeStore(folder: folder).load()
            #expect(saved.count == 2 && saved.contains(first) && saved.contains(second))
            #expect(try mode(folder) == 0o700)
            #expect(try mode(folder.appendingPathComponent(ResumeStore.database)) == 0o600)

            try store.update { $0.removeAll { $0 == first } }
            #expect(try store.load() == [second])
        }
    }

    @Test func rejectedChangeKeepsEarlierApprovals() async throws {
        try await withRoot { root in
            let store = ResumeStore(folder: root.appendingPathComponent("Resume"))
            let workspace = UUID()
            let original = try app(workspace: workspace)
            try store.update { $0 = [original] }
            let many = try (0...ResumeStore.maximumPerWorkspace).map {
                try app("test.synthetic.n\($0)", workspace: workspace)
            }
            #expect(throws: ResumeFailure.limit) { try store.update { $0 = many } }
            #expect(throws: ResumeFailure.storage) { try store.update { $0 = [original, original] } }
            #expect(try store.load() == [original])
        }
    }

    @Test func symlinksAndSharedPermissionsAreRefused() async throws {
        try await withRoot { root in
            let files = FileManager.default
            let folder = root.appendingPathComponent("Resume", isDirectory: true)
            let store = ResumeStore(folder: folder)
            let original = try app()
            try store.update { $0 = [original] }

            let link = root.appendingPathComponent("Linked", isDirectory: true)
            try files.createSymbolicLink(at: link, withDestinationURL: folder)
            #expect(throws: ResumeFailure.storage) { try ResumeStore(folder: link).load() }

            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            #expect(throws: ResumeFailure.storage) { try store.load() }
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)

            let database = folder.appendingPathComponent(ResumeStore.database)
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: database.path)
            #expect(throws: ResumeFailure.storage) { try store.load() }
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: database.path)
            #expect(try store.load() == [original])

            let moved = root.appendingPathComponent("moved.sqlite")
            try files.moveItem(at: database, to: moved)
            try files.createSymbolicLink(at: database, withDestinationURL: moved)
            #expect(throws: ResumeFailure.storage) { try store.load() }
            #expect(throws: ResumeFailure.storage) { try store.update { $0 = [] } }
        }
    }

    @Test func unreadableDatabaseIsNeverReplaced() async throws {
        try await withRoot { root in
            let folder = root.appendingPathComponent("Resume", isDirectory: true)
            let store = ResumeStore(folder: folder)
            try store.update { $0 = [] }
            let database = folder.appendingPathComponent(ResumeStore.database)
            let bytes = Data("not a database".utf8)
            let handle = try FileHandle(forWritingTo: database)
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: bytes)
            try handle.close()
            #expect(throws: ResumeFailure.storage) { try store.load() }
            #expect(throws: ResumeFailure.storage) { try store.update { $0 = [] } }
            #expect(try Data(contentsOf: database) == bytes)
        }
    }

    // MARK: Policy

    @Test(arguments: ["com.apple.Terminal", "COM.APPLE.finder", "com.microsoft.edgemac", "com.microsoft.edgemac.Beta",
                      "com.Microsoft.EdgeMac.app.x", "", "plain", "test.a\" or anchor apple", "test.å", "test/../app"])
    func excludedIdentifiers(_ id: String) {
        #expect(!ResumePolicy.allows(id))
        #expect(ResumeApp(workspace: UUID(), bundleID: id, team: "ABCDE12345", requirement: "anchor apple") == nil)
        #expect(throws: ResumeFailure.identity) { try ResumeSignature.distribution(ResumeApp.self, id) }
    }

    @Test func ordinaryIdentityCompiles() throws {
        #expect(ResumePolicy.allows("test.synthetic-app.one"))
        _ = try ResumeSignature.distribution(ResumeApp.self, "test.synthetic-app.one")
        #expect(ResumeApp(workspace: UUID(), bundleID: "test.synthetic", team: "short", requirement: "x") == nil)
        #expect(ResumeApp(workspace: UUID(), bundleID: "test.synthetic", team: "ABCDE12345", requirement: "a\nb") == nil)
    }

    @Test func onlyDirectApplicationsLocationQualifies() {
        #expect(ResumePolicy.isStandardLocation(URL(fileURLWithPath: "/Applications/Synthetic.app", isDirectory: true)))
        for path in ["/Applications/Sub/Synthetic.app", "/Applications/Synthetic", "/Applications/.app",
                     "/System/Applications/Synthetic.app", "/Users/test/Applications/Synthetic.app",
                     "/tmp/Synthetic.app", "/Volumes/Applications/Synthetic.app"] {
            #expect(!ResumePolicy.isStandardLocation(URL(fileURLWithPath: path, isDirectory: true)))
        }
    }

    @Test func backgroundFlagsAcceptCommonEncodings() {
        #expect(ResumePolicy.isBackground(["LSUIElement": true]))
        #expect(ResumePolicy.isBackground(["LSUIElement": "1"]))
        #expect(ResumePolicy.isBackground(["LSBackgroundOnly": "YES"]))
        #expect(!ResumePolicy.isBackground(["LSUIElement": false, "LSBackgroundOnly": "0"]))
        #expect(!ResumePolicy.isBackground([:]))
    }

    // MARK: Opening

    @Test func runningAppsAreSkippedAndFailuresDoNotStopOthers() async throws {
        let apps = try ["test.a.running", "test.b.invalid", "test.c.valid"].map { try app($0) }
        let probe = Probe()
        let runner = ResumeRunner(running: { $0 == "test.a.running" }, verify: { app in
            if app.bundleID == "test.b.invalid" { throw ResumeFailure.identity }
            return Self.target
        }, open: { app, _ in probe.opened.append(app.bundleID); return nil })
        let result = await runner.run(apps) { true }
        #expect(probe.opened == ["test.c.valid"])
        #expect(result == ResumeRunner.Result(opened: ["Synthetic"], failed: ["test.b.invalid"]))
    }

    @Test(arguments: [true, false])
    func stateIsCheckedAgainAfterVerification(_ startedElsewhere: Bool) async throws {
        let probe = Probe()
        let item = try app()
        let runner = ResumeRunner(running: { _ in probe.running }, verify: { _ in
            if startedElsewhere { probe.running = true } else { probe.current = false }
            return Self.target
        }, open: { app, _ in probe.opened.append(app.bundleID); return nil })
        let result = await runner.run([item]) { probe.current }
        #expect(probe.opened.isEmpty)
        #expect(result == ResumeRunner.Result())
    }

    @Test func overlappingVisitsRequestAnAppOnce() async throws {
        let item = try app()
        let probe = Probe()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _ in
            probe.opened.append(app.bundleID)
            // Reenter while the first request is still pending.
            if probe.opened.count == 1 { probe.overlap = await probe.runner?.run([item]) { true } }
            return nil
        })
        probe.runner = runner
        _ = await runner.run([item]) { true }
        #expect(probe.opened.count == 1)
        #expect(probe.overlap == ResumeRunner.Result())
        probe.runner = nil
    }

    // MARK: Linking

    @Test func onlyALaunchInsideTheRequestIsNew() {
        let requested = Date(timeIntervalSinceReferenceDate: 100), now = requested.addingTimeInterval(5)
        #expect(ResumeBinding.isNew(launched: requested.addingTimeInterval(1), requested: requested, now: now))
        #expect(!ResumeBinding.isNew(launched: nil, requested: requested, now: now))
        #expect(!ResumeBinding.isNew(launched: requested.addingTimeInterval(-0.1), requested: requested, now: now))
        #expect(!ResumeBinding.isNew(launched: now.addingTimeInterval(1), requested: requested, now: now))
    }

    /// Plays back synthetic looks. The last one repeats.
    private func settle(_ looks: [SoleWindow<Int>], validChecks: Int = .max,
                        pauseFails: Bool = false) async -> (window: Int?, looks: Int) {
        let probe = Probe()
        let window = await ResumeBinding.settle(valid: {
            probe.checks += 1
            return probe.checks <= validChecks
        }, look: { () -> SoleWindow<Int> in
            probe.looks += 1
            return looks[min(probe.looks, looks.count) - 1]
        }, same: { $0 == $1 }, pause: { if pauseFails { throw CancellationError() } })
        return (window, probe.looks)
    }

    @Test func aStableSoleWindowIsAccepted() async {
        let result = await settle([.waiting, .ready(1)])
        #expect(result.window == 1 && result.looks == 1 + ResumeBinding.required)
    }

    @Test func aReplacedOrInterruptedWindowMustSettleAgain() async {
        let replaced = await settle([.ready(1), .ready(1), .ready(2)])
        #expect(replaced.window == 2 && replaced.looks == 2 + ResumeBinding.required)
        let interrupted = await settle([.ready(1), .ready(1), .waiting, .ready(1)])
        #expect(interrupted.window == 1 && interrupted.looks == 3 + ResumeBinding.required)
    }

    @Test func ambiguityIsFinalAndWaitingIsBounded() async {
        let ambiguous = await settle([.ready(1), .ambiguous, .ready(1)])
        #expect(ambiguous.window == nil && ambiguous.looks == 2)
        let waiting = await settle([.waiting])
        #expect(waiting.window == nil && waiting.looks == ResumeBinding.attempts)
    }

    @Test func changesAndCancellationStopTheWait() async {
        // The state is checked before and after each look.
        #expect(await settle([.ready(1)], validChecks: 0).looks == 0)
        let changed = await settle([.ready(1)], validChecks: 2 * ResumeBinding.required - 1)
        #expect(changed.window == nil && changed.looks == ResumeBinding.required)
        let cancelled = await settle([.ready(1)], pauseFails: true)
        #expect(cancelled.window == nil && cancelled.looks == 1)
    }

    @Test(arguments: [true, false])
    func onlyAProvablyNewProcessIsOffered(_ isNew: Bool) async throws {
        let item = try app()
        let probe = Probe()
        // The test process is only an opaque token here.
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target },
                                  open: { _, _ in isNew ? NSRunningApplication.current : nil })
        let result = await runner.run([item], stillCurrent: { true }, prepare: {
            { _ in probe.offered += 1; return true }
        })
        #expect(probe.offered == (isNew ? 1 : 0))
        #expect(result == ResumeRunner.Result(opened: ["Synthetic"], linked: isNew ? ["Synthetic"] : []))
    }

    @Test func aChangeDuringLaunchPreventsLinking() async throws {
        let item = try app()
        let probe = Probe()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { _, _ in
            probe.current = false
            return NSRunningApplication.current
        })
        let result = await runner.run([item], stillCurrent: { probe.current }, prepare: {
            { _ in probe.offered += 1; return true }
        })
        #expect(probe.offered == 0)
        #expect(result == ResumeRunner.Result(opened: ["Synthetic"]))
    }

    @Test func summarySeparatesLinkedAndManualApps() {
        #expect(AppDelegate.resumeSummary(.init()) == nil)
        #expect(AppDelegate.resumeSummary(.init(opened: ["A", "B"], linked: ["A"], failed: ["test.c"]))
            == "Öppnade och kopplade A. Öppnade B. Koppla fönstren själv. Kunde inte öppna eller bekräfta test.c.")
    }

    // MARK: Restore scheduling

    @Test func restoreRequestsMergeAndWaitUntilReady() async {
        let probe = Probe()
        let schedule = RestoreSchedule(poll: .milliseconds(1), state: {
            probe.checks += 1
            return probe.checks < 3 ? .wait : .ready
        }, action: { probe.offered += 1 })
        for _ in 0..<3 { schedule.request(after: .milliseconds(1)) }
        await schedule.waitForCurrent()
        #expect(probe.offered == 1 && probe.checks == 3)

        schedule.request(after: .zero)
        await schedule.waitForCurrent()
        #expect(probe.offered == 2)
    }

    @Test func aLaunchWhileBusyIsRestoredOnceAfterwards() async {
        let probe = Probe()
        let (busy, continuation) = AsyncStream<Void>.makeStream()
        let schedule = RestoreSchedule(poll: .milliseconds(1), state: {
            guard probe.running else { return .ready }
            continuation.yield()
            return .wait
        }, action: { probe.offered += 1 })
        probe.running = true
        schedule.request(after: .zero)
        for await _ in busy { break }
        // The schedule is now waiting. Another launch joins the same attempt.
        schedule.request(after: .milliseconds(1))
        #expect(probe.offered == 0)
        probe.running = false
        await schedule.waitForCurrent()
        #expect(probe.offered == 1)
    }

    @Test func onlyOtherRegularAppsRequestARestore() {
        #expect(AppDelegate.launchNeedsRestore(policy: .regular, isCurrent: false))
        #expect(!AppDelegate.launchNeedsRestore(policy: .regular, isCurrent: true))
        #expect(!AppDelegate.launchNeedsRestore(policy: .accessory, isCurrent: false))
        #expect(!AppDelegate.launchNeedsRestore(policy: .prohibited, isCurrent: false))
    }

    @Test func aShorterRequestKeepsTheLongerDelay() async {
        let probe = Probe()
        let schedule = RestoreSchedule(state: { .ready }, action: { probe.offered += 1 })
        let start = ContinuousClock.now
        schedule.request(after: .milliseconds(60))
        schedule.request(after: .zero)
        await schedule.waitForCurrent()
        #expect(probe.offered == 1)
        #expect(ContinuousClock.now - start >= .milliseconds(60))
    }

    @Test func droppedAndCancelledRestoresNeverRun() async {
        let probe = Probe()
        let schedule = RestoreSchedule(state: { probe.current ? .drop : .ready },
                                       action: { probe.offered += 1 })
        schedule.request(after: .zero)
        await schedule.waitForCurrent()
        #expect(probe.offered == 0)

        probe.current = false
        schedule.request(after: .zero)
        schedule.cancel()
        schedule.request(after: .zero)
        await schedule.waitForCurrent()
        #expect(probe.offered == 1)
    }

    @Test func resumeIsBusyUntilItReportsCompletion() async throws {
        let item = try app()
        let probe = Probe()
        let service = ResumeService(
            store: ResumeStore(folder: URL(fileURLWithPath: "/nonexistent/synthetic")),
            runner: ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { _, _ in nil }))
        #expect(!service.isBusy)
        service.start([item], stillCurrent: { true }, prepare: { nil }, finished: { [weak service] _ in
            probe.offered += 1
            #expect(service?.isBusy == false)
        })
        #expect(service.isBusy)
        await service.waitForCurrent()
        #expect(probe.offered == 1 && !service.isBusy)
    }

    #if DEBUG
    @Test func opensOnlyAfterAChangeAndOncePerVisit() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let first = desktop.active.id
            let second = try #require(desktop.book.projects.first { $0.id != first }?.id)
            let store = ResumeStore(folder: root.appendingPathComponent("Resume"))
            let approved = [try app("test.first", workspace: first), try app("test.second", workspace: second)]
            try store.update { $0 = approved }
            let probe = Probe()
            let service = ResumeService(store: store, runner: ResumeRunner(
                running: { _ in false }, verify: { _ in Self.target },
                open: { app, _ in probe.opened.append(app.bundleID); return nil }))

            delegate.resumeAppsIfNeeded(service: service)
            await service.waitForCurrent()
            #expect(probe.opened.isEmpty)

            _ = try desktop.select(second)
            for _ in 0..<2 {
                delegate.resumeAppsIfNeeded(service: service)
                await service.waitForCurrent()
            }
            #expect(probe.opened == ["test.second"])
        }
    }

    @Test func menuListsOnlyThisWorkspaceAndNeedsALinkedWindow() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let store = ResumeStore(folder: root.appendingPathComponent("Resume"))
            let approved = [try app("test.here", workspace: desktop.active.id), try app("test.elsewhere")]
            try store.update { $0 = approved }
            let service = ResumeService(store: store, runner: ResumeRunner(
                running: { _ in false }, verify: { _ in Self.target }, open: { _, _ in nil }))
            let menu = NSMenu()
            delegate.addResumeMenu(to: menu, front: nil, service: service)
            let section = try #require(menu.items.first?.submenu)
            #expect(menu.items.first?.title == "Arbetsytans appar")
            #expect(section.items.contains { $0.title == "Glöm test.here…" && $0.isEnabled })
            #expect(!section.items.contains { $0.title.contains("test.elsewhere") })
            #expect(section.items.contains { $0.title.hasPrefix("Välj en kopplad app") && !$0.isEnabled })
        }
    }
    #endif
}
