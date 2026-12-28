import Darwin
import Foundation

/// One local context, in dial order. Selecting a project never changes that order.
public struct ProjectBook: Codable, Equatable, Sendable {
    public struct Project: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID
        public fileprivate(set) var name: String
        public let symbol: String
        public fileprivate(set) var layout: ZoneLayout

        // Optional storage keeps pre-SQLite catalogues decodable.
        private var configuration: ProjectOptions?
        public fileprivate(set) var options: ProjectOptions {
            get { configuration ?? .empty }
            set { configuration = newValue == .empty ? nil : newValue }
        }

        package init(id: UUID, name: String, symbol: String, layout: ZoneLayout,
                     options: ProjectOptions = .empty) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.layout = layout
            self.options = options
        }
    }

    public enum Failure: Error, Equatable {
        case empty, full, invalidName, duplicateName, unknownProject, invalidCatalog, invalidLocation
    }

    private static let symbols = [
        "folder.fill", "briefcase.fill", "book.fill", "hammer.fill", "star.fill", "house.fill",
        "leaf.fill", "bolt.fill", "flag.fill", "heart.fill", "moon.fill", "bell.fill"
    ]

    public private(set) var projects: [Project]
    public private(set) var active: UUID
    public static var maximumProjects: Int { symbols.count }
    public static let maximumNameLength = 40
    public static let maximumNameBytes = 256
    static let maximumFileBytes = 64 * 1024

    public init(names: [String]) throws {
        guard !names.isEmpty else { throw Failure.empty }
        guard names.count <= Self.symbols.count else { throw Failure.full }
        projects = zip(names, Self.symbols).map { name, symbol in
            Project(id: UUID(), name: Self.trim(name), symbol: symbol, layout: .focus)
        }
        active = projects[0].id
        try validate()
    }

    package init(projects: [Project], active: UUID) throws {
        self.projects = projects
        self.active = active
        try validate()
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        projects = try values.decode([Project].self, forKey: .projects)
        active = try values.decode(UUID.self, forKey: .active)
        try validate()
    }

    private static func trim(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces.subtracting(.controlCharacters))
    }

    private func validate() throws {
        guard !projects.isEmpty else { throw Failure.empty }
        guard projects.count <= Self.symbols.count else { throw Failure.full }
        let ids = Set(projects.map(\.id))
        let symbols = Set(projects.map(\.symbol))
        guard ids.count == projects.count, ids.contains(active),
              symbols.count == projects.count, symbols.isSubset(of: Self.symbols) else {
            throw Failure.invalidCatalog
        }
        var names: Set<String> = []
        var documents = Set<URL>()
        for project in projects {
            try project.options.validate()
            if let file = project.options.resources.document, !documents.insert(file).inserted {
                throw Failure.invalidCatalog
            }
            let name = project.name
            // Count user-perceived characters, including composed accents, once.
            guard !name.isEmpty, name.utf8.count <= Self.maximumNameBytes,
                  name.count <= Self.maximumNameLength, name == Self.trim(name),
                  name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
                  name.unicodeScalars.contains(where: {
                      !$0.properties.isDefaultIgnorableCodePoint && !$0.properties.isWhitespace
                  }),
                  name.unicodeScalars.allSatisfy({
                      !$0.properties.isDefaultIgnorableCodePoint || $0.properties.isVariationSelector
                  }) else {
                throw Failure.invalidName
            }
            guard names.insert(name.lowercased()).inserted else { throw Failure.duplicateName }
        }
    }

    private func index(_ id: UUID) throws -> Int {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { throw Failure.unknownProject }
        return index
    }

    /// Creation does not switch workspaces. Reuse an available symbol without
    /// changing the symbols or positions of surviving projects.
    public mutating func create(_ name: String) throws -> UUID {
        let used = Set(projects.map(\.symbol))
        guard let symbol = Self.symbols.first(where: { !used.contains($0) }) else { throw Failure.full }
        let project = Project(id: UUID(), name: Self.trim(name), symbol: symbol, layout: .focus)
        var next = self
        next.projects.append(project)
        try next.validate()
        self = next
        return project.id
    }

    public mutating func rename(_ id: UUID, to name: String) throws {
        var next = self
        next.projects[try index(id)].name = Self.trim(name)
        try next.validate()
        self = next
    }

    public mutating func select(_ id: UUID) throws {
        active = projects[try index(id)].id
    }

    public mutating func remove(_ id: UUID) throws {
        let index = try index(id)
        guard projects.count > 1 else { throw Failure.empty }
        projects.remove(at: index)
        if active == id { active = projects[0].id }
    }

    public mutating func setOptions(_ options: ProjectOptions, for id: UUID) throws {
        var next = self
        next.projects[try index(id)].options = options
        try next.validate()
        self = next
    }

    public mutating func setLayout(_ layout: ZoneLayout, for id: UUID) throws {
        let index = try index(id)
        projects[index].layout = layout
        projects[index].options.custom = nil
    }

    public static func load(from url: URL) throws -> ProjectBook {
        try Catalog.withFile(url, writing: false) { file in
            guard let stored = try file.read() else { throw POSIXError(.ENOENT) }
            return stored
        }
    }

    /// Only confirmed absence permits initialisation. Never replace a failed read with defaults.
    public static func loadOrCreate(at url: URL, names: [String]) throws -> ProjectBook {
        try Catalog.withFile(url, writing: true, createParent: true) { file in
            if let stored = try file.read() { return stored }
            let initial = try ProjectBook(names: names)
            try file.write(initial)
            return initial
        }
    }

    public func save(to url: URL) throws {
        try Catalog.withFile(url, writing: true, createParent: true) { try $0.write(self) }
    }

    /// Check the caller's last known state under the same exclusive lock as the replacement.
    public func save(to url: URL, replacing expected: ProjectBook) throws {
        try Catalog.withFile(url, writing: true) { file in
            guard try file.read() == expected else { throw Failure.invalidLocation }
            try file.write(self)
        }
    }
}

