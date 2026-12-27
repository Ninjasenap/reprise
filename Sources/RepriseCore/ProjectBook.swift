import Darwin
import Foundation

/// One local context, in dial order. Selecting a project never changes that order.
public struct ProjectBook: Codable, Equatable, Sendable {
    public struct Project: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID
        public fileprivate(set) var name: String
        public let symbol: String
        public fileprivate(set) var layout: ZoneLayout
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
    public static let maximumNameLength = 40

    public init(names: [String]) throws {
        guard !names.isEmpty else { throw Failure.empty }
        guard names.count <= Self.symbols.count else { throw Failure.full }
        projects = zip(names, Self.symbols).map { name, symbol in
            Project(id: UUID(), name: Self.trim(name), symbol: symbol, layout: .focus)
        }
        active = projects[0].id
        try validate()
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        projects = try values.decode([Project].self, forKey: .projects)
        active = try values.decode(UUID.self, forKey: .active)
        try validate()
    }

    private static func trim(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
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
        for project in projects {
            let name = project.name
            // Count user-perceived characters, including composed accents, once.
            guard !name.isEmpty, name.count <= Self.maximumNameLength, name == Self.trim(name),
                  name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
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

    public mutating func setLayout(_ layout: ZoneLayout, for id: UUID) throws {
        let index = try index(id)
        projects[index].layout = layout
    }

    public static func load(from url: URL) throws -> ProjectBook {
        guard url.isFileURL else { throw Failure.invalidLocation }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    /// Stage a private file alongside the destination so rename is atomic.
    /// Existing parent permissions are left untouched.
    public func save(to url: URL) throws {
        guard url.isFileURL, !url.hasDirectoryPath else { throw Failure.invalidLocation }
        let data = try JSONEncoder().encode(self)
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let temporary = parent.appendingPathComponent(".reprise-\(UUID().uuidString)")
        let fd = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: data)
        try file.synchronize()
        try file.close()
        guard Darwin.rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
