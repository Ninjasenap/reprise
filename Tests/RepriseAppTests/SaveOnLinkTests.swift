import Foundation
import RepriseCore
import SQLite3
import Testing
@testable import RepriseApp

/// Every explicit link is saved with the sharing the window really has. Synthetic identities and windows in a
/// private temporary folder. No real app, process or window is read.
@MainActor
struct SaveOnLinkTests {
    private final class Window {}

    private let a = UUID(), b = UUID(), c = UUID()
    private let id = "test.synthetic.chat"
    private var known: Set<UUID> { [a, b, c] }

    private func app(in workspace: UUID) throws -> LinkApp {
        try #require(LinkApp(workspace: workspace, bundleID: id, team: "ABCDE12345",
                             requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    private func rule(in workspace: UUID, shares: Set<UUID> = [], zones: [UUID: SharedZone] = [:]) throws -> DurableLink {
        try #require(DurableLink(app: try app(in: workspace), shares: shares, zones: zones))
    }

    private func zone(_ index: Int) throws -> SharedZone {
        try #require(SharedZone(display: "00000000-0000-0000-0000-000000000001",
                                template: .preset(.halves), index: index))
    }

    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func withLinks(_ initial: [DurableLink] = [], _ body: (AutoLink) throws -> Void) throws {
        try withRoot { root in
            let links = AutoLink(store: DurableStore(directory: root))
            if !initial.isEmpty { try links.store.save(initial, replacing: []) }
            try body(links)
        }
    }

    private func commit(_ links: AutoLink, owner: UUID, shares: Set<UUID> = [], zones: [UUID: SharedZone] = [:],
                        differs: Bool = false, removed: Set<UUID> = []) throws -> SaveWorkspacePlan.Reason? {
        let known = known
        return try links.commit(app(in: owner), live: .init(shares: shares, zones: zones), hadRule: false,
                                differs: differs, removed: { removed.contains($0) },
                                ownerName: { known.contains($0) ? "Studio" : nil })
    }

    /// The steps that Desktop runs for a new link, without the signature check in between.
    private func link(_ window: Window, in active: UUID, _ links: AutoLink, _ group: WindowGroup<Window>) throws {
        let found = try #require(try links.adoptable(id, linked: false, known: known, removed: { _ in false }))
        try Desktop.adopt(window, plan: RestoreRules.joining(found, active: active, known: known),
                          owner: found.app.workspace, active: active, group: group)
        let owner = try #require(group.owner(of: window))
        let shares = group.shares(of: window)
        var zones: [UUID: SharedZone] = [:]
        for id in shares.union([owner]) { zones[id] = group.zone(of: window, in: id) }
        #expect(try commit(links, owner: owner, shares: shares, zones: zones) == nil)
    }

    // MARK: Joining a saved rule

    @Test func linkingInAnotherWorkspaceAddsItToTheRuleAndTheWindow() throws {
        let left = try zone(0)
        try withLinks([try rule(in: a, shares: [b], zones: [a: left])]) { (links) throws in
            let window = Window(), older = Window(), group = WindowGroup<Window>()
            group.bind(older, to: c)
            try link(window, in: c, links, group)
            #expect(group.owner(of: window) == a && group.shares(of: window) == [b, c])
            #expect(group.zone(of: window, in: a) == left && group.unowned(window))
            #expect(try links.store.load() == [rule(in: a, shares: [b, c], zones: [a: left])])
            // The window the user just linked comes first here.
            #expect(group.members(in: c).first === window)
            #expect(try Desktop.linkAction(for: window, in: c, group: group) == .leave(owner: a))
        }
    }

    @Test func linkingAReopenedWindowGivesItTheSavedSharing() throws {
        let saved = try rule(in: a, shares: [b], zones: [b: try zone(1)])
        try withLinks([saved]) { (links) throws in
            for active in [a, b] {
                let window = Window(), group = WindowGroup<Window>()
                try link(window, in: active, links, group)
                #expect(group.owner(of: window) == a && group.shares(of: window) == [b])
                #expect(try links.store.load() == [saved])
            }
        }
    }

    @Test func aRuleIsJoinedOnlyWhenItIsUnambiguous() throws {
        try withLinks([try rule(in: a)]) { (links) throws in
            @MainActor func found(linked: Bool = false, known: Set<UUID>, removed: Set<UUID> = []) throws -> DurableLink? {
                try links.adoptable("test.Synthetic.Chat", linked: linked, known: known, removed: { removed.contains($0) })
            }
            #expect(try found(known: known) != nil)
            #expect(try found(linked: true, known: known) == nil)
            #expect(try found(known: [b, c]) == nil)
            #expect(try found(known: known, removed: [a]) == nil)
        }
    }

    @Test func aFailedJoinLeavesNoPartialLink() {
        let window = Window(), group = WindowGroup<Window>()
        #expect(throws: Desktop.Problem.changed) {
            try Desktop.adopt(window, plan: .init(shares: [b], zones: [:]), owner: a, active: c, group: group)
        }
        #expect(group.all.isEmpty)
    }

    // MARK: Which rule is kept

    @Test func aLinkOrShareWithoutARuleCreatesOneWithTheRealOwner() throws {
        try withLinks { (links) throws in
            #expect(try commit(links, owner: a, shares: [b]) == nil)
            #expect(try links.store.load() == [rule(in: a, shares: [b])])
        }
    }

    @Test func onlyARuleWithoutALiveOwnerIsReplaced() throws {
        let gone = UUID()
        try withLinks([try rule(in: gone, shares: [b])]) { (links) throws in
            #expect(try commit(links, owner: c) == nil)
            #expect(try links.store.load() == [rule(in: c)])
        }
        try withLinks([try rule(in: a)]) { (links) throws in
            #expect(try commit(links, owner: c) == .claimed("Studio"))
            #expect(try links.store.load() == [rule(in: a)])
            // An unlink in A that could not reach the disk must not win over the new link.
            #expect(try commit(links, owner: c, removed: [a]) == nil)
            #expect(try links.store.load() == [rule(in: c)])
        }
    }

    @Test func windowsWithDifferentSharingKeepTheFirstRule() throws {
        try withLinks([try rule(in: a, shares: [b])]) { (links) throws in
            #expect(try commit(links, owner: a, differs: true) == .otherWindow)
            #expect(try links.store.load() == [rule(in: a, shares: [b])])
            #expect(try commit(links, owner: a, differs: false) == nil)
            #expect(try links.store.load() == [rule(in: a)])
        }
    }

    @Test func everyReasonIsASentenceThatExplainsItself() {
        #expect(SaveWorkspacePlan.Reason.claimed("Alfa").text.contains("Alfa"))
        #expect(SaveWorkspacePlan.Reason.browser.text.contains("Befintlig Edge-profil"))
        #expect(SaveWorkspacePlan.Reason.otherWindow.text.contains("första sparade kopplingen är kvar"))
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
            LinkApp(workspace: a, bundleID: id, team: team, requirement: requirement)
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

    /// Written with the statements of the first version, not by the store under test.
    @Test func anExistingDatabaseLoadsUnchangedAndAcceptsAnAppleApp() throws {
        try withRoot { (root) throws in
            let folder = root.appendingPathComponent("Durable")
            let file = folder.appendingPathComponent("links.sqlite")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            var handle: OpaquePointer?
            try #require(sqlite3_open(file.path, &handle) == SQLITE_OK)
            let sql = """
                PRAGMA application_id = 1380992076;
                PRAGMA user_version = 1;
                CREATE TABLE links (
                    bundle_id TEXT PRIMARY KEY COLLATE NOCASE NOT NULL,
                    workspace TEXT NOT NULL,
                    team TEXT NOT NULL,
                    requirement TEXT NOT NULL
                ) STRICT;
                CREATE TABLE shares (
                    bundle_id TEXT COLLATE NOCASE NOT NULL,
                    workspace TEXT NOT NULL,
                    PRIMARY KEY(bundle_id, workspace)
                ) STRICT;
                CREATE TABLE zones (
                    bundle_id TEXT COLLATE NOCASE NOT NULL,
                    workspace TEXT NOT NULL,
                    display TEXT NOT NULL,
                    template TEXT NOT NULL,
                    zone INTEGER NOT NULL,
                    PRIMARY KEY(bundle_id, workspace)
                ) STRICT;
                INSERT INTO links VALUES('\(id)', '\(a.uuidString)', 'ABCDE12345', 'identifier "\(id)" and anchor apple generic');
                INSERT INTO shares VALUES('\(id)', '\(b.uuidString)');
                """
            let made = sqlite3_exec(handle, sql, nil, nil, nil)
            sqlite3_close(handle)
            try #require(made == SQLITE_OK)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)

            let before = try Data(contentsOf: file)
            let store = DurableStore(directory: root)
            let old = try rule(in: a, shares: [b])
            #expect(try store.load() == [old])
            #expect(try Data(contentsOf: file) == before)

            let apple = try #require(LinkApp(workspace: c, bundleID: "com.apple.TextEdit", team: "",
                                             requirement: "identifier \"com.apple.TextEdit\" and anchor apple"))
            let added = try #require(DurableLink(app: apple, shares: [], zones: [:]))
            try store.save([old, added], replacing: [old])
            #expect(try DurableStore(directory: root).load() == [added, old])
        }
    }
}
