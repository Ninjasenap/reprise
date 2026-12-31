import Darwin
import Foundation
import RepriseCore
import RepriseMac
import SQLite3

/// A small private database, separate from the project catalogue and its revision.
/// `team` is empty for Apple's own apps and for a local identity, whose requirement names only the identifier.
/// Versions 1 and 2 identify apps by bundle ID alone. The first save backs up the original database
/// and migrates these links with an empty location. Loaded links are sorted by AppKey.
struct DurableStore: Sendable {
    static let folder = "Durable"
    static let database = "links.sqlite"
    /// Unchanged databases for going back to older builds.
    static let backup = "links-v1.sqlite"
    static let backupV2 = "links-v2.sqlite"
    /// The first words in the name of a folder that holds a list that was set aside.
    static let asideLabel = "Undanlagda kopplingar"
    static let maximumLinks = 256
    private static let maximumBytes: Int64 = 2_097_152
    private static let applicationID = "1380992076" // RPDL
    private static let version = "3"
    private static let appsTable = """
        CREATE TABLE apps (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            location TEXT COLLATE NOCASE NOT NULL,
            team TEXT NOT NULL,
            requirement TEXT NOT NULL,
            PRIMARY KEY(bundle_id, location)
        ) STRICT
        """
    private static let placesTable = """
        CREATE TABLE places (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            location TEXT COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            linked INTEGER NOT NULL,
            PRIMARY KEY(bundle_id, location, workspace)
        ) STRICT
        """
    private static let zonesTable = """
        CREATE TABLE zones (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            location TEXT COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            display TEXT NOT NULL,
            template TEXT NOT NULL,
            zone INTEGER NOT NULL,
            fixed INTEGER NOT NULL,
            PRIMARY KEY(bundle_id, location, workspace)
        ) STRICT
        """

    // Version 2, only for reading.
    private static let appsTableV2 = """
        CREATE TABLE apps (
            bundle_id TEXT PRIMARY KEY COLLATE NOCASE NOT NULL,
            team TEXT NOT NULL,
            requirement TEXT NOT NULL
        ) STRICT
        """
    private static let placesTableV2 = """
        CREATE TABLE places (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            linked INTEGER NOT NULL,
            PRIMARY KEY(bundle_id, workspace)
        ) STRICT
        """
    private static let zonesTableV2 = """
        CREATE TABLE zones (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            display TEXT NOT NULL,
            template TEXT NOT NULL,
            zone INTEGER NOT NULL,
            fixed INTEGER NOT NULL,
            PRIMARY KEY(bundle_id, workspace)
        ) STRICT
        """

    // Version 1, only for reading.
    private static let oldLinksTable = """
        CREATE TABLE links (
            bundle_id TEXT PRIMARY KEY COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            team TEXT NOT NULL,
            requirement TEXT NOT NULL
        ) STRICT
        """
    private static let oldSharesTable = """
        CREATE TABLE shares (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            PRIMARY KEY(bundle_id, workspace)
        ) STRICT
        """
    private static let oldZonesTable = """
        CREATE TABLE zones (
            bundle_id TEXT COLLATE NOCASE NOT NULL,
            workspace TEXT NOT NULL,
            display TEXT NOT NULL,
            template TEXT NOT NULL,
            zone INTEGER NOT NULL,
            PRIMARY KEY(bundle_id, workspace)
        ) STRICT
        """

    /// What stopped a read. `load` and `save` report every one of these as `DurableFailure.storage`, as before.
    /// Only `problem` and `setAside` tell them apart.
    private enum Refusal: Error {
        case busy, folder, sidecar, journal, database, content, newer

        var problem: ProjectStore.StartProblem {
            switch self {
            case .busy: .busy
            case .folder: .folder
            case .sidecar: .sidecar
            case .journal: .journal
            case .database: .database
            case .content: .content
            case .newer: .newer
            }
        }
    }

