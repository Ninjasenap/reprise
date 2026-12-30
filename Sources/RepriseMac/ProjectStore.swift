import Darwin
import Foundation
import RepriseCore

/// SQLite is authoritative once published. Migration leaves the JSON catalogue untouched.
public struct ProjectStore: Sendable {
    static let maximumDatabaseBytes: Int64 = 1_048_576
    private static let database = "reprise.sqlite"
    private static let legacy = "projects.json"
    private static let unsafe = ProjectBook.Failure.invalidLocation
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func loadOrMigrate(names: [String]) throws -> (book: ProjectBook, revision: Int64) {
        try withDirectory(bootstrap: true) { folder in
            if let existing = try folder.inspect(Self.database, allowRecovery: true) {
                let snapshot = try SQLiteCatalog.read(folder.file(Self.database))
                // Read first, so a catalogue that cannot be read keeps every file it has.
                try folder.settle(Self.database)
                try folder.confirm(Self.database, matching: existing)
                return snapshot
            }

            let book: ProjectBook
            if let original = try folder.entry(Self.legacy) {
                // The legacy reader takes a shared directory lock of its own.
                guard flock(folder.fd, LOCK_SH | LOCK_NB) == 0 else { throw Self.unsafe }
                book = try ProjectBook.load(from: folder.file(Self.legacy))
                guard flock(folder.fd, LOCK_EX | LOCK_NB) == 0,
                      let current = try folder.entry(Self.legacy),
                      current.st_dev == original.st_dev, current.st_ino == original.st_ino,
                      current.st_size == original.st_size,
                      current.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec,
                      current.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec,
                      try folder.inspect(Self.database) == nil else { throw Self.unsafe }
            } else {
                book = try ProjectBook(names: names)
            }
            return try folder.publish(book)
        }
    }

    /// Conflict checks never migrate a legacy file, create defaults or initiate recovery.
    package func reload() throws -> (book: ProjectBook, revision: Int64) {
        try withDirectory(bootstrap: false) { folder in
            guard let existing = try folder.inspect(Self.database) else { throw Self.unsafe }
            let snapshot = try SQLiteCatalog.read(folder.file(Self.database))
            try folder.confirm(Self.database, matching: existing)
            return snapshot
        }
    }

    public func save(_ book: ProjectBook, expected: Int64) throws -> Int64 {
        try withDirectory(bootstrap: false) { folder in
            guard let existing = try folder.inspect(Self.database) else { throw Self.unsafe }
            let revision = try SQLiteCatalog.save(folder.file(Self.database), book: book, expected: expected)
            try folder.confirm(Self.database, matching: existing)
            return revision
        }
    }

    /// Why the list could not be opened at a start. Found by looking again, so it describes the files for the
    /// user and never decides anything about them. `unknown` when nothing is seen to be wrong.
    public enum StartProblem: Equatable, Sendable, CaseIterable {
        /// Another process holds the folder.
        case busy
        /// The folder or one above it is missing, is a link, or is not private to this user.
        case folder
        /// Files beside the database that only another program or another journal mode leaves.
        case sidecar
        /// A rollback journal that cannot be used to finish or undo an interrupted save.
        case journal
        /// The database is not an ordinary private file of a size that a list can have.
        case database
        /// The file cannot be read as a list of Reprise's own.
        case content
        /// Written by a later version.
        case newer
        /// There is no database yet, and the earlier list could not be read.
        case legacy
        case unknown
    }

    /// Moving the list aside cannot help while another process holds the folder or the folder itself is wrong.
    /// Where nothing is seen to be wrong the list may be whole, so it is never offered there either.
    public static func canStartOver(_ problem: StartProblem) -> Bool {
        problem != .busy && problem != .folder && problem != .unknown
    }

    /// Thrown by `setAside` when nothing is seen to be wrong with the list any more: it can be read, a start can
    /// repair it with its journal, or it is gone. Nothing has been moved then.
    public struct InOrder: Error, Equatable, Sendable {}

