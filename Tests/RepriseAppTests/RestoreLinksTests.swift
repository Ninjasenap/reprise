import AppKit
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct RestoreLinksTests {
    private final class Window {}

    /// Shared by escaping callbacks without capturing mutable local variables.
    @MainActor
    private final class Probe { var events: [String] = [] }

    private func rule(_ id: String = "test.synthetic.one", location: String = "", in workspaces: Set<UUID>,
                      zones: [UUID: SharedZone] = [:], excluded: Set<UUID> = []) throws -> DurableLink {
        let app = try #require(LinkApp(bundleID: id, location: location, team: "ABCDE12345",
                                       requirement: "identifier \"\(id)\" and anchor apple generic"))
        return try #require(DurableLink(app: app, workspaces: workspaces, zones: zones, excluded: excluded))
    }

    private func zone(_ index: Int = 1) throws -> SharedZone {
        try #require(SharedZone(display: "00000000-0000-0000-0000-000000000001",
                                template: .preset(.halves), index: index))
    }

    // MARK: Rules

    @Test func theActiveWorkspaceComesFirst() throws {
        let a = UUID(), b = UUID(), c = UUID(), known: Set<UUID> = [a, b, c]
        let both = try rule(in: [a, b]), other = try rule("test.synthetic.two", in: [b])
        func found(_ active: UUID, everywhere: Bool, known: Set<UUID>) -> [DurableLink] {
            RestoreRules.eligible([other, both], active: active, known: known, everywhere: everywhere)
        }
        #expect(found(a, everywhere: false, known: known) == [both])
        #expect(found(a, everywhere: true, known: known) == [both, other])
        #expect(found(b, everywhere: false, known: known) == [other, both])
        #expect(found(c, everywhere: false, known: known).isEmpty)
        // An app that belongs only to removed workspaces is never restored.
        #expect(found(a, everywhere: true, known: [a]) == [both])
        #expect(found(b, everywhere: true, known: [a]).isEmpty)
    }

    @Test func anExcludedWorkspaceIsNotRestored() throws {
        let a = UUID(), b = UUID()
        let saved = try rule(in: [b], excluded: [a])
        #expect(RestoreRules.eligible([saved], active: a, known: [a, b], everywhere: false).isEmpty)
        #expect(RestoreRules.plan(saved, known: [a, b]).workspaces == [b])
    }

    @Test func removedWorkspacesLeaveThePlan() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let left = try zone(0), right = try zone()
        let saved = try rule(in: [a, b, c], zones: [a: left, b: right, c: right])
        #expect(RestoreRules.plan(saved, known: [a, b])
            == RestoreRules.Plan(workspaces: [a, b], zones: [a: left, b: right]))
        #expect(RestoreRules.plan(saved, known: [a]) == RestoreRules.Plan(workspaces: [a], zones: [a: left]))
    }

    // MARK: Links

    @Test func aRestoredLinkGetsExactlyWhatWasSavedWithoutAPin() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let group = WindowGroup<Window>()
        let window = Window()
        let left = try zone(0), right = try zone()
        try Desktop.adopt(window, plan: .init(workspaces: [a, b, c], zones: [a: left, b: right]), active: a, group: group)
        for id in [a, b, c] { #expect(group.isMember(window, of: id)) }
        #expect(group.zone(of: window, in: a) == left && group.zone(of: window, in: b) == right)
        #expect(group.zone(of: window, in: c) == nil && !group.isPinned(window))
        // A window that is already linked is left alone.
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.adopt(window, plan: .init(workspaces: [a], zones: [:]), active: a, group: group)
        }
        #expect(group.isMember(window, of: c))
    }

    // MARK: After a start

    /// Before the saved links have been looked at, a switch leaves the windows of the apps that are saved on the
    /// workspace in view. Otherwise it would hide them as unlinked, on the very workspace they belong to.
    @Test func aSwitchRightAfterAStartLeavesTheAppsOfItsWorkspaceInView() throws {
        let a = UUID(), b = UUID()
        let here = try rule("test.synthetic.one", in: [a, b]), there = try rule("test.synthetic.two", in: [b])
        let gone = try rule("test.synthetic.three", in: [a]), unlinked = try rule("test.synthetic.four", in: [a])
        let pids: [AppKey: pid_t] = [here.key: 10, there.key: 20, unlinked.key: 40]
        let awaited = AppDelegate.awaited([here, there, gone, unlinked], target: a,
                                          removed: { $0 == unlinked.key }) { pids[$0.key] }
        // One is saved elsewhere only, one is not running or is linked already, one was unlinked here in this run.
        #expect(awaited == [10])
        #expect(Desktop.takesAlong(pid: 20, awaiting: awaited) && !Desktop.takesAlong(pid: 10, awaiting: awaited))
        #expect(Desktop.takesAlong(pid: 10, awaiting: []))
    }

    /// A link with one workspace needs no choice between windows. A link with several is only ever given to the
    /// app's one and only window.
    @Test func aSavedLinkSpeaksForSeveralWindowsOnlyWhenItNamesOneWorkspace() {
        let a = UUID(), b = UUID()
        #expect(AppDelegate.linksEveryWindow(.init(workspaces: [a], zones: [:])))
        #expect(!AppDelegate.linksEveryWindow(.init(workspaces: [a, b], zones: [:])))
        #expect(!AppDelegate.linksEveryWindow(.init(workspaces: [], zones: [:])))
        func speaks(_ away: Int, of ordinary: Int?, workspaces: Int, open: Bool = false) -> Bool {
            AppDelegate.speaksForAway(away: away, ordinary: ordinary, workspaces: workspaces, open: open)
        }
        // Windows that a switch put away as unlinked. One workspace: all of them, whatever else the app has.
        #expect(speaks(3, of: 3, workspaces: 1) && speaks(2, of: 5, workspaces: 1, open: true))
        // Several workspaces: only the app's single window, and only if no other is open on any Space.
        #expect(speaks(1, of: 1, workspaces: 2))
        #expect(!speaks(1, of: 2, workspaces: 2) && !speaks(2, of: 2, workspaces: 2))
        #expect(!speaks(1, of: 1, workspaces: 2, open: true))
        // Nothing without windows, without an answer from the app, or without a workspace.
        #expect(!speaks(0, of: 1, workspaces: 1) && !speaks(1, of: nil, workspaces: 1) && !speaks(1, of: 1, workspaces: 0))
    }

    /// The record can be older than the user's last choice when Reprise did not quit in order.
    @Test func aNotedLinkNeverGoesToAWorkspaceWhereTheAppWasUnlinkedSince() {
        let a = UUID(), b = UUID(), c = UUID(), gone = UUID()
        let plan = RestoreRules.Plan(workspaces: [a, b, c, gone], zones: [:])
        let kept = Desktop.notedPlan(plan, known: [a, b, c], unlinked: [b]) { $0 == c }
        #expect(kept.workspaces == [a])
        #expect(Desktop.notedPlan(plan, known: [a, b, c], unlinked: []) { _ in false }.workspaces == [a, b, c])
    }

    @Test func theSummaryTellsWhatToDoNext() {
        #expect(AppDelegate.restoreSummary(.init(), automatic: true) == nil)
        #expect(AppDelegate.restoreSummary(.init(linked: ["A", "B"], failed: ["test.c"]), automatic: true)
            == "Återkopplade A, B. Kunde inte bekräfta test.c. Kopplingen finns kvar.")
        #expect(AppDelegate.restoreSummary(.init(ambiguous: ["A"]), automatic: true)
            == "Flera fönster är öppna i A. Ta fram det som hör hit, så kopplas det.")
        #expect(AppDelegate.restoreSummary(.init(ambiguous: ["A"]), automatic: false)?
            .contains("Koppla eller lossa fönster") == true)
    }

    // MARK: Help text

    @Test func helpDescribesSavingZonesAndUnlinking() {
        let text = AppDelegate.restoreLimits
        for part in ["sparas direkt", "en zon för varje arbetsyta", "bara den arbetsyta du är på"] {
            #expect(text.contains(part))
        }
    }

    /// Finder, the system's apps and locally signed apps are saved too. See `LinkPolicy` and `LinkApp`.
    @Test func helpNamesEveryKindOfAppThatIsSaved() {
        let text = AppDelegate.restoreLimits
        for part in ["giltig signatur", "Finder", "systemets egna appar", "signerade lokalt"] {
            #expect(text.contains(part))
        }
        #expect(!text.contains("Det gäller signerade appar i mapparna för program, också"))
    }

    // MARK: Service

    private func withRoot(_ body: @MainActor (URL) async throws -> Void) async throws {
        let temporary = FileManager.default.temporaryDirectory.path
        // Private storage refuses the system /var alias.
        let base = temporary.hasPrefix("/var/") ? "/private" + temporary : temporary
        let root = URL(fileURLWithPath: base, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    @Test func aNewPassCancelsThePreviousOne() async throws {
        try await withRoot { root in
            let service = RestoreService(store: DurableStore(directory: root))
            let probe = Probe()
            service.start { probe.events.append(Task.isCancelled ? "cancelled" : "stale") }
            service.start { probe.events.append("current") }
            await service.waitForCurrent()
            #expect(probe.events.contains("current") && !probe.events.contains("stale"))
        }
    }

    @Test func aSettledProcessIsTrackedPerRule() async throws {
        try await withRoot { root in
            let service = RestoreService(store: DurableStore(directory: root))
            let a = UUID()
            let first = try rule(location: "/Applications/One.app", in: [a])
            let second = try rule(location: "/Applications/Two.app", in: [a])
            // The test process is only an opaque token here.
            service.settle(first, .current)
            #expect(service.isSettled(first, .current) && !service.isSettled(second, .current))
            #expect(service.shouldHint(first, .current))
            #expect(!service.shouldHint(first, .current))
            #expect(service.shouldHint(second, .current))
        }
    }

    #if DEBUG
    /// Runs `action` while a synthetic pass is pending and returns whether that pass was cancelled.
    private func cancelsPass(_ service: RestoreService, _ action: () throws -> Void) async throws -> Bool {
        let (stream, continuation) = AsyncStream<Bool>.makeStream()
        service.start {
            continuation.yield(Task.isCancelled)
            continuation.finish()
        }
        try action()
        var cancelled = false
        for await value in stream { cancelled = value }
        return cancelled
    }

    @Test func aReviewedSwitchToTheSameWorkspaceStopsThePass() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let service = RestoreService(store: DurableStore(directory: root))
            let visit = desktop.visit
            let cancelled = try await cancelsPass(service) {
                try delegate.switchTo(desktop.active.id, resume: false, restoring: service)
            }
            #expect(cancelled)
            #expect(desktop.visit == visit && delegate.restoreBlockedVisit == visit)
        }
    }

    /// The local AI plan calls this directly when its workspace is already active.
    @Test func blockingTheVisitStopsThePassWithoutASwitch() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let service = RestoreService(store: DurableStore(directory: root))
            #expect(delegate.restoreBlockedVisit == nil)
            let cancelled = try await cancelsPass(service) { delegate.blockRestore(service: service) }
            #expect(cancelled && delegate.restoreBlockedVisit == desktop.visit)
        }
    }

    @Test func everySavedWorkspaceCanBeForgottenAlone() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let service = RestoreService(store: DurableStore(directory: root))
            let projects = desktop.book.projects, gone = UUID()
            let saved = try rule("test.here", in: [projects[0].id, gone], zones: [projects[0].id: zone()],
                                 excluded: [projects[1].id])
            try service.store.save([saved], replacing: [])

            let rows = AppDelegate.savedLinks(try service.store.load(), projects: projects) { _ in
                URL(fileURLWithPath: "/Applications/One.app")
            }
            #expect(rows == [
                .init(key: saved.key, workspace: projects[0].id, name: projects[0].name,
                      zone: 2, excluded: false, ambiguousLegacy: false),
                .init(key: saved.key, workspace: projects[1].id, name: projects[1].name,
                      zone: nil, excluded: true, ambiguousLegacy: false),
                .init(key: saved.key, workspace: gone, name: "Borttagen arbetsyta",
                      zone: nil, excluded: false, ambiguousLegacy: false),
            ])
            #expect(Set(rows.map(\.id)).count == rows.count)

            try delegate.allowSavedLink(rows[1], app: "Test", service: service)
            #expect(try service.store.load().first?.excluded.isEmpty == true)
            try AppDelegate.forgetRestore(saved.key, in: gone, service: service)
            #expect(try service.store.load() == [rule("test.here", in: [projects[0].id], zones: [projects[0].id: zone()])])
        }
    }

    @Test func anUnmatchedRuleRemains() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let service = RestoreService(store: DurableStore(directory: root))
            // No installed or running application has this synthetic identifier.
            let saved = try rule("test.synthetic.absent", in: [desktop.active.id])
            try service.store.save([saved], replacing: [])
            delegate.restoreLinksIfNeeded(service: service)
            await service.waitForCurrent()
            #expect(try service.store.load() == [saved])
        }
    }
    #endif

    @Test func savedRowsAndRemovalDistinguishSiblingsAndLegacyLinks() async throws {
        try await withRoot { root in
            let service = RestoreService(store: DurableStore(directory: root))
            let workspace = UUID()
            let legacy = try rule(in: [workspace])
            let first = try rule(location: "/Applications/One.app", in: [workspace])
            let second = try rule(location: "/Applications/Two.app", in: [workspace])
            try service.store.save([legacy, first, second], replacing: [])
            let rows = AppDelegate.savedLinks(try service.store.load(), projects: []) { _ in nil }
            #expect(Set(rows.map(\.id)).count == 3)
            #expect(rows.filter(\.ambiguousLegacy).map(\.key) == [legacy.key])
            #expect(rows.allSatisfy { $0.id == $0.key.dialKey + "|" + workspace.uuidString })

            try AppDelegate.forgetRestore(first.key, in: workspace, service: service)
            // A stale row must never remove the legacy rule on a second click.
            try AppDelegate.forgetRestore(first.key, in: workspace, service: service)
            #expect(try service.store.load() == [legacy, second])
            try AppDelegate.forgetRestore(legacy.key, in: workspace, service: service)
            #expect(try service.store.load() == [second])
        }
    }

    @Test func aBoundLinkSeesOnlyItsOrdinaryProcesses() {
        let edge = "com.Microsoft.edgemac"
        let one = AppKey(bundleID: edge, location: "~/Applications/One.app")
        let two = AppKey(bundleID: edge, location: "/Applications/Two.app")
        let paths: [pid_t: String] = [1: one.location, 2: two.location, 3: one.location.uppercased()]
        func running(_ key: AppKey) -> [pid_t] {
            LinkedCopies.running(all: [1, 2, 3, 4], key: key, isolated: { [1] }, pid: { $0 }, bundlePath: { paths[$0] })
        }
        #expect(running(one) == [3])
        #expect(running(two) == [2])
        #expect(running(.legacy(edge)) == [2, 3, 4])
        func needsInstance(_ all: [pid_t]) -> Bool {
            LinkedCopies.needsNewInstance(all: all, key: one, isolated: { [1] }, pid: { $0 }, bundlePath: { paths[$0] })
        }
        #expect(!needsInstance([]))
        #expect(needsInstance([1]) && needsInstance([2]) && needsInstance([4]))
        #expect(needsInstance([1, 2]) && !needsInstance([1, 2, 3]))
    }

    @Test func legacyAlwaysNeedsTheOnlyInstalledCopyEvenForAnOpenWindow() throws {
        let one = URL(fileURLWithPath: "/Applications/One.app"), two = URL(fileURLWithPath: "/Applications/Two.app")
        let legacy = try #require(LinkApp.local("test.synthetic"))
        let bound = try #require(LinkApp.local("test.synthetic", location: one.path))
        func found(_ app: LinkApp, onlyInstalled: Bool, installed: [URL]) -> URL? {
            AppDelegate.soleCopy([one], url: { $0 }, for: app, onlyInstalled: onlyInstalled) {
                ResumeRunner.location(among: installed)
            }
        }
        for strict in [false, true] {
            #expect(found(legacy, onlyInstalled: strict, installed: [one]) == one)
            #expect(found(legacy, onlyInstalled: strict, installed: [one, two]) == nil)
            #expect(found(legacy, onlyInstalled: strict, installed: [two]) == nil)
            #expect(found(legacy, onlyInstalled: strict, installed: []) == nil)
        }
        #expect(found(bound, onlyInstalled: false, installed: [one, two]) == one)
        #expect(found(bound, onlyInstalled: true, installed: [one]) == one)
        #expect(found(bound, onlyInstalled: true, installed: [two]) == nil)
    }

    @Test func twoMatchingProcessesOrOneElsewhereAreNeverLinked() throws {
        let one = URL(fileURLWithPath: "/Applications/One.app"), two = URL(fileURLWithPath: "/Applications/Two.app")
        let away = URL(fileURLWithPath: "/private/tmp/One.app")
        let app = try #require(LinkApp.local("test.synthetic", location: one.path))
        for running in [[], [one, two], [one, one], [away]] {
            #expect(AppDelegate.soleCopy(running, url: { $0 }, for: app, onlyInstalled: false, installed: { one }) == nil)
        }
        #expect(AppDelegate.soleCopy([one], url: { _ in nil }, for: app, onlyInstalled: false, installed: { one }) == nil)
    }

    @Test func onlyAnAttemptThatWasDisturbedIsMadeAgain() {
        func unfinished(_ busy: Bool, _ changed: Bool) -> Set<RestoreCode> {
            Set(RestoreCode.allCases.filter { RestoreRules.isUnfinished($0, busy: busy, changed: changed) })
        }
        // Without a disturbance there would be no end to it.
        #expect(unfinished(false, false).isEmpty)
        #expect(unfinished(true, false) == [.busy, .interrupted, .refused, .noWindow, .concealed])
        #expect(unfinished(false, true) == [.busy, .interrupted, .refused])
    }

    /// The screen locks after the first of three apps.
    @Test func theRestIsLinkedOnceTheScreenIsUnlocked() async {
        @MainActor final class Mac {
            var locked = false, looks = 0, passes = 0
            var linked: [Int] = []
            var again: () -> Void = {}
        }
        let mac = Mac()
        let schedule = RestoreSchedule(poll: .milliseconds(1), state: {
            mac.looks += 1
            if mac.looks == 5 { mac.locked = false }
            return mac.locked ? .wait : .ready
        }, action: {
            mac.passes += 1
            var unfinished = false
            for app in 0..<3 where !mac.linked.contains(app) {
                let code: RestoreCode = mac.locked ? .interrupted : .linked
                if code == .linked { mac.linked.append(app) }
                if app == 0 { mac.locked = true }
                if RestoreRules.isUnfinished(code, busy: mac.locked, changed: false) { unfinished = true }
            }
            if unfinished { mac.again() }
        })
        mac.again = { schedule.request(after: .zero) }
        schedule.request(after: .zero)
        await schedule.waitForCurrent()
        #expect(mac.linked == [0, 1, 2] && mac.passes == 2 && mac.looks == 5)
    }
}
