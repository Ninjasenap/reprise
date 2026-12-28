import Darwin
import Foundation
import RepriseCore
import SQLite3

/// Persists shortcut choices in the existing private application directory.
/// Every operation validates the location again and never repairs or creates directories.
nonisolated struct ShortcutStore {
    nonisolated enum Failure: LocalizedError {
        case unsafeLocation
        case busy
        case invalidContent
        case changed
        case notSaved

        var errorDescription: String? {
            switch self {
            case .unsafeLocation:
                "Kortkommandona kan inte läsas eller sparas säkert. "
                    + "Kontrollera ägare och behörigheter för Reprises datamapp."
            case .busy:
                "Reprises datamapp används just nu. Försök igen om en stund."
            case .invalidContent:
                "Filen med kortkommandon är skadad eller har ett format som inte stöds. "
                    + "Den har lämnats orörd."
            case .changed:
                "Kortkommandona har ändrats sedan de lästes in. "
                    + "Läs in inställningarna på nytt och försök igen."
            case .notSaved:
                "Kortkommandona kunde inte sparas. "
                    + "Kontrollera att det finns ledigt utrymme och försök igen."
            }
        }
    }

    private static let maximumBytes = 65_536
    private static let maximumPayload = 8192
    private static let fileName = "shortcuts.sqlite"
    private static let pageSize = 4096
    private static let schemaVersion: UInt32 = 1
    private static let applicationID: UInt32 = 0x5250_5253
    // SQLite stores this text verbatim, so it is also the only accepted schema.
    private static let schema = "CREATE TABLE shortcuts ("
        + "id INTEGER PRIMARY KEY CHECK (id = 1), "
        + "payload BLOB NOT NULL CHECK (typeof(payload) = 'blob'))"

    private let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// Only a missing file yields the defaults. All other problems are errors.
    func load() throws -> ShortcutSettings {
        try withFile(writing: false) { _, existing in
            try Self.read(existing)
        }
    }

    /// Compares the stored value with the expected one under the same lock as the write.
    func save(_ value: ShortcutSettings, replacing expected: ShortcutSettings) throws {
        _ = try value.bindings()
        // Read the finished image back through the strict path before touching the disk.
        guard let payload = try? Self.encode(value), payload.count <= Self.maximumPayload,
              let data = try? Self.makeDatabase(containing: payload),
              data.count <= Self.maximumBytes,
              (try? Self.decode(data)) == value
        else { throw Failure.notSaved }
        try withFile(writing: true) { folder, existing in
            guard try Self.read(existing) == expected else { throw Failure.changed }
            try Self.write(data, in: folder, replacing: existing)
        }
    }

    // MARK: - Location

    private struct Folder {
        let fd: Int32

        /// Confirms that the descriptor is private and still matches the directory entry.
        func verify(_ file: Int32, named name: String) throws -> Int {
            var opened = stat()
            var entry = stat()
            guard fstat(file, &opened) == 0, ShortcutStore.isPrivateFile(opened),
                  ShortcutStore.hasNoACL(file),
                  fstatat(fd, name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
                  opened.st_dev == entry.st_dev, opened.st_ino == entry.st_ino
            else { throw Failure.unsafeLocation }
            return Int(opened.st_size)
        }
    }

    private struct Existing {
        let folder: Folder
        let fd: Int32

        func verify() throws -> Int {
            try folder.verify(fd, named: ShortcutStore.fileName)
        }
    }

    private func withFile<T>(writing: Bool, _ body: (Folder, Existing?) throws -> T) throws -> T {
        try withDirectory(writing: writing) { folder in
            let name = Self.fileName
            // This store never creates journals, so a sidecar means foreign or partial state.
            for suffix in ["-journal", "-wal", "-shm"] {
                var sidecar = stat()
                guard fstatat(folder.fd, name + suffix, &sidecar, AT_SYMLINK_NOFOLLOW) != 0,
                      errno == ENOENT
                else { throw Failure.invalidContent }
            }
            var info = stat()
            if fstatat(folder.fd, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { throw Failure.unsafeLocation }
                return try body(folder, nil)
            }
            // Inspect before opening to avoid blocking on FIFOs or opening a device.
            guard Self.isPrivateFile(info) else { throw Failure.unsafeLocation }
            let fd = openat(folder.fd, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else { throw Failure.unsafeLocation }
            defer { close(fd) }
            let existing = Existing(folder: folder, fd: fd)
            _ = try existing.verify()
            return try body(folder, existing)
        }
    }

    private func withDirectory<T>(writing: Bool, _ body: (Folder) throws -> T) throws -> T {
        let path = directory.path
        guard directory.isFileURL, !path.utf8.contains(0),
              path.utf8.count < Int(PATH_MAX) - 80,
              URL(fileURLWithPath: path, isDirectory: directory.hasDirectoryPath)
                .absoluteString == directory.absoluteString
        else { throw Failure.unsafeLocation }
        // macOS exposes temporary files through /var, the system alias for /private/var.
        let physical = path.utf8.starts(with: "/var/".utf8) ? "/private" + path : path
        guard let parts = LocalPath.components(physical) else { throw Failure.unsafeLocation }

        let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW
        var fd = Darwin.open("/", flags)
        guard fd >= 0 else { throw Failure.unsafeLocation }
        defer { close(fd) }
        for (index, name) in parts.enumerated() {
            let next = openat(fd, name, flags)
            guard next >= 0 else { throw Failure.unsafeLocation }
            close(fd)
            fd = next
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid() || info.st_uid == 0,
                  info.st_mode & 0o022 == 0, Self.hasNoWritableGrants(fd)
            else { throw Failure.unsafeLocation }
            if index == parts.count - 1 {
                guard info.st_uid == geteuid(), info.st_mode & 0o7777 == 0o700,
                      Self.hasNoACL(fd)
                else { throw Failure.unsafeLocation }
            }
        }

        guard flock(fd, (writing ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            throw errno == EWOULDBLOCK ? Failure.busy : Failure.unsafeLocation
        }
        // A concurrent spawn may retain the open file description past our close.
        defer { _ = flock(fd, LOCK_UN) }
        return try body(Folder(fd: fd))
    }

    // MARK: - Content

    private static func encode(_ value: ShortcutSettings) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    private static func read(_ existing: Existing?) throws -> ShortcutSettings {
        guard let existing else { return .defaults }
        let size = try existing.verify()
        // Request one extra byte so that a growing file is detected.
        var data = Data(count: size + 1)
        let count = data.withUnsafeMutableBytes {
            Darwin.read(existing.fd, $0.baseAddress, $0.count)
        }
        guard count == size, try existing.verify() == size else { throw Failure.unsafeLocation }
        data.removeLast()
        return try decode(data)
    }

    private static func decode(_ data: Data) throws -> ShortcutSettings {
        let payload = try extractPayload(from: data)
        // Byte equality rejects unknown fields, duplicate keys and alternative formatting.
        guard let value = try? JSONDecoder().decode(ShortcutSettings.self, from: payload),
              let canonical = try? encode(value), canonical == payload,
              (try? value.bindings()) != nil
        else { throw Failure.invalidContent }
        return value
    }

    // MARK: - Database

    /// Builds the complete database image in memory. SQLite never opens a file.
    private static func makeDatabase(containing payload: Data) throws -> Data {
        try withConnection { database in
            // Hexadecimal digits cannot escape the blob literal.
            let hex = payload.map { String(format: "%02x", Int($0)) }.joined()
            let statements = [
                "PRAGMA page_size = \(pageSize)",
                "PRAGMA encoding = 'UTF-8'",
                "PRAGMA application_id = \(applicationID)",
                "PRAGMA user_version = \(schemaVersion)",
                schema,
                "INSERT INTO shortcuts (id, payload) VALUES (1, x'\(hex)')",
            ]
            for statement in statements { try execute(statement, in: database) }

            var size: sqlite3_int64 = 0
            guard let bytes = sqlite3_serialize(database, "main", &size, 0) else {
                throw Failure.notSaved
            }
            defer { sqlite3_free(bytes) }
            return Data(bytes: bytes, count: Int(size))
        }
    }

    private static func extractPayload(from data: Data) throws -> Data {
        guard hasValidHeader(data) else { throw Failure.invalidContent }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
        // SQLite borrows the buffer. withConnection closes before this defer runs.
        defer { buffer.deallocate() }
        data.copyBytes(to: buffer, count: data.count)

        return try withConnection { database in
            let size = sqlite3_int64(data.count)
            let flags = UInt32(SQLITE_DESERIALIZE_READONLY)
            guard sqlite3_deserialize(database, "main", buffer, size, size, flags) == SQLITE_OK
            else { throw Failure.invalidContent }

            // The single row requirement also rejects extra tables, indexes, views and triggers.
            let objects = try onlyValue(
                "SELECT type || ' ' || name || ' ' || tbl_name || ' ' || sql FROM sqlite_schema",
                in: database
            )
            guard objects == Data("table shortcuts shortcuts \(schema)".utf8),
                  try onlyValue("PRAGMA integrity_check(1)", in: database) == Data("ok".utf8)
            else { throw Failure.invalidContent }
            return try onlyValue(
                "SELECT CASE WHEN id = 1 AND typeof(payload) = 'blob' THEN payload END "
                    + "FROM shortcuts",
                in: database
            )
        }
    }

    /// Checks the fixed header fields before SQLite parses any external data.
    private static func hasValidHeader(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard (pageSize...maximumBytes).contains(bytes.count),
              bytes.count % pageSize == 0,
              bytes.starts(with: "SQLite format 3\0".utf8)
        else { return false }
        func word(_ offset: Int) -> UInt32 {
            bytes[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        // Page size 4096 followed by rollback journal format, which excludes WAL.
        guard word(16) == 0x1000_0101 else { return false }
        // Page count, UTF-8 encoding, schema version and application identifier.
        return word(28) == UInt32(bytes.count / pageSize) && word(56) == 1
            && word(60) == schemaVersion && word(68) == applicationID
    }

    private static func withConnection<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_MEMORY
        let status = sqlite3_open_v2(":memory:", &handle, flags, nil)
        // Every statement is finalized by its helper, so this close releases all borrowed memory.
        defer { sqlite3_close(handle) }
        guard status == SQLITE_OK, let database = handle else { throw Failure.invalidContent }

        sqlite3_limit(database, SQLITE_LIMIT_LENGTH, Int32(maximumBytes))
        sqlite3_limit(database, SQLITE_LIMIT_SQL_LENGTH, Int32(maximumPayload * 4))
        sqlite3_limit(database, SQLITE_LIMIT_COLUMN, 16)
        sqlite3_limit(database, SQLITE_LIMIT_EXPR_DEPTH, 32)
        try execute("PRAGMA trusted_schema = OFF", in: database)
        try execute("PRAGMA cell_size_check = ON", in: database)
        return try body(database)
    }

    private static func execute(_ sql: String, in database: OpaquePointer) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw Failure.invalidContent
        }
    }

    /// Returns the first column and requires exactly one row with a bounded, nonempty value.
    private static func onlyValue(_ sql: String, in database: OpaquePointer) throws -> Data {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              let bytes = sqlite3_column_blob(statement, 0)
        else { throw Failure.invalidContent }
        let count = Int(sqlite3_column_bytes(statement, 0))
        guard (1...maximumPayload).contains(count) else { throw Failure.invalidContent }
        // Copy before the next step invalidates the column pointer.
        let value = Data(bytes: bytes, count: count)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure.invalidContent }
        return value
    }

    private static func write(_ data: Data, in folder: Folder, replacing existing: Existing?) throws {
        let stage = ".shortcuts-\(UUID().uuidString)"
        let flags = O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW
        let fd = openat(folder.fd, stage, flags, 0o600)
        guard fd >= 0 else { throw Failure.notSaved }
        defer { close(fd) }
        var committed = false
        defer { if !committed { unlinkat(folder.fd, stage, 0) } }

        guard try folder.verify(fd, named: stage) == 0 else { throw Failure.unsafeLocation }
        let count = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard count == data.count, fsync(fd) == 0 else { throw Failure.notSaved }
        guard try folder.verify(fd, named: stage) == data.count else {
            throw Failure.unsafeLocation
        }
        if let existing { _ = try existing.verify() }

        // A file that appeared since the comparison must not be overwritten.
        let renameFlags = existing == nil ? UInt32(RENAME_EXCL) : 0
        guard renameatx_np(folder.fd, stage, folder.fd, fileName, renameFlags) == 0 else {
            throw Failure.notSaved
        }
        committed = true
        // The new value is already visible, so a failed directory sync is not a failed save.
        _ = fsync(folder.fd)
    }

    // MARK: - Access

    private static func isPrivateFile(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_uid == geteuid() && info.st_nlink == 1
            && info.st_mode & 0o7777 == 0o600
            && (0...maximumBytes).contains(Int(info.st_size))
    }

    // Extended ACLs can grant access beyond the POSIX mode bits.
    private static func hasNoACL(_ fd: Int32) -> Bool {
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
        acl_free(UnsafeMutableRawPointer(acl))
        return false
    }

    // Ancestors such as a home directory can have a default deny-delete ACL.
    // Accept deny entries there and reject every grant that allows changes.
    private static func hasNoWritableGrants(_ fd: Int32) -> Bool {
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        let writes = [ACL_ADD_FILE, ACL_ADD_SUBDIRECTORY, ACL_DELETE_CHILD, ACL_DELETE,
                      ACL_WRITE_ATTRIBUTES, ACL_WRITE_EXTATTRIBUTES, ACL_WRITE_SECURITY,
                      ACL_CHANGE_OWNER]
        var cursor = Int32(ACL_FIRST_ENTRY.rawValue)
        var item: acl_entry_t?
        while acl_get_entry(acl, cursor, &item) == 0 {
            cursor = Int32(ACL_NEXT_ENTRY.rawValue)
            var tag = ACL_UNDEFINED_TAG
            guard let item, acl_get_tag_type(item, &tag) == 0 else { return false }
            if tag == ACL_EXTENDED_DENY { continue }
            var permissions: acl_permset_t?
            guard tag == ACL_EXTENDED_ALLOW,
                  acl_get_permset(item, &permissions) == 0, let permissions,
                  writes.allSatisfy({ acl_get_perm_np(permissions, $0) == 0 })
            else { return false }
        }
        return true
    }
}
