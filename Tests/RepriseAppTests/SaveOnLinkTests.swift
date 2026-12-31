import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Which apps can be saved, and what a window gets when it is linked. Synthetic identities and windows only.
@MainActor
struct SaveOnLinkTests {
    private final class Window {}

    private let a = UUID(), b = UUID(), c = UUID()
    private let id = "test.synthetic.chat"
    private var known: Set<UUID> { [a, b, c] }

    private func rule(_ workspaces: Set<UUID>, zones: [UUID: SharedZone] = [:], excluded: Set<UUID> = []) throws -> DurableLink {
        let app = try #require(LinkApp(bundleID: id, team: "ABCDE12345",
                                       requirement: "identifier \"\(id)\" and anchor apple generic"))
        return try #require(DurableLink(app: app, workspaces: workspaces, zones: zones, excluded: excluded))
    }

    private func zone(_ index: Int) throws -> SharedZone {
        try #require(SharedZone(display: "00000000-0000-0000-0000-000000000001",
                                template: .preset(.halves), index: index))
    }

    // MARK: Joining a saved link

    @Test func theOnlyWindowGetsEverythingSavedAndTheActiveWorkspace() throws {
        let saved = try rule([a, b], zones: [a: zone(0), b: zone(1)])
        let plan = RestoreRules.joining(saved, active: c, sole: true, known: known)
        #expect(plan == .init(workspaces: [a, b, c], zones: saved.zones))
        let window = Window(), older = Window(), group = WindowGroup<Window>()
        group.bind(older, to: c)
        try Desktop.adopt(window, plan: plan, active: c, group: group)
        for id in [a, b, c] { #expect(group.isMember(window, of: id)) }
        #expect(try group.zone(of: window, in: a) == zone(0) && group.zone(of: window, in: b) == zone(1))
        #expect(group.unowned(window) && !group.isPinned(window))
    }

    @Test func oneOfSeveralWindowsIsLinkedOnlyHere() throws {
        let saved = try rule([a, b], zones: [a: zone(0), b: zone(1)])
        #expect(RestoreRules.joining(saved, active: b, sole: false, known: known)
            == .init(workspaces: [b], zones: [b: try zone(1)]))
        #expect(RestoreRules.joining(saved, active: c, sole: false, known: known) == .init(workspaces: [c], zones: [:]))
        #expect(RestoreRules.joining(nil, active: c, sole: true, known: known) == .init(workspaces: [c], zones: [:]))
    }

    /// The only window of a saved app gets its saved workspaces and the active one, never one it was just seen on.
    @Test func linkingNeverAddsAnotherWorkspace() throws {
        let window = Window(), group = WindowGroup<Window>()
        group.remember(window, in: [a])
        let plan = RestoreRules.joining(try rule([b, c]), active: b, sole: true, known: known)
        #expect(plan.workspaces == [b, c])
        try Desktop.adopt(window, plan: plan, active: b, group: group)
        #expect(!group.isMember(window, of: a) && !group.isPresent(window, in: a))
        #expect(RestoreRules.joining(try rule([b]), active: b, sole: true, known: known).workspaces == [b])
    }

    @Test func removedWorkspacesAreNeverJoined() throws {
        let saved = try rule([a, b], zones: [a: zone(0)])
        #expect(RestoreRules.joining(saved, active: b, sole: true, known: [b, c]) == .init(workspaces: [b], zones: [:]))
    }

    @Test func aFailedLinkLeavesNothingBehind() throws {
        let window = Window(), group = WindowGroup<Window>()
        let plan = RestoreRules.Plan(workspaces: [a], zones: [b: try zone(0)])
        #expect(throws: (any Error).self) { try Desktop.adopt(window, plan: plan, active: a, group: group) }
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.adopt(window, plan: .init(workspaces: [], zones: [:]), active: a, group: group)
        }
        #expect(group.all.isEmpty)
    }

    @Test func everyReasonExplainsItself() {
        func check(pinned: Bool = false, id: String? = "test.synthetic", regular: Bool = true,
                   location: Bool = true) -> LinkRefusal? {
            LinkRefusal.check(pinned: pinned, reserved: false, bundleID: id, regular: regular, standardLocation: location)
        }
        #expect(check() == nil && check(pinned: true) == .pinned)
        #expect(check(id: "com.microsoft.edgemac") == nil && check(id: nil) == .unsupported)
        #expect(check(id: "com.microsoft.edgemac.Beta") == nil && check(id: "com.microsoft.edgemac.app.x") == nil)
        #expect(check(regular: false) == .unsupported && check(location: false) == .location)
    }

    /// The mark in the property list does not matter. What counts is a place in the Dock, which the app has only while it
    /// shows ordinary windows. Its panels and popovers are left out by their kind, in VisibilitySampleTests.
    @Test func aMenuBarAppIsLinkedOnlyWhileItIsAnOrdinaryApp() {
        let info: [String: Any] = ["LSUIElement": true]
        #expect(ResumePolicy.isMenuBar(info) && !ResumePolicy.isBackground(info))
        func check(regular: Bool) -> LinkRefusal? {
            LinkRefusal.check(pinned: false, reserved: false, bundleID: "test.bar", regular: regular, standardLocation: true)
        }
        #expect(check(regular: true) == nil && check(regular: false) == .unsupported)
        #expect(!AppDelegate.launchNeedsRestore(policy: .accessory, isCurrent: false))
    }

    // MARK: Edge

    @Test func onlyOneProcessIsTheOrdinaryEdge() {
        let all: [pid_t] = [1, 2, 3]
        #expect(LinkedCopies.ordinary(all, of: "com.Microsoft.edgemac", isolated: { [2, 3] }, pid: { $0 }) == [1])
        #expect(LinkedCopies.ordinary(all, of: "test.synthetic", isolated: { [2, 3] }, pid: { $0 }) == all)
    }

    /// LaunchServices would hand the request to the project's process if that is the only one.
    @Test func theOrdinaryEdgeOpensBesideAProjectsOwn() {
        func needs(_ all: [pid_t], _ id: String = "com.microsoft.edgemac") -> Bool {
            LinkedCopies.needsNewInstance(all: all, key: .legacy(id), isolated: { [2, 3] }, pid: { $0 }, bundlePath: { _ in nil })
        }
        #expect(needs([2]) && needs([2, 3]))
        #expect(!needs([]) && !needs([1]) && !needs([1, 2]) && !needs([2], "test.synthetic"))
    }

    /// The whole life of a link to the ordinary Edge, with and without a project's own Edge beside it.
    @Test(arguments: [false, true])
    func edgeIsLinkedLikeAnyOtherApp(besideProjectBrowser: Bool) throws {
        let edge = "com.microsoft.edgemac"
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let saving = AutoLink(store: DurableStore(directory: root))
        let app = try #require(LinkApp(bundleID: edge, location: "/Applications/Edge.app",
                                       team: "ABCDE12345", requirement: "anchor apple generic"))
        let own: Set<pid_t> = besideProjectBrowser ? [9] : []
        func copies(_ ordinary: [pid_t]) -> [pid_t] {
            LinkedCopies.ordinary(ordinary + own, of: edge, isolated: { own }, pid: { $0 })
        }
        func save(_ window: Window, in group: WindowGroup<Window>, hadRule: Bool) throws {
            let places = [a, b, c].filter { group.isMember(window, of: $0) }
            var zones: [UUID: SharedZone] = [:]
            for id in places { zones[id] = group.zone(of: window, in: id) }
            try saving.commit(app, live: .init(workspaces: Set(places), zones: zones), removed: [],
                              hadRule: hadRule, known: known)
        }

        // Linked in A and shared with B, with a zone of its own in each.
        let first = WindowGroup<Window>(), window = Window(), ownWindow = Window()
        if besideProjectBrowser { Desktop.remember(ownWindow, session: c, group: first) }
        try Desktop.adopt(window, plan: RestoreRules.joining(nil, active: a, sole: true, known: known), active: a, group: first)
        try first.setZone(zone(0), for: window, in: a)
        try save(window, in: first, hadRule: false)
        try Desktop.join(window, in: b, group: first, minimized: { _ in false }, confirm: {})
        try first.setZone(zone(1), for: window, in: b)
        try save(window, in: first, hadRule: true)

        // A second window belongs only where it was linked.
        let second = Window()
        try Desktop.adopt(second, plan: RestoreRules.joining(try saving.rule(for: app.appKey), active: b, sole: false, known: known),
                          active: b, group: first)
        #expect(!first.isMember(second, of: a) && first.isMember(second, of: b))

        // Reprise restarts. Exactly one ordinary copy is running, whatever the project has open.
        let saved = try saving.store.load()
        let rule = try #require(RestoreRules.eligible(saved, active: a, known: known, everywhere: true).first)
        #expect(saved.count == 1 && copies([1]) == [1])
        let plan = RestoreRules.plan(rule, known: known)
        #expect(plan == .init(workspaces: [a, b], zones: [a: try zone(0), b: try zone(1)]))
        let restarted = WindowGroup<Window>()
        if besideProjectBrowser { Desktop.remember(ownWindow, session: c, group: restarted) }
        try Desktop.adopt(window, plan: plan, active: a, group: restarted)
        #expect(try restarted.zone(of: window, in: a) == zone(0) && restarted.zone(of: window, in: b) == zone(1))

        // Edge quits and is opened again from B with two windows. Only the main one gets everything.
        restarted.detach(window)
        #expect(copies([]).isEmpty)
        let needsInstance = LinkedCopies.needsNewInstance(all: Array(own), key: app.appKey, isolated: { own },
                                                         pid: { $0 }, bundlePath: { _ in app.location })
        #expect(needsInstance == besideProjectBrowser)
        let main = Window(), extra = Window()
        #expect(try Desktop.adoptAll([main, extra], plan: plan, active: b, group: restarted) === main)
        #expect(restarted.isMember(main, of: a) && restarted.isMember(main, of: b))
        #expect(!restarted.isMember(extra, of: a) && restarted.isMember(extra, of: b))

        // The project's own window never left its project.
        if besideProjectBrowser {
            #expect(restarted.isPresent(ownWindow, in: c) && !restarted.isPresent(ownWindow, in: a))
            #expect(restarted.owner(of: ownWindow) == nil)
        }
    }

    // MARK: Policy

    @Test func onlyAppsInApplicationFoldersAreLinkedAndOpened() throws {
        let home = "/Users/test"
        func allowed(_ path: String) -> Bool {
            LinkPolicy.isStandardLocation(URL(fileURLWithPath: path, isDirectory: true), home: home)
        }
        for path in ["/Applications/One.app", "/Applications/Suite/One.app", "/System/Applications/One.app",
                     "/System/Applications/Utilities/One.app", "/Users/test/Applications/One.app"] {
            #expect(allowed(path))
        }
        for path in ["/Applications/One.app/Contents/Helpers/Two.app", "/Applications/.app", "/Applications/One",
                     "/Users/other/Applications/One.app", "/Users/test/Downloads/One.app", "/tmp/One.app",
                     "/System/Library/One.app", "/Volumes/Disk/Applications/One.app", "/Applications"] {
            #expect(!allowed(path))
        }
        #expect(LinkPolicy.allows("com.apple.TextEdit") && LinkPolicy.allows("com.microsoft.edgemac"))
        for id in ["com.microsoft.edgemac.Beta", "com.microsoft.edgemac.app.x"] {
            #expect(LinkPolicy.allows(id))
            _ = try ResumeSignature.distribution(id)
        }
        for id in ["plain", "test.a\" or anchor apple"] {
            #expect(!LinkPolicy.allows(id))
            #expect(throws: ResumeFailure.identity) { try ResumeSignature.distribution(id) }
        }
    }

    @Test func onlyAppleAppsMayLackATeam() throws {
        func make(_ id: String, team: String, _ requirement: String = "anchor apple") -> LinkApp? {
            LinkApp(bundleID: id, team: team, requirement: requirement)
        }
        #expect(make("com.apple.TextEdit", team: "") != nil)
        #expect(make("com.apple.TextEdit", team: "", "") == nil && make("com.apple.TextEdit", team: "short") == nil)
        #expect(make("test.synthetic", team: "") == nil)
        _ = try ResumeSignature.distribution("com.apple.TextEdit")
        // Only Apple's own identifiers may be signed by Apple itself.
        #expect(LinkApp.signer("com.apple.TextEdit").contains("anchor apple or"))
        #expect(!LinkApp.signer("test.synthetic").contains("anchor apple or"))
    }
}
