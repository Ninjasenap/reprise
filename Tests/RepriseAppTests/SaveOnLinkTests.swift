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
        #expect(check(id: "com.microsoft.edgemac") == .browser && check(id: nil) == .unsupported)
        #expect(check(regular: false) == .unsupported && check(location: false) == .location)
        #expect(LinkRefusal.browser.text.contains("Befintlig Edge-profil"))
    }

    // MARK: Policy

    @Test func linkingAcceptsMoreAppsThanOpening() throws {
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
                     "/System/Library/CoreServices/One.app", "/Volumes/Disk/Applications/One.app", "/Applications"] {
            #expect(!allowed(path))
        }
        #expect(LinkPolicy.allows("com.apple.TextEdit") && !ResumePolicy.allows("com.apple.TextEdit"))
        for id in ["com.microsoft.edgemac", "com.Microsoft.EdgeMac.app.x", "plain", "test.a\" or anchor apple"] {
            #expect(!LinkPolicy.allows(id))
            #expect(throws: ResumeFailure.linkIdentity) { try ResumeSignature.distribution(LinkApp.self, id) }
        }
    }

    @Test func onlyAppleAppsMayLackATeam() throws {
        func make(_ id: String, team: String, _ requirement: String = "anchor apple") -> LinkApp? {
            LinkApp(bundleID: id, team: team, requirement: requirement)
        }
        #expect(make("com.apple.TextEdit", team: "") != nil)
        #expect(make("com.apple.TextEdit", team: "", "") == nil && make("com.apple.TextEdit", team: "short") == nil)
        #expect(make("test.synthetic", team: "") == nil)
        #expect(ResumeApp(workspace: a, bundleID: "com.apple.TextEdit", team: "", requirement: "anchor apple") == nil)
        _ = try ResumeSignature.distribution(LinkApp.self, "com.apple.TextEdit")
        // Only Apple's own identifiers may be signed by Apple itself.
        #expect(LinkApp.signer("com.apple.TextEdit").contains("anchor apple or"))
        #expect(!LinkApp.signer("test.synthetic").contains("anchor apple or"))
    }
}
