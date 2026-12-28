import Darwin
import Foundation
import RepriseCore
import SQLite3

/// A private database, separate from the project catalogue.
///
/// Each save builds a complete new database and atomically renames it into place. The
/// published file therefore never has a rollback journal, and any sidecar is refused.
/// The shared directory is deliberately not locked: `ProjectStore` uses a nonblocking
/// lock there, and a theme change must never make a project save fail.
struct ThemeStore: Sendable {
    static let fileName = "themes.sqlite"
    private static let maximumBytes: off_t = 1_048_576
    private static let applicationID = 0x52505448 // RPTH
    private static let schemaVersion = 1
    private static let failure = ThemeFailure.unsafeStorage

    private static let stateTable = """
        CREATE TABLE state (
            singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
            selected TEXT NOT NULL
        ) STRICT
        """
    private static let themesTable = """
        CREATE TABLE themes (
            position INTEGER PRIMARY KEY CHECK(position >= 0),
            id TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            colors TEXT NOT NULL
        ) STRICT
        """

    let directory: URL

    /// Never creates or changes anything. A missing directory or file means no saved state.
    func load() throws -> ThemeState? {
        guard let folder = try Folder(directory, create: false) else { return nil }
        return try read(folder)
    }

    /// Refuses to replace a database that is unreadable or differs from the caller's state.
    func save(_ state: ThemeState, replacing expected: ThemeState) throws {
        guard state.isValid else { throw ThemeFailure.invalid }
        guard let folder = try Folder(directory, create: true) else { throw Self.failure }
        let original = try folder.inspect(Self.fileName)
        guard try read(folder) ?? .initial == expected else { throw ThemeFailure.conflict }

        let stage = ".themes-\(UUID().uuidString).sqlite"
        let fd = openat(folder.fd, stage, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Self.failure }
        var published = false
        defer {
            if !published { unlinkat(folder.fd, stage, 0) }
            close(fd)
        }
        var created = stat()
        guard fstat(fd, &created) == 0, Folder.isPrivate(fd, mode: 0o600) else { throw Self.failure }
        try Self.write(state, to: folder.path(stage))
        guard fsync(fd) == 0, try Self.read(folder.path(stage)) == state,
              Folder.same(try folder.inspect(stage), created),
              Folder.same(try folder.inspect(Self.fileName), original) else { throw Self.failure }

        let flags = original == nil ? UInt32(RENAME_EXCL) : 0
        guard renameatx_np(folder.fd, stage, folder.fd, Self.fileName, flags) == 0 else { throw Self.failure }
        published = true
        if fsync(folder.fd) != 0, errno != EINVAL, errno != ENOTSUP { throw Self.failure }
        guard Folder.same(try folder.inspect(Self.fileName), created) else { throw Self.failure }
    }

    private func read(_ folder: Folder) throws -> ThemeState? {
        guard let info = try folder.inspect(Self.fileName) else { return nil }
        let state = try Self.read(folder.path(Self.fileName))
        guard Folder.same(try folder.inspect(Self.fileName), info) else { throw Self.failure }
        return state
    }

    // MARK: SQLite

    private static func write(_ state: ThemeState, to path: String) throws {
        let db = try Connection(path, writable: true)
        guard try db.run("PRAGMA journal_mode = MEMORY") == [["memory"]] else { throw failure }
        try db.run("BEGIN IMMEDIATE")
        try db.run("PRAGMA application_id = \(applicationID)")
        try db.run("PRAGMA user_version = \(schemaVersion)")
        try db.run(stateTable)
        try db.run(themesTable)
        for (position, theme) in state.custom.enumerated() {
            try db.run("INSERT INTO themes(position, id, name, colors) VALUES(\(position), ?, ?, ?)",
                       [theme.id, theme.name, theme.colors.stored])
        }
        try db.run("INSERT INTO state(singleton, selected) VALUES(1, ?)", [state.selected])
        try db.run("COMMIT")
    }

    private static func read(_ path: String) throws -> ThemeState {
        let db = try Connection(path, writable: false)
        guard try db.run("PRAGMA application_id") == [["\(applicationID)"]],
              try db.run("PRAGMA user_version") == [["\(schemaVersion)"]],
              try db.run("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name")
                == [[stateTable], [themesTable]],
              try db.run("PRAGMA integrity_check(1)") == [["ok"]] else { throw failure }
        let selection = try db.run("SELECT selected FROM state")
        guard selection.count == 1 else { throw failure }
        let custom = try db.run("SELECT id, name, colors FROM themes ORDER BY position").map { row in
            guard let colors = ThemeColors(stored: row[2]) else { throw failure }
            return DialTheme(id: row[0], name: row[1], colors: colors)
        }
        let state = ThemeState(custom: custom, selected: selection[0][0])
        guard state.isValid else { throw failure }
        return state
    }

    private final class Connection {
        private let handle: OpaquePointer

