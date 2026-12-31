import AppKit
import Foundation
import os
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

    @Test(arguments: ["com.apple.Terminal", "COM.APPLE.finder", "", "plain", "test.a\" or anchor apple", "test.å", "test/../app"])
    func excludedIdentifiers(_ id: String) {
        #expect(!ResumePolicy.allows(id))
    }

    @Test func ordinaryIdentityCompiles() throws {
        #expect(ResumePolicy.allows("test.synthetic-app.one") && ResumePolicy.allows("com.microsoft.edgemac"))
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

    /// Like the Security framework, each check waits for work on another thread. In Swift's own pool, this many at once
    /// would wait for each other for good.
    @Test(.timeLimit(.minutes(1))) func manyChecksAtOnceAllFinish() async throws {
        let sum = try await withThrowingTaskGroup(of: Int.self) { group in
            for number in 1...64 {
                group.addTask {
                    try await ResumeSignature.run {
                        let inner = DispatchGroup()
                        DispatchQueue.global(qos: .userInitiated).async(group: inner) { usleep(1_000) }
                        inner.wait()
                        return number
                    }
                }
            }
            var sum = 0
            for try await number in group { sum += number }
            return sum
        }
        #expect(sum == 2_080)
        await #expect(throws: ResumeFailure.identity) { try await ResumeSignature.run { throw ResumeFailure.identity } }
    }

    /// Running out of time is not a verdict on the app, so it has an error of its own.
    ///
    /// The three parts hold places in the line of checks, and each needs the other place to be free. They therefore
    /// run one after the other, in one test.
    @Test(.timeLimit(.minutes(3))) func aCheckThatHangsRunsOutOfTimeAndLetsOthersRun() async throws {
        let release = DispatchSemaphore(value: 0)
        await #expect(throws: ResumeFailure.timeout) {
            try await ResumeSignature.run(limit: 0.1) { release.wait() }
        }
        #expect(try await ResumeSignature.run { 1 } == 1)
        release.signal()
        #expect(!ResumeFailure.settles(ResumeFailure.timeout))
        for verdict in [ResumeFailure.identity, .location, .launch] { #expect(ResumeFailure.settles(verdict)) }
        #expect(ResumeFailure.settles(CancellationError()))
        #expect(ResumeFailure.timeout.localizedDescription != ResumeFailure.identity.localizedDescription)
        try await aCheckThatIsStillRunningIsNotStartedAgain()
        try await aCheckThatRanOutOfTimeInLineIsTriedAgainAtOnce()
    }

    private final class Starts: Sendable {
        private let count = OSAllocatedUnfairLock(initialState: 0)
        var value: Int { count.withLock { $0 } }
        func add() { count.withLock { $0 += 1 } }
    }

    /// The work of a check cannot be stopped. A second try of the same check would take the other place in line,
    /// and after that no check at all could run.
    private func aCheckThatIsStillRunningIsNotStartedAgain() async throws {
        let key = "test.synthetic.\(UUID().uuidString)"
        let release = DispatchSemaphore(value: 0), starts = Starts()
        let work: @Sendable () -> Int = {
            starts.add()
            release.wait()
            return 7
        }
        // A try that runs out of time in line never begins its work, and then the next one does.
        for _ in 0..<20 where starts.value == 0 {
            await #expect(throws: ResumeFailure.timeout) { try await ResumeSignature.run(limit: 0.5, key: key, work) }
        }
        #expect(starts.value == 1)
        // At once, and without the work.
        let before = ContinuousClock.now
        await #expect(throws: ResumeFailure.timeout) { try await ResumeSignature.run(limit: 30, key: key, work) }
        #expect(ContinuousClock.now - before < .seconds(5))
        #expect(starts.value == 1)
        // Another check is not held back.
        #expect(try await ResumeSignature.run(key: key + ".other") { 1 } == 1)
        // Once the work has ended, the same check runs again.
        release.signal()
        var answer: Int?
        for _ in 0..<200 where answer == nil {
            answer = try? await ResumeSignature.run(limit: 30, key: key) { 8 }
            if answer == nil { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(answer == 8)
    }

    /// Its work never began, so nothing is left running that a later try must stay clear of.
    private func aCheckThatRanOutOfTimeInLineIsTriedAgainAtOnce() async throws {
        let key = "test.synthetic.\(UUID().uuidString)"
        let release = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0), starts = Starts()
        // Fill both places.
        let blockers = (0..<2).map { _ in
            Task { try await ResumeSignature.run(limit: 120) { started.signal(); release.wait() } }
        }
        for _ in blockers {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async { started.wait(); continuation.resume() }
            }
        }
        await #expect(throws: ResumeFailure.timeout) {
            try await ResumeSignature.run(limit: 0.1, key: key) { starts.add() }
        }
        release.signal()
        release.signal()
        for blocker in blockers { try await blocker.value }
        try await ResumeSignature.run(limit: 30, key: key) { starts.add() }
        #expect(starts.value == 1)
    }

    @Test func backgroundFlagsAcceptCommonEncodings() {
        #expect(ResumePolicy.isMenuBar(["LSUIElement": true]))
        #expect(ResumePolicy.isMenuBar(["LSUIElement": "1"]))
        // Such an app can have ordinary windows, so its link can be saved.
        #expect(!ResumePolicy.isBackground(["LSUIElement": true]))
        #expect(ResumePolicy.isBackground(["LSBackgroundOnly": "YES"]))
        #expect(!ResumePolicy.isBackground(["LSUIElement": false, "LSBackgroundOnly": "0"]))
        #expect(!ResumePolicy.isBackground([:]) && !ResumePolicy.isMenuBar(["LSUIElement": "0"]))
    }

    // MARK: Opening

    @Test func aPendingLaunchBlocksOnlyThatCopy() async throws {
        let first = try #require(LinkApp.local("test.synthetic", location: "~/Applications/One.app"))
        let second = try #require(LinkApp.local("test.synthetic", location: "~/Applications/Two.app"))
        let probe = Probe()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _ in
            probe.opened.append(app.location)
            if probe.opened.count == 1 {
                probe.overlap = await probe.runner?.run([first, second], stillCurrent: { true }, link: { _, _ in true })
            }
            return nil
        })
        probe.runner = runner
        defer { probe.runner = nil }
        _ = await runner.run([first], stillCurrent: { true }, link: { _, _ in true })
        #expect(probe.opened == [first.location, second.location])
        #expect(probe.overlap == ResumeRunner.Result(opened: ["Synthetic"]))
    }

    @Test func runningAppsAreSkippedAndFailuresDoNotStopOthers() async throws {
        let apps = try ["test.a.running", "test.b.invalid", "test.c.valid"].map { try app($0) }
        let probe = Probe()
        let runner = ResumeRunner(running: { $0.bundleID == "test.a.running" }, verify: { app in
            if app.bundleID == "test.b.invalid" { throw ResumeFailure.identity }
            return Self.target
        }, open: { app, _ in probe.opened.append(app.bundleID); return nil })
        let result = await runner.run(apps, stillCurrent: { true }, link: { _, _ in true })
        #expect(probe.opened == ["test.c.valid"])
        #expect(result == ResumeRunner.Result(opened: ["Synthetic"], failed: [.legacy("test.b.invalid")]))
    }

    /// A check that ran out of time is neither a failure to report nor a reason to open the app unchecked. The next
    /// visit checks again.
    @Test func aCheckThatRanOutOfTimeOpensNothingAndIsNotReported() async throws {
        let probe = Probe()
        let item = try app()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in
            probe.checks += 1
            if probe.checks == 1 { throw ResumeFailure.timeout }
            return Self.target
        }, open: { app, _ in probe.opened.append(app.bundleID); return nil })
        let first = await runner.run([item], stillCurrent: { true }, link: { _, _ in true })
        #expect(first == ResumeRunner.Result() && probe.opened.isEmpty && !runner.isPending(item.appKey))
        let second = await runner.run([item], stillCurrent: { true }, link: { _, _ in true })
        #expect(second == ResumeRunner.Result(opened: ["Synthetic"]) && probe.opened == [item.bundleID])
        // The app was opened but could not be checked in time. It is left to the pass that links running apps.
        let late = ResumeRunner(running: { _ in false }, verify: { _ in Self.target },
                                open: { _, _ in throw ResumeFailure.timeout })
        #expect(await late.run([item], stillCurrent: { true }, link: { _, _ in true }) == ResumeRunner.Result())
    }

    @Test(arguments: [true, false])
    func stateIsCheckedAgainAfterVerification(_ startedElsewhere: Bool) async throws {
        let probe = Probe()
        let item = try app()
        let runner = ResumeRunner(running: { _ in probe.running }, verify: { _ in
            if startedElsewhere { probe.running = true } else { probe.current = false }
            return Self.target
        }, open: { app, _ in probe.opened.append(app.bundleID); return nil })
        let result = await runner.run([item], stillCurrent: { probe.current }, link: { _, _ in true })
        #expect(probe.opened.isEmpty)
        #expect(result == ResumeRunner.Result())
    }

    @Test func overlappingVisitsRequestAnAppOnce() async throws {
        let item = try app()
        let probe = Probe()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _ in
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
                                  open: { _, _ in isNew ? NSRunningApplication.current : nil })
        let result = await runner.run([item], stillCurrent: { true }, link: { _, _ in
            #expect(runner.isPending(.legacy("TEST.synthetic.one")))
            probe.offered += 1
            return true
        })
        #expect(!runner.isPending(item.appKey))
        #expect(probe.offered == (isNew ? 1 : 0))
        #expect(result == ResumeRunner.Result(opened: ["Synthetic"], linked: isNew ? ["Synthetic"] : []))
    }

    /// The app belongs to the workspace it was started for, also when the user has moved on.
    @Test func aChangeDuringLaunchStillLinksTheOpenedApp() async throws {
        let item = try app()
        let probe = Probe()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { _, _ in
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
        let service = ResumeService(runner: ResumeRunner(running: { probe.opened.contains($0.bundleID) },
                                                         verify: { _ in Self.target }, open: { app, _ in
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
        await until { service.isOpening(apps[0].appKey) && !probe.opened.isEmpty }
        #expect(service.claim(UUID()) && service.isOpening(apps[0].appKey))
        #expect(service.claim(UUID()))
        service.start([apps[0]], stillCurrent: { true }, link: { _, _ in probe.offered += 10; return true }) { _ in }
        await service.waitForCurrent()
        #expect(probe.opened == ["test.first"] && probe.offered == 0)
        continuation.finish()
        await until { !service.isOpening(apps[0].appKey) }
        #expect(probe.offered == 1 && probe.looks == 0)
    }

    /// A slow app must not keep the others closed.
    @Test func theNextAppOpensWhileTheFirstOneIsLinked() async throws {
        let apps = try ["test.slow", "test.quick"].map { try app($0) }
        let probe = Probe()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let runner = ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _ in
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
            }, open: { app, _ in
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
        let copies = ResumeRunner.Result(opened: ["A", "A"], linked: ["A"])
        #expect(copies.unlinked == ["A"] && AppDelegate.resumeKind(copies) == .warning)
        #expect(AppDelegate.resumeSummary(.init(opened: ["A", "B"], linked: ["A"], failed: [.legacy("test.c")]), automatic: true)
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

    /// Nothing can change while the user is away, so the schedule does not keep asking. It asks again when a
    /// request comes, which is how the caller says that the user is back.
    @Test(.timeLimit(.minutes(1))) func theScheduleDoesNotKeepAskingWhileTheUserIsAway() async {
        let probe = Probe()
        let schedule = RestoreSchedule(poll: .milliseconds(1), absence: .seconds(30), away: { probe.running },
                                       state: {
            probe.checks += 1
            return probe.running ? .wait : .ready
        }, action: { probe.offered += 1 })
        probe.running = true
        schedule.request(after: .zero)
        await until { probe.checks == 1 }
        try? await Task.sleep(for: .milliseconds(150))
        // With the ordinary pause it would have asked about a hundred times by now.
        #expect(probe.checks == 1 && probe.offered == 0)
        // Something happens while the user is still away. One look, and the long pause again.
        schedule.request(after: .zero)
        await until { probe.checks == 2 }
        try? await Task.sleep(for: .milliseconds(150))
        #expect(probe.checks == 2 && probe.offered == 0)
        // The user is back.
        probe.running = false
        schedule.request(after: .zero)
        await schedule.waitForCurrent()
        #expect(probe.checks == 3 && probe.offered == 1)
    }

    /// Waking ends the long pause, so that what was asked for before the absence is carried out at once. It asks for
    /// nothing new.
    @Test(.timeLimit(.minutes(1))) func wakingEndsTheLongPauseWithoutANewRequest() async {
        let probe = Probe()
        let schedule = RestoreSchedule(poll: .milliseconds(1), absence: .seconds(30), away: { probe.running },
                                       state: {
            probe.checks += 1
            return probe.running ? .wait : .ready
        }, action: { probe.offered += 1 })
        // Nothing has been asked for, so waking does nothing.
        schedule.wake()
        await schedule.waitForCurrent()
        #expect(probe.checks == 0 && probe.offered == 0)
        probe.running = true
        schedule.request(after: .zero)
        await until { probe.checks == 1 }
        probe.running = false
        schedule.wake()
        await schedule.waitForCurrent()
        #expect(probe.checks == 2 && probe.offered == 1)
    }

    /// The long pause ends by itself, in case nobody says that the user is back.
    @Test(.timeLimit(.minutes(1))) func aReturnThatNobodyToldAboutIsFoundByTheLongPause() async {
        let probe = Probe()
        let schedule = RestoreSchedule(poll: .milliseconds(1), absence: .milliseconds(40), away: { probe.running },
                                       state: {
            probe.checks += 1
            if probe.checks == 3 { probe.running = false }
            return probe.running ? .wait : .ready
        }, action: { probe.offered += 1 })
        probe.running = true
        let start = ContinuousClock.now
        schedule.request(after: .zero)
        await schedule.waitForCurrent()
        #expect(probe.checks == 3 && probe.offered == 1)
        #expect(ContinuousClock.now - start >= .milliseconds(80))
    }

    @Test(.timeLimit(.minutes(1))) func cancellingEndsTheLongPause() async {
        let probe = Probe()
        let schedule = RestoreSchedule(poll: .milliseconds(1), absence: .seconds(30), away: { true },
                                       state: { probe.checks += 1; return .wait }, action: { probe.offered += 1 })
        schedule.request(after: .zero)
        await until { probe.checks == 1 }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(probe.checks == 1)
        schedule.cancel()
        await schedule.waitForCurrent()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(probe.checks == 1 && probe.offered == 0)
        // It works again afterwards, and a wait that is not about the user's absence keeps the short pause.
        let other = RestoreSchedule(poll: .milliseconds(1), absence: .seconds(30), away: { false }, state: {
            probe.looks += 1
            return probe.looks < 20 ? .wait : .ready
        }, action: { probe.offered += 1 })
        other.request(after: .zero)
        await other.waitForCurrent()
        #expect(probe.looks == 20 && probe.offered == 1)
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
            runner: ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { _, _ in nil }),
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

    @Test func aFailureIsReportedOncePerCopy() async throws {
        let first = try #require(LinkApp.local("test.synthetic", location: "~/Applications/One.app"))
        let second = try #require(LinkApp.local("test.synthetic", location: "~/Applications/Two.app"))
        let probe = Probe()
        let service = ResumeService(runner: ResumeRunner(
            running: { _ in false }, verify: { _ in throw ResumeFailure.location }, open: { _, _ in nil }), delay: .zero)
        for _ in 0..<2 {
            service.start([first, second], stillCurrent: { true }, link: { _, _ in true }) { result in
                #expect(result.failed == (probe.offered == 0 ? [first.appKey, second.appKey] : []))
                probe.offered += 1
            }
            await service.waitForCurrent()
        }
        #expect(probe.offered == 2)
    }

    @Test func passingThroughAWorkspaceOpensNothing() async throws {
        let item = try app()
        let probe = Probe()
        let service = ResumeService(runner: ResumeRunner(running: { _ in false }, verify: { _ in Self.target }, open: { app, _ in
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
                open: { app, _ in probe.opened.append(app.bundleID); return nil }), defaults: defaults, delay: .zero)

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
    #endif
}