    public func startProblem() -> StartProblem {
        var opened = false
        do {
            return try withDirectory(bootstrap: false, opened: { opened = true }) { folder in
                folder.problem(Self.database, legacy: Self.legacy)
            }
        } catch {
            return opened ? .busy : .folder
        }
    }

    /// Moves the list, the files that belong to it and the named folders that point into it to a new folder
    /// beside them, so that the next start makes a new list. Nothing is deleted or overwritten. The folder is
    /// looked at once more under the lock that a start takes, and a list with nothing wrong stays where it is:
    /// the cause that the user was shown may be gone by the time of the answer. Returns the name of the new folder.
    public func setAside(also extra: [String] = [], now: Date = Date()) throws -> String {
        guard extra.allSatisfy({ !$0.isEmpty && !$0.contains("/") && !$0.utf8.contains(0) && $0 != "." && $0 != ".." })
        else { throw Self.unsafe }
        return try withDirectory(bootstrap: false) { folder in
            try folder.setAside(Self.database, legacy: Self.legacy, extra: extra, now: now)
        }
    }

    private func withDirectory<T>(bootstrap: Bool, opened: () -> Void = {}, _ body: (Folder) throws -> T) throws -> T {
        let path = directory.path
        guard directory.isFileURL, !path.utf8.contains(0),
              path.utf8.count < Int(PATH_MAX) - 80,
              URL(fileURLWithPath: path, isDirectory: directory.hasDirectoryPath).absoluteString == directory.absoluteString
        else { throw Self.unsafe }
        // SQLite's NOFOLLOW also rejects the system /var alias for /private/var.
        let physical = path.utf8.starts(with: "/var/".utf8) ? "/private" + path : path
        guard let parts = LocalPath.components(physical) else { throw Self.unsafe }

        let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW
        var fd = Darwin.open("/", flags)
        guard fd >= 0 else { throw Self.unsafe }
        defer { close(fd) }
        for name in parts {
            var next = openat(fd, name, flags)
            if next < 0, errno == ENOENT, bootstrap {
                guard mkdirat(fd, name, 0o700) == 0 || errno == EEXIST else { throw Self.unsafe }
                next = openat(fd, name, flags)
            }
            guard next >= 0 else { throw Self.unsafe }
            close(fd)
            fd = next
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid() || info.st_uid == 0,
                  info.st_mode & 0o022 == 0, Self.noWritableGrants(fd) else { throw Self.unsafe }
        }
        opened()
        // Serialize inspection too. Closing an unrelated descriptor for a database
        // can release another SQLite connection's POSIX locks in the same process.
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Self.unsafe }
        // A concurrent spawn may retain the open file description until exec.
        // Release the lock at the end of this operation, before closing our descriptor.
        defer { _ = flock(fd, LOCK_UN) }
        return try body(Folder(url: URL(fileURLWithPath: physical, isDirectory: true), fd: fd))
    }

    // Ancestors such as a home directory can have a default deny-delete ACL. Reject
    // extra write grants there. The private directory and database reject all ACLs.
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

    private struct Folder {
        let url: URL
        let fd: Int32

        func file(_ name: String) -> URL { url.appendingPathComponent(name, isDirectory: false) }

        func entry(_ name: String) throws -> stat? {
            var info = stat()
            if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return info }
            guard errno == ENOENT else { throw unsafe }
            return nil
        }

        private func matches(_ descriptor: Int32, _ entry: stat, mode: mode_t) -> Bool {
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_dev == entry.st_dev, info.st_ino == entry.st_ino,
                  info.st_uid == geteuid(), info.st_mode & 0o7777 == mode else { return false }
            guard let acl = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
            acl_free(UnsafeMutableRawPointer(acl))
            return false
        }

        /// Only startup may let SQLite process a rollback journal for the published file.
        func inspect(_ name: String, empty: Bool = false, allowRecovery: Bool = false) throws -> stat? {
            try examine(name, empty: empty, allowRecovery: allowRecovery)?.info
        }

        /// SQLite ignores a journal that was never synced and leaves the file. After a read that succeeded
        /// nothing else can remain. SQLite removes it here, without writing to the database.
        func settle(_ name: String) throws {
            guard try entry(name + "-journal") != nil else { return }
            guard try examine(name, allowRecovery: true)?.unsynced == true else { throw unsafe }
            try SQLiteCatalog.dropIgnoredJournal(file(name))
        }

        /// A save that was cut off before SQLite had synced its journal. SQLite writes the first header with
        /// a zeroed magic number and record count, fills them in when the records are on disk, and only then
        /// touches the database. A power loss can also leave a shorter file, or an empty one.
        private func neverSynced(_ log: Int32, bytes: Int) -> Bool {
            let wanted = min(bytes, 12)
            var head = [UInt8](repeating: 0xff, count: 12)
            return pread(log, &head, wanted, 0) == wanted && head.prefix(wanted).allSatisfy { $0 == 0 }
        }

        private func examine(_ name: String, empty: Bool = false,
                             allowRecovery: Bool = false) throws -> (info: stat, unsynced: Bool)? {
            let current = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
            guard current >= 0 else { throw unsafe }
            defer { close(current) }
            var directory = stat()
            guard fstat(current, &directory) == 0, matches(fd, directory, mode: 0o700) else { throw unsafe }
            let journal = name + "-journal"
            guard try entry(name + "-wal") == nil, try entry(name + "-shm") == nil,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: url.path),
                  !names.contains(where: { $0.lowercased().hasPrefix(name.lowercased() + "-") && $0 != journal })
            else { throw unsafe }
            let rollback = try entry(journal)
            guard let info = try entry(name) else {
                guard rollback == nil else { throw unsafe }
                return nil
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size <= maximumDatabaseBytes,
                  empty ? info.st_size == 0 : info.st_size > 0 else { throw unsafe }
            let file = openat(fd, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
            guard file >= 0 else { throw unsafe }
            defer { close(file) }
            guard matches(file, info, mode: 0o600) else { throw unsafe }
            var unsynced = false
            if let rollback {
                guard allowRecovery, name == database, rollback.st_mode & S_IFMT == S_IFREG,
                      rollback.st_nlink == 1,
                      rollback.st_size <= 2 * maximumDatabaseBytes else { throw unsafe }
                let log = openat(fd, journal, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
                guard log >= 0 else { throw unsafe }
                defer { close(log) }
                guard matches(log, rollback, mode: 0o600) else { throw unsafe }
                unsynced = neverSynced(log, bytes: Int(rollback.st_size))
                if !unsynced {
                    guard rollback.st_size > 512 else { throw unsafe }
                    try validateJournal(file, size: info.st_size, log: log, bytes: Int(rollback.st_size))
                }
            }
            return (info, unsynced)
        }

        // SQLite file format, sections 1.3 and 4. Check framing before SQLite can
        // discard an invalid journal. SQLite alone owns rollback and cleanup.
        private func validateJournal(_ db: Int32, size: Int64, log: Int32, bytes: Int) throws {
            var header = [UInt8](repeating: 0, count: 100)
            var data = [UInt8](repeating: 0, count: bytes)
            guard pread(db, &header, 100, 0) == 100, pread(log, &data, bytes, 0) == bytes,
                  header.starts(with: "SQLite format 3\0".utf8), header[18] == 1, header[19] == 1
            else { throw unsafe }
            func word(_ buffer: [UInt8], _ index: Int) -> Int {
                buffer.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: index, as: UInt32.self))) }
            }
            let page = word(data, 24), sector = word(data, 20), original = word(data, 16)
            guard SQLiteCatalog.supports(version: Int64(word(header, 60))),
                  word(header, 68) == SQLiteCatalog.applicationID,
                  (512...65536).contains(page), page.nonzeroBitCount == 1,
                  (512...65536).contains(sector), sector.nonzeroBitCount == 1,
                  Int(header[16]) * 256 + Int(header[17]) == (page == 65536 ? 1 : page),
                  original > 0, original * page <= size, size % Int64(page) == 0,
                  word(header, 28) >= original, word(header, 28) * page <= maximumDatabaseBytes
            else { throw unsafe }

            let magic: [UInt8] = [0xd9, 0xd5, 0x05, 0xf9, 0x20, 0xa1, 0x63, 0xd7]
            var seen = Set<Int>()
            var start = 0
            while start + sector <= bytes {
                guard data[(start + 16)..<(start + 28)].elementsEqual(data[16..<28]),
                      data[(start + 28)..<(start + sector)].allSatisfy({ $0 == 0 }) else { throw unsafe }
                // Cache flush may reserve a final sector for a future, unsynced header.
                if start > 0, start + sector == bytes,
                   data[start..<(start + 12)].allSatisfy({ $0 == 0 }) {
                    guard original == word(header, 28) || seen.contains(1) else { throw unsafe }
                    return
                }
                let count = word(data, start + 8)
                guard data[start...].starts(with: magic), count > 0, count <= original,
                      start + sector + count * (page + 8) <= bytes else { throw unsafe }
                let nonce = UInt32(word(data, start + 12))
                var offset = start + sector
                for _ in 0..<count {
                    let number = word(data, offset)
                    guard (1...original).contains(number), seen.insert(number).inserted else { throw unsafe }
                    if number == 1 {
                        // The checksum samples few bytes, so check the header that rollback would restore.
                        let base = offset + 4
                        let encoded = Int(data[base + 16]) * 256 + Int(data[base + 17])
                        guard data[base...].starts(with: "SQLite format 3\0".utf8),
                              encoded == (page == 65536 ? 1 : page),
                              data[base + 18] == 1, data[base + 19] == 1,
                              word(data, base + 28) == original,
                              SQLiteCatalog.supports(version: Int64(word(data, base + 60))),
                              word(data, base + 68) == SQLiteCatalog.applicationID else { throw unsafe }
                    }
                    var checksum = nonce
                    for i in stride(from: page - 200, to: 0, by: -200) {
                        checksum &+= UInt32(data[offset + 4 + i])
                    }
                    guard word(data, offset + page + 4) == checksum else { throw unsafe }
                    offset += page + 8
                }
                if offset == bytes {
                    guard original == word(header, 28) || seen.contains(1) else { throw unsafe }
                    return
                }
                start = ((offset + sector - 1) / sector) * sector
                guard start <= bytes, data[offset..<start].allSatisfy({ $0 == 0 }) else { throw unsafe }
            }
            throw unsafe
        }

        /// Looks at what `examine` looks at, in the same order, and names the first thing that is wrong.
        /// Reads the content only when no journal is waiting, so nothing is changed.
        func problem(_ name: String, legacy: String) -> StartProblem {
            // Something that cannot be looked at is there.
            func present(_ item: String) -> Bool { do { return try entry(item) != nil } catch { return true } }
            let current = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
            guard current >= 0 else { return .folder }
            defer { close(current) }
            var directory = stat()
            guard fstat(current, &directory) == 0, matches(fd, directory, mode: 0o700) else { return .folder }
            let journal = name + "-journal"
            guard !present(name + "-wal"), !present(name + "-shm"),
                  let names = try? FileManager.default.contentsOfDirectory(atPath: url.path),
                  !names.contains(where: { $0.lowercased().hasPrefix(name.lowercased() + "-") && $0 != journal })
            else { return .sidecar }
            let info: stat
            do {
                guard let found = try entry(name) else {
                    if present(journal) { return .journal }
                    return present(legacy) ? .legacy : .unknown
                }
                info = found
            } catch { return .database }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size > 0,
                  info.st_size <= maximumDatabaseBytes else { return .database }
            let file = openat(fd, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
            guard file >= 0 else { return .database }
            defer { close(file) }
            guard matches(file, info, mode: 0o600) else { return .database }
            if present(journal) {
                // With the folder and the database in order, only the journal can stop the examination.
                // A journal that a start may use is left for the next start.
                return (try? examine(name, allowRecovery: true)) == nil ? .journal : .unknown
            }
            var header = [UInt8](repeating: 0, count: 100)
            guard pread(file, &header, 100, 0) == 100, header.starts(with: "SQLite format 3\0".utf8),
                  header[18] == 1, header[19] == 1 else { return .content }
            func word(_ index: Int) -> Int64 {
                header.withUnsafeBytes { Int64(UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: index, as: UInt32.self))) }
            }
            guard word(68) == SQLiteCatalog.applicationID else { return .content }
            if word(60) > SQLiteCatalog.version { return .newer }
            // A plain read, which creates no file beside a database in this journal mode.
            return (try? SQLiteCatalog.read(self.file(name))) == nil ? .content : .unknown
        }

        /// The earlier list goes first, since a start that found only that one would bring it back. The database
        /// goes before its journal, so that a move that is cut short never leaves the database alone, looking
        /// whole without the journal that repairs it.
        func setAside(_ name: String, legacy: String, extra: [String], now: Date) throws -> String {
            let seen = problem(name, legacy: legacy)
            guard seen != .unknown else { throw InOrder() }
            guard canStartOver(seen) else { throw unsafe }
            let current = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
            guard current >= 0 else { throw unsafe }
            defer { close(current) }
            var directory = stat()
            guard fstat(current, &directory) == 0, matches(fd, directory, mode: 0o700),
                  let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { throw unsafe }
            let beside = names.filter { $0.lowercased().hasPrefix(name.lowercased() + "-") }.sorted()
            let items = try ([legacy, name] + beside + extra).filter { try entry($0) != nil }
            guard !items.isEmpty, Set(items).count == items.count else { throw unsafe }

            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let base = "Undanlagd lista " + format.string(from: now)
            var target = base
            var made = false
            for attempt in 1...9 where !made {
                target = attempt == 1 ? base : base + " (\(attempt))"
                if mkdirat(fd, target, 0o700) == 0 { made = true } else if errno != EEXIST { throw unsafe }
            }
            guard made else { throw unsafe }
            let aside = openat(fd, target, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard aside >= 0 else { throw unsafe }
            defer { close(aside) }
            for item in items {
                guard renameatx_np(fd, item, aside, item, UInt32(RENAME_EXCL)) == 0 else { throw unsafe }
            }
            _ = fsync(aside)
            _ = fsync(fd)
            return target
        }

        func confirm(_ name: String, matching expected: stat, empty: Bool = false) throws {
            guard let current = try inspect(name, empty: empty), current.st_dev == expected.st_dev,
                  current.st_ino == expected.st_ino else { throw unsafe }
        }

        func publish(_ book: ProjectBook) throws -> (book: ProjectBook, revision: Int64) {
            let stage = ".reprise-\(UUID().uuidString).sqlite"
            let handle = openat(fd, stage, O_RDWR | O_CLOEXEC | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard handle >= 0 else { throw unsafe }
            defer { close(handle) }
            var created = stat()
            guard fstat(handle, &created) == 0 else { throw unsafe }
            var published = false
            defer {
                if !published, let current = try? entry(stage), current.st_dev == created.st_dev,
                   current.st_ino == created.st_ino { unlinkat(fd, stage, 0) }
            }
            try confirm(stage, matching: created, empty: true)
            try SQLiteCatalog.initialize(file(stage), book: book)
            try confirm(stage, matching: created)
            let snapshot = try SQLiteCatalog.read(file(stage))
            guard snapshot.book == book, snapshot.revision == 1, fsync(handle) == 0 else { throw unsafe }
            try confirm(stage, matching: created)
            guard try inspect(database) == nil,
                  renameatx_np(fd, stage, fd, database, UInt32(RENAME_EXCL)) == 0 else { throw unsafe }
            published = true
            if fsync(fd) != 0, errno != EINVAL, errno != ENOTSUP { throw unsafe }
            try confirm(database, matching: created)
            return snapshot
        }
    }
}
