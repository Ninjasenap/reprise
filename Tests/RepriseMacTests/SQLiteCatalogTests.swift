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

    /// Frozen schema and rows from the v1 format, independent of the current writer.
    private func versionOne(_ file: URL) throws {
        let sql = """
            PRAGMA application_id = 0x52505253;
            PRAGMA user_version = 1;
            CREATE TABLE projects (
                position INTEGER PRIMARY KEY CHECK(position >= 0),
                id TEXT NOT NULL UNIQUE,
                name TEXT NOT NULL,
                symbol TEXT NOT NULL UNIQUE,
                layout TEXT NOT NULL
            ) STRICT;
            CREATE TABLE state (
                singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
                active TEXT NOT NULL REFERENCES projects(id),
                revision INTEGER NOT NULL CHECK(revision > 0)
            ) STRICT;
            INSERT INTO projects VALUES
              (0, '11111111-1111-4111-8111-111111111111', 'First', 'folder.fill', 'thirds'),
              (1, '22222222-2222-4222-8222-222222222222', 'Second', 'briefcase.fill', 'halves');
            INSERT INTO state VALUES (1, '22222222-2222-4222-8222-222222222222', 7);
            """
        try connection(file) { db in
            try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
    }

    private func checkVersion(_ file: URL, _ expected: Int32) throws {
        try connection(file) { db in
            var query: OpaquePointer?
            defer { sqlite3_finalize(query) }
            try #require(sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &query, nil) == SQLITE_OK)
            try #require(sqlite3_step(query) == SQLITE_ROW)
            #expect(sqlite3_column_int(query, 0) == expected)
        }
    }

    @Test func oldCatalogUpgradesOnlyWithAnAcceptedSave() throws {
        try fixture { file, _ in
            try versionOne(file)
            let original = try Data(contentsOf: file)
            let loaded = try SQLiteCatalog.read(file)
            #expect(loaded.revision == 7 && loaded.book.projects[1].id == loaded.book.active)
            #expect(loaded.book.projects.map(\.name) == ["First", "Second"])
            #expect(loaded.book.projects.map(\.layout) == [.thirds, .halves])
            #expect(loaded.book.projects.allSatisfy { $0.options == .empty })
            var next = loaded.book
            var options = ProjectOptions.empty
            options.learning = true
            options.byDisplay[UUID().uuidString] = .preset(.thirds)
            options.byDisplay[UUID().uuidString] = try ZoneTemplate(name: "Columns", widths: [25, 50, 25], rows: 2)
            try next.setOptions(options, for: next.active)
            #expect(throws: invalid) { try SQLiteCatalog.save(file, book: next, expected: 6) }
            #expect(try Data(contentsOf: file) == original)
            try checkVersion(file, 1)
            #expect(try SQLiteCatalog.save(file, book: next, expected: 7) == 8)
            try checkVersion(file, 2)
            let stored = try SQLiteCatalog.read(file)
            #expect(stored.revision == 8 && stored.book == next)
            #expect(stored.book.projects.map(\.options) == [.empty, options])
        }
    }

    @Test func blockedMigrationRollsBackSchemaRowsAndRevision() throws {
        try fixture { file, replacement in
            try versionOne(file)
            let before = try SQLiteCatalog.read(file)
            try connection(file) { reader in
                let hold = "BEGIN; SELECT revision FROM state"
                try #require(sqlite3_exec(reader, hold, nil, nil, nil) == SQLITE_OK)
                #expect(throws: invalid) { try SQLiteCatalog.save(file, book: replacement, expected: 7) }
                try #require(sqlite3_exec(reader, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            }
            try checkVersion(file, 1)
            let after = try SQLiteCatalog.read(file)
            #expect(after.revision == before.revision && after.book == before.book)
        }
    }

    @Test(arguments: ["CREATE TABLE extra(value TEXT)", "UPDATE projects SET layout = 'unknown'"])
    func invalidOldCatalogNeverUpgrades(_ sql: String) throws {
        try fixture { file, replacement in
            try versionOne(file)
            try connection(file) { db in
                try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            }
            let before = try Data(contentsOf: file)
            #expect(throws: invalid) { try SQLiteCatalog.read(file) }
            #expect(throws: invalid) { try SQLiteCatalog.save(file, book: replacement, expected: 7) }
            #expect(try Data(contentsOf: file) == before)
            try checkVersion(file, 1)
        }
    }

    @Test func roundTripRetainsOrderIdentityLayoutsAndActiveSelection() throws {
        try fixture { file, original in
            try SQLiteCatalog.initialize(file, book: original)
            try checkVersion(file, 2)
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

    private func integers(_ file: URL, _ sql: String) throws -> [Int64] {
        var values: [Int64] = []
        try connection(file) { db in
            var query: OpaquePointer?
            defer { sqlite3_finalize(query) }
            try #require(sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK)
            var status = sqlite3_step(query)
            while status == SQLITE_ROW {
                values.append(sqlite3_column_int64(query, 0))
                status = sqlite3_step(query)
            }
            try #require(status == SQLITE_DONE)
        }
        return values
    }

    private let optionRows = "SELECT rowid FROM project_options ORDER BY rowid"

    /// Shifted rowids survive only when the options rows are not deleted and inserted again.
    private func shifted(_ file: URL, _ book: ProjectBook, display: String) throws -> (ProjectBook, [Int64]) {
        var stored = book
        var options = ProjectOptions.empty
        options.byDisplay[display] = try ZoneTemplate(name: "Columns", widths: [25, 50, 25], rows: 2)
        try stored.setOptions(options, for: stored.projects[0].id)
        try SQLiteCatalog.initialize(file, book: stored)
        try connection(file) { db in
            let shift = "UPDATE project_options SET rowid = rowid + 100"
            try #require(sqlite3_exec(db, shift, nil, nil, nil) == SQLITE_OK)
        }
        let rows = try integers(file, optionRows)
        try #require(!rows.isEmpty && rows.allSatisfy { $0 > 100 })
        return (stored, rows)
    }

    @Test(arguments: [3, ProjectBook.maximumProjects])
    func selectionKeepsRowsAndRefusesBlockedOrStaleWrites(count: Int) throws {
        try fixture { file, _ in
            let book = try ProjectBook(names: (1...count).map { "Project \($0)" })
            let (stored, rows) = try shifted(file, book, display: UUID().uuidString)
            #expect(rows.count == count)
            var next = stored
            try next.select(stored.projects[2].id)
            try connection(file) { reader in
                let hold = "BEGIN; SELECT revision FROM state"
                try #require(sqlite3_exec(reader, hold, nil, nil, nil) == SQLITE_OK)
                #expect(throws: invalid) { try SQLiteCatalog.save(file, book: next, expected: 1) }
                try #require(sqlite3_exec(reader, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            }
            let blocked = try SQLiteCatalog.read(file)
            #expect(blocked.book == stored && blocked.revision == 1)
            #expect(try integers(file, optionRows) == rows)
            #expect(try SQLiteCatalog.save(file, book: next, expected: 1) == 2)
            #expect(throws: invalid) { try SQLiteCatalog.save(file, book: stored, expected: 1) }
            let saved = try SQLiteCatalog.read(file)
            #expect(saved.book == next && saved.revision == 2)
            #expect(try integers(file, optionRows) == rows)
        }
    }

    @Test func pureSelectionStillMigratesVersionOne() throws {
        try fixture { file, _ in
            try versionOne(file)
            var next = try SQLiteCatalog.read(file).book
            try next.select(next.projects[0].id)
            #expect(try SQLiteCatalog.save(file, book: next, expected: 7) == 8)
            try checkVersion(file, 2)
            let saved = try SQLiteCatalog.read(file)
            #expect(saved.book == next && saved.revision == 8)
        }
    }

    @Test func selectionWithSameSizedOptionsChangeSavesBoth() throws {
        try fixture { file, book in
            let display = UUID().uuidString
            let (stored, _) = try shifted(file, book, display: display)
            var next = stored
            let size = "SELECT length(CAST(payload AS BLOB)) FROM project_options ORDER BY project_id"
            let before = try integers(file, size)
            var options = next.projects[0].options
            options.byDisplay[display] = try ZoneTemplate(name: "Columns", widths: [50, 25, 25], rows: 2)
            try next.setOptions(options, for: next.projects[0].id)
            try next.select(next.projects[1].id)
            #expect(try SQLiteCatalog.save(file, book: next, expected: 1) == 2)
            #expect(try SQLiteCatalog.read(file).book == next)
            #expect(try integers(file, size) == before)
        }
    }

    @Test(arguments: [true, false])
    func selectionPreservesNormalizationOnlyEdits(template: Bool) throws {
        try fixture { file, original in
            let id = original.active
            let decomposed = "A\u{30A}"
            func edit(_ book: inout ProjectBook, name: String) throws {
                if template {
                    var options = ProjectOptions.empty
                    try options.setTemplate(ZoneTemplate(name: name, widths: [40, 60], rows: 1))
                    try book.setOptions(options, for: id)
                } else {
                    try book.rename(id, to: name)
                }
            }
            var stored = original
            try edit(&stored, name: "Å")
            try SQLiteCatalog.initialize(file, book: stored)
            var next = stored
            try edit(&next, name: decomposed)
            try next.select(next.projects[1].id)
            try #require(next.projects == stored.projects)
            #expect(try SQLiteCatalog.save(file, book: next, expected: 1) == 2)
            let saved = try SQLiteCatalog.read(file)
            let first = saved.book.projects[0]
            let label = template ? first.options.custom?.name : first.name
            #expect(try #require(label).utf8.elementsEqual(decomposed.utf8))
            #expect(saved.book.active == next.active && saved.revision == 2)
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
        "PRAGMA application_id = 42", "PRAGMA user_version = 3", "PRAGMA user_version = 1",
        "CREATE TABLE unexpected(x TEXT)", "DROP TABLE project_options",
        "ALTER TABLE project_options ADD COLUMN extra TEXT",
        "DELETE FROM project_options WHERE project_id = (SELECT active FROM state)",
        "PRAGMA foreign_keys = OFF; INSERT INTO project_options VALUES('orphan', '{}')",
        "UPDATE project_options SET payload = '{'",
        #"UPDATE project_options SET payload = replace(payload, '"learning":false', '"learning":"false"')"#,
        #"UPDATE project_options SET payload = substr(payload, 1, length(payload)-1) || ',"extra":false}'"#,
        #"UPDATE project_options SET payload = substr(payload, 1, length(payload)-1) || ',"learning":false}'"#,
        "PRAGMA ignore_check_constraints = ON; UPDATE project_options SET payload = printf('%40961s', payload)",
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

    @Test func optionsConstraintCountsUTF8Bytes() throws {
        try fixture { file, book in
            try SQLiteCatalog.initialize(file, book: book)
            try connection(file) { db in
                let full = "UPDATE project_options SET payload = replace(printf('%20480s', ''), ' ', 'ö')"
                let extra = "UPDATE project_options SET payload = payload || 'x'"
                try #require(sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK)
                try #require(sqlite3_exec(db, full, nil, nil, nil) == SQLITE_OK)
                #expect(sqlite3_exec(db, extra, nil, nil, nil) == SQLITE_CONSTRAINT)
                try #require(sqlite3_exec(db, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            }
            #expect(try SQLiteCatalog.read(file).book == book)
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