        init(_ path: String, writable: Bool) throws {
            var opened: OpaquePointer?
            let mode = writable ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
            guard sqlite3_open_v2(path, &opened, mode | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
                  let handle = opened else {
                sqlite3_close(opened)
                throw failure
            }
            self.handle = handle
            try run("PRAGMA trusted_schema = OFF")
        }

        deinit { sqlite3_close(handle) }

        /// User text is always bound. Only internal integers enter the SQL string.
        @discardableResult
        func run(_ sql: String, _ arguments: [String] = []) throws -> [[String]] {
            var prepared: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared
            else { throw failure }
            defer { sqlite3_finalize(statement) }
            guard Int(sqlite3_bind_parameter_count(statement)) == arguments.count else { throw failure }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (index, text) in arguments.enumerated() {
                guard sqlite3_bind_text(statement, Int32(index + 1), text, -1, transient) == SQLITE_OK
                else { throw failure }
            }
            var rows: [[String]] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_DONE: return rows
                case SQLITE_ROW:
                    guard rows.count <= ThemeState.maximumThemes else { throw failure }
                    rows.append(try (0..<sqlite3_column_count(statement)).map { column -> String in
                        guard let bytes = sqlite3_column_text(statement, column) else { throw failure }
                        let count = Int(sqlite3_column_bytes(statement, column))
                        guard count <= 4096,
                              let text = String(bytes: UnsafeBufferPointer(start: bytes, count: count), encoding: .utf8),
                              !text.utf8.contains(0) else { throw failure }
                        return text
                    })
                default: throw failure
                }
            }
        }
    }

    // MARK: Path safety

    /// Walks from the root without following links and keeps the verified directory open.
    private final class Folder {
        let fd: Int32
        private let root: String

        /// Returns nil only when the directory is missing and may not be created.
        init?(_ directory: URL, create: Bool) throws {
            let path = directory.path
            // macOS exposes temporary files through /var, the system alias for /private/var.
            let physical = path.utf8.starts(with: "/var/".utf8) ? "/private" + path : path
            guard directory.isFileURL, physical.utf8.count < Int(PATH_MAX) - 80,
                  let parts = LocalPath.components(physical), !parts.isEmpty else { throw failure }
            let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW
            var current = Darwin.open("/", flags)
            guard current >= 0 else { throw failure }
            var verified = false
            defer { if !verified { close(current) } }
            for name in parts {
                var next = openat(current, name, flags)
                if next < 0, errno == ENOENT {
                    guard create else { return nil }
                    guard mkdirat(current, name, 0o700) == 0 || errno == EEXIST else { throw failure }
                    next = openat(current, name, flags)
                }
                guard next >= 0 else { throw failure }
                close(current)
                current = next
                var info = stat()
                guard fstat(current, &info) == 0, info.st_uid == 0 || info.st_uid == geteuid(),
                      info.st_mode & 0o022 == 0, Folder.noWritableGrants(current) else { throw failure }
            }
            guard Folder.isPrivate(current, mode: 0o700) else { throw failure }
            verified = true
            fd = current
            root = physical
        }

        deinit { close(fd) }

        func path(_ name: String) -> String { root + "/" + name }

        /// Extended ACLs can grant access beyond the POSIX mode bits.
        static func isPrivate(_ fd: Int32, mode: mode_t) -> Bool {
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o7777 == mode else { return false }
            guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
            acl_free(UnsafeMutableRawPointer(acl))
            return false
        }

        /// Ancestors may carry the standard deny-delete ACL, but no extra write grants.
        private static func noWritableGrants(_ fd: Int32) -> Bool {
            guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
            defer { acl_free(UnsafeMutableRawPointer(acl)) }
            let writes = [ACL_ADD_FILE, ACL_ADD_SUBDIRECTORY, ACL_DELETE_CHILD, ACL_DELETE,
                          ACL_WRITE_ATTRIBUTES, ACL_WRITE_EXTATTRIBUTES, ACL_WRITE_SECURITY, ACL_CHANGE_OWNER]
            var cursor = Int32(ACL_FIRST_ENTRY.rawValue)
            var item: acl_entry_t?
            while acl_get_entry(acl, cursor, &item) == 0 {
                cursor = Int32(ACL_NEXT_ENTRY.rawValue)
                var tag = ACL_UNDEFINED_TAG
                guard let item, acl_get_tag_type(item, &tag) == 0 else { return false }
                if tag == ACL_EXTENDED_DENY { continue }
                var permissions: acl_permset_t?
                guard tag == ACL_EXTENDED_ALLOW, acl_get_permset(item, &permissions) == 0, let permissions,
                      writes.allSatisfy({ acl_get_perm_np(permissions, $0) == 0 }) else { return false }
            }
            return true
        }

        static func same(_ a: stat?, _ b: stat?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            return a.st_dev == b.st_dev && a.st_ino == b.st_ino
        }

        private func entry(_ name: String) throws -> stat? {
            var info = stat()
            if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return info }
            guard errno == ENOENT else { throw failure }
            return nil
        }

        /// Requires a private, singly linked regular file without SQLite sidecars.
        func inspect(_ name: String) throws -> stat? {
            // SQLite opens by path, so that path must still lead to the verified directory.
            let current = Darwin.open(root, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
            guard current >= 0 else { throw failure }
            defer { close(current) }
            var visible = stat(), held = stat()
            guard fstat(current, &visible) == 0, fstat(fd, &held) == 0, Self.same(visible, held),
                  Self.isPrivate(fd, mode: 0o700) else { throw failure }
            for suffix in ["-journal", "-wal", "-shm"] {
                guard try entry(name + suffix) == nil else { throw failure }
            }
            guard let info = try entry(name) else { return nil }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                  info.st_size > 0, info.st_size <= maximumBytes else { throw failure }
            let file = openat(fd, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
            guard file >= 0 else { throw failure }
            defer { close(file) }
            var opened = stat()
            guard fstat(file, &opened) == 0, Self.same(opened, info), Self.isPrivate(file, mode: 0o600)
            else { throw failure }
            return info
        }
    }
}
