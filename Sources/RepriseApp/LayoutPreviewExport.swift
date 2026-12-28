import Foundation
import RepriseCore

/// A fixed, synthetic layout preview request for CLI/MCP use. The text holds only
/// the project, its revision and the usable size, never the screen's name or ID.
struct LayoutPreviewExport {
    let text: String

    private let project: UUID
    private let revision: Int64
    private let visit: UUID
    let display: ConfigurationDisplay

    private static let command = "Spara layout här 26/37/37"

    private struct Wire: Encodable {
        let version: Int
        let project: String
        let revision: Int64
        let command: String
        let width: Int
        let height: Int
    }

    init?(project: UUID, revision: Int64, visit: UUID, display: ConfigurationDisplay) {
        guard (1...MCPBounds.maxSafeInteger).contains(revision),
              display.matches([display]),
              Int(exactly: display.frame.size.width) != nil, Int(exactly: display.frame.size.height) != nil,
              let width = Int(exactly: display.area.size.width),
              let height = Int(exactly: display.area.size.height)
        else { return nil }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let wire = Wire(version: 1, project: project.uuidString, revision: revision,
                        command: Self.command, width: width, height: height)

        // Verify through the same path that will read the text.
        guard let data = try? encoder.encode(wire),
              let request = LayoutPreviewRequest(data),
              LayoutPreview(request) != nil,
              let text = String(data: data, encoding: .utf8)
        else { return nil }

        self.text = text
        self.project = project
        self.revision = revision
        self.visit = visit
        self.display = display
    }

    /// False once the project, revision, visit or screen has changed.
    func matches(project: UUID, revision: Int64, visit: UUID,
                 connected: [ConfigurationDisplay]) -> Bool {
        guard self.project == project, self.revision == revision, self.visit == visit,
              Set(connected.map(\.id)).count == connected.count else { return false }
        return display.matches(connected)
    }
}
