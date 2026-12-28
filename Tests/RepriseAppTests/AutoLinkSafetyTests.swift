import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Synthetic values only. No windows, processes or signatures are read. Files stay in a temporary folder.
@MainActor
struct AutoLinkSafetyTests {
    private final class Handle {}

    private let home = UUID()
    private let other = UUID()
    private let id = "test.synthetic.one"

    private func app(in workspace: UUID) throws -> LinkApp {
        try #require(LinkApp(workspace: workspace, bundleID: id, team: "ABCDE12345",
                               requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    private func withLinks(_ body: (AutoLink) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(AutoLink(store: DurableStore(directory: root)))
    }

    private func commit(_ links: AutoLink, shares: Set<UUID> = [], hadRule: Bool = false) throws
        -> SaveWorkspacePlan.Reason? {
        try links.commit(app(in: home), live: .init(shares: shares, zones: [:]), hadRule: hadRule, differs: false,
                         removed: { _ in false }, ownerName: { _ in "Studio" })
    }

    @Test func aRuleForgottenDuringTheCheckIsNotRecreated() throws {
        try withLinks { (links) throws in
            #expect(try commit(links) == nil)
            #expect(try links.hasRule(for: id.uppercased()))
            #expect(try links.remove(id, owner: home))
            #expect(throws: AutoLinkFailure.forgotten) { try commit(links, hadRule: true) }
            #expect(try links.store.load().isEmpty)
        }
    }

    @Test func aMovedRuleFollowsItsOwnerAndIsNotTakenBack() throws {
        try withLinks { (links) throws in
            #expect(try commit(links) == nil)
            #expect(try links.follow(id, from: home, to: other, live: .init(shares: [], zones: [:])))
            #expect(try links.remove(id, owner: home) == false)
            #expect(try commit(links, hadRule: true) == .claimed("Studio"))
            #expect(try links.rule(for: id, owner: other) != nil)
        }
    }

    @Test func anUnlinkCancelsEveryMatchingSave() {
        let pending = AutoLinkPending<Handle>()
        let first = Handle(), second = Handle(), unrelated = Handle()
        let old = pending.begin(first), sibling = pending.begin(second), kept = pending.begin(unrelated)
        pending.cancel { $0 === first || $0 === second }
        let renewed = pending.begin(first)
        #expect(!pending.finish(first, old))
        #expect(!pending.finish(second, sibling))
        #expect(pending.finish(unrelated, kept))
        #expect(pending.finish(first, renewed))
        #expect(!pending.finish(first, renewed))
    }
}