/// Keep directory and file descriptors open throughout each operation.
/// Leave existing permissions untouched and reject links before opening files.
private struct Catalog {
    private static let unsafe = ProjectBook.Failure.invalidLocation
    let directory: Int32
    let name: String
    let existing: Int32?

    static func withFile<T>(_ url: URL, writing: Bool, createParent: Bool = false,
                            _ body: (Catalog) throws -> T) throws -> T {
        let path = url.path
        guard url.isFileURL, path.hasPrefix("/"), path.utf8.count < Int(PATH_MAX), !path.utf8.contains(0),
              url.absoluteString == URL(fileURLWithPath: path, isDirectory: false).absoluteString else {
            throw unsafe
        }
        // macOS exposes temporary files through /var, the system alias for /private/var.
        let absolute = path.hasPrefix("/var/") ? "/private" + path : path
        var parts = absolute.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw unsafe }
        let name = parts.removeLast()
        let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW
        var directory = Darwin.open("/", flags)
        guard directory >= 0 else { throw unsafe }
        defer { close(directory) }
        for (index, component) in parts.enumerated() {
            var next = openat(directory, component, flags)
            if next < 0, errno == ENOENT, createParent {
                guard mkdirat(directory, component, 0o700) == 0 || errno == EEXIST else { throw unsafe }
                next = openat(directory, component, flags)
            }
            guard next >= 0 else { throw unsafe }
            close(directory)
            directory = next
            var info = stat()
            guard fstat(directory, &info) == 0, info.st_uid == 0 || info.st_uid == geteuid(),
                  info.st_mode & 0o022 == 0 else { throw unsafe }
            if index == parts.count - 1 {
                guard info.st_uid == geteuid(), info.st_mode & 0o7777 == 0o700,
                      privateAccess(directory) else { throw unsafe }
            }
        }
        guard flock(directory, (writing ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else { throw unsafe }
        // A concurrent spawn may retain the open file description past our close.
        defer { _ = flock(directory, LOCK_UN) }
        var info = stat()
        if fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            guard errno == ENOENT else { throw unsafe }
            return try body(Catalog(directory: directory, name: name, existing: nil))
        }
        // Inspect before opening to avoid blocking on FIFOs or opening a device.
        guard regular(info) else { throw unsafe }
        let fd = openat(directory, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw unsafe }
        defer { close(fd) }
        let file = Catalog(directory: directory, name: name, existing: fd)
        _ = try file.verify(fd, named: name)
        return try body(file)
    }

    // Extended ACLs can grant access beyond the POSIX mode bits.
    private static func privateAccess(_ fd: Int32) -> Bool {
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
        acl_free(UnsafeMutableRawPointer(acl))
        return false
    }

    private static func regular(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_uid == geteuid() && info.st_nlink == 1
            && info.st_mode & 0o7777 == 0o600 && (0...ProjectBook.maximumFileBytes).contains(Int(info.st_size))
    }

    private func verify(_ fd: Int32, named entry: String) throws -> Int {
        var file = stat(), path = stat()
        guard fstat(fd, &file) == 0, Self.regular(file), Self.privateAccess(fd),
              fstatat(directory, entry, &path, AT_SYMLINK_NOFOLLOW) == 0,
              file.st_dev == path.st_dev, file.st_ino == path.st_ino else { throw Self.unsafe }
        return Int(file.st_size)
    }

    func read() throws -> ProjectBook? {
        guard let existing else { return nil }
        let size = try verify(existing, named: name)
        var data = Data(count: size + 1)
        guard data.withUnsafeMutableBytes({ Darwin.read(existing, $0.baseAddress, $0.count) }) == size,
              try verify(existing, named: name) == size else { throw Self.unsafe }
        data.removeLast()
        return try JSONDecoder().decode(ProjectBook.self, from: data)
    }

    func write(_ book: ProjectBook) throws {
        let data = try JSONEncoder().encode(book)
        guard data.count <= ProjectBook.maximumFileBytes else { throw Self.unsafe }
        let stage = ".reprise-\(UUID().uuidString)"
        let fd = openat(directory, stage, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Self.unsafe }
        defer { close(fd) }
        var committed = false
        defer { if !committed { unlinkat(directory, stage, 0) } }
        guard try verify(fd, named: stage) == 0,
              data.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, $0.count) }) == data.count,
              fsync(fd) == 0, try verify(fd, named: stage) == data.count else { throw Self.unsafe }
        if let existing { _ = try verify(existing, named: name) }
        let flags = existing == nil ? UInt32(RENAME_EXCL) : 0
        guard renameatx_np(directory, stage, directory, name, flags) == 0 else { throw Self.unsafe }
        committed = true
    }
}
