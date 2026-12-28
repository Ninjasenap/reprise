import Foundation

/// An immutable review of one custom layout. This value cannot authorize or apply a change.
package struct LayoutPreview: Encodable, Sendable {
    private struct Proposal: Encodable {
        let version = ConfigurationSchema.version
        let revision: Int64
        let changes: [[String: String]]
    }

    /// Position in the usable area in points, measured from the top left corner.
    private struct Zone: Encodable {
        let index: Int
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let height: CGFloat
    }

    private enum CodingKeys: String, CodingKey {
        case version, status, approvalRequired, proposal, zones
    }

    package let template: ZoneTemplate
    private let version = 1
    private let status = "preview"
    private let approvalRequired = true
    private let proposal: Proposal
    private let zones: [Zone]

    package init?(project: UUID, revision: Int64, template: ZoneTemplate, width: CGFloat, height: CGFloat,
                  currentDisplay: Bool = false, saveOnly: Bool = false) {
        // Range checks also reject NaN and infinity.
        let usable: ClosedRange<CGFloat> = 1...65_536
        guard !(currentDisplay && saveOnly), revision > 0, template.presetLayout == nil,
              usable.contains(width), usable.contains(height) else { return nil }
        let frames = template.frames(in: CGRect(x: 0, y: 0, width: width, height: height))
        // An empty result means the grid does not fit.
        guard frames.count == template.zoneCount,
              frames.allSatisfy({ $0.width >= 1 && $0.height >= 1 }) else { return nil }

        self.template = template
        var change: [String: String] = [
            "op": saveOnly ? "saveTemplate" : "zones",
            "id": project.uuidString,
            "name": template.name,
            "widths": template.widths.map { String($0) }.joined(separator: "/")
        ]
        // A proposal carries either rows or heights, never both.
        if template.hasIndependentSplits {
            change["heights"] = template.proposalHeights
        } else {
            change["rows"] = String(template.rows)
        }
        if currentDisplay { change["display"] = "current" }
        proposal = Proposal(revision: revision, changes: [change])
        zones = frames.enumerated().map { offset, frame in
            // AppKit frames grow upwards, so flip them to a top origin.
            Zone(index: offset + 1, x: frame.minX, y: height - frame.maxY,
                 width: frame.width, height: frame.height)
        }
    }

    package init?(_ request: LayoutPreviewRequest) {
        guard let command = LayoutCommand.request(request.command) else { return nil }
        self.init(project: request.project, revision: request.revision, template: command.template,
                  width: CGFloat(request.width), height: CGFloat(request.height),
                  currentDisplay: command.currentDisplay, saveOnly: command.saveOnly)
    }

    /// The exact change set that `ConfigurationProposal` accepts for local approval.
    package func proposalData() throws -> Data {
        try Self.json(proposal)
    }

    package func encoded() throws -> Data {
        try Self.json(self)
    }

    private static func json(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}
