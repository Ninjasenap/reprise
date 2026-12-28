import Foundation

/// Shared by the offline MCP process and app exports aimed at JSON clients.
/// The CLI alone can carry the full positive Int64 range.
package enum MCPBounds {
    package static let maxSafeInteger: Int64 = 9_007_199_254_740_991
}

/// A validated offline layout preview request for one project.
package struct LayoutPreviewRequest: Equatable, Sendable {
    package static let maxBytes = 4096

    package let project: UUID
    package let revision: Int64
    package let command: String
    package let width: Int
    package let height: Int

    private struct Wire: Decodable {
        let version: Int
        let project: String
        let revision: Int64
        let command: String
        let width: Int
        let height: Int
    }

    package init?(_ data: Data) {
        // All six fields are required. Count separators before JSONDecoder can
        // discard duplicates or ignore extra fields.
        guard !data.isEmpty, data.count <= Self.maxBytes,
              !data.starts(with: [0xEF, 0xBB, 0xBF]), !data.contains(0),
              String(data: data, encoding: .utf8) != nil,
              (try? ConfigurationProposal.fieldCount(data)) == 6,
              let wire = try? JSONDecoder().decode(Wire.self, from: data),
              wire.version == 1,
              wire.project.utf8.count == 36, let project = UUID(uuidString: wire.project),
              wire.project == project.uuidString
                || wire.project == project.uuidString.lowercased(),
              wire.revision > 0,
              (1...512).contains(wire.command.utf8.count),
              !wire.command.trimmingCharacters(in: .whitespaces).isEmpty,
              wire.command.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              (1...65536).contains(wire.width),
              (1...65536).contains(wire.height)
        else { return nil }

        self.project = project
        revision = wire.revision
        command = wire.command
        width = wire.width
        height = wire.height
    }
}
