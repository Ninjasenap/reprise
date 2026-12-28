import Darwin
import Foundation
import RepriseCore
import RepriseMac
import SQLite3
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
    /// The SQL travels in the environment and is never interpolated into child code.
    private func interruptWrite(
        _ fixture: Fixture,
        sql: String = "UPDATE projects SET name='Uncommitted'; UPDATE state SET revision=88;"
    ) throws {
        let child = Process()
        child.currentDirectoryURL = fixture.folder
        child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        child.arguments = ["swift", "-"]
        var environment = ProcessInfo.processInfo.environment
        environment["REPRISE_TEST_SQL"] = "PRAGMA synchronous=FULL; BEGIN IMMEDIATE; " + sql
        child.environment = environment
        let input = Pipe()
        child.standardInput = input
        let script = """
        import SQLite3
        import Darwin
        var db: OpaquePointer?
        guard let sql = getenv("REPRISE_TEST_SQL"),
              sqlite3_open_v2("reprise.sqlite", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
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

    @Test func journaledFirstPageIsValidatedBeforeRecovery() throws {
        func word(_ data: Data, _ index: Int) -> Int {
            data[index..<(index + 4)].reduce(0) { ($0 << 8) | Int($1) }
        }

        // Only the journaled copy of page 1 reveals damage when the page count stays the same.
        try fixture { f in
            let initial = try f.load()
            let committed = try Data(contentsOf: f.database)
            try interruptWrite(f, sql: "PRAGMA user_version = 2; UPDATE state SET revision=88;")
            let journal = try Data(contentsOf: f.journal)
            let dirty = try Data(contentsOf: f.database)
            try #require(journal.count >= 28 && dirty.count >= 100)
            let original = word(journal, 16), sector = word(journal, 20), page = word(journal, 24)
            try #require(dirty != committed)
            try #require(journal.count >= sector + 4 + 100)
            try #require(word(journal, sector) == 1)
            try #require(word(dirty, 28) == original)
            try #require(dirty.count == committed.count && dirty.count == original * page)

            // Magic, page size, write and read modes, page count, user_version, application_id.
            for field in [0, 15, 16, 17, 18, 19, 28, 31, 60, 68, 71] {
                // SQLite's sparse checksum must not cover the byte, or the old check would catch it.
                try #require((page - field) % 200 != 0)
                var bytes = journal
                bytes[sector + 4 + field] ^= 0x03
                try bytes.write(to: f.journal)
                try #require(chmod(f.journal.path, 0o600) == 0)
                refuse(f, initial.book)
                let databaseAfter = try Data(contentsOf: f.database)
                let journalAfter = try Data(contentsOf: f.journal)
                #expect(databaseAfter == dirty, "Database changed for header offset \(field)")
                #expect(journalAfter == bytes, "Journal changed for header offset \(field)")
            }

            try journal.write(to: f.journal)
            try #require(chmod(f.journal.path, 0o600) == 0)
            let restored = try f.load()
            #expect(restored.book == initial.book && restored.revision == initial.revision)
            #expect(!files.fileExists(atPath: f.journal.path))
            let recovered = try Data(contentsOf: f.database)
            #expect(recovered == committed)
        }
    }

    /// Turn the seeded catalog into a compact schema 1 file. Return the exact
    /// table definition and empty settings from the disposable schema 2 file.
    private func downgradeToSchema1(_ fixture: Fixture) throws -> String {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
        let opened = sqlite3_open_v2(fixture.database.path, &db, flags, nil)
        try #require(opened == SQLITE_OK)

        var statement: OpaquePointer?
        let query = """
            SELECT sql, hex(payload) FROM sqlite_schema CROSS JOIN project_options
            WHERE type='table' AND name='project_options' LIMIT 1
            """
        defer { sqlite3_finalize(statement) }
        try #require(sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        let table = String(cString: try #require(sqlite3_column_text(statement, 0)))
        let payload = String(cString: try #require(sqlite3_column_text(statement, 1)))
        try #require(sqlite3_step(statement) == SQLITE_DONE)

        let downgrade = "DROP TABLE project_options; PRAGMA user_version=1; VACUUM;"
        let downgraded = sqlite3_exec(db, downgrade, nil, nil, nil)
        try #require(downgraded == SQLITE_OK)
        return """
            \(table);
            PRAGMA user_version=2;
            UPDATE state SET revision=88;
            INSERT INTO project_options SELECT id, CAST(X'\(payload)' AS TEXT) FROM projects;
            """
    }

    @Test func startupRecoversSchemaMigrationInterruptedDuringGrowth() throws {
        try fixture { f in
            let seeded = try f.load()
            let migration = try downgradeToSchema1(f)
            let initial = try f.load()
            #expect(initial.book == seeded.book && initial.revision == seeded.revision)

            // The big-endian user_version occupies header bytes 60 through 63.
            let committed = try Data(contentsOf: f.database)
            try #require(Array(committed[60..<64]) == [0, 0, 0, 1])

            try interruptWrite(f, sql: migration)
            // Page 1 may still be cached, so rely on physical growth only.
            let dirty = try Data(contentsOf: f.database)
            try #require(dirty.count > committed.count)

            #expect(throws: unsafe) { _ = try f.store.reload() }
            #expect(throws: unsafe) { _ = try f.store.save(initial.book, expected: initial.revision) }
            #expect(files.fileExists(atPath: f.journal.path))
            let untouched = try Data(contentsOf: f.database) == dirty
            #expect(untouched)

            let restored = try f.load()
            #expect(restored.book == initial.book && restored.revision == initial.revision)
            #expect(!files.fileExists(atPath: f.journal.path))
            let recovered = try Data(contentsOf: f.database)
            #expect(recovered.count == committed.count)
            #expect(Array(recovered[60..<64]) == [0, 0, 0, 1])
            let identical = recovered == committed
            #expect(identical)

            let next = try f.store.save(initial.book, expected: initial.revision)
            #expect(next == initial.revision + 1)
            let saved = try f.store.reload()
            #expect(saved.book == initial.book && saved.revision == next)
            let migrated = try Data(contentsOf: f.database)
            #expect(Array(migrated[60..<64]) == [0, 0, 0, 2])
        }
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

    private func acquireImmediately(_ fd: Int32, _ mode: Int32) throws {
        let result = flock(fd, mode | LOCK_NB)
        let code = errno
        try #require(result == 0, "Directory lock failed with errno \(code)")
    }

    @Test func legacyDirectoryLockIsAvailableImmediatelyAfterWriteAndRead() throws {
        try fixture { f in
            let initial = try ProjectBook(names: ["Fixture"])
            try initial.save(to: f.legacy)
            let fd = open(f.folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            try #require(fd >= 0)
            defer { close(fd) }
            try acquireImmediately(fd, LOCK_EX)
            try #require(flock(fd, LOCK_UN) == 0)
            let loaded = try ProjectBook.load(from: f.legacy)
            try acquireImmediately(fd, LOCK_EX)
            try #require(flock(fd, LOCK_UN) == 0)
            #expect(loaded == initial)
        }
    }

    @Test func sharedDirectoryLockBlocksEverySQLiteOperation() throws {
        try fixture { f in
            let initial = try f.load()
            let fd = open(f.folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            try #require(fd >= 0)
            defer { close(fd) }
            try acquireImmediately(fd, LOCK_SH)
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
