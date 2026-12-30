import Darwin
import Foundation
import RepriseCore
import SQLite3

/// The caller verifies and locks the private path. SQLite only opens an existing file.
enum SQLiteCatalog {
    private static let invalid = ProjectBook.Failure.invalidLocation
    static let applicationID: Int64 = 0x52505253 // RPRS
    static let version: Int64 = 2
    private static let maximumPayloadBytes = 40 * 1024

    static func supports(version: Int64) -> Bool {
        version == 1 || version == Self.version
    }

    // Keep the original table definitions byte-for-byte compatible with schema 1.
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

    private static let projectOptions = """
        CREATE TABLE project_options (
            project_id TEXT PRIMARY KEY NOT NULL REFERENCES projects(id),
            payload TEXT NOT NULL CHECK(length(CAST(payload AS BLOB)) BETWEEN 1 AND \(maximumPayloadBytes))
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
            try db.run(projectOptions)
            try db.insert(book, revision: 1)
        }
    }

    static func read(_ file: URL) throws -> (book: ProjectBook, revision: Int64) {
        try transaction(file, writing: false) { db in
            let current = try db.snapshot()
            return (current.book, current.revision)
        }
    }

    static func save(_ file: URL, book: ProjectBook, expected: Int64) throws -> Int64 {
        try transaction(file, writing: true) { db in
            // Compare inside the write lock. Never overwrite an unreadable catalog.
            let current = try db.snapshot()
            guard expected > 0, expected < Int64.max, current.revision == expected else { throw invalid }
            if current.schema == version, current.book.active != book.active,
               try db.identical(current.book.projects, book.projects, payloads: current.payloads) {
                try db.switchActive(to: book, expected: expected)
                return expected + 1
            }
            if current.schema == 1 {
                // Both the schema change and the new rows roll back on a failed commit.
                try db.run(projectOptions)
                try db.run("PRAGMA user_version = \(version)")
            }
            try db.run("DELETE FROM project_options")
            try db.run("DELETE FROM state")
            try db.run("DELETE FROM projects")
            try db.insert(book, revision: expected + 1)
            return expected + 1
        }
    }

    /// Removes a rollback journal that SQLite does not consider hot. Leaving persistent journal mode makes
    /// SQLite delete the journal file under its own locks. Nothing is written to the database, and a hot
    /// journal would be rolled back first, as on any other open. The caller checks that the file is gone.
    static func dropIgnoredJournal(_ file: URL) throws {
        var info = stat()
        guard file.isFileURL, file.path.hasPrefix("/"), !file.path.utf8.contains(0),
              lstat(file.path, &info) == 0, info.st_size <= ProjectStore.maximumDatabaseBytes else { throw invalid }
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let handle, sqlite3_db_readonly(handle, "main") == 0 else { throw invalid }
        let db = Database(handle: handle)
        guard try db.run("PRAGMA journal_mode") == [[.text("delete")]],
              try db.run("PRAGMA journal_mode = PERSIST") == [[.text("persist")]],
              try db.run("PRAGMA journal_mode = DELETE") == [[.text("delete")]] else { throw invalid }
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

        func snapshot() throws -> (book: ProjectBook, revision: Int64, schema: Int64, payloads: [String]) {
            guard try run("PRAGMA application_id") == [[.integer(applicationID)]],
                  case let .integer(schema)? = try run("PRAGMA user_version").first?.first,
                  supports(version: schema) else { throw invalid }
            let definitions = schema == 1 ? [projects, state] : [projectOptions, projects, state]
            guard try run("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name")
                    == definitions.map({ [.text($0)] }),
                  try run("PRAGMA integrity_check(1)") == [[.text("ok")]],
                  try run("PRAGMA foreign_key_check").isEmpty else { throw invalid }

            let metadata = try run("SELECT singleton, active, revision FROM state")
            guard metadata.count == 1, metadata[0][0] == .integer(1),
                  case let .text(raw) = metadata[0][1], let active = UUID(uuidString: raw),
                  case let .integer(revision) = metadata[0][2], revision > 0 else { throw invalid }
            // The primary key prevents duplicates. A missing row produces NULL, rejected by run.
            let query = schema == 1 ? "SELECT position, id, name, symbol, layout FROM projects ORDER BY position" : """
                SELECT p.position, p.id, p.name, p.symbol, p.layout, o.payload FROM projects AS p
                LEFT JOIN project_options AS o ON o.project_id = p.id ORDER BY p.position
                """
            var ordered: [ProjectBook.Project] = []
            var payloads: [String] = []
            for row in try run(query) {
                guard row[0] == .integer(Int64(ordered.count)),
                      case let .text(key) = row[1], let id = UUID(uuidString: key), key == id.uuidString,
                      case let .text(name) = row[2], case let .text(symbol) = row[3],
                      case let .text(value) = row[4], let layout = ZoneLayout(rawValue: value) else { throw invalid }
                var options = ProjectOptions.empty
                if schema != 1 {
                    guard case let .text(payload) = row[5] else { throw invalid }
                    options = try decodeOptions(payload)
                    payloads.append(payload)
                }
                ordered.append(.init(id: id, name: name, symbol: symbol, layout: layout, options: options))
            }
            return (try ProjectBook(projects: ordered, active: active), revision, schema, payloads)
        }

        private func encodeOptions(_ options: ProjectOptions) throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(options)
            guard data.count <= maximumPayloadBytes else { throw invalid }
            return String(decoding: data, as: UTF8.self)
        }

        private func decodeOptions(_ text: String) throws -> ProjectOptions {
            guard text.utf8.count <= maximumPayloadBytes else { throw invalid }
            let options = try JSONDecoder().decode(ProjectOptions.self, from: Data(text.utf8))
            // Codable may ignore extra keys or collapse duplicates. Only accept the exact
            // canonical UTF-8 bytes that this schema writes for the decoded value.
            guard try encodeOptions(options).utf8.elementsEqual(text.utf8) else { throw invalid }
            return options
        }

        /// String equality accepts canonically equivalent Unicode. Compare the stored bytes
        /// too, so a normalization-only edit still takes the full write path.
        func identical(_ stored: [ProjectBook.Project], _ proposed: [ProjectBook.Project],
                       payloads: [String]) throws -> Bool {
            guard stored == proposed, stored.count == payloads.count else { return false }
            for (index, item) in proposed.enumerated() {
                guard item.name.utf8.elementsEqual(stored[index].name.utf8) else { return false }
                // Reuse the canonical bytes already verified during the initial snapshot.
                if item.options != .empty {
                    let encoded = try encodeOptions(item.options)
                    guard encoded.utf8.elementsEqual(payloads[index].utf8) else { return false }
                }
            }
            return true
        }

        /// The caller has matched every project against the snapshot in this transaction.
        func switchActive(to book: ProjectBook, expected: Int64) throws {
            try run("UPDATE state SET active = ?, revision = ? WHERE singleton = 1 AND revision = ?",
                    [.text(book.active.uuidString), .integer(expected + 1), .integer(expected)])
            // Each transaction has a fresh connection, so this covers every row modified.
            guard sqlite3_total_changes(handle) == 1 else { throw invalid }
            try verify(book, revision: expected + 1)
        }

        func insert(_ book: ProjectBook, revision: Int64) throws {
            for (position, project) in book.projects.enumerated() {
                try run("INSERT INTO projects(position, id, name, symbol, layout) VALUES(?, ?, ?, ?, ?)",
                        [.integer(Int64(position)), .text(project.id.uuidString), .text(project.name),
                         .text(project.symbol), .text(project.layout.rawValue)])
                try run("INSERT INTO project_options(project_id, payload) VALUES(?, ?)",
                        [.text(project.id.uuidString), .text(try encodeOptions(project.options))])
            }
            try run("INSERT INTO state(singleton, active, revision) VALUES(1, ?, ?)",
                    [.text(book.active.uuidString), .integer(revision)])
            try verify(book, revision: revision)
        }

        /// Reads the complete catalog back before the transaction may commit.
        private func verify(_ book: ProjectBook, revision: Int64) throws {
            let stored = try snapshot()
            guard stored.schema == version, stored.book == book, stored.revision == revision else { throw invalid }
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
                            guard length <= maximumPayloadBytes,
                                  let text = String(bytes: UnsafeBufferPointer(start: bytes, count: length), encoding: .utf8),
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
