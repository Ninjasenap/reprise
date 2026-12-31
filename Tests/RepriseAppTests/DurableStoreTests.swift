import Foundation
import RepriseCore
import SQLite3
import Testing
@testable import RepriseApp

struct DurableStoreTests {
    private static let display = "11111111-2222-3333-4444-555555555555"

    private func app(_ id: String = "test.synthetic.one", location: String = "") throws -> LinkApp {
        try #require(LinkApp(bundleID: id, location: location, team: "ABCDE12345",
                               requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    private func link(_ id: String = "test.synthetic.one") throws -> DurableLink {
        let approved = try app(id)
        return try #require(DurableLink(app: approved, workspaces: [UUID()]))
    }

    private func zone(_ template: ZoneTemplate = .preset(.halves), index: Int = 1,
                      display: String = Self.display) throws -> SharedZone {
        try #require(SharedZone(display: display, template: template, index: index))
    }

    /// Three workspaces, two of them with a zone, and one where the app was unlinked.
    private func sharedLink(_ id: String = "test.synthetic.shared") throws -> DurableLink {
        let owner = UUID(), first = UUID(), second = UUID()
        let split = try ZoneTemplate(name: "Test \"å\" 1/2", widths: [40, 60], heights: [[30, 70], [100]])
        let approved = try app(id)
        let quick = try #require(SharedZone(display: Self.display, template: split, index: 2, fixed: true))
        let zones = [owner: try zone(), first: quick]
        return try #require(DurableLink(app: approved, workspaces: [owner, first, second], zones: zones,
                                        excluded: [UUID()]))
    }

    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func database(_ root: URL) -> URL {
        root.appendingPathComponent("Durable").appendingPathComponent("links.sqlite")
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func execute(_ sql: String, in file: URL) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }

    // MARK: Rules

    @Test func zonesAndExclusionsFollowTheWorkspaces() throws {
        let one = UUID(), two = UUID()
        let app = try self.app(), zone = try self.zone()
        #expect(DurableLink(app: app, workspaces: [one, two], zones: [one: zone, two: zone]) != nil)
        #expect(DurableLink(app: app, workspaces: [], excluded: [one]) != nil)
        #expect(DurableLink(app: app, workspaces: []) == nil)
        #expect(DurableLink(app: app, workspaces: [one], excluded: [one]) == nil)
        #expect(DurableLink(app: app, workspaces: [one], zones: [two: zone]) == nil)
        #expect(DurableLink(app: app, workspaces: [one], zones: [two: zone], excluded: [two]) == nil)

        let most = Set((0..<DurableLink.maximumWorkspaces).map { _ in UUID() })
        #expect(DurableLink(app: app, workspaces: most) != nil)
        #expect(DurableLink(app: app, workspaces: most, excluded: [UUID()]) == nil)
    }

    @Test(arguments: ["D", "aaaaaaaa-2222-3333-4444-555555555555", "/Users/test"])
    func displayMustBeACanonicalKey(_ display: String) throws {
        let share = UUID()
        let approved = try app(), placement = try zone(display: display)
        #expect(DurableLink(app: approved, workspaces: [share], zones: [share: placement]) == nil)
    }

    // MARK: Storage

    @Test func linksSurviveInPrivateStorage() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            #expect(try store.load().isEmpty)
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Durable").path))

            let plain = try link(), shared = try sharedLink()
            try store.save([shared, plain], replacing: [])
            #expect(try DurableStore(directory: root).load() == [plain, shared])
            #expect(try mode(root.appendingPathComponent("Durable")) == 0o700)
            #expect(try mode(database(root)) == 0o600)

            // The expected order is not significant, and removal clears places and zones.
            try store.save([plain], replacing: [shared, plain])
            #expect(try store.load() == [plain])
            try store.save([], replacing: [plain])
            #expect(try store.load().isEmpty)
        }
    }

    /// An app that is signed ad hoc has no team, and a requirement that names only its identifier.
    @Test func aLocalIdentityIsSavedAndReadBack() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let local = try #require(LinkApp.local("test.synthetic.local")), workspace = UUID()
            let saved = try #require(DurableLink(app: local, workspaces: [workspace], zones: [workspace: try zone()]))
            let plain = try link()
            try store.save([plain, saved], replacing: [])
            #expect(try DurableStore(directory: root).load() == [saved, plain])
            #expect(try store.load().first?.app.isLocal == true)
            // The same row with a team is a strict identity, and the list still loads.
            try execute("UPDATE apps SET team = 'ABCDE12345' WHERE bundle_id = 'test.synthetic.local'", in: database(root))
            #expect(try store.load().first?.app.isLocal == false)
        }
    }

    @Test func installationsKeepIndependentZonesAndExclusions() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let shared = UUID(), extra = UUID()
            let system = try app(location: "/Applications/Synthetic.app")
            let personal = try app(location: "~/Applications/Synthetic.app")
            let first = try #require(DurableLink(app: system, workspaces: [shared, extra],
                                                 zones: [shared: try zone(index: 0)]))
            let second = try #require(DurableLink(app: personal, workspaces: [shared],
                                                  zones: [shared: try zone()], excluded: [extra]))
            try store.save([second, first], replacing: [])
            #expect(try DurableStore(directory: root).load() == [first, second])

            let updated = try #require(DurableLink(app: system, workspaces: [extra]))
            try store.save([updated, second], replacing: [second, first])
            #expect(try store.load() == [updated, second])
            try store.save([second], replacing: [updated, second])
            #expect(try store.load() == [second])
        }
    }

    @Test func duplicateAppKeysIgnoreCaseInBothFields() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let first = try #require(DurableLink(app: try app(location: "~/Applications/Synthetic.app"),
                                                 workspaces: [UUID()]))
            let alias = try app("Test.Synthetic.ONE", location: "~/Applications/synthetic.app")
            let second = try #require(DurableLink(app: alias, workspaces: [UUID()]))
            try store.save([first], replacing: [])
            #expect(throws: DurableFailure.invalid) { try store.save([first, second], replacing: [first]) }
            #expect(try store.load() == [first])
        }
    }

    @Test func aStaleListNeverReplacesNewerLinks() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let first = try link(), second = try link("test.synthetic.two")
            #expect(throws: DurableFailure.conflict) { try store.save([second], replacing: [first]) }
            #expect(try store.load().isEmpty)
            try store.save([first], replacing: [])
            #expect(throws: DurableFailure.conflict) { try store.save([second], replacing: []) }
            #expect(try store.load() == [first])
        }
    }

    @Test func duplicatesAndExcessLinksAreRefused() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let original = try link("test.synthetic.app")
            try store.save([original], replacing: [])
            let other = try link("Test.Synthetic.APP")
            #expect(throws: DurableFailure.invalid) { try store.save([original, other], replacing: [original]) }
            let many = try (0...DurableStore.maximumLinks).map { try link("test.synthetic.n\($0)") }
            #expect(throws: DurableFailure.limit) { try store.save(many, replacing: [original]) }
            #expect(try store.load() == [original])
            let most = Array(many.dropLast())
            try store.save(most, replacing: [original])
            #expect(try store.load().count == DurableStore.maximumLinks)
        }
    }

    @Test func anInterruptedFirstSaveCanBeRepeated() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let files = FileManager.default
            try files.createDirectory(at: root.appendingPathComponent("Durable"), withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            #expect(files.createFile(atPath: database(root).path, contents: Data(),
                                     attributes: [.posixPermissions: 0o600]))
            #expect(try store.load().isEmpty)
            let saved = try link()
            try store.save([saved], replacing: [])
            #expect(try store.load() == [saved])
        }
    }

    @Test(arguments: [
        "UPDATE zones SET display = 'unknown'",
        "UPDATE zones SET zone = 99",
        "UPDATE zones SET template = '{}'",
        "UPDATE zones SET fixed = 2",
        "UPDATE places SET workspace = 'unknown' WHERE bundle_id = 'test.synthetic.one'",
        "UPDATE places SET linked = 2",
        "UPDATE apps SET bundle_id = 'test.' WHERE bundle_id = 'test.synthetic.one'",
        "UPDATE apps SET team = '' WHERE bundle_id = 'test.synthetic.one'",
        "UPDATE apps SET team = '', requirement = 'identifier \"test.synthetic.other\"' WHERE bundle_id = 'test.synthetic.one'",
        "UPDATE apps SET team = '', requirement = 'identifier \"test.synthetic.one\" or anchor apple' WHERE bundle_id = 'test.synthetic.one'",
        """
        UPDATE apps SET location = '/Users/other/Applications/Synthetic.app';
        UPDATE places SET location = '/Users/other/Applications/Synthetic.app';
        UPDATE zones SET location = '/Users/other/Applications/Synthetic.app';
        """,
        """
        UPDATE apps SET location = '~/Downloads/Synthetic.app';
        UPDATE places SET location = '~/Downloads/Synthetic.app';
        UPDATE zones SET location = '~/Downloads/Synthetic.app';
        """,
        "DELETE FROM places",
        "DELETE FROM apps",
        "PRAGMA user_version = 1",
        "PRAGMA user_version = 2",
        "PRAGMA user_version = 4",
        "CREATE TABLE extra (value TEXT)"
    ])
    func alteredContentIsRefusedAsAWhole(_ sql: String) throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let links = [try link(), try sharedLink()]
            try store.save(links, replacing: [])
            try execute(sql, in: database(root))
            #expect(throws: DurableFailure.storage) { try store.load() }
            #expect(throws: DurableFailure.storage) { try store.save([], replacing: links) }
        }
    }

    @Test func oversizedSaveFailsBeforeCommitAndKeepsExistingDatabaseReadable() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let initial = [try link()]
            try store.save(initial, replacing: [])

            let longLocation = "/Applications/" + String(repeating: "Nested/", count: 110) + "Synthetic.app"
            let workspaces = Set((0..<8).map { _ in UUID() })
            let padded = (0..<240).map { index -> DurableLink in
                let bundleID = "test.synthetic.bulk.\(index)"
                let entry = LinkApp(bundleID: bundleID, location: longLocation, team: "ABCDE12345",
                                    requirement: "identifier \"\(bundleID)\" and anchor apple generic")!
                return DurableLink(app: entry, workspaces: workspaces)!
            }
            #expect(throws: DurableFailure.storage) { try store.save(padded, replacing: initial) }
            #expect(try DurableStore(directory: root).load() == initial)
        }
    }

    @Test func aNewerDatabaseCannotBeOverwrittenOrSetAside() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let original = try link()
            try store.save([original], replacing: [])
            try execute("PRAGMA user_version = 4", in: database(root))
            let before = try Data(contentsOf: database(root))
            #expect(store.problem() == .newer)
            #expect(throws: DurableFailure.storage) { try store.save([], replacing: [original]) }
            #expect(throws: DurableFailure.conflict) { _ = try store.setAside() }
            #expect(try Data(contentsOf: database(root)) == before)
        }
    }

    @Test func unreadableDatabaseIsNeverReplaced() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            try store.save([], replacing: [])
            let bytes = Data("not a database".utf8)
            let handle = try FileHandle(forWritingTo: database(root))
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: bytes)
            try handle.close()
            #expect(throws: DurableFailure.storage) { try store.load() }
            #expect(throws: DurableFailure.storage) { try store.save([], replacing: []) }
            #expect(try Data(contentsOf: database(root)) == bytes)
        }
    }

    @Test func symlinksAndSharedPermissionsAreRefused() throws {
        try withRoot { root in
            let files = FileManager.default
            let store = DurableStore(directory: root)
            let original = try link()
            try store.save([original], replacing: [])

            let folder = root.appendingPathComponent("Durable"), file = database(root)
            for (url, open, closed) in [(folder, 0o755, 0o700), (file, 0o644, 0o600)] {
                try files.setAttributes([.posixPermissions: open], ofItemAtPath: url.path)
                #expect(throws: DurableFailure.storage) { try store.load() }
                try files.setAttributes([.posixPermissions: closed], ofItemAtPath: url.path)
            }
            #expect(try store.load() == [original])

            let moved = root.appendingPathComponent("moved.sqlite")
            try files.moveItem(at: file, to: moved)
            try files.createSymbolicLink(at: file, withDestinationURL: moved)
            #expect(throws: DurableFailure.storage) { try store.load() }
            #expect(throws: DurableFailure.storage) { try store.save([], replacing: [original]) }
        }
    }

    private func createEmptyDatabase(_ root: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: root.appendingPathComponent("Durable"), withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        #expect(files.createFile(atPath: database(root).path, contents: Data(), attributes: [.posixPermissions: 0o600]))
    }

    // MARK: Version 2

    func writeVersionTwo(_ root: URL, linked: UUID, excluded: UUID) throws -> DurableLink {
        try createEmptyDatabase(root)
        let id = "test.synthetic.one"
        let template = String(decoding: try JSONEncoder().encode(ZoneTemplate.preset(.halves)), as: UTF8.self)
        try execute("""
            PRAGMA application_id = 1380992076;
            PRAGMA user_version = 2;
            CREATE TABLE apps (
                bundle_id TEXT PRIMARY KEY COLLATE NOCASE NOT NULL,
                team TEXT NOT NULL,
                requirement TEXT NOT NULL
            ) STRICT;
            CREATE TABLE places (
                bundle_id TEXT COLLATE NOCASE NOT NULL,
                workspace TEXT NOT NULL,
                linked INTEGER NOT NULL,
                PRIMARY KEY(bundle_id, workspace)
            ) STRICT;
            CREATE TABLE zones (
                bundle_id TEXT COLLATE NOCASE NOT NULL,
                workspace TEXT NOT NULL,
                display TEXT NOT NULL,
                template TEXT NOT NULL,
                zone INTEGER NOT NULL,
                fixed INTEGER NOT NULL,
                PRIMARY KEY(bundle_id, workspace)
            ) STRICT;
            INSERT INTO apps VALUES('\(id)', 'ABCDE12345', 'identifier "\(id)" and anchor apple generic');
            INSERT INTO places VALUES('\(id)', '\(linked.uuidString)', 1);
            INSERT INTO places VALUES('\(id)', '\(excluded.uuidString)', 0);
            INSERT INTO zones VALUES('\(id)', '\(linked.uuidString)', '\(Self.display)', '\(template)', 1, 1);
            """, in: database(root))

        let fixed = try #require(SharedZone(display: Self.display, template: .preset(.halves), index: 1, fixed: true))
        return try #require(DurableLink(app: try app(), workspaces: [linked],
                                           zones: [linked: fixed], excluded: [excluded]))
    }

    @Test func versionTwoKeepsLegacyLocationsAndAnUnchangedBackup() throws {
        try withRoot { root in
            let linked = UUID()
            let old = try writeVersionTwo(root, linked: linked, excluded: UUID())
            let store = DurableStore(directory: root)
            let copy = store.location.appendingPathComponent(DurableStore.backupV2)
            let before = try Data(contentsOf: database(root))
            #expect(try store.load() == [old])
            #expect(throws: DurableFailure.conflict) { try store.save([], replacing: []) }
            #expect(try Data(contentsOf: database(root)) == before)
            #expect(!FileManager.default.fileExists(atPath: copy.path))

            let added = try #require(DurableLink(app: try app(location: "~/Applications/Synthetic.app"),
                                                 workspaces: [linked]))
            try store.save([old, added], replacing: [old])
            let loaded = try DurableStore(directory: root).load()
            #expect(loaded == [old, added])
            #expect(loaded.first?.app.location == "")
            #expect(try Data(contentsOf: copy) == before)
            #expect(try mode(copy) == 0o600)
            try store.save([old], replacing: loaded)
            #expect(try Data(contentsOf: copy) == before)
        }
    }

    // MARK: Version 1

    /// Written with the statements of version 1, not by the store under test.
    private func writeOld(_ root: URL, _ rows: String) throws {
        try createEmptyDatabase(root)
        try execute("""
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
            """ + rows, in: database(root))
    }

    private func backup(_ root: URL) -> URL { database(root).deletingLastPathComponent().appendingPathComponent("links-v1.sqlite") }

    @Test func versionOneBecomesEqualWorkspacesAndLeavesACopy() throws {
        try withRoot { root in
            let owner = UUID(), share = UUID(), id = "test.synthetic.one"
            let template = String(decoding: try JSONEncoder().encode(ZoneTemplate.preset(.halves)), as: UTF8.self)
            try writeOld(root, """
                INSERT INTO links VALUES('\(id)', '\(owner.uuidString)', 'ABCDE12345', 'identifier "\(id)" and anchor apple generic');
                INSERT INTO shares VALUES('\(id)', '\(share.uuidString)');
                INSERT INTO zones VALUES('\(id)', '\(share.uuidString)', '\(Self.display)', '\(template)', 1);
                """)
            let before = try Data(contentsOf: database(root))
            let store = DurableStore(directory: root)
            let old = try #require(DurableLink(app: try app(), workspaces: [owner, share], zones: [share: try zone()]))
            #expect(try store.load() == [old])
            // Reading changes nothing.
            #expect(try Data(contentsOf: database(root)) == before)
            #expect(!FileManager.default.fileExists(atPath: backup(root).path))

            // A stale list must not migrate either.
            #expect(throws: DurableFailure.conflict) { try store.save([], replacing: []) }
            #expect(try Data(contentsOf: database(root)) == before)

            let added = try link("test.synthetic.two")
            try store.save([old, added], replacing: [old])
            #expect(try DurableStore(directory: root).load() == [old, added])
            #expect(try Data(contentsOf: backup(root)) == before)
            #expect(try mode(backup(root)) == 0o600)

            // Later saves keep the copy.
            try store.save([], replacing: [old, added])
            #expect(try store.load().isEmpty)
            #expect(try Data(contentsOf: backup(root)) == before)
        }
    }

    @Test func anOldWorkspaceThatIsBothOwnerAndShareIsRefused() throws {
        try withRoot { root in
            let owner = UUID(), id = "test.synthetic.one"
            try writeOld(root, """
                INSERT INTO links VALUES('\(id)', '\(owner.uuidString)', 'ABCDE12345', 'identifier "\(id)" and anchor apple generic');
                INSERT INTO shares VALUES('\(id)', '\(owner.uuidString)');
                """)
            #expect(throws: DurableFailure.storage) { try DurableStore(directory: root).load() }
        }
    }
}
