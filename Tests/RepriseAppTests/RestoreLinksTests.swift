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

    private func rule(_ id: String = "test.synthetic.one", in workspaces: Set<UUID>,
                      zones: [UUID: SharedZone] = [:], excluded: Set<UUID> = []) throws -> DurableLink {
        let app = try #require(LinkApp(bundleID: id, team: "ABCDE12345",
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
            let first = try rule(in: [a]), second = try rule("test.synthetic.two", in: [a])
            // The test process is only an opaque token here.
            service.settle(first, .current)
            #expect(service.isSettled(first, .current) && !service.isSettled(second, .current))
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

            let rows = AppDelegate.savedLinks(try service.store.load(), projects: projects)
            #expect(rows == [
                .init(bundleID: "test.here", workspace: projects[0].id, name: projects[0].name, zone: 2, excluded: false),
                .init(bundleID: "test.here", workspace: projects[1].id, name: projects[1].name, zone: nil, excluded: true),
                .init(bundleID: "test.here", workspace: gone, name: "Borttagen arbetsyta", zone: nil, excluded: false),
            ])
            #expect(Set(rows.map(\.id)).count == rows.count)

            try delegate.allowSavedLink(rows[1], app: "Test", service: service)
            #expect(try service.store.load().first?.excluded.isEmpty == true)
            try AppDelegate.forgetRestore("test.here", in: gone, service: service)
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
}
