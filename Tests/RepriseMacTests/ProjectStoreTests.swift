import Darwin
import Foundation
import RepriseCore
import RepriseMac
import Testing

struct ProjectStoreTests {
    private let files = FileManager.default
    private let unsafe = ProjectBook.Failure.invalidLocation

    private struct Fixture {
        let folder: URL
        var database: URL { folder.appendingPathComponent("reprise.sqlite") }
        var journal: URL { folder.appendingPathComponent("reprise.sqlite-journal") }
        var legacy: URL { folder.appendingPathComponent("projects.json") }
        var store: ProjectStore { ProjectStore(directory: folder) }
        func load() throws -> (book: ProjectBook, revision: Int64) {
            try store.loadOrMigrate(names: ["Morning", "Evening"])
        }
    }

    private func fixture(_ test: (Fixture) throws -> Void) throws {
        let path = files.temporaryDirectory.path
        let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path)
        let root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        try test(Fixture(folder: root.appendingPathComponent("Reprise fixture", isDirectory: true)))
    }

    private func refuse(_ fixture: Fixture, _ book: ProjectBook) {
        #expect(throws: unsafe) { _ = try fixture.load() }
        #expect(throws: unsafe) { _ = try fixture.store.reload() }
        #expect(throws: unsafe) { _ = try fixture.store.save(book, expected: 1) }
    }

    private func mode(_ url: URL) throws -> Int? {
        try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    @Test func seedsOnlyOnLoadAndRejectsStaleSaves() throws {
        try fixture { f in
            let draft = try ProjectBook(names: ["Draft"])
            #expect(throws: unsafe) { _ = try f.store.save(draft, expected: 1) }
            #expect(!files.fileExists(atPath: f.folder.path))
            let initial = try f.load()
            #expect(initial.book.projects.map(\.name) == ["Morning", "Evening"])
            #expect(initial.revision == 1)
            #expect(try mode(f.folder) == 0o700)
            #expect(try mode(f.database) == 0o600)
            #expect(try f.store.save(draft, expected: 1) == 2)
            #expect(throws: unsafe) { _ = try f.store.save(initial.book, expected: 1) }
            let saved = try f.load()
            #expect(saved.book == draft && saved.revision == 2)
            #expect(try files.contentsOfDirectory(atPath: f.folder.path) == ["reprise.sqlite"])
        }
    }

    @Test func migratesExactLegacyStateOnceAndPreservesOriginalBytes() throws {
        try fixture { f in
            var book = try ProjectBook(names: ["First", "Andra åtgärden"])
            try book.select(book.projects[1].id)
            try book.setLayout(.halves, for: book.active)
            try book.save(to: f.legacy)
            let original = try Data(contentsOf: f.legacy)
            let migrated = try f.load()
            #expect(migrated.book == book && migrated.revision == 1)
            #expect(try Data(contentsOf: f.legacy) == original)
            try Data("{".utf8).write(to: f.legacy)
            #expect(try f.load().book == book)
            #expect(try files.contentsOfDirectory(atPath: f.folder.path).sorted() == ["projects.json", "reprise.sqlite"])
        }
    }

    @Test func unusableLegacyCannotSeedDefaults() throws {
        try fixture { f in
            let original = try ProjectBook(names: ["First"])
            try original.save(to: f.legacy)
            try Data("{".utf8).write(to: f.legacy)
            #expect(throws: DecodingError.self) { _ = try f.load() }
            try files.removeItem(at: f.legacy)
            try files.createSymbolicLink(atPath: f.legacy.path, withDestinationPath: "missing")
            #expect(throws: unsafe) { _ = try f.load() }
            #expect(try files.contentsOfDirectory(atPath: f.folder.path) == ["projects.json"])
        }
    }

    @Test func existingBadDatabaseCannotFallBackToLegacy() throws {
        try fixture { f in
            let book = try f.load().book
            try book.save(to: f.legacy)
            for bytes in [Data(), Data("invalid".utf8), Data(count: 1_048_577)] {
                try bytes.write(to: f.database)
                refuse(f, book)
                #expect(try Data(contentsOf: f.database) == bytes)
            }
        }
    }

    @Test func refusesLinksAndSpecialFiles() throws {
        try fixture { f in
            let book = try f.load().book
            let other = f.folder.appendingPathComponent("other")
            try files.linkItem(at: f.database, to: other)
            refuse(f, book)
            try files.removeItem(at: f.database)
            try files.createSymbolicLink(at: f.database, withDestinationURL: other)
            refuse(f, book)
            try files.removeItem(at: f.database)
            try #require(mkfifo(f.database.path, 0o600) == 0)
            refuse(f, book)
            try files.removeItem(at: f.database)
            try files.createSymbolicLink(atPath: f.database.path, withDestinationPath: "missing")
            refuse(f, book)
            #expect(try files.destinationOfSymbolicLink(atPath: f.database.path) == "missing")
        }
    }

    @Test func refusesChangedPermissionsAndLinkedParents() throws {
        try fixture { f in
            let book = try f.load().book
            let root = f.folder.deletingLastPathComponent()
            for (url, invalid, original) in [(f.database, 0o644, 0o600), (f.folder, 0o755, 0o700), (root, 0o770, 0o700)] {
                try #require(chmod(url.path, mode_t(invalid)) == 0)
                refuse(f, book)
                #expect(try mode(url) == invalid)
                try #require(chmod(url.path, mode_t(original)) == 0)
            }
            let moved = root.appendingPathComponent("moved")
            try files.moveItem(at: f.folder, to: moved)
            try files.createSymbolicLink(at: f.folder, withDestinationURL: moved)
            refuse(f, book)
        }
    }

    @Test(arguments: [true, false])
    func refusesExtendedACLs(onFolder: Bool) throws {
        try fixture { f in
            let book = try f.load().book
            let acl = try #require(acl_from_text("!#acl 1\nuser:00000000-0000-4000-8000-000000000001:::deny:writeattr\n"))
            defer { acl_free(UnsafeMutableRawPointer(acl)) }
            let target = onFolder ? f.folder : f.database
            try #require(acl_set_file(target.path, ACL_TYPE_EXTENDED, acl) == 0)
            refuse(f, book)
        }
    }

    @Test func ancestorACLCanDenyDeletionButCannotGrantWrites() throws {
        try fixture { f in
            let book = try f.load().book
            let ancestor = f.folder.deletingLastPathComponent()
            for rule in ["deny:delete", "allow:write"] {
                let text = "!#acl 1\nuser:00000000-0000-4000-8000-000000000001:::\(rule)\n"
                let acl = try #require(acl_from_text(text))
                defer { acl_free(UnsafeMutableRawPointer(acl)) }
                try #require(acl_set_file(ancestor.path, ACL_TYPE_EXTENDED, acl) == 0)
                if rule == "deny:delete" {
                    #expect(try f.load().book == book)
                } else {
                    refuse(f, book)
                }
            }
        }
    }

    @Test func refusesSidecarsBeforeMigrationAndBeforeOpeningAnExistingDatabase() throws {
        try fixture { f in
            let book = try ProjectBook(names: ["First"])
            try book.save(to: f.legacy)
            let wal = f.folder.appendingPathComponent("reprise.sqlite-wal")
            try files.createSymbolicLink(atPath: wal.path, withDestinationPath: "missing")
            refuse(f, book)
            #expect(!files.fileExists(atPath: f.database.path))
            try files.removeItem(at: wal)
            _ = try f.load()
            for suffix in ["-wal", "-shm", "-journal"] {
                let sidecar = f.folder.appendingPathComponent("reprise.sqlite" + suffix)
                let marker = Data("fixture".utf8)
                try marker.write(to: sidecar)
                refuse(f, book)
                #expect(try Data(contentsOf: sidecar) == marker)
                try files.removeItem(at: sidecar)
            }
            #expect(try f.load().book == book)
        }
    }

    /// Flush uncommitted pages to the disposable database. Exit without closing
    /// SQLite so the operating system releases the child locks, as after a crash.
    private func interruptWrite(_ fixture: Fixture) throws {
        let child = Process()
        child.currentDirectoryURL = fixture.folder
        child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        child.arguments = ["swift", "-"]
        let input = Pipe()
        child.standardInput = input
        let script = """
        import SQLite3
        import Darwin
        var db: OpaquePointer?
        let sql = "PRAGMA synchronous=FULL; BEGIN IMMEDIATE; UPDATE projects SET name='Uncommitted'; UPDATE state SET revision=88;"
        guard sqlite3_open_v2("reprise.sqlite", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, sqlite3_db_cacheflush(db) == SQLITE_OK else { _exit(1) }
        _exit(0)
        """
        try child.run()
        try input.fileHandleForWriting.write(contentsOf: Data(script.utf8))
        try input.fileHandleForWriting.close()
        child.waitUntilExit()
        try #require(child.terminationStatus == 0)
        try #require(files.fileExists(atPath: fixture.journal.path))
    }

    @Test func startupLetsSQLiteRecoverInterruptedChangesOnlyOnce() throws {
        try fixture { f in
            let initial = try f.load()
            let committed = try Data(contentsOf: f.database)
            try interruptWrite(f)
            let dirty = try Data(contentsOf: f.database)
            let changed = dirty != committed
            try #require(changed)
            #expect(throws: unsafe) { _ = try f.store.reload() }
            #expect(throws: unsafe) { _ = try f.store.save(initial.book, expected: initial.revision) }
            #expect(files.fileExists(atPath: f.journal.path))
            let restored = try f.load()
            #expect(restored.book == initial.book && restored.revision == initial.revision)
            #expect(!files.fileExists(atPath: f.journal.path))
            #expect(try f.store.reload().book == initial.book)
            #expect(try f.store.save(initial.book, expected: initial.revision) == 2)
        }
    }

    @Test func reloadNeverCreatesOrMigrates() throws {
        try fixture { f in
            #expect(throws: unsafe) { _ = try f.store.reload() }
            #expect(!files.fileExists(atPath: f.folder.path))
            let book = try ProjectBook(names: ["Legacy"])
            try book.save(to: f.legacy)
            #expect(throws: unsafe) { _ = try f.store.reload() }
            #expect(!files.fileExists(atPath: f.database.path))
            #expect(try f.load().book == book)
        }
    }

    @Test func sharedDirectoryLockBlocksEverySQLiteOperation() throws {
        try fixture { f in
            let initial = try f.load()
            let fd = open(f.folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            try #require(fd >= 0)
            defer { close(fd) }
            try #require(flock(fd, LOCK_SH | LOCK_NB) == 0)
            refuse(f, initial.book)
            try #require(flock(fd, LOCK_UN) == 0)
            #expect(try f.store.reload().revision == initial.revision)
        }
    }

    @Test func malformedRollbackJournalsStayUntouched() throws {
        try fixture { f in
            let initial = try f.load()
            try interruptWrite(f)
            let journal = try Data(contentsOf: f.journal)
            let dirty = try Data(contentsOf: f.database)
            // Damage magic, record count, checksum seed, original page count, sector and page sizes.
            var damaged = [Data(journal.prefix(513)), Data(count: 2_097_153), journal + Data([1])]
            for index in [0, 8, 12, 19, 20, 24] {
                var copy = journal
                copy[index] ^= 0x80
                damaged.append(copy)
            }
            for bytes in damaged {
                try bytes.write(to: f.journal)
                try #require(chmod(f.journal.path, 0o600) == 0)
                refuse(f, initial.book)
                let untouched = try Data(contentsOf: f.database) == dirty && Data(contentsOf: f.journal) == bytes
                #expect(untouched)
            }
            try journal.write(to: f.journal)
            try #require(chmod(f.journal.path, 0o600) == 0)
            #expect(try f.load().book == initial.book)
        }
    }

    @Test func privateRollbackRequiresTheOriginalDatabaseAndNoOtherSidecars() throws {
        try fixture { f in
            let initial = try f.load()
            try interruptWrite(f)
            let journal = try Data(contentsOf: f.journal)
            let dirty = try Data(contentsOf: f.database)
            let parked = f.folder.appendingPathComponent("parked")
            try files.moveItem(at: f.database, to: parked)
            refuse(f, initial.book)
            #expect(!files.fileExists(atPath: f.database.path))
            try files.moveItem(at: parked, to: f.database)
            for suffix in ["-wal", "-shm", "-mj123", "-unknown"] {
                let other = f.folder.appendingPathComponent("reprise.sqlite" + suffix)
                try Data().write(to: other)
                refuse(f, initial.book)
                try files.removeItem(at: other)
            }
            try #require(chmod(f.journal.path, 0o644) == 0)
            refuse(f, initial.book)
            try #require(chmod(f.journal.path, 0o600) == 0)
            try files.linkItem(at: f.journal, to: parked)
            refuse(f, initial.book)
            try files.removeItem(at: f.journal)
            try files.createSymbolicLink(at: f.journal, withDestinationURL: parked)
            refuse(f, initial.book)
            try files.removeItem(at: f.journal)
            try #require(mkfifo(f.journal.path, 0o600) == 0)
            refuse(f, initial.book)
            try files.removeItem(at: f.journal)
            try files.moveItem(at: parked, to: f.journal)
            let acl = try #require(acl_from_text("!#acl 1\nuser:00000000-0000-4000-8000-000000000001:::deny:writeattr\n"))
            defer { acl_free(UnsafeMutableRawPointer(acl)) }
            try #require(acl_set_file(f.journal.path, ACL_TYPE_EXTENDED, acl) == 0)
            refuse(f, initial.book)
            let untouched = try Data(contentsOf: f.database) == dirty && Data(contentsOf: f.journal) == journal
            #expect(untouched)
        }
    }
}
