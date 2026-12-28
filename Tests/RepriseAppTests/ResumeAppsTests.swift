import AppKit
import Foundation
import RepriseCore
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

    private func app(_ id: String = "test.synthetic.one") throws -> LinkApp {
        try #require(LinkApp(bundleID: id, team: "ABCDE12345",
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

    // MARK: Policy

    @Test(arguments: ["com.apple.Terminal", "COM.APPLE.finder", "com.microsoft.edgemac", "com.microsoft.edgemac.Beta",
                      "com.Microsoft.EdgeMac.app.x", "", "plain", "test.a\" or anchor apple", "test.å", "test/../app"])
    func excludedIdentifiers(_ id: String) {
        #expect(!ResumePolicy.allows(id))
    }

    @Test func ordinaryIdentityCompiles() throws {
        #expect(ResumePolicy.allows("test.synthetic-app.one"))
        _ = try ResumeSignature.distribution("test.synthetic-app.one")
        #expect(LinkApp(bundleID: "test.synthetic", team: "short", requirement: "x") == nil)
        #expect(LinkApp(bundleID: "test.synthetic", team: "ABCDE12345", requirement: "a\nb") == nil)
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
        }, open: { app, _, _ in probe.opened.append(app.bundleID); return nil })
        let result = await runner.run(apps, stillCurrent: { true }, link: { _, _ in true })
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
        }, open: { app, _, _ in probe.opened.append(app.bundleID); return nil })
        let result = await runner.run([item], stillCurrent: { probe.current }, link: { _, _ in true })
        #expect(probe.opened.isEmpty)
        #expect(result == ResumeRunner.Result())
    }

    @Test func overlappingVisitsRequestAnAppOnce() async throws {
        let item = try app()
        let probe = Probe()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _, _ in
            probe.opened.append(app.bundleID)
            // Reenter while the first request is still pending.
            if probe.opened.count == 1 { probe.overlap = await probe.runner?.run([item], stillCurrent: { true }, link: { _, _ in true }) }
            return nil
        })
        probe.runner = runner
        _ = await runner.run([item], stillCurrent: { true }, link: { _, _ in true })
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
                                  open: { _, _, _ in isNew ? NSRunningApplication.current : nil })
        let result = await runner.run([item], stillCurrent: { true }, link: { _, _ in
            #expect(runner.isPending("TEST.synthetic.one"))
            probe.offered += 1
            return true
        })
        #expect(!runner.isPending(item.bundleID))
        #expect(probe.offered == (isNew ? 1 : 0))
        #expect(result == ResumeRunner.Result(opened: ["Synthetic"], linked: isNew ? ["Synthetic"] : []))
    }

    /// The app belongs to the workspace it was started for, also when the user has moved on.
    @Test func aChangeDuringLaunchStillLinksTheOpenedApp() async throws {
        let item = try app()
        let probe = Probe()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { _, _, _ in
            probe.current = false
            return NSRunningApplication.current
        })
        let result = await runner.run([item], stillCurrent: { probe.current }, link: { _, _ in probe.offered += 1; return true })
        #expect(probe.offered == 1)
        #expect(result == ResumeRunner.Result(opened: ["Synthetic"], linked: ["Synthetic"]))
    }

    /// Bounded, so a fault fails the test instead of stopping the run.
    private func until(_ done: @MainActor () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Going A, B, A while the app starts. It is opened once, linked once and never reported to the wrong visit.
    @Test func aNewVisitStopsFurtherAppsButNotTheOneStarting() async throws {
        let apps = try ["test.first", "test.second"].map { try app($0) }
        let probe = Probe()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let service = ResumeService(runner: ResumeRunner(running: { probe.opened.contains($0) },
                                                         verify: { _ in Self.target }, open: { app, _, _ in
            probe.opened.append(app.bundleID)
            probe.current = false
            return .current
        }), delay: .zero)
        #expect(service.claim(UUID()))
        service.start(apps, stillCurrent: { probe.current }, link: { _, _ in
            for await _ in stream {}
            #expect(!Task.isCancelled)
            probe.offered += 1
            return true
        }) { _ in probe.looks += 1 }
        await until { service.isOpening("test.first") && !probe.opened.isEmpty }
        #expect(service.claim(UUID()) && service.isOpening("test.first"))
        #expect(service.claim(UUID()))
        service.start([apps[0]], stillCurrent: { true }, link: { _, _ in probe.offered += 10; return true }) { _ in }
        await service.waitForCurrent()
        #expect(probe.opened == ["test.first"] && probe.offered == 0)
        continuation.finish()
        await until { !service.isOpening("test.first") }
        #expect(probe.offered == 1 && probe.looks == 0)
    }

    /// A slow app must not keep the others closed.
    @Test func theNextAppOpensWhileTheFirstOneIsLinked() async throws {
        let apps = try ["test.slow", "test.quick"].map { try app($0) }
        let probe = Probe()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _, _ in
            probe.opened.append(app.bundleID)
            if app.bundleID == "test.quick" { continuation.finish() }
            return .current
        })
        let result = await runner.run(apps, stillCurrent: { true }, link: { app, _ in
            if app.bundleID == "test.slow" {
                for await _ in stream {}
                probe.offered = probe.opened.count
            }
            return true
        })
        #expect(probe.offered == 2 && result.linked.count == 2)
    }

    @Test func anAppUnlinkedMeanwhileIsNeitherOpenedNorLinked() async throws {
        let item = try app()
        for early in [true, false] {
            let probe = Probe()
            let runner = ResumeRunner(running: { _ in false }, verify: { _ in
                if early { probe.current = false }
                return Self.target
            }, open: { app, _, _ in
                probe.opened.append(app.bundleID)
                probe.current = false
                return .current
            })
            let result = await runner.run([item], stillCurrent: { true }, wanted: { _ in probe.current },
                                          link: { _, _ in probe.offered += 1; return true })
            #expect(probe.opened.count == (early ? 0 : 1) && probe.offered == 0 && result.linked.isEmpty)
        }
    }

    @Test func theMainWindowGetsEverythingSavedAndTheOthersOnlyThisWorkspace() throws {
        final class Window {}
        let here = UUID(), other = UUID(), group = WindowGroup<Window>()
        let zone = try #require(SharedZone(display: "00000000-0000-0000-0000-000000000001",
                                           template: .preset(.halves), index: 1))
        let plan = RestoreRules.Plan(workspaces: [here, other], zones: [here: zone, other: zone])
        let main = Window(), second = Window()
        let found = try Desktop.adoptAll([main, second], plan: plan, active: here, group: group)
        #expect(found === main && group.members(in: here).first === main)
        #expect(group.zone(of: main, in: here) == zone && group.isMember(main, of: other))
        #expect(group.isMember(second, of: here) && !group.isMember(second, of: other))
        #expect(group.zone(of: second, in: here) == nil)

        // One window that is already linked leaves the rest alone.
        let third = Window()
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.adoptAll([third, main], plan: plan, active: here, group: group)
        }
        #expect(group.owner(of: third) == nil && group.isMember(main, of: other))
        #expect(throws: Desktop.Problem.noWindow) { try Desktop.adoptAll([], plan: plan, active: here, group: group) }
    }

    @Test func summarySeparatesLinkedAndManualApps() {
        #expect(AppDelegate.resumeSummary(.init(), automatic: true) == nil)
        #expect(AppDelegate.resumeSummary(.init(opened: ["A", "B"], linked: ["A"], failed: ["test.c"]), automatic: true)
            == "Öppnade A. Öppnade B, men inget fönster kopplades. Ta fram fönstret, så kopplas det. "
            + "Kunde inte öppna eller bekräfta test.c.")
        #expect(AppDelegate.resumeSummary(.init(opened: ["B"]), automatic: false)?
            .contains("Koppla eller lossa fönster") == true)
    }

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

    private func defaults() throws -> (UserDefaults, String) {
        let name = "test.reprise.resume." + UUID().uuidString
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func resumeIsBusyUntilItReportsCompletion() async throws {
        let item = try app()
        let probe = Probe()
        let service = ResumeService(
            runner: ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { _, _, _ in nil }),
            delay: .zero)
        #expect(!service.isBusy)
        service.start([item], stillCurrent: { true }, link: { _, _ in true }, finished: { [weak service] _ in
            probe.offered += 1
            #expect(service?.isBusy == false)
        })
        #expect(service.isBusy)
        await service.waitForCurrent()
        #expect(probe.offered == 1 && !service.isBusy)
    }

    @Test func aFailureIsReportedOnce() async throws {
        let item = try app()
        let probe = Probe()
        let service = ResumeService(runner: ResumeRunner(
            running: { _ in false }, verify: { _ in throw ResumeFailure.location }, open: { _, _, _ in nil }), delay: .zero)
        for _ in 0..<2 {
            service.start([item], stillCurrent: { true }, link: { _, _ in true }) { probe.offered += $0.failed.count }
            await service.waitForCurrent()
        }
        #expect(probe.offered == 1)
    }

    @Test func argumentsAndRefusalsReachTheRequestAndTheUserOnce() async throws {
        let apps = try ["test.plain", "test.browser", "test.refused"].map { try app($0) }
        let probe = Probe()
        let service = ResumeService(runner: ResumeRunner(running: { _ in false }, verify: { _ in Self.target },
                                                         open: { app, _, launch in
            probe.opened.append(([app.bundleID] + (launch?.arguments ?? [])).joined(separator: " "))
            return nil
        }), delay: .zero)
        var notes: [String] = []
        for (run, current) in [false, true, true].enumerated() {
            service.start(apps, stillCurrent: { current || probe.opened.count < 2 }, prepare: { app in
                switch app.bundleID {
                case "test.browser": return .init(arguments: ["--one"], note: "Not chosen.")
                case "test.refused": throw ResumeRunner.Refusal(text: "Refused.")
                default: return nil
                }
            }, link: { _, _ in true }) { result in
                notes += result.notes.map { "\(run): \($0)" }
                #expect(result.failed.isEmpty)
            }
            await service.waitForCurrent()
        }
        // The first run ended after a switch, so nothing was shown and nothing counts as shown.
        #expect(probe.opened == ["test.plain", "test.browser --one", "test.plain", "test.browser --one",
                                 "test.plain", "test.browser --one"])
        #expect(notes == ["1: Not chosen.", "1: Refused."])
        #expect(AppDelegate.resumeSummary(.init(notes: ["Refused."]), automatic: true) == "Refused.")
    }

    @Test func passingThroughAWorkspaceOpensNothing() async throws {
        let item = try app()
        let probe = Probe()
        let service = ResumeService(runner: ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _, _ in
            probe.opened.append(app.bundleID)
            return nil
        }), delay: .seconds(60))
        #expect(service.claim(UUID()))
        service.start([item], stillCurrent: { true }, link: { _, _ in true }) { _ in probe.offered += 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(service.isBusy)
        #expect(service.claim(UUID()) && !service.isBusy)
        #expect(probe.opened.isEmpty && probe.offered == 0)
    }

    #if DEBUG
    @Test func aSwitchOpensOnlyAppsLinkedThereAndOncePerVisit() async throws {
        _ = NSApplication.shared
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let first = desktop.active.id
            let second = try #require(desktop.book.projects.first { $0.id != first }?.id)
            let saved = RestoreService(store: DurableStore(directory: root))
            @MainActor func link(_ id: String, in workspaces: Set<UUID>, excluded: Set<UUID> = []) throws -> DurableLink {
                let app = try app(id)
                return try #require(DurableLink(app: app, workspaces: workspaces, zones: [:], excluded: excluded))
            }
            try saved.store.save([try link("test.first", in: [first], excluded: [second]),
                                  try link("test.second", in: [second]), try link("com.apple.synthetic", in: [first, second])],
                                 replacing: [])
            let probe = Probe()
            let service = ResumeService(runner: ResumeRunner(
                running: { _ in false }, verify: { _ in Self.target },
                open: { app, _, _ in probe.opened.append(app.bundleID); return nil }), defaults: defaults, delay: .zero)

            // Launching Reprise is not a switch.
            delegate.resumeAppsIfNeeded(service: service, saved: saved)
            await service.waitForCurrent()
            #expect(probe.opened.isEmpty)

            _ = try desktop.select(second)
            for _ in 0..<2 {
                delegate.resumeAppsIfNeeded(service: service, saved: saved)
                await service.waitForCurrent()
            }
            #expect(probe.opened.sorted() == ["com.apple.synthetic", "test.second"])

            service.setEnabled(false)
            _ = try desktop.select(first)
            delegate.resumeAppsIfNeeded(service: service, saved: saved)
            await service.waitForCurrent()
            #expect(probe.opened.count == 2)
        }
    }

    @Test func onlyEdgeIsLimitedByTheChosenProfiles() async throws {
        try await withRoot { root in
            let desktop = try Desktop(directory: root)
            let first = UUID(), second = UUID()
            let plan = RestoreRules.Plan(workspaces: [first, second], zones: [:])
            desktop.profileChoices = { [first: UUID()] }
            #expect(desktop.compatible(plan, for: "test.synthetic", home: nil) == plan)
            #expect(desktop.compatible(plan, for: LinkPolicy.browser, home: nil) == nil)
            #expect(desktop.compatible(plan, for: LinkPolicy.browser, home: second)?.workspaces == [second])
        }
    }

    @Test func theMenuTurnsOpeningOff() async throws {
        _ = NSApplication.shared
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let service = ResumeService(runner: ResumeRunner(
                running: { _ in false }, verify: { _ in Self.target }, open: { _, _, _ in nil }), defaults: defaults)
            let menu = NSMenu()
            delegate.addReopenToggle(to: menu, service: service)
            #expect(menu.items.first?.title == "Öppna kopplade appar vid byte" && menu.items.first?.state == .on)
            service.setEnabled(false)
            menu.removeAllItems()
            delegate.addReopenToggle(to: menu, service: service)
            #expect(menu.items.first?.state == .off)
        }
    }
    #endif
}
