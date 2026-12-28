import Darwin
import Foundation
import RepriseCore
import SQLite3

enum ResumeFailure: String, LocalizedError {
    case storage = "Listan över appar som öppnas igen kunde inte läsas eller sparas säkert. Inga appar öppnas från den."
    case limit = "Du kan välja högst åtta appar per arbetsyta."
    case location = "Appen måste finnas i exakt ett exemplar direkt i mappen Program."
    case identity = "Appens signatur kunde inte bekräftas, eller så är det en app som Reprise inte öppnar automatiskt."
    case linkLocation = "Appen måste ligga i en av mappar för program: Program, dina egna program eller systemets program."
    case linkIdentity = "Appens signatur kunde inte bekräftas."
    case launch = "Appen kunde inte öppnas eller bekräftas."
    var errorDescription: String? { rawValue }
}

/// One explicit approval. No path, name, window title or argument is ever stored.
struct ResumeApp: SignedApp {
    let workspace: UUID
    let bundleID: String
    let team: String
    let requirement: String

    init?(workspace: UUID, bundleID: String, team: String, requirement: String) {
        guard Self.allows(bundleID), Self.acceptsIdentity(team: team, requirement: requirement) else { return nil }
        self.workspace = workspace
        self.bundleID = bundleID
        self.team = team
        self.requirement = requirement
    }

    static func allows(_ bundleID: String) -> Bool { ResumePolicy.allows(bundleID) }
    static func isStandardLocation(_ url: URL) -> Bool { ResumePolicy.isStandardLocation(url) }
    static func signer(_ bundleID: String) -> String { distributed }
    static var locationFailure: ResumeFailure { .location }
    static var identityFailure: ResumeFailure { .identity }
}

/// A small private database, separate from the project catalogue and its revision.
struct ResumeStore: Sendable {
    static let maximumPerWorkspace = 8
    static let database = "resume.sqlite"
    private static let maximumBytes: Int64 = 1_048_576
    private static let applicationID = "1380995661"
    private static let version = "1"
    private static let definition = """
        CREATE TABLE resume_apps (
            workspace TEXT NOT NULL,
            bundle_id TEXT NOT NULL,
            team TEXT NOT NULL,
            requirement TEXT NOT NULL,
            PRIMARY KEY(workspace, bundle_id)
        ) STRICT
        """

    private let parent: String
    private let name: String
    private var path: String { parent + "/" + name + "/" + Self.database }

    /// The parent must already exist. Only the final, private folder is created here.
    init(folder: URL) {
        let raw = folder.deletingLastPathComponent().path
        // NOFOLLOW also rejects the system /var alias for /private/var.
        parent = raw.hasPrefix("/var/") ? "/private" + raw : raw
        name = folder.lastPathComponent
    }

    /// Reading never creates a folder or database.
    func load() throws -> [ResumeApp] {
        try withFolder(create: false) { fd -> [ResumeApp] in
            guard let before = try inspect(fd) else { return [] }
            // An interrupted first save can leave an empty file.
            guard before.st_size > 0 else { return [] }
            let apps = try transaction(writing: false) { try Self.read($0) }
            try confirm(fd, before)
            return apps
        } ?? []
    }

