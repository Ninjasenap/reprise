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

    private func rule(_ id: String = "test.synthetic.one", in workspace: UUID, shares: Set<UUID> = [],
                      zones: [UUID: SharedZone] = [:]) throws -> DurableLink {
        let app = try #require(ResumeApp(workspace: workspace, bundleID: id, team: "ABCDE12345",
                                         requirement: "identifier \"\(id)\" and anchor apple generic"))
        return try #require(DurableLink(app: app, shares: shares, zones: zones))
    }

    private func zone(_ index: Int = 1) throws -> SharedZone {
        try #require(SharedZone(display: "00000000-0000-0000-0000-000000000001",
                                template: .preset(.halves), index: index))
    }

    // MARK: Rules

    @Test func theOwnerAndItsSharesResolveARule() throws {
        let a = UUID(), b = UUID()
        let own = try rule(in: a, shares: [b]), other = try rule("test.synthetic.two", in: b)
        #expect(RestoreRules.eligible([own, other], active: a, known: [a, b]) == [own])
        #expect(RestoreRules.eligible([own, other], active: b, known: [a, b]) == [own, other])
        let c = UUID()
        #expect(RestoreRules.eligible([own, other], active: c, known: [a, b, c]).isEmpty)
        // Neither a removed owner nor a competing owner can restore through a share.
        #expect(RestoreRules.eligible([own], active: b, known: [b]).isEmpty)
        let rival = try rule(in: c)
        #expect(RestoreRules.eligible([own, rival], active: b, known: [a, b, c]).isEmpty)
    }

    @Test func competingOwnersAreAmbiguousUntilOneIsRemoved() throws {
        let a = UUID(), b = UUID()
        let first = try rule(in: a), second = try rule("test.Synthetic.One", in: b)
        #expect(RestoreRules.eligible([first, second], active: a, known: [a, b]).isEmpty)
        #expect(RestoreRules.conflict(first.app, in: [second], known: [a, b]) == b)
        #expect(RestoreRules.eligible([first, second], active: a, known: [a]) == [first])
        #expect(RestoreRules.conflict(first.app, in: [first, second], known: [a]) == nil)
    }

    @Test func removedWorkspacesLeaveThePlan() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let left = try zone(0), right = try zone()
        let saved = try rule(in: a, shares: [b, c], zones: [a: left, b: right, c: right])
        #expect(RestoreRules.plan(saved, known: [a, b])
            == RestoreRules.Plan(shares: [b], zones: [a: left, b: right]))
        #expect(RestoreRules.plan(saved, known: [a]) == RestoreRules.Plan(shares: [], zones: [:]))
    }

    @Test func savingReplacesOnlyTheSameAppAndWorkspace() throws {
        let a = UUID(), b = UUID()
        let old = try rule(in: a), new = try rule(in: a, shares: [b]), other = try rule("test.synthetic.two", in: a)
        #expect(try RestoreRules.adding(new, to: [old, other]) == [other, new])
        #expect(RestoreRules.removing(old, from: [new, other]) == [other])
    }

    @Test func aRemovedWorkspacesRuleMustBeForgottenBeforeSaving() throws {
        let a = UUID(), gone = UUID()
        let old = try rule("test.Synthetic.One", in: gone), new = try rule(in: a)
        #expect(RestoreRules.conflict(new.app, in: [old], known: [a]) == nil)
        #expect(throws: RestoreFailure.conflict("en borttagen arbetsyta")) {
            try RestoreRules.adding(new, to: [old])
        }
        #expect(try RestoreRules.adding(new, to: RestoreRules.removing(old, from: [old])) == [new])
    }

    // MARK: Links

    @Test func aRestoredLinkGetsExactlyTheSavedSharingWithoutAPin() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let group = WindowGroup<Window>()
        let window = Window()
        let left = try zone(0), right = try zone()
        try group.recover(window, in: a, pin: false)
        try Desktop.applySharing(.init(shares: [b, c], zones: [a: left, b: right]),
                                 to: window, owner: a, group: group)
        #expect(group.owner(of: window) == a && group.shares(of: window) == [b, c])
        #expect(group.zone(of: window, in: a) == left && group.zone(of: window, in: b) == right)
        #expect(group.zone(of: window, in: c) == nil && !group.isPinned(window))

        try Desktop.applySharing(.init(shares: [c], zones: [:]), to: window, owner: a, group: group)
        #expect(group.shares(of: window) == [c])
        #expect(group.zone(of: window, in: a) == nil && group.zone(of: window, in: b) == nil)
    }

    @Test func sharingIsRefusedForAnotherOwnerOrAPin() throws {
        let a = UUID(), b = UUID()
        let group = WindowGroup<Window>()
        let window = Window()
        let plan = RestoreRules.Plan(shares: [b], zones: [:])
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.applySharing(plan, to: window, owner: a, group: group)
        }
        try group.recover(window, in: a, pin: true)
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.applySharing(plan, to: window, owner: a, group: group)
        }
        try group.setPinned(window, false, in: a)
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.applySharing(plan, to: window, owner: b, group: group)
        }
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.applySharing(.init(shares: [a, b], zones: [:]), to: window, owner: a, group: group)
        }
        #expect(group.shares(of: window).isEmpty)
    }

    @Test func summaryNeverClaimsThatDifferingSharingWasApplied() {
        #expect(AppDelegate.restoreSummary(.init()) == nil)
        #expect(AppDelegate.restoreSummary(.init(linked: ["A", "B"], failed: ["test.c"]))
            == "Återkopplade A, B. Kunde inte bekräfta test.c. Regeln finns kvar.")
        let text = AppDelegate.restoreSummary(.init(differing: ["A"]))
        #expect(text?.hasPrefix("A är redan kopplat utan den sparade delningen.") == true)
    }

    // MARK: Help text

    @Test func helpDescribesAutomaticSavingAndRemoval() {
        let text = AppDelegate.restoreLimits
        #expect(text.contains("sparas kopplingen automatiskt"))
        #expect(text.contains("uppdateras den sparade kopplingen"))
        #expect(text.contains("glöms kopplingen och valet att öppna appen"))
        #expect(text.contains("spara redan kopplade fönster från menyn"))
        #expect(!text.contains("sparas inte automatiskt"))
    }

    /// The stored behaviour that the help text promises.
    @Test func aSavedRuleFollowsSharingAndMovesUntilUnlinked() async throws {
        try await withRoot { root in
            let store = DurableStore(directory: root)
            let links = AutoLink(store: store)
            let a = UUID(), b = UUID(), id = "test.synthetic.one"
            let other = try rule("test.synthetic.two", in: a)
            try store.save([try rule(in: a), other], replacing: [])

            let zones = [a: try zone(0), b: try zone()]
            #expect(try links.follow(id, from: a, to: a, live: .init(shares: [b], zones: zones)))
            #expect(try store.load() == [try rule(in: a, shares: [b], zones: zones), other])

            #expect(try links.follow(id, from: a, to: b, live: .init(shares: [], zones: [:])))
            #expect(try store.load() == [try rule(in: b), other])

            #expect(try !links.remove(id, owner: a))
            #expect(try links.remove(id, owner: b))
            #expect(try store.load() == [other])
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
            let first = try rule(in: a), second = try rule("test.synthetic.two", in: a)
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

    @Test func rulesOfRemovedWorkspacesCanStillBeForgotten() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let service = RestoreService(store: DurableStore(directory: root))
            let here = try rule("test.here", in: desktop.active.id), gone = try rule("test.gone", in: UUID())
            try service.store.save([here, gone], replacing: [])

            let menu = NSMenu()
            delegate.addRestoreMenu(to: menu, front: nil, service: service)
            let section = try #require(menu.items.first?.submenu)
            #expect(section.items.contains { $0.title == "Glöm test.here · \(desktop.active.name)…" && $0.isEnabled })
            #expect(section.items.contains { $0.title == "Glöm test.gone · Borttagen arbetsyta…" && $0.isEnabled })
            #expect(section.items.contains { $0.title.hasPrefix("Välj en kopplad app") && !$0.isEnabled })

            try AppDelegate.forgetRestore(gone, service: service)
            #expect(try service.store.load() == [here])
        }
    }

    @Test func theManualSaveRowRemainsAndMentionsAutomaticSaving() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let menu = NSMenu()
            delegate.addSaveWorkspace(to: menu)
            let row = try #require(menu.items.first)
            #expect(row.title == "Spara arbetsytans kopplingar…" && row.isEnabled)
            #expect(row.toolTip?.contains("sparas automatiskt") == true)
        }
    }

    @Test func anUnmatchedRuleRemains() async throws {
        _ = NSApplication.shared
        try await withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop)
            let service = RestoreService(store: DurableStore(directory: root))
            // No installed or running application has this synthetic identifier.
            let saved = try rule("test.synthetic.absent", in: desktop.active.id)
            try service.store.save([saved], replacing: [])
            delegate.restoreLinksIfNeeded(service: service)
            await service.waitForCurrent()
            #expect(try service.store.load() == [saved])
        }
    }
    #endif
}
