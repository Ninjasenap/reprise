import Darwin
import Foundation
import RepriseCore
import SQLite3

/// A small private database, separate from the project catalogue and its revision.
/// `team` is empty for Apple's own apps. Builds before saved links for Apple apps refuse such a list.
/// Order is not significant. Loaded links are sorted by bundle identifier.
struct DurableStore: Sendable {
    static let folder = "Durable"
    static let database = "links.sqlite"
    static let maximumLinks = 64
    private static let maximumBytes: Int64 = 2_097_152
    private static let applicationID = "1380992076" // RPDL
    private static let version = "1"
    private static let linksTable = """
        CREATE TABLE links (
            bundle_id TEXT PRIMARY KEY COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            team TEXT NOT NULL,
            requirement TEXT NOT NULL
        ) STRICT
        """
    private static let sharesTable = """
        CREATE TABLE shares (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            PRIMARY KEY(bundle_id, workspace)
        ) STRICT
        """
    private static let zonesTable = """
        CREATE TABLE zones (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            display TEXT NOT NULL,
            template TEXT NOT NULL,
            zone INTEGER NOT NULL,
            PRIMARY KEY(bundle_id, workspace)
        ) STRICT
        """

    private let parent: String
    private var path: String { parent + "/" + Self.folder + "/" + Self.database }

    /// The directory must already exist when saving. Only the private subfolder is created here.
    init(directory: URL) {
        let raw = directory.path
        // NOFOLLOW also rejects the system /var alias for /private/var.
        parent = raw.hasPrefix("/var/") ? "/private" + raw : raw
    }

    /// Reading never creates a folder or database.
    func load() throws -> [DurableLink] {
        try withFolder(create: false) { fd -> [DurableLink] in
            guard let before = try inspect(fd) else { return [] }
            let links = try transaction(writing: false) { db, empty in try empty ? [] : Self.read(db) }
            try confirm(fd, before)
            return links
        } ?? []
    }

