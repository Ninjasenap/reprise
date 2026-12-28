import Darwin
import Foundation
import SQLite3

/// Stores profile references apart from the project catalogue, in a private directory of their own.
/// Reading never creates files. Only names entered by the user are stored.
package struct ProfileStore: Sendable {
    package enum Failure: String, LocalizedError {
        case unsafe = "Reprise kunde inte läsa eller spara profilkopplingarna säkert. Kontrollera dem i menyn innan du försöker igen."
        case changed = "Profilkopplingarna har ändrats. Öppna menyn igen."

        package var errorDescription: String? { rawValue }
    }

    static let folderName = "ProfileLinks"
    static let databaseName = "profiles.sqlite"
    private static let applicationID = "1380992326" // 0x52504546, RPEF
    private static let maximumBytes: Int64 = 1_048_576

    private static let profiles = """
        CREATE TABLE profiles (
            id TEXT PRIMARY KEY NOT NULL,
            label TEXT NOT NULL,
            directory TEXT NOT NULL UNIQUE
        ) STRICT
        """
    private static let workspaceProfiles = """
        CREATE TABLE workspace_profiles (
            workspace_id TEXT PRIMARY KEY NOT NULL,
            profile_id TEXT NOT NULL REFERENCES profiles(id),
            reopen INTEGER NOT NULL CHECK(reopen IN (0, 1))
        ) STRICT
        """

    /// Version 2 adds the second choice. It is written only when a workspace uses that choice, so
    /// earlier builds can read every other file.
    private static let alongsideProfiles = """
        CREATE TABLE workspace_profiles (
            workspace_id TEXT PRIMARY KEY NOT NULL,
            profile_id TEXT NOT NULL REFERENCES profiles(id),
            reopen INTEGER NOT NULL CHECK(reopen IN (0, 1)),
            alongside INTEGER NOT NULL CHECK(alongside IN (0, 1))
        ) STRICT
        """

    private let directory: URL

    /// The parent must already exist and be private to the current user.
    package init(directory: URL) {
        self.directory = directory
    }

    package func load() throws -> ProfileBook {
        try withDatabase(create: false) { path in
            try Self.transaction(path, writing: false) { try Self.read($0) ?? ProfileBook() }
        } ?? ProfileBook()
    }

    /// Replace the stored value only if it still equals the value the caller reviewed.
    package func save(_ book: ProfileBook, expected: ProfileBook) throws {
        let saved: Void? = try withDatabase(create: true) { path in
            try Self.transaction(path, writing: true) { db in
                let current = try Self.read(db)
                guard (current ?? ProfileBook()) == expected else { throw Failure.changed }
                let alongside = book.links.values.contains { $0.alongside }
                if current != nil {
                    try db.run("DROP TABLE workspace_profiles")
                    try db.run("DROP TABLE profiles")
                }
                try db.run("PRAGMA application_id = \(Self.applicationID)")
                try db.run("PRAGMA user_version = \(alongside ? 2 : 1)")
                try db.run(Self.profiles)
                try db.run(alongside ? Self.alongsideProfiles : Self.workspaceProfiles)
                for profile in book.profiles {
                    try db.run("INSERT INTO profiles(id, label, directory) VALUES(?, ?, ?)",
                               [profile.id.uuidString, profile.label, profile.directory.name])
                }
                for (workspace, link) in book.links {
                    let values = [workspace.uuidString, link.profile.uuidString, link.reopen ? "1" : "0"]
                        + (alongside ? [link.alongside ? "1" : "0"] : [])
                    let marks = values.map { _ in "?" }.joined(separator: ", ")
                    try db.run("INSERT INTO workspace_profiles VALUES(\(marks))", values)
                }
                guard try Self.read(db) == book else { throw Failure.unsafe }
            }
        }
        guard saved != nil else { throw Failure.unsafe }
    }

    // MARK: - Private files

    /// Returns nil only when nothing has been stored and `create` is false.
    private func withDatabase<T>(create: Bool, _ body: (String) throws -> T) throws -> T? {
        let path = directory.path
        guard directory.isFileURL, path.hasPrefix("/"), !path.utf8.contains(0),
              path.utf8.count < Int(PATH_MAX) - 80 else { throw Failure.unsafe }
        // NOFOLLOW also rejects the system /var alias for /private/var.
        let physical = path.hasPrefix("/var/") ? "/private" + path : path
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC

        let parent = Darwin.open(physical, flags | O_NOFOLLOW_ANY)
        guard parent >= 0 else {
            if errno == ENOENT, !create { return nil }
            throw Failure.unsafe
        }
        defer { close(parent) }
        _ = try Self.requirePrivate(parent, type: S_IFDIR, mode: 0o700)

        if create, mkdirat(parent, Self.folderName, 0o700) != 0, errno != EEXIST { throw Failure.unsafe }
        let folder = openat(parent, Self.folderName, flags | O_NOFOLLOW)
        guard folder >= 0 else {
            if errno == ENOENT, !create { return nil }
            throw Failure.unsafe
        }
        defer { close(folder) }
        _ = try Self.requirePrivate(folder, type: S_IFDIR, mode: 0o700)
        // Also serializes inspection, since closing a descriptor drops SQLite's POSIX locks.
        guard flock(folder, LOCK_EX | LOCK_NB) == 0 else { throw Failure.unsafe }
        defer { _ = flock(folder, LOCK_UN) }

        let name = Self.databaseName
        guard try Self.inspect(folder, name + "-wal", limit: 0) == nil,
              try Self.inspect(folder, name + "-shm", limit: 0) == nil else { throw Failure.unsafe }
        // SQLite may roll back an interrupted write, but only from a private regular file.
        let journal = try Self.inspect(folder, name + "-journal", limit: 2 * Self.maximumBytes)
        var existing = try Self.inspect(folder, name, limit: Self.maximumBytes)
        if existing == nil {
            guard journal == nil else { throw Failure.unsafe }
            guard create else { return nil }
            let file = openat(folder, name, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard file >= 0 else { throw Failure.unsafe }
            close(file)
            existing = try Self.inspect(folder, name, limit: Self.maximumBytes)
        }
        guard let before = existing else { throw Failure.unsafe }
        let result = try body(physical + "/" + Self.folderName + "/" + name)
        guard let after = try Self.inspect(folder, name, limit: Self.maximumBytes),
              after.st_dev == before.st_dev, after.st_ino == before.st_ino else { throw Failure.unsafe }
        return result
    }

    private static func inspect(_ folder: Int32, _ name: String, limit: Int64) throws -> stat? {
        let file = openat(folder, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard file >= 0 else {
            if errno == ENOENT { return nil }
            throw Failure.unsafe
        }
        defer { close(file) }
        let info = try requirePrivate(file, type: S_IFREG, mode: 0o600)
        guard info.st_nlink == 1, info.st_size <= limit else { throw Failure.unsafe }
        return info
    }

    private static func requirePrivate(_ descriptor: Int32, type: mode_t, mode: mode_t) throws -> stat {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & S_IFMT == type, info.st_mode & 0o7777 == mode else { throw Failure.unsafe }
        if let acl = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) {
            acl_free(UnsafeMutableRawPointer(acl))
            throw Failure.unsafe
        }
        guard errno == ENOENT else { throw Failure.unsafe }
        return info
    }

    // MARK: - SQLite

    /// Returns nil for a file that was created but never initialized. Anything unknown is an error.
    private static func read(_ db: Database) throws -> ProfileBook? {
        let schema = try db.run("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name")
        let identity = try db.run("PRAGMA application_id") + db.run("PRAGMA user_version")
        if schema.isEmpty, identity == [["0"], ["0"]] { return nil }
        let alongside = identity == [[applicationID], ["2"]]
        guard alongside || identity == [[applicationID], ["1"]],
              schema == [[profiles], [alongside ? alongsideProfiles : workspaceProfiles]],
              try db.run("PRAGMA integrity_check(1)") == [["ok"]],
              try db.run("PRAGMA foreign_key_check").isEmpty else { throw Failure.unsafe }

        var book = ProfileBook()
        for row in try db.run("SELECT id, label, directory FROM profiles ORDER BY rowid") {
            try book.add(id: identifier(row[0]), label: row[1], directory: row[2])
        }
        for row in try db.run("SELECT * FROM workspace_profiles") {
            let workspace = try identifier(row[0])
            try book.link(workspace, to: identifier(row[1]))
            try book.setReopen(row[2] == "1", for: workspace)
            if alongside { try book.setAlongside(row[3] == "1", for: workspace) }
        }
        return book
    }

    private static func identifier(_ text: String) throws -> UUID {
        guard let id = UUID(uuidString: text), id.uuidString == text else { throw Failure.unsafe }
        return id
    }

    private static func transaction<T>(_ path: String, writing: Bool, _ body: (Database) throws -> T) throws -> T {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let handle, sqlite3_db_readonly(handle, "main") == 0 else { throw Failure.unsafe }
        let db = Database(handle: handle)
        try db.run("PRAGMA trusted_schema = OFF")
        try db.run("PRAGMA foreign_keys = ON")
        try db.run("PRAGMA fullfsync = ON")
        try db.run("PRAGMA synchronous = EXTRA")
        guard try db.run("PRAGMA trusted_schema") == [["0"]],
              try db.run("PRAGMA foreign_keys") == [["1"]],
              try db.run("PRAGMA journal_mode") == [["delete"]] else { throw Failure.unsafe }
        try db.run(writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body(db)
            try db.run("COMMIT")
            return result
        } catch {
            _ = try? db.run("ROLLBACK")
            // Stored values that fail validation are damage, not mistakes in the user's input.
            throw error as? Failure ?? Failure.unsafe
        }
    }

    private struct Database {
        let handle: OpaquePointer

        /// Values are always bound. STRICT column types convert the stored integer flag.
        @discardableResult
        func run(_ sql: String, _ arguments: [String] = []) throws -> [[String]] {
            var prepared: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared
            else { throw Failure.unsafe }
            defer { sqlite3_finalize(statement) }
            guard Int(sqlite3_bind_parameter_count(statement)) == arguments.count else { throw Failure.unsafe }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (index, value) in arguments.enumerated() {
                guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK
                else { throw Failure.unsafe }
            }
            var rows: [[String]] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_DONE:
                    return rows
                case SQLITE_ROW:
                    rows.append(try (0..<sqlite3_column_count(statement)).map { column -> String in
                        guard let bytes = sqlite3_column_text(statement, column) else { throw Failure.unsafe }
                        let length = Int(sqlite3_column_bytes(statement, column))
                        guard length <= 4096,
                              let text = String(bytes: UnsafeBufferPointer(start: bytes, count: length), encoding: .utf8)
                        else { throw Failure.unsafe }
                        return text
                    })
                default:
                    throw Failure.unsafe
                }
            }
        }
    }
}