    /// Reads, changes and verifies the complete list inside one write transaction.
    func update(_ change: (inout [ResumeApp]) throws -> Void) throws {
        let saved: Void? = try withFolder(create: true) { fd -> Void in
            if try inspect(fd) == nil {
                let file = openat(fd, Self.database, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
                guard file >= 0 else { throw ResumeFailure.storage }
                close(file)
            }
            guard let before = try inspect(fd) else { throw ResumeFailure.storage }
            try transaction(writing: true) { db in
                if before.st_size == 0 {
                    guard try Self.run(db, "SELECT count(*) FROM sqlite_schema") == [["0"]] else {
                        throw ResumeFailure.storage
                    }
                    try Self.run(db, "PRAGMA application_id = " + Self.applicationID)
                    try Self.run(db, "PRAGMA user_version = " + Self.version)
                    try Self.run(db, Self.definition)
                }
                var apps = try Self.read(db)
                try change(&apps)
                let groups = Dictionary(grouping: apps, by: \.workspace)
                guard groups.count <= ProjectBook.maximumProjects,
                      groups.values.allSatisfy({ $0.count <= Self.maximumPerWorkspace }) else {
                    throw ResumeFailure.limit
                }
                apps.sort { ($0.workspace.uuidString, $0.bundleID) < ($1.workspace.uuidString, $1.bundleID) }
                try Self.run(db, "DELETE FROM resume_apps")
                for app in apps {
                    try Self.run(db, "INSERT INTO resume_apps(workspace, bundle_id, team, requirement) VALUES(?, ?, ?, ?)",
                                 [app.workspace.uuidString, app.bundleID, app.team, app.requirement])
                }
                guard try Self.read(db).count == apps.count else { throw ResumeFailure.storage }
            }
            try confirm(fd, before)
        }
        guard saved != nil else { throw ResumeFailure.storage }
    }

    // MARK: - Private files

    /// Returns nil only when a read finds that the folder does not exist.
    private func withFolder<T>(create: Bool, _ body: (Int32) throws -> T) throws -> T? {
        guard LocalPath.components(parent) != nil, LocalPath.components("/" + name)?.count == 1,
              path.utf8.count < Int(PATH_MAX) - 80 else { throw ResumeFailure.storage }
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
        let root = Darwin.open(parent, flags | O_NOFOLLOW_ANY)
        if root < 0, errno == ENOENT, !create { return nil }
        guard root >= 0 else { throw ResumeFailure.storage }
        defer { close(root) }
        var info = stat()
        guard fstat(root, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0
        else { throw ResumeFailure.storage }
        if create, mkdirat(root, name, 0o700) != 0, errno != EEXIST { throw ResumeFailure.storage }
        let fd = openat(root, name, flags | O_NOFOLLOW)
        if fd < 0, errno == ENOENT, !create { return nil }
        guard fd >= 0 else { throw ResumeFailure.storage }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, Self.isPrivate(fd, info, mode: 0o700),
              flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw ResumeFailure.storage }
        defer { _ = flock(fd, LOCK_UN) }
        return try body(fd)
    }

    private static func isPrivate(_ fd: Int32, _ info: stat, mode: mode_t) -> Bool {
        guard info.st_uid == geteuid(), info.st_mode & 0o7777 == mode else { return false }
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
        acl_free(UnsafeMutableRawPointer(acl))
        return false
    }

    private func file(_ folder: Int32, _ name: String, limit: Int64) throws -> stat? {
        let fd = openat(folder, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw ResumeFailure.storage }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size <= limit, Self.isPrivate(fd, info, mode: 0o600) else { throw ResumeFailure.storage }
        return info
    }

    /// Every descriptor closes before SQLite opens, so no POSIX lock can be released early.
    private func inspect(_ folder: Int32) throws -> stat? {
        let main = try file(folder, Self.database, limit: Self.maximumBytes)
        // A private rollback journal may remain after a crash. SQLite owns recovery.
        let journal = try file(folder, Self.database + "-journal", limit: 2 * Self.maximumBytes)
        guard main != nil || journal == nil,
              try file(folder, Self.database + "-wal", limit: 0) == nil,
              try file(folder, Self.database + "-shm", limit: 0) == nil else { throw ResumeFailure.storage }
        return main
    }

    private func confirm(_ folder: Int32, _ expected: stat) throws {
        guard let current = try inspect(folder), current.st_dev == expected.st_dev,
              current.st_ino == expected.st_ino else { throw ResumeFailure.storage }
    }

    // MARK: - SQLite

    private func transaction<T>(writing: Bool, _ body: (OpaquePointer) throws -> T) throws -> T {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let db = handle else { throw ResumeFailure.storage }
        try Self.run(db, "PRAGMA trusted_schema = OFF")
        try Self.run(db, "PRAGMA fullfsync = ON")
        try Self.run(db, "PRAGMA synchronous = EXTRA")
        guard try Self.run(db, "PRAGMA journal_mode") == [["delete"]] else { throw ResumeFailure.storage }
        try Self.run(db, writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body(db)
            try Self.run(db, "COMMIT")
            return result
        } catch {
            _ = try? Self.run(db, "ROLLBACK")
            throw error
        }
    }

    private static func read(_ db: OpaquePointer) throws -> [ResumeApp] {
        guard try run(db, "PRAGMA application_id") == [[applicationID]],
              try run(db, "PRAGMA user_version") == [[version]],
              try run(db, "SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL") == [[definition]],
              try run(db, "PRAGMA integrity_check(1)") == [["ok"]] else { throw ResumeFailure.storage }
        return try run(db, "SELECT workspace, bundle_id, team, requirement FROM resume_apps ORDER BY workspace, bundle_id")
            .map { row in
                guard let id = UUID(uuidString: row[0]), id.uuidString == row[0],
                      let app = ResumeApp(workspace: id, bundleID: row[1], team: row[2], requirement: row[3])
                else { throw ResumeFailure.storage }
                return app
            }
    }

    /// Only constants enter SQL text. Stored values always use bound parameters.
    @discardableResult
    private static func run(_ db: OpaquePointer, _ sql: String, _ values: [String] = []) throws -> [[String]] {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared
        else { throw ResumeFailure.storage }
        defer { sqlite3_finalize(statement) }
        guard Int(sqlite3_bind_parameter_count(statement)) == values.count else { throw ResumeFailure.storage }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK
            else { throw ResumeFailure.storage }
        }
        var rows: [[String]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW:
                rows.append(try (0..<sqlite3_column_count(statement)).map { column in
                    guard let bytes = sqlite3_column_text(statement, column) else { throw ResumeFailure.storage }
                    let length = Int(sqlite3_column_bytes(statement, column))
                    guard length <= 4_096,
                          let text = String(bytes: UnsafeBufferPointer(start: bytes, count: length), encoding: .utf8),
                          !text.utf8.contains(0) else { throw ResumeFailure.storage }
                    return text
                })
            default: throw ResumeFailure.storage
            }
        }
    }
}
