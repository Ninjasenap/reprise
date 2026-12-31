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
    private var known: Set<UUID> { [a, b, c] }

    private func app(_ id: String = "test.synthetic.one", location: String = "") throws -> LinkApp {
        try #require(LinkApp(bundleID: id, location: location, team: "ABCDE12345",
                             requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    private func link(_ workspaces: Set<UUID>, zones: [UUID: SharedZone] = [:], excluded: Set<UUID> = [],
                      id: String = "test.synthetic.one") throws -> DurableLink {
        try #require(DurableLink(app: try app(id), workspaces: workspaces, zones: zones, excluded: excluded))
    }

    private func zone(_ index: Int) throws -> SharedZone {
        try #require(SharedZone(display: "00000000-0000-0000-0000-000000000001",
                                template: .preset(.halves), index: index))
    }

    private func commit(_ links: AutoLink, _ workspaces: Set<UUID>, zones: [UUID: SharedZone] = [:],
                        placed: Set<UUID> = [], removed: Set<UUID> = [], hadRule: Bool = false) throws {
        try links.commit(app(), live: .init(workspaces: workspaces, zones: zones), placed: placed, removed: removed,
                         hadRule: hadRule, known: known)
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

    @Test func aSavedLinkIsReadBackByANewStore() throws {
        try withLinks { (links, root) throws in
            try commit(links, [a, b], zones: [b: zone(1)])
            #expect(try DurableStore(directory: root).load() == [link([a, b], zones: [b: zone(1)])])
        }
    }

    @Test func installationsWithOneIdentifierKeepIndependentLinks() throws {
        let first = try app(location: "/Applications/One.app")
        let second = try app(location: "~/Applications/One.app")
        try withLinks { (links, _) throws in
            try links.commit(first, live: .init(workspaces: [a, b], zones: [:]), removed: [], hadRule: false, known: known)
            try links.commit(second, live: .init(workspaces: [a], zones: [a: zone(1)]), removed: [],
                             hadRule: false, known: known)
            #expect(try links.rule(for: .legacy(id)) == nil)
            #expect(try links.setZone(zone(0), for: first.appKey, in: a))
            #expect(try links.rule(for: first.appKey)?.zones == [a: zone(0)])
            #expect(try links.remove(first.appKey, from: a, excluding: true))
            #expect(try links.rule(for: first.appKey) == DurableLink(app: first, workspaces: [b], excluded: [a]))
            #expect(try links.rule(for: second.appKey) == DurableLink(app: second, workspaces: [a], zones: [a: zone(1)]))
        }
    }

    @Test func legacyFallbackRequiresOptInAndYieldsToAnExactMatch() throws {
        let bound = try app(location: "/Applications/One.app")
        let legacy = try link([a, b])
        try withLinks([legacy]) { (links, _) throws in
            #expect(try links.rule(for: bound.appKey) == nil)
            #expect(try !links.setZone(zone(0), for: bound.appKey, in: a))
            #expect(try !links.remove(bound.appKey, from: b, excluding: true))
            #expect(try links.rule(for: bound.appKey, legacyFallback: true) == legacy)
            #expect(try links.setZone(zone(0), for: bound.appKey, in: a, legacyFallback: true))
            #expect(try links.remove(bound.appKey, from: b, excluding: true, legacyFallback: true))
            try links.commit(bound, live: .init(workspaces: [c], zones: [:]), removed: [], hadRule: false, known: known)
            #expect(try links.rule(for: bound.appKey, legacyFallback: true)?.workspaces == [c])
            #expect(try links.rule(for: .legacy(id)) == link([a], zones: [a: zone(0)], excluded: [b]))
        }
    }

    @Test(arguments: [true, false])
    func versionTwoLinkIsAbsorbedOnlyWhenRequested(_ absorb: Bool) throws {
        let bound = try app(location: "/Applications/One.app")
        try withLinks { (links, root) throws in
            let legacy = try DurableStoreTests().writeVersionTwo(root, linked: a, excluded: c)
            try links.commit(bound, live: .init(workspaces: [b], zones: [:]), removed: [], hadRule: absorb,
                             known: known, absorbLegacy: absorb)
            if absorb {
                let upgraded = try #require(DurableLink(app: bound, workspaces: [a, b], zones: legacy.zones, excluded: [c]))
                #expect(try links.store.load() == [upgraded])
            } else {
                let second = try app(location: "~/Applications/One.app")
                try links.commit(second, live: .init(workspaces: [c], zones: [:]), removed: [],
                                 hadRule: false, known: known, absorbLegacy: false)
                #expect(try links.rule(for: .legacy(id)) == legacy)
                #expect(try links.rule(for: bound.appKey) == DurableLink(app: bound, workspaces: [b]))
                #expect(try links.rule(for: second.appKey) == DurableLink(app: second, workspaces: [c]))
            }
        }
    }

    @Test func localBuildCannotAbsorbAStrictLegacyLink() throws {
        let local = try #require(LinkApp.local(id, location: "/Applications/One.app"))
        try withLinks { (links, root) throws in
            let strict = try DurableStoreTests().writeVersionTwo(root, linked: a, excluded: c)
            #expect(throws: ResumeFailure.identity) {
                try links.commit(local, live: .init(workspaces: [b], zones: [:]), removed: [], hadRule: true,
                                 known: known, absorbLegacy: true)
            }
            #expect(try links.store.load() == [strict])
        }
    }

    /// Two windows of one app on different workspaces used to be a conflict.
    @Test func severalWindowsAreSavedAsTheUnion() throws {
        let other = try link([a], id: "test.synthetic.two")
        try withLinks([other]) { (links, _) throws in
            try commit(links, [a], zones: [a: zone(0)])
            try commit(links, [b], zones: [b: zone(1)], hadRule: true)
            let expected = try link([a, b], zones: [a: zone(0), b: zone(1)])
            #expect(try links.store.load() == [expected, other])
            // The latest placement in a workspace counts. A window without a zone keeps the saved one.
            try commit(links, [a], zones: [a: zone(1)], placed: [a], hadRule: true)
            try commit(links, [b], hadRule: true)
            #expect(try links.rule(for: .legacy(id))?.zones == [a: zone(1), b: zone(1)])
        }
    }

    @Test func unlinkingRemovesOneWorkspaceAndStaysThatWay() throws {
        try withLinks([try link([a, b], zones: [a: zone(0), b: zone(1)])]) { (links, _) throws in
            #expect(try links.remove(.legacy("test.Synthetic.One"), from: a, excluding: true))
            #expect(try links.store.load() == [link([b], zones: [b: zone(1)], excluded: [a])])
            // Another window of the app elsewhere does not bring it back.
            try commit(links, [c], hadRule: true)
            #expect(try links.store.load() == [link([b, c], zones: [b: zone(1)], excluded: [a])])
            // Only a link in the same workspace does.
            try commit(links, [a], hadRule: true)
            #expect(try links.store.load() == [link([a, b, c], zones: [b: zone(1)])])
        }
    }

    @Test func theLastUnlinkIsRememberedWithoutAnyLink() throws {
        try withLinks([try link([a])]) { (links, root) throws in
            #expect(try links.remove(.legacy(id), from: a, excluding: true))
            #expect(try DurableStore(directory: root).load() == [link([], excluded: [a])])
            #expect(try !links.remove(.legacy(id), from: a, excluding: false))
            #expect(try links.store.load().isEmpty)
        }
    }

    @Test func anUnlinkDuringTheCheckIsSavedToo() throws {
        try withLinks { (links, _) throws in
            try commit(links, [], removed: [a])
            #expect(try links.store.load() == [link([], excluded: [a])])
            try commit(links, [b], removed: [a], hadRule: true)
            #expect(try links.store.load() == [link([b], excluded: [a])])
        }
    }

    @Test func aLinkForgottenDuringTheCheckIsNotRecreated() throws {
        try withLinks([try link([a])]) { (links, _) throws in
            #expect(try links.rule(for: .legacy(id.uppercased())) != nil)
            try links.remove(.legacy(id), from: a, excluding: false)
            #expect(throws: AutoLinkFailure.forgotten) { try commit(links, [a], hadRule: true) }
            #expect(try links.store.load().isEmpty)
        }
    }

    @Test func removedWorkspacesDisappearWithTheNextSave() throws {
        let gone = UUID()
        try withLinks([try link([a, gone], zones: [gone: zone(0)])]) { (links, _) throws in
            try commit(links, [b], hadRule: true)
            #expect(try links.store.load() == [link([a, b])])
        }
    }

    @Test func aZoneIsSavedOnlyWhereTheAppIsLinked() throws {
        try withLinks([try link([a])]) { (links, _) throws in
            #expect(try links.setZone(zone(1), for: .legacy(id), in: a))
            #expect(try !links.setZone(zone(1), for: .legacy(id), in: b))
            #expect(try !links.setZone(zone(1), for: .legacy("test.synthetic.two"), in: a))
            #expect(try links.store.load() == [link([a], zones: [a: zone(1)])])
            #expect(try links.setZone(nil, for: .legacy(id), in: a))
            #expect(try links.store.load() == [link([a])])
        }
    }

    @Test func closingAWindowLeavesTheLinkOnDisk() throws {
        try withLinks([try link([a])]) { (links, _) throws in
            let window = Window(), group = WindowGroup<Window>()
            group.bind(window, to: a)
            group.pruneClosed { _ in true }
            #expect(group.all.isEmpty)
            #expect(try links.store.load() == [link([a])])
        }
    }

    @Test func anUnreadableStoreThrowsInsteadOfReportingSuccess() throws {
        try withLinks([try link([a])]) { (links, root) throws in
            let file = root.appendingPathComponent(DurableStore.folder).appendingPathComponent(DurableStore.database)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            #expect(throws: DurableFailure.storage) { try commit(links, [a]) }
            #expect(throws: DurableFailure.storage) { try links.remove(.legacy(id), from: a, excluding: true) }
            #expect(throws: DurableFailure.storage) { try links.setZone(nil, for: .legacy(id), in: a) }
        }
    }

    @Test func onlyTheLatestSaveForAWindowCounts() {
        let pending = AutoLinkPending<Window>()
        let first = Window(), second = Window()
        let old = pending.begin(first), other = pending.begin(second)
        let new = pending.begin(first)
        #expect(pending.contains(first) && !pending.finish(first, old))
        #expect(pending.finish(first, new))
        #expect(!pending.finish(first, new) && !pending.contains(first))
        #expect(pending.finish(second, other))
    }

    /// Bringing an older window forward links it here. It must not take its old zone elsewhere along.
    @Test func linkingAWindowNeverChangesAZoneThatNobodyHasChosen() throws {
        try withLinks([try link([a], zones: [a: zone(1)])]) { (links, _) throws in
            try commit(links, [a, b], zones: [a: zone(0), b: zone(0)], hadRule: true)
            #expect(try links.rule(for: .legacy(id))?.zones == [a: zone(1), b: zone(0)])
            try commit(links, [a, b], zones: [a: zone(0), b: zone(1)], placed: [b], hadRule: true)
            #expect(try links.rule(for: .legacy(id))?.zones == [a: zone(1), b: zone(1)])
            // A zone that the user has taken away while the save was pending.
            try commit(links, [a, b], zones: [a: zone(0)], placed: [b], hadRule: true)
            #expect(try links.rule(for: .legacy(id))?.zones == [a: zone(1)])
        }
    }

    @Test func aZoneChosenDuringTheCheckIsRememberedByTheSaveThatCounts() {
        let pending = AutoLinkPending<Window>(), window = Window()
        pending.place(window, in: a)
        #expect(pending.placed(window).isEmpty)
        _ = pending.begin(window, placed: [a])
        pending.place(window, in: b)
        let latest = pending.begin(window)
        #expect(pending.placed(window) == [a, b])
        #expect(pending.finish(window, latest) && pending.placed(window).isEmpty)
    }
}
