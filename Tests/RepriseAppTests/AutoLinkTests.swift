import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Synthetic identities in a private temporary folder. No window, process or signature is read.
@MainActor
struct AutoLinkTests {
    private final class Window {}

    private let a = UUID(), b = UUID(), c = UUID()
    private let id = "test.synthetic.one"
    private let none = RestoreRules.Plan(shares: [], zones: [:])

    private func app(_ id: String = "test.synthetic.one", in workspace: UUID) throws -> ResumeApp {
        try #require(ResumeApp(workspace: workspace, bundleID: id, team: "ABCDE12345",
                               requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    private func link(_ id: String = "test.synthetic.one", in workspace: UUID,
                      _ plan: RestoreRules.Plan? = nil) throws -> DurableLink {
        try #require(DurableLink(app: try app(id, in: workspace), shares: plan?.shares ?? [], zones: plan?.zones ?? [:]))
    }

    private func shared(with target: UUID, zoneIn owner: UUID) throws -> RestoreRules.Plan {
        let zone = try #require(SharedZone(display: "00000000-0000-0000-0000-000000000001",
                                           template: .preset(.halves), index: 1))
        return .init(shares: [target], zones: [owner: zone])
    }

    private func withLinks(_ initial: [DurableLink] = [], _ body: (AutoLink, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let links = AutoLink(store: DurableStore(directory: root))
        if !initial.isEmpty { try links.store.save(initial, replacing: []) }
        try body(links, root)
    }

    @Test func aCommittedLinkIsReadBackByANewStore() throws {
        try withLinks { (links, root) throws in
            #expect(try links.commit(app(in: a), name: "One", live: none, hadRule: false, inherit: true, ownerName: { _ in nil }) == nil)
            #expect(try DurableStore(directory: root).load() == [link(in: a)])
        }
    }

    @Test func anotherOwnersRuleIsNeverReplacedUpdatedOrRemoved() throws {
        let other = try link("test.Synthetic.One", in: b)
        try withLinks([other]) { (links, _) throws in
            #expect(try links.refusal(for: id, owner: a, ownerName: { _ in "Studio" }) == .claimed("Studio"))
            #expect(try links.refusal(for: id, owner: a, ownerName: { _ in nil }) == .removedOwner)
            #expect(try links.refusal(for: id, owner: b, ownerName: { _ in "Studio" }) == nil)
            #expect(try links.commit(app(in: a), name: "One", live: none, hadRule: false, inherit: true, ownerName: { _ in "Studio" })
                == .claimed("Studio"))
            #expect(try !links.follow(id, from: a, to: c, live: none))
            #expect(try !links.remove(id, owner: a))
            #expect(try links.store.load() == [other])
        }
    }

    @Test func linkingAgainKeepsSavedSharingUnlessTheWindowIsShared() throws {
        let old = try shared(with: b, zoneIn: a), new = try shared(with: c, zoneIn: a)
        try withLinks([try link(in: a, old)]) { (links, _) throws in
            #expect(try links.commit(app(in: a), name: "One", live: none, hadRule: false, inherit: true, ownerName: { _ in nil }) == nil)
            #expect(try links.store.load() == [link(in: a, old)])
            #expect(try links.commit(app(in: a), name: "One", live: new, hadRule: false, inherit: true, ownerName: { _ in nil }) == nil)
            #expect(try links.store.load() == [link(in: a, new)])
        }
    }

    @Test func sharingZonesAndMovesFollowOnlyAnExistingRule() throws {
        let other = try link("test.synthetic.two", in: a)
        let plan = try shared(with: b, zoneIn: a)
        try withLinks([try link(in: a), other]) { (links, _) throws in
            #expect(try links.follow("test.Synthetic.One", from: a, to: a, live: plan))
            #expect(try links.store.load() == [link(in: a, plan), other])
            #expect(try links.follow(id, from: a, to: a, live: none))
            #expect(try links.follow(id, from: a, to: c, live: none))
            #expect(try links.store.load() == [link(in: c), other])
            #expect(try !links.follow("test.synthetic.three", from: a, to: c, live: none))
            #expect(try links.store.load() == [link(in: c), other])
        }
    }

    @Test func anExplicitUnlinkRemovesOnlyTheMatchingRule() throws {
        let other = try link("test.synthetic.two", in: a)
        try withLinks([try link(in: a), other]) { (links, _) throws in
            #expect(try links.remove("test.Synthetic.One", owner: a))
            #expect(try links.store.load() == [other])
            #expect(try !links.remove(id, owner: a))
        }
    }

    @Test func closingAWindowLeavesTheRuleOnDisk() throws {
        try withLinks([try link(in: a)]) { (links, _) throws in
            let window = Window(), group = WindowGroup<Window>()
            group.bind(window, to: a)
            group.pruneClosed { _ in true }
            #expect(group.all.isEmpty)
            #expect(try links.store.load() == [link(in: a)])
        }
    }

    @Test func anUnreadableStoreThrowsInsteadOfReportingSuccess() throws {
        try withLinks([try link(in: a)]) { (links, root) throws in
            let file = root.appendingPathComponent(DurableStore.folder).appendingPathComponent(DurableStore.database)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            #expect(throws: DurableFailure.storage) {
                try links.commit(app(in: a), name: "One", live: none, hadRule: false, inherit: true, ownerName: { _ in nil })
            }
            #expect(throws: DurableFailure.storage) { try links.remove(id, owner: a) }
            #expect(throws: DurableFailure.storage) { try links.follow(id, from: a, to: b, live: none) }
        }
    }

    @Test func unlinkingCancelsOnlyItsOwnPendingSave() {
        let pending = AutoLinkPending<Window>()
        let first = Window(), second = Window()
        let old = pending.begin(first), other = pending.begin(second)
        pending.cancel { $0 === first }
        #expect(!pending.finish(first, old))
        let new = pending.begin(first)
        #expect(!pending.finish(first, old))
        #expect(pending.finish(first, new))
        #expect(!pending.finish(first, new))
        #expect(pending.finish(second, other))
    }
}
