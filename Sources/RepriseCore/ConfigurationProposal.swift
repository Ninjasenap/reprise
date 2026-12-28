import Foundation

/// A local review of a whole catalog. This value cannot authorize or persist a change.
public struct ConfigurationProposal: Sendable {
    public let before: ProjectBook
    public let after: ProjectBook
    public let revision: Int64

    package enum Failure: Error { case invalid, stale, unchanged }

    private struct Request: Decodable {
        let version: Int
        let revision: Int64
        let changes: [[String: String]]
    }

    private struct Snapshot: Encodable {
        struct Item: Encodable {
            let id: UUID
            let name: String
            let layout: ZoneLayout
        }

        let version = ConfigurationSchema.version
        let revision: Int64
        let projects: [Item]
    }

    private init(before: ProjectBook, after: ProjectBook, revision: Int64) {
        self.before = before
        self.after = after
        self.revision = revision
    }

    public static func snapshot(_ book: ProjectBook, revision: Int64) throws -> Data {
        guard revision > 0 else { throw Failure.invalid }
        let items = book.projects.map { Snapshot.Item(id: $0.id, name: $0.name, layout: $0.layout) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Snapshot(revision: revision, projects: items))
    }

    /// The caller must review removals and recheck the revision before saving.
    public static func preview(_ data: Data, in book: ProjectBook, revision: Int64) throws -> ConfigurationProposal {
        guard data.count <= ConfigurationSchema.maxBytes, revision > 0,
              let request = try? JSONDecoder().decode(Request.self, from: data),
              request.version == ConfigurationSchema.version,
              (1...ConfigurationSchema.maxOperations).contains(request.changes.count),
              try fieldCount(data) == request.changes.reduce(3, { $0 + $1.count }) else {
            throw Failure.invalid
        }
        guard request.revision == revision else { throw Failure.stale }
        var next = book
        for change in request.changes {
            try apply(change, to: &next)
        }
        guard next != book else { throw Failure.unchanged }
        return ConfigurationProposal(before: book, after: next, revision: revision)
    }

    private static func apply(_ change: [String: String], to book: inout ProjectBook) throws {
        guard ConfigurationSchema.acceptsFields(change) else { throw Failure.invalid }
        if change["op"] == "create" {
            guard let name = change["name"] else { throw Failure.invalid }
            let id = try book.create(name)
            if let raw = change["layout"] {
                guard let layout = ZoneLayout(rawValue: raw) else { throw Failure.invalid }
                try book.setLayout(layout, for: id)
            }
            return
        }

        guard let id = change["id"].flatMap(UUID.init(uuidString:)) else { throw Failure.invalid }
        switch change["op"] {
        case "rename":
            guard let name = change["name"] else { throw Failure.invalid }
            try book.rename(id, to: name)
        case "layout":
            guard let layout = change["layout"].flatMap(ZoneLayout.init(rawValue:))
            else { throw Failure.invalid }
            try book.setLayout(layout, for: id)
        case "remove":
            try book.remove(id)
        default:
            throw Failure.invalid
        }
    }

    /// JSONDecoder discards unknown envelope keys and collapses duplicate keys.
    /// Count all separators outside strings so neither can pass as a reviewed field.
    private static func fieldCount(_ data: Data) throws -> Int {
        var count = 0, quoted = false, escaped = false, comma = false
        for byte in data {
            if quoted {
                if escaped { escaped = false }
                else if byte == UInt8(ascii: "\\") { escaped = true }
                else if byte == UInt8(ascii: "\"") { quoted = false }
                continue
            }
            switch byte {
            case 9, 10, 13, 32: continue
            case UInt8(ascii: "\""): quoted = true
            case UInt8(ascii: ":"): count += 1
            case UInt8(ascii: "]"), UInt8(ascii: "}"):
                if comma { throw Failure.invalid }
            // Only integer literals are valid outside strings in this version.
            case 0, UInt8(ascii: "."), UInt8(ascii: "e"), UInt8(ascii: "E"): throw Failure.invalid
            default: break
            }
            comma = byte == UInt8(ascii: ",")
        }
        return count
    }
}
