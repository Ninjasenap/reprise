import Foundation
import RepriseCore
import SQLite3
import Testing
@testable import RepriseApp

struct DurableStoreTests {
    private static let display = "11111111-2222-3333-4444-555555555555"

    private func app(_ id: String = "test.synthetic.one", workspace: UUID = UUID()) throws -> LinkApp {
        try #require(LinkApp(workspace: workspace, bundleID: id, team: "ABCDE12345",
                               requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    private func link(_ id: String = "test.synthetic.one") throws -> DurableLink {
        let approved = try app(id)
        return try #require(DurableLink(app: approved, shares: [], zones: [:]))
    }

    private func zone(_ template: ZoneTemplate = .preset(.halves), index: Int = 1,
                      display: String = Self.display) throws -> SharedZone {
        try #require(SharedZone(display: display, template: template, index: index))
    }

    /// A link shared with two workspaces, with a different zone for the owner and one share.
    private func sharedLink(_ id: String = "test.synthetic.shared") throws -> DurableLink {
        let owner = UUID(), first = UUID(), second = UUID()
        let split = try ZoneTemplate(name: "Test \"å\" 1/2", widths: [40, 60], heights: [[30, 70], [100]])
        let approved = try app(id, workspace: owner)
        let zones = [owner: try zone(), first: try zone(split, index: 2)]
        return try #require(DurableLink(app: approved, shares: [first, second], zones: zones))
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

    @Test func sharesAndZonesFollowTheOwner() throws {
        let owner = UUID(), share = UUID()
        let app = try self.app(workspace: owner), zone = try self.zone()
        #expect(DurableLink(app: app, shares: [share], zones: [owner: zone, share: zone]) != nil)
        #expect(DurableLink(app: app, shares: [owner], zones: [:]) == nil)
        #expect(DurableLink(app: app, shares: [], zones: [owner: zone]) == nil)
        #expect(DurableLink(app: app, shares: [share], zones: [UUID(): zone]) == nil)

        let most = Set((1..<ProjectBook.maximumProjects).map { _ in UUID() })
        #expect(DurableLink(app: app, shares: most, zones: [:]) != nil)
        #expect(DurableLink(app: app, shares: most.union([UUID()]), zones: [:]) == nil)
    }

    @Test(arguments: ["D", "aaaaaaaa-2222-3333-4444-555555555555", "/Users/test"])
    func displayMustBeACanonicalKey(_ display: String) throws {
        let share = UUID()
        let approved = try app(), placement = try zone(display: display)
        #expect(DurableLink(app: approved, shares: [share], zones: [share: placement]) == nil)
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

            // The expected order is not significant, and removal clears shares and zones.
            try store.save([plain], replacing: [shared, plain])
            #expect(try store.load() == [plain])
            try store.save([], replacing: [plain])
            #expect(try store.load().isEmpty)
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
        "UPDATE links SET workspace = 'unknown'",
        "UPDATE links SET bundle_id = 'com.microsoft.edgemac' WHERE bundle_id = 'test.synthetic.one'",
        "DELETE FROM shares",
        "DELETE FROM links",
        "PRAGMA user_version = 2",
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
}
