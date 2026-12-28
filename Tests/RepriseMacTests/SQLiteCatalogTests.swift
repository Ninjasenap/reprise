import Foundation
import RepriseCore
@testable import RepriseMac
import SQLite3
import Testing

struct SQLiteCatalogTests {
    private let invalid = ProjectBook.Failure.invalidLocation
    private let files = FileManager.default

    private func fixture(_ test: (URL, ProjectBook) throws -> Void) throws {
        let temp = files.temporaryDirectory.path
        let base = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
        let directory = base.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let file = directory.appendingPathComponent("trial.sqlite")
        try #require(files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]))
        try test(file, ProjectBook(names: ["Översikt", "O'Neill; 案", "Sjö 🌊"]))
    }

    private func connection(_ file: URL, _ body: (OpaquePointer) throws -> Void) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK)
        try body(#require(handle))
    }

    @Test func roundTripRetainsOrderIdentityLayoutsAndActiveSelection() throws {
        try fixture { file, original in
            try SQLiteCatalog.initialize(file, book: original)
            let initial = try SQLiteCatalog.read(file)
            #expect(initial.book == original)
            #expect(initial.revision == 1)
            var book = original
            try book.select(book.projects[1].id)
            try book.remove(original.active)
            try book.setLayout(.halves, for: book.active)
            let new = try book.create("One more")
            try book.setLayout(.thirds, for: new)
            #expect(try SQLiteCatalog.save(file, book: book, expected: 1) == 2)
            let saved = try SQLiteCatalog.read(file)
            #expect(saved.book == book)
            #expect(saved.revision == 2)
            #expect(try files.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == [file.lastPathComponent])
        }
    }

    @Test func staleRevisionAndReinitializationCannotReplaceLaterData() throws {
        try fixture { file, book in
            try SQLiteCatalog.initialize(file, book: book)
            var next = book
            try next.rename(next.active, to: "Later")
            #expect(try SQLiteCatalog.save(file, book: next, expected: 1) == 2)
            #expect(throws: invalid) { try SQLiteCatalog.save(file, book: book, expected: 1) }
            #expect(throws: invalid) { try SQLiteCatalog.initialize(file, book: book) }
            let saved = try SQLiteCatalog.read(file)
            #expect(saved.book == next)
            #expect(saved.revision == 2)
        }
    }

    @Test(arguments: [
        "PRAGMA application_id = 42", "PRAGMA user_version = 2", "CREATE TABLE unexpected(x TEXT)",
        "UPDATE projects SET name = 'Duplicate'", "UPDATE projects SET layout = 'unknown'",
        "UPDATE projects SET position = 8 WHERE position = 0", "UPDATE projects SET id = 'bad' WHERE position = 2",
        "UPDATE projects SET name = CAST(x'61ff' AS TEXT)", "UPDATE projects SET name = 'a' || char(0) || 'b'",
        "PRAGMA foreign_keys = OFF; UPDATE state SET active = '00000000-0000-0000-0000-000000000000'",
        "PRAGMA ignore_check_constraints = ON; UPDATE state SET singleton = 2",
        "PRAGMA journal_mode = WAL", "DELETE FROM state"
    ])
    func invalidSnapshotCannotBeReadOrOverwritten(_ sql: String) throws {
        try fixture { file, book in
            try SQLiteCatalog.initialize(file, book: book)
            try connection(file) { db in
                try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            }
            let corrupted = try Data(contentsOf: file)
            #expect(throws: invalid) { try SQLiteCatalog.read(file) }
            #expect(throws: invalid) { try SQLiteCatalog.save(file, book: book, expected: 1) }
            #expect(try Data(contentsOf: file) == corrupted)
        }
    }

    @Test func growthCeilingUsesActualPageSizeAndRejectsOversizedValidFiles() throws {
        try fixture { file, book in
            try SQLiteCatalog.initialize(file, book: book)
            let limit = ProjectStore.maximumDatabaseBytes
            #expect(limit == 1_048_576)
            let create = "CREATE TABLE padding(value BLOB)"
            let grow = "INSERT INTO padding VALUES(zeroblob(1048576))"
            let remove = "DROP TABLE padding"
            try connection(file) { db in
                let resize = "PRAGMA auto_vacuum = NONE; PRAGMA page_size = 16384; VACUUM"
                try #require(sqlite3_exec(db, resize, nil, nil, nil) == SQLITE_OK)
                try SQLiteCatalog.limitGrowth(db)
                try #require(sqlite3_exec(db, create, nil, nil, nil) == SQLITE_OK)
                #expect(sqlite3_exec(db, grow, nil, nil, nil) == SQLITE_FULL)
                try #require(sqlite3_exec(db, remove, nil, nil, nil) == SQLITE_OK)
            }
            #expect(try SQLiteCatalog.read(file).book == book)
            // A separate writer leaves the original schema and rows intact with excess free pages.
            try connection(file) { db in
                for statement in [create, grow, remove] {
                    try #require(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK)
                }
                #expect(throws: invalid) { try SQLiteCatalog.limitGrowth(db) }
            }
            let original = try Data(contentsOf: file)
            try #require(original.count > limit)
            #expect(throws: invalid) { try SQLiteCatalog.read(file) }
            #expect(throws: invalid) { try SQLiteCatalog.save(file, book: book, expected: 1) }
            #expect(try Data(contentsOf: file) == original)
        }
    }

    @Test func exhaustionNeverWrapsTheRevision() throws {
        try fixture { file, book in
            try SQLiteCatalog.initialize(file, book: book)
            try connection(file) { db in
                let update = "UPDATE state SET revision = 9223372036854775806"
                try #require(sqlite3_exec(db, update, nil, nil, nil) == SQLITE_OK)
            }
            #expect(try SQLiteCatalog.save(file, book: book, expected: .max - 1) == Int64.max)
            #expect(throws: invalid) { try SQLiteCatalog.save(file, book: book, expected: .max) }
            #expect(try SQLiteCatalog.read(file).revision == Int64.max)
        }
    }

    @Test func blockedCommitRollsBackAllRowsAndRevision() throws {
        try fixture { file, book in
            try SQLiteCatalog.initialize(file, book: book)
            let changed = try ProjectBook(names: ["Replacement"])
            try connection(file) { reader in
                // A shared reader allows BEGIN IMMEDIATE and row writes but blocks the exclusive commit.
                let hold = "BEGIN; SELECT revision FROM state"
                try #require(sqlite3_exec(reader, hold, nil, nil, nil) == SQLITE_OK)
                #expect(throws: invalid) { try SQLiteCatalog.save(file, book: changed, expected: 1) }
                try #require(sqlite3_exec(reader, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            }
            let saved = try SQLiteCatalog.read(file)
            #expect(saved.book == book)
            #expect(saved.revision == 1)
            #expect(try SQLiteCatalog.save(file, book: changed, expected: 1) == 2)
        }
    }

    @Test func missingLinkedAndUnrecognizedFilesAreNeverInitialized() throws {
        try fixture { file, book in
            let missing = file.appendingPathExtension("missing")
            #expect(throws: invalid) { try SQLiteCatalog.initialize(missing, book: book) }
            #expect(!files.fileExists(atPath: missing.path))
            let link = file.appendingPathExtension("link")
            try files.createSymbolicLink(at: link, withDestinationURL: file)
            #expect(throws: invalid) { try SQLiteCatalog.initialize(link, book: book) }
            #expect(try Data(contentsOf: file).isEmpty)
            let unknown = Data("foreign data".utf8)
            try unknown.write(to: file)
            #expect(throws: invalid) { try SQLiteCatalog.initialize(file, book: book) }
            #expect(throws: invalid) { try SQLiteCatalog.read(file) }
            #expect(try Data(contentsOf: file) == unknown)
        }
    }
}
