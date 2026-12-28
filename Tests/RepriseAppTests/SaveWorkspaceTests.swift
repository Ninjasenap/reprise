import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Synthetic values only. No windows, processes or signatures are read. Files stay in a temporary folder.
@MainActor
struct SaveWorkspaceTests {
    private let home = UUID()
    private let other = UUID()

    private func link(_ id: String, in workspace: UUID, team: String = "ABCDE12345", shares: Set<UUID> = [],
                      zones: [UUID: SharedZone] = [:]) throws -> DurableLink {
        let app = try #require(ResumeApp(workspace: workspace, bundleID: id, team: team,
                                         requirement: "identifier \"\(id)\" and anchor apple generic"))
        return try #require(DurableLink(app: app, shares: shares, zones: zones))
    }

    private func plan(_ existing: [DurableLink], _ captured: [SaveWorkspacePlan.Captured],
                      skipped: [SaveWorkspacePlan.Skipped] = []) -> SaveWorkspacePlan {
        SaveWorkspacePlan(existing: existing, captured: captured, skipped: skipped, workspace: home,
                          ownerName: { $0 == other ? "Studio" : nil })
    }

    private func refusal(owner: UUID? = nil, pinned: Bool = false, reserved: Bool = false,
                         id: String? = "test.synthetic.one", regular: Bool = true, standard: Bool = true,
                         copies: Int = 1) -> SaveWorkspacePlan.Reason? {
        SaveWorkspacePlan.refusal(owner: owner ?? home, active: home, pinned: pinned, reserved: reserved,
                                  bundleID: id, regular: regular, standardLocation: standard, copies: copies)
    }

    @Test func onlyOwnedOrdinaryAppsQualify() {
        #expect(refusal() == nil)
        #expect(refusal(owner: other) == .foreign)
        #expect(refusal(pinned: true) == .pinned)
        #expect(refusal(reserved: true) == .unsupported)
        #expect(refusal(id: nil) == .unsupported)
        #expect(refusal(id: "com.apple.TextEdit") == .unsupported)
        #expect(refusal(id: "com.microsoft.edgemac") == .unsupported)
        #expect(refusal(regular: false) == .unsupported)
        #expect(refusal(standard: false) == .location)
        #expect(refusal(copies: 2) == .duplicate)
        #expect(refusal(copies: 0) == .duplicate)
    }

    @Test func savesEveryAppAndPreservesOtherAndMissingRules() throws {
        let missing = try link("test.synthetic.missing", in: home)
        let foreign = try link("test.synthetic.foreign", in: other)
        let old = try link("test.synthetic.one", in: home, team: "OLDTEAM123")
        let zone = try #require(SharedZone(display: UUID().uuidString, template: .preset(.focus), index: 0))
        let one = try link("test.synthetic.one", in: home, shares: [other], zones: [home: zone, other: zone])
        let two = try link("test.synthetic.two", in: home)

        let result = plan([missing, old, foreign], [.init(name: "One", link: one), .init(name: "Two", link: two)])
        #expect(result.links == [missing, one, foreign, two])
        #expect(result.saved.map(\.name) == ["One", "Two"])
        #expect(result.skipped.isEmpty)
        #expect(result.links[1].shares == [other])
        #expect(result.links[1].zones == [home: zone, other: zone])
    }

    @Test func neverReplacesAnotherOwnersRule() throws {
        let owned = try link("test.synthetic.One", in: other)
        let mine = try link("test.synthetic.one", in: home)
        let result = plan([owned], [.init(name: "One", link: mine)])
        #expect(result.links == [owned])
        #expect(result.saved.isEmpty)
        #expect(result.skipped == [.init(name: "One", reason: .claimed("Studio"))])
        #expect(result.skippedText?.contains("One: Appen är redan sparad för Studio") == true)
    }

    @Test func aRemovedOwnersRuleIsKeptAndExplained() throws {
        let gone = try link("test.synthetic.One", in: UUID())
        let mine = try link("test.synthetic.one", in: home)
        let result = plan([gone], [.init(name: "One", link: mine)])
        #expect(result.links == [gone])
        #expect(result.saved.isEmpty)
        #expect(result.skipped == [.init(name: "One", reason: .removedOwner)])
        #expect(result.skippedText?.contains("Glöm den kopplingen under Sparade fönsterkopplingar") == true)
    }

    @Test func aCompletedSaveLiftsBlocksOnlyForSavedApps() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DurableStore(directory: root)
        let foreign = try link("test.synthetic.foreign", in: other)
        try store.save([foreign], replacing: [])

        let one = try link("test.synthetic.one", in: home)
        let mine = try link("test.synthetic.foreign", in: home)
        let captured: [SaveWorkspacePlan.Captured] = [.init(name: "One", link: one), .init(name: "Two", link: mine)]
        var allowed: [String] = []
        try AppDelegate.commitSaveWorkspace(plan([foreign], captured), existing: [foreign], store: store) {
            allowed.append($0)
        }
        let stored = try store.load()
        #expect(stored == [foreign, one])
        #expect(allowed == ["test.synthetic.one"])

        // Approving an unchanged rule again also lifts the block.
        let unchanged = plan(stored, captured)
        #expect(unchanged.links == stored)
        allowed = []
        try AppDelegate.commitSaveWorkspace(unchanged, existing: stored, store: store) { allowed.append($0) }
        #expect(allowed == ["test.synthetic.one"])

        // A list changed during the review lifts nothing, whether or not a write was needed.
        try store.save([foreign], replacing: stored)
        allowed = []
        #expect(throws: DurableFailure.self) {
            try AppDelegate.commitSaveWorkspace(unchanged, existing: stored, store: store) { allowed.append($0) }
        }
        #expect(throws: DurableFailure.self) {
            try AppDelegate.commitSaveWorkspace(plan([], [captured[0]]), existing: [], store: store) {
                allowed.append($0)
            }
        }
        #expect(allowed.isEmpty)
        #expect(try store.load() == [foreign])
    }

    @Test func refusesEveryCopyOfAnAmbiguousAppAndForeignCaptures() throws {
        let one = try link("test.synthetic.one", in: home)
        let foreign = try link("test.synthetic.two", in: other)
        let result = plan([], [.init(name: "One", link: one), .init(name: "One", link: one),
                               .init(name: "Two", link: foreign)])
        #expect(result.links.isEmpty)
        #expect(result.saved.isEmpty)
        #expect(result.skipped.map(\.reason) == [.ambiguous, .ambiguous, .foreign])
    }

    @Test func approvalDisclosesSharesAndGroupsSkippedApps() throws {
        let one = try link("test.synthetic.one", in: home, shares: [other])
        let result = plan([], [.init(name: "One", link: one)], skipped: [
            .init(name: "Two", reason: .pinned), .init(name: "Three", reason: .signature),
            .init(name: "Four", reason: .pinned), .init(name: "Two", reason: .pinned)
        ])
        let text = result.approvalText(workspaceName: { $0 == other ? "Studio" : nil })
        #expect(text.contains("valda zoners skärm-ID och layout på den här datorn."))
        #expect(text.contains("• One (delas med Studio)"))
        #expect(text.contains("• Two, Four: Fäst på alla arbetsytor"))
        #expect(text.contains("• Three: Appens signatur kunde inte bekräftas"))
        #expect(plan([], []).skippedText == nil)
    }
}
