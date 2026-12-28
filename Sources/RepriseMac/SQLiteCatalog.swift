import Darwin
import Foundation
import RepriseCore
import SQLite3

/// The caller verifies and locks the private path. SQLite only opens an existing file.
enum SQLiteCatalog {
    private static let invalid = ProjectBook.Failure.invalidLocation
    static let applicationID: Int64 = 0x52505253 // RPRS
    static let version: Int64 = 1
    private static let projects = """
        CREATE TABLE projects (
            position INTEGER PRIMARY KEY CHECK(position >= 0),
            id TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            symbol TEXT NOT NULL UNIQUE,
            layout TEXT NOT NULL
        ) STRICT
        """
    private static let state = """
        CREATE TABLE state (
            singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
            active TEXT NOT NULL REFERENCES projects(id),
            revision INTEGER NOT NULL CHECK(revision > 0)
        ) STRICT
        """

    static func initialize(_ file: URL, book: ProjectBook) throws {
        // BEGIN IMMEDIATE can allocate the first page even in a zero-byte SQLite file.
        var info = stat()
        guard file.isFileURL, lstat(file.path, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_size == 0 else { throw invalid }
        try transaction(file, writing: true) { db in
            guard try db.run("SELECT count(*) FROM sqlite_schema") == [[.integer(0)]],
                  try db.run("PRAGMA user_version") == [[.integer(0)]],
                  try db.run("PRAGMA application_id") == [[.integer(0)]] else { throw invalid }
            try db.run("PRAGMA application_id = \(applicationID)")
            try db.run("PRAGMA user_version = \(version)")
            try db.run(projects)
            try db.run(state)
            try db.insert(book, revision: 1)
        }
    }

    static func read(_ file: URL) throws -> (book: ProjectBook, revision: Int64) {
        try transaction(file, writing: false) { try $0.snapshot() }
    }

    static func save(_ file: URL, book: ProjectBook, expected: Int64) throws -> Int64 {
        try transaction(file, writing: true) { db in
            // Compare inside the write lock. Never overwrite an unreadable catalog.
            guard expected > 0, expected < Int64.max, try db.snapshot().revision == expected else { throw invalid }
            try db.run("DELETE FROM state")
            try db.run("DELETE FROM projects")
            try db.insert(book, revision: expected + 1)
            return expected + 1
        }
    }

    /// The page ceiling belongs to this connection. SQLite cannot lower it below the
    /// existing page count, so verify the effective value before starting any write.
    static func limitGrowth(_ handle: OpaquePointer) throws {
        let db = Database(handle: handle)
        guard case let .integer(size)? = try db.run("PRAGMA main.page_size").first?.first,
              size > 0, size <= ProjectStore.maximumDatabaseBytes else { throw invalid }
        let pages = ProjectStore.maximumDatabaseBytes / size
        guard try db.run("PRAGMA main.max_page_count = \(pages)") == [[.integer(pages)]],
              try db.run("PRAGMA main.max_page_count") == [[.integer(pages)]] else { throw invalid }
    }

    private static func transaction<T>(_ file: URL, writing: Bool, _ body: (Database) throws -> T) throws -> T {
        var info = stat()
        guard file.isFileURL, file.path.hasPrefix("/"), !file.path.utf8.contains(0),
              lstat(file.path, &info) == 0, info.st_size <= ProjectStore.maximumDatabaseBytes else { throw invalid }
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let handle, sqlite3_db_readonly(handle, "main") == 0 else { throw invalid }
        let db = Database(handle: handle)
        // Keep extension loading disabled and refuse an existing WAL database.
        try db.run("PRAGMA trusted_schema = OFF")
        try db.run("PRAGMA foreign_keys = ON")
        try db.run("PRAGMA fullfsync = ON")
        try db.run("PRAGMA synchronous = EXTRA")
        guard try db.run("PRAGMA trusted_schema") == [[.integer(0)]],
              try db.run("PRAGMA foreign_keys") == [[.integer(1)]],
              try db.run("PRAGMA fullfsync") == [[.integer(1)]],
              try db.run("PRAGMA synchronous") == [[.integer(3)]],
              try db.run("PRAGMA journal_mode") == [[.text("delete")]] else { throw invalid }
        if writing { try limitGrowth(handle) }
        try db.run(writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body(db)
            try db.run("COMMIT")
            return result
        } catch {
            _ = try? db.run("ROLLBACK")
            throw invalid
        }
    }

    private enum Cell: Equatable {
        case integer(Int64), text(String)
    }

    private struct Database {
        let handle: OpaquePointer

        func snapshot() throws -> (book: ProjectBook, revision: Int64) {
            guard try run("PRAGMA application_id") == [[.integer(applicationID)]],
                  try run("PRAGMA user_version") == [[.integer(version)]],
                  try run("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name")
                    == [[.text(projects)], [.text(state)]],
                  try run("PRAGMA integrity_check(1)") == [[.text("ok")]],
                  try run("PRAGMA foreign_key_check").isEmpty else { throw invalid }

            let metadata = try run("SELECT singleton, active, revision FROM state")
            guard metadata.count == 1, metadata[0][0] == .integer(1),
                  case let .text(raw) = metadata[0][1], let active = UUID(uuidString: raw),
                  case let .integer(revision) = metadata[0][2], revision > 0 else { throw invalid }
            var ordered: [ProjectBook.Project] = []
            for row in try run("SELECT position, id, name, symbol, layout FROM projects ORDER BY position") {
                guard row[0] == .integer(Int64(ordered.count)),
                      case let .text(key) = row[1], let id = UUID(uuidString: key), key == id.uuidString,
                      case let .text(name) = row[2], case let .text(symbol) = row[3],
                      case let .text(value) = row[4], let layout = ZoneLayout(rawValue: value) else { throw invalid }
                ordered.append(.init(id: id, name: name, symbol: symbol, layout: layout))
            }
            return (try ProjectBook(projects: ordered, active: active), revision)
        }

        func insert(_ book: ProjectBook, revision: Int64) throws {
            for (position, project) in book.projects.enumerated() {
                try run("INSERT INTO projects(position, id, name, symbol, layout) VALUES(?, ?, ?, ?, ?)",
                        [.integer(Int64(position)), .text(project.id.uuidString), .text(project.name),
                         .text(project.symbol), .text(project.layout.rawValue)])
            }
            try run("INSERT INTO state(singleton, active, revision) VALUES(1, ?, ?)",
                    [.text(book.active.uuidString), .integer(revision)])
            let stored = try snapshot()
            guard stored.book == book, stored.revision == revision else { throw invalid }
        }

        // Only internal numeric constants and the checked page count enter SQL text.
        // Project data always uses typed bound parameters.
        @discardableResult
        func run(_ sql: String, _ arguments: [Cell] = []) throws -> [[Cell]] {
            var prepared: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared
            else { throw invalid }
            defer { sqlite3_finalize(statement) }
            guard sqlite3_bind_parameter_count(statement) == arguments.count else { throw invalid }
            for (index, value) in arguments.enumerated() {
                let position = Int32(index + 1)
                let result: Int32
                switch value {
                case let .integer(number):
                    result = sqlite3_bind_int64(statement, position, number)
                case let .text(text):
                    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                    result = sqlite3_bind_text(statement, position, text, -1, transient)
                }
                guard result == SQLITE_OK else { throw invalid }
            }
            var rows: [[Cell]] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_DONE: return rows
                case SQLITE_ROW:
                    let row = try (0..<sqlite3_column_count(statement)).map { column -> Cell in
                        switch sqlite3_column_type(statement, column) {
                        case SQLITE_INTEGER: return .integer(sqlite3_column_int64(statement, column))
                        case SQLITE_TEXT:
                            guard let bytes = sqlite3_column_text(statement, column) else { throw invalid }
                            let length = Int(sqlite3_column_bytes(statement, column))
                            guard let text = String(bytes: UnsafeBufferPointer(start: bytes, count: length), encoding: .utf8),
                                  !text.utf8.contains(0) else { throw invalid }
                            return .text(text)
                        default: throw invalid
                        }
                    }
                    rows.append(row)
                default: throw invalid
                }
            }
        }
    }
}