    /// Compares and replaces the complete list inside one write transaction.
    func save(_ links: [DurableLink], replacing expected: [DurableLink]) throws {
        guard links.count <= Self.maximumLinks else { throw DurableFailure.limit }
        guard Set(links.map(\.key)).count == links.count else { throw DurableFailure.invalid }
        let next = Self.sorted(links), previous = Self.sorted(expected)

        let saved: Void? = try withFolder(create: true) { fd -> Void in
            if try inspect(fd) == nil {
                guard previous.isEmpty else { throw DurableFailure.conflict }
                let file = openat(fd, Self.database, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
                guard file >= 0 else { throw DurableFailure.storage }
                close(file)
            }
            guard let before = try inspect(fd) else { throw DurableFailure.storage }
            try transaction(writing: true) { db, empty in
                if empty {
                    try Self.run(db, "PRAGMA application_id = " + Self.applicationID)
                    try Self.run(db, "PRAGMA user_version = " + Self.version)
                    for table in [Self.linksTable, Self.sharesTable, Self.zonesTable] { try Self.run(db, table) }
                }
                guard try Self.read(db) == previous else { throw DurableFailure.conflict }
                try Self.write(next, to: db)
                guard try Self.read(db) == next else { throw DurableFailure.storage }
            }
            try confirm(fd, before)
        }
        guard saved != nil else { throw DurableFailure.storage }
    }

    private static func sorted(_ links: [DurableLink]) -> [DurableLink] {
        links.sorted { $0.key < $1.key }
    }

    // MARK: - Private files

    /// Returns nil only when a read finds that the folder does not exist.
    private func withFolder<T>(create: Bool, _ body: (Int32) throws -> T) throws -> T? {
        guard LocalPath.components(parent) != nil, path.utf8.count < Int(PATH_MAX) - 80
        else { throw DurableFailure.storage }
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
        let root = Darwin.open(parent, flags | O_NOFOLLOW_ANY)
        if root < 0, errno == ENOENT, !create { return nil }
        guard root >= 0 else { throw DurableFailure.storage }
        defer { close(root) }
        var info = stat()
        guard fstat(root, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0
        else { throw DurableFailure.storage }
        if create, mkdirat(root, Self.folder, 0o700) != 0, errno != EEXIST { throw DurableFailure.storage }
        let fd = openat(root, Self.folder, flags | O_NOFOLLOW)
        if fd < 0, errno == ENOENT, !create { return nil }
        guard fd >= 0 else { throw DurableFailure.storage }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, Self.isPrivate(fd, info, mode: 0o700),
              flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw DurableFailure.storage }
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
        guard fd >= 0 else { throw DurableFailure.storage }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size <= limit, Self.isPrivate(fd, info, mode: 0o600) else { throw DurableFailure.storage }
        return info
    }

    /// Every descriptor closes before SQLite opens, so no POSIX lock can be released early.
    private func inspect(_ folder: Int32) throws -> stat? {
        let main = try file(folder, Self.database, limit: Self.maximumBytes)
        // A private rollback journal may remain after a crash. SQLite owns recovery.
        let journal = try file(folder, Self.database + "-journal", limit: 2 * Self.maximumBytes)
        guard main != nil || journal == nil,
              try file(folder, Self.database + "-wal", limit: 0) == nil,
              try file(folder, Self.database + "-shm", limit: 0) == nil else { throw DurableFailure.storage }
        return main
    }

    private func confirm(_ folder: Int32, _ expected: stat) throws {
        guard let current = try inspect(folder), current.st_dev == expected.st_dev,
              current.st_ino == expected.st_ino else { throw DurableFailure.storage }
    }

    // MARK: - SQLite

    /// Tells `body` whether the database is still empty, as after an interrupted first save.
    private func transaction<T>(writing: Bool, _ body: (OpaquePointer, Bool) throws -> T) throws -> T {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let db = handle else { throw DurableFailure.storage }
        try Self.run(db, "PRAGMA trusted_schema = OFF")
        try Self.run(db, "PRAGMA fullfsync = ON")
        try Self.run(db, "PRAGMA synchronous = EXTRA")
        guard try Self.run(db, "PRAGMA journal_mode") == [["delete"]] else { throw DurableFailure.storage }
        // Counting pages first rolls back a leftover journal. BEGIN IMMEDIATE would add a page.
        let empty = try Self.run(db, "PRAGMA page_count") == [["0"]]
        try Self.run(db, writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body(db, empty)
            try Self.run(db, "COMMIT")
            return result
        } catch {
            _ = try? Self.run(db, "ROLLBACK")
            throw error
        }
    }

    private static func write(_ links: [DurableLink], to db: OpaquePointer) throws {
        for table in ["zones", "shares", "links"] { try run(db, "DELETE FROM " + table) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for link in links {
            let id = link.app.bundleID
            try run(db, "INSERT INTO links(bundle_id, workspace, team, requirement) VALUES(?, ?, ?, ?)",
                    [id, link.app.workspace.uuidString, link.app.team, link.app.requirement])
            for share in link.shares {
                try run(db, "INSERT INTO shares(bundle_id, workspace) VALUES(?, ?)", [id, share.uuidString])
            }
            for (workspace, zone) in link.zones {
                let template = String(decoding: try encoder.encode(zone.template), as: UTF8.self)
                try run(db, "INSERT INTO zones(bundle_id, workspace, display, template, zone) VALUES(?, ?, ?, ?, ?)",
                        [id, workspace.uuidString, zone.display, template, String(zone.index)])
            }
        }
    }

    /// Any unexpected value rejects the whole list. A rule is never partly restored.
    private static func read(_ db: OpaquePointer) throws -> [DurableLink] {
        guard try run(db, "PRAGMA application_id") == [[applicationID]],
              try run(db, "PRAGMA user_version") == [[version]],
              try run(db, "SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name")
                == [[linksTable], [sharesTable], [zonesTable]],
              try run(db, "PRAGMA integrity_check(1)") == [["ok"]] else { throw DurableFailure.storage }

        var shares: [String: Set<UUID>] = [:]
        for row in try run(db, "SELECT bundle_id, workspace FROM shares") {
            shares[row[0], default: []].insert(try identifier(row[1]))
        }
        var zones: [String: [UUID: SharedZone]] = [:]
        for row in try run(db, "SELECT bundle_id, workspace, display, template, zone FROM zones") {
            let workspace = try identifier(row[1])
            guard let template = try? JSONDecoder().decode(ZoneTemplate.self, from: Data(row[3].utf8)),
                  let index = Int(row[4]),
                  let zone = SharedZone(display: row[2], template: template, index: index)
            else { throw DurableFailure.storage }
            zones[row[0], default: [:]][workspace] = zone
        }
        let links = try run(db, "SELECT bundle_id, workspace, team, requirement FROM links").map { row in
            guard let app = LinkApp(workspace: try identifier(row[1]), bundleID: row[0],
                                      team: row[2], requirement: row[3]),
                  let link = DurableLink(app: app, shares: shares.removeValue(forKey: row[0]) ?? [],
                                         zones: zones.removeValue(forKey: row[0]) ?? [:])
            else { throw DurableFailure.storage }
            return link
        }
        // Anything left over belongs to no link.
        guard shares.isEmpty, zones.isEmpty, links.count <= maximumLinks else { throw DurableFailure.storage }
        return sorted(links)
    }

    private static func identifier(_ text: String) throws -> UUID {
        guard let id = UUID(uuidString: text), id.uuidString == text else { throw DurableFailure.storage }
        return id
    }

    /// Only constants enter SQL text. Stored values always use bound parameters.
    @discardableResult
    private static func run(_ db: OpaquePointer, _ sql: String, _ values: [String] = []) throws -> [[String]] {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared
        else { throw DurableFailure.storage }
        defer { sqlite3_finalize(statement) }
        guard Int(sqlite3_bind_parameter_count(statement)) == values.count else { throw DurableFailure.storage }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK
            else { throw DurableFailure.storage }
        }
        var rows: [[String]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW:
                rows.append(try (0..<sqlite3_column_count(statement)).map { column in
                    guard let bytes = sqlite3_column_text(statement, column) else { throw DurableFailure.storage }
                    let length = Int(sqlite3_column_bytes(statement, column))
                    guard length <= 4_096,
                          let text = String(bytes: UnsafeBufferPointer(start: bytes, count: length), encoding: .utf8),
                          !text.utf8.contains(0) else { throw DurableFailure.storage }
                    return text
                })
            default: throw DurableFailure.storage
            }
        }
    }
}