    private let parent: String
    private var path: String { parent + "/" + Self.folder + "/" + Self.database }

    /// The folder that holds the list, for showing it to the user.
    var location: URL { URL(fileURLWithPath: parent + "/" + Self.folder, isDirectory: true) }

    /// The directory must already exist when saving. Only the private subfolder is created here.
    init(directory: URL) {
        let raw = directory.path
        // NOFOLLOW also rejects the system /var alias for /private/var.
        parent = raw.hasPrefix("/var/") ? "/private" + raw : raw
    }

    /// Reading never creates a folder or database.
    func load() throws -> [DurableLink] {
        try reported { try withFolder(create: false, read) ?? [] }
    }

    /// Why the list cannot be read, in the causes that `ProjectStore.StartProblem` names for the list of
    /// workspaces. Found by reading again with the checks of `load`, so it can never disagree with them.
    /// `unknown` when the list can be read or is absent.
    func problem() -> ProjectStore.StartProblem {
        do {
            _ = try withFolder(create: false, read)
            return .unknown
        } catch { return (error as? Refusal)?.problem ?? .content }
    }

    /// Moves the list and what lies beside it to a new folder in the same folder, so that the next read gives an
    /// empty list. Nothing is deleted or overwritten. The list is read once more under the folder's lock, and one
    /// that can be read, is held by another program or comes from a later version stays where it is. Returns the
    /// name of the new folder.
    func setAside(now: Date = Date()) throws -> String {
        let moved: String? = try reported {
            try withFolder(create: false) { fd -> String in
                let seen: ProjectStore.StartProblem
                do {
                    _ = try read(fd)
                    seen = .unknown
                } catch { seen = (error as? Refusal)?.problem ?? .content }
                guard SavedFileTrouble.canStartOver(seen) else { throw DurableFailure.conflict }
                // The database goes before its journal, so that a move that is cut short never leaves the
                // database alone, looking whole without the journal that repairs it.
                let items = ["", "-journal", "-wal", "-shm"].map { Self.database + $0 }
                    .filter { AsideFolder.present($0, in: fd) }
                guard let target = AsideFolder.move(items, in: fd, label: Self.asideLabel, now: now)
                else { throw DurableFailure.storage }
                return target
            }
        }
        guard let moved else { throw DurableFailure.conflict }
        return moved
    }

    private func read(_ fd: Int32) throws -> [DurableLink] {
        guard let before = try inspect(fd) else { return [] }
        let links = try transaction(writing: false) { db, empty in try empty ? [] : Self.read(db) }
        try confirm(fd, before)
        return links
    }

    private func reported<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch is Refusal { throw DurableFailure.storage }
    }

    /// Compares and replaces the complete list inside one write transaction.
    func save(_ links: [DurableLink], replacing expected: [DurableLink]) throws {
        guard links.count <= Self.maximumLinks else { throw DurableFailure.limit }
        guard Set(links.map(\.app.appKey)).count == links.count else { throw DurableFailure.invalid }
        let next = Self.sorted(links), previous = Self.sorted(expected)

        let saved: Void? = try reported { try withFolder(create: true) { fd -> Void in
            if try inspect(fd) == nil {
                guard previous.isEmpty else { throw DurableFailure.conflict }
                let file = openat(fd, Self.database, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
                guard file >= 0 else { throw DurableFailure.storage }
                close(file)
            }
            guard let before = try inspect(fd) else { throw DurableFailure.storage }
            // Reading first also settles a journal left by a crash, so the copy is complete.
            let original = try transaction(writing: false) { db, empty -> String? in
                guard !empty else { return nil }
                let version = try Self.storedVersion(db)
                if version != Self.version {
                    guard try Self.read(db) == previous else { throw DurableFailure.conflict }
                }
                return version
            }
            if let original, original != Self.version {
                try copyOld(fd, to: original == "1" ? Self.backup : Self.backupV2)
            }
            try transaction(writing: true) { db, empty in
                guard try (empty ? nil : Self.storedVersion(db)) == original,
                      try (empty ? [] : Self.read(db)) == previous else { throw DurableFailure.conflict }
                if original != Self.version {
                    if let original {
                        let tables = original == "1" ? ["zones", "shares", "links"] : ["zones", "places", "apps"]
                        for table in tables { try Self.run(db, "DROP TABLE " + table) }
                    }
                    try Self.run(db, "PRAGMA application_id = " + Self.applicationID)
                    try Self.run(db, "PRAGMA user_version = " + Self.version)
                    for table in [Self.appsTable, Self.placesTable, Self.zonesTable] { try Self.run(db, table) }
                }
                try Self.write(next, to: db)
                guard try Self.read(db) == next, try Self.fitsWithinLimit(db) else { throw DurableFailure.storage }
            }
            try confirm(fd, before)
        } }
        guard saved != nil else { throw DurableFailure.storage }
    }

    private static func sorted(_ links: [DurableLink]) -> [DurableLink] {
        links.sorted { $0.app.appKey < $1.app.appKey }
    }

    // MARK: - Private files

    /// Returns nil only when a read finds that the folder does not exist.
    private func withFolder<T>(create: Bool, _ body: (Int32) throws -> T) throws -> T? {
        guard LocalPath.components(parent) != nil, path.utf8.count < Int(PATH_MAX) - 80
        else { throw Refusal.folder }
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
        let root = Darwin.open(parent, flags | O_NOFOLLOW_ANY)
        if root < 0, errno == ENOENT, !create { return nil }
        guard root >= 0 else { throw Refusal.folder }
        defer { close(root) }
        var info = stat()
        guard fstat(root, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0
        else { throw Refusal.folder }
        if create, mkdirat(root, Self.folder, 0o700) != 0, errno != EEXIST { throw Refusal.folder }
        let fd = openat(root, Self.folder, flags | O_NOFOLLOW)
        if fd < 0, errno == ENOENT, !create { return nil }
        guard fd >= 0 else { throw Refusal.folder }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, Self.isPrivate(fd, info, mode: 0o700) else { throw Refusal.folder }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw errno == EWOULDBLOCK ? Refusal.busy : Refusal.folder }
        defer { _ = flock(fd, LOCK_UN) }
        return try body(fd)
    }

    private static func isPrivate(_ fd: Int32, _ info: stat, mode: mode_t) -> Bool {
        guard info.st_uid == geteuid(), info.st_mode & 0o7777 == mode else { return false }
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
        acl_free(UnsafeMutableRawPointer(acl))
        return false
    }

    /// `fault` names the file to the user when it is not an ordinary private file within the limit.
    private func file(_ folder: Int32, _ name: String, limit: Int64, fault: Refusal) throws -> stat? {
        let fd = openat(folder, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw fault }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size <= limit, Self.isPrivate(fd, info, mode: 0o600) else { throw fault }
        return info
    }

    /// Every descriptor closes before SQLite opens, so no POSIX lock can be released early.
    private func inspect(_ folder: Int32) throws -> stat? {
        let main = try file(folder, Self.database, limit: Self.maximumBytes, fault: .database)
        // A private rollback journal may remain after a crash. SQLite owns recovery.
        let journal = try file(folder, Self.database + "-journal", limit: 2 * Self.maximumBytes, fault: .journal)
        guard main != nil || journal == nil else { throw Refusal.journal }
        guard try file(folder, Self.database + "-wal", limit: 0, fault: .sidecar) == nil,
              try file(folder, Self.database + "-shm", limit: 0, fault: .sidecar) == nil else { throw Refusal.sidecar }
        return main
    }

    private func confirm(_ folder: Int32, _ expected: stat) throws {
        guard let current = try inspect(folder), current.st_dev == expected.st_dev,
              current.st_ino == expected.st_ino else { throw Refusal.database }
    }

    /// The caller holds the folder lock, and no journal remains. Replaces an earlier copy in one step.
    private func copyOld(_ folder: Int32, to backup: String) throws {
        guard try file(folder, Self.database + "-journal", limit: 0, fault: .journal) == nil
        else { throw DurableFailure.storage }
        let source = openat(folder, Self.database, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard source >= 0 else { throw DurableFailure.storage }
        defer { close(source) }
        let draft = backup + ".new"
        if unlinkat(folder, draft, 0) != 0, errno != ENOENT { throw DurableFailure.storage }
        let target = openat(folder, draft, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard target >= 0 else { throw DurableFailure.storage }
        defer { close(target) }
        guard fcopyfile(source, target, nil, copyfile_flags_t(COPYFILE_DATA)) == 0,
              fcntl(target, F_FULLFSYNC) == 0,
              renameat(folder, draft, folder, backup) == 0, fsync(folder) == 0
        else { throw DurableFailure.storage }
    }

    // MARK: - SQLite

    /// Tells `body` whether the database is still empty, as after an interrupted first save.
    private func transaction<T>(writing: Bool, _ body: (OpaquePointer, Bool) throws -> T) throws -> T {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        let opened = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        guard opened == SQLITE_OK, let db = handle else { throw Self.refusal(opened) }
        try Self.run(db, "PRAGMA trusted_schema = OFF")
        try Self.run(db, "PRAGMA fullfsync = ON")
        try Self.run(db, "PRAGMA synchronous = EXTRA")
        guard try Self.run(db, "PRAGMA journal_mode") == [["delete"]] else { throw Refusal.content }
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
        for table in ["zones", "places", "apps"] { try run(db, "DELETE FROM " + table) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for link in links {
            let id = link.app.bundleID, location = link.app.location
            try run(db, "INSERT INTO apps(bundle_id, location, team, requirement) VALUES(?, ?, ?, ?)",
                    [id, location, link.app.team, link.app.requirement])
            for (places, linked) in [(link.workspaces, "1"), (link.excluded, "0")] {
                for workspace in places {
                    try run(db, "INSERT INTO places(bundle_id, location, workspace, linked) VALUES(?, ?, ?, ?)",
                            [id, location, workspace.uuidString, linked])
                }
            }
            for (workspace, zone) in link.zones {
                let template = String(decoding: try encoder.encode(zone.template), as: UTF8.self)
                try run(db, "INSERT INTO zones(bundle_id, location, workspace, display, template, zone, fixed) VALUES(?, ?, ?, ?, ?, ?, ?)",
                        [id, location, workspace.uuidString, zone.display, template, String(zone.index), zone.fixed ? "1" : "0"])
            }
        }
    }

    private static func fitsWithinLimit(_ db: OpaquePointer) throws -> Bool {
        guard let pagesText = try run(db, "PRAGMA page_count").first?.first,
              let sizeText = try run(db, "PRAGMA page_size").first?.first,
              let pages = Int64(pagesText), let pageSize = Int64(sizeText) else { return false }
        let (bytes, overflow) = pages.multipliedReportingOverflow(by: pageSize)
        return !overflow && bytes <= maximumBytes
    }

    private static func storedVersion(_ db: OpaquePointer) throws -> String {
        guard try run(db, "PRAGMA application_id") == [[applicationID]],
              let stored = try run(db, "PRAGMA user_version").first?.first,
              let number = Int(stored), let current = Int(version) else { throw Refusal.content }
        guard number <= current else { throw Refusal.newer }
        guard number >= 1 else { throw Refusal.content }
        return stored
    }

    /// Any unexpected value rejects the whole list. A link is never partly restored.
    private static func read(_ db: OpaquePointer) throws -> [DurableLink] {
        let stored = try storedVersion(db)
        let schema = switch stored {
        case "1": [oldLinksTable, oldSharesTable, oldZonesTable]
        case "2": [appsTableV2, placesTableV2, zonesTableV2]
        default: [appsTable, placesTable, zonesTable]
        }
        guard try run(db, "SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name") == schema.map({ [$0] }),
              try run(db, "PRAGMA integrity_check(1)") == [["ok"]] else { throw Refusal.content }

        // Project both older schemas onto the same columns without guessing a location.
        let location = stored == version ? "location" : "''"
        let old = stored == "1"
        // Version 1 kept the owner apart from the shares. All of them become equal places.
        let places = try run(db, old ? """
            SELECT bundle_id, '', workspace, 1 FROM links UNION ALL SELECT bundle_id, '', workspace, 1 FROM shares
            """ : "SELECT bundle_id, \(location), workspace, linked FROM places")
        var linked: [AppKey: Set<UUID>] = [:], excluded: [AppKey: Set<UUID>] = [:]
        for row in places {
            let id = try identifier(row[2]), key = AppKey(bundleID: row[0], location: row[1])
            let added = switch row[3] {
            case "1": linked[key, default: []].insert(id).inserted
            case "0": excluded[key, default: []].insert(id).inserted
            default: throw DurableFailure.storage
            }
            guard added else { throw DurableFailure.storage }
        }
        var zones: [AppKey: [UUID: SharedZone]] = [:]
        let zoneQuery = "SELECT bundle_id, \(location), workspace, display, template, zone, \(old ? "0" : "fixed") FROM zones"
        for row in try run(db, zoneQuery) {
            let workspace = try identifier(row[2]), key = AppKey(bundleID: row[0], location: row[1])
            guard ["0", "1"].contains(row[6]),
                  let template = try? JSONDecoder().decode(ZoneTemplate.self, from: Data(row[4].utf8)),
                  let index = Int(row[5]),
                  let zone = SharedZone(display: row[3], template: template, index: index, fixed: row[6] == "1"),
                  zones[key]?[workspace] == nil else { throw DurableFailure.storage }
            zones[key, default: [:]][workspace] = zone
        }
        let appQuery = "SELECT bundle_id, \(location), team, requirement FROM \(old ? "links" : "apps")"
        let links = try run(db, appQuery).map { row in
            let key = AppKey(bundleID: row[0], location: row[1])
            guard let app = LinkApp(bundleID: row[0], location: row[1], team: row[2], requirement: row[3]),
                  let link = DurableLink(app: app, workspaces: linked.removeValue(forKey: key) ?? [],
                                         zones: zones.removeValue(forKey: key) ?? [:],
                                         excluded: excluded.removeValue(forKey: key) ?? [])
            else { throw DurableFailure.storage }
            return link
        }
        // Anything left over belongs to no app.
        guard linked.isEmpty, excluded.isEmpty, zones.isEmpty, links.count <= maximumLinks
        else { throw DurableFailure.storage }
        return sorted(links)
    }

    private static func identifier(_ text: String) throws -> UUID {
        guard let id = UUID(uuidString: text), id.uuidString == text else { throw DurableFailure.storage }
        return id
    }

    /// A database that another program holds is busy, not damaged. Any other code is reported as before.
    private static func refusal(_ code: Int32) -> any Error {
        switch code & 0xFF {
        case SQLITE_BUSY, SQLITE_LOCKED: Refusal.busy
        default: DurableFailure.storage
        }
    }

    /// Only constants enter SQL text. Stored values always use bound parameters.
    @discardableResult
    private static func run(_ db: OpaquePointer, _ sql: String, _ values: [String] = []) throws -> [[String]] {
        var prepared: OpaquePointer?
        let ready = sqlite3_prepare_v2(db, sql, -1, &prepared, nil)
        guard ready == SQLITE_OK, let statement = prepared else { throw refusal(ready) }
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
            case let code: throw refusal(code)
            }
        }
    }
}
