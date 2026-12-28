import Foundation

/// Candidate fields only. Everything else is checked by byte comparison.
private struct LayoutPreviewCandidate: Decodable {
    struct Proposal: Decodable {
        let changes: [Change]
    }

    struct Change: Decodable {
        let op: String
        let name: String
        let widths: String
        let rows: String?
        let heights: String?
        let display: String?

        /// Requires exactly one of rows or heights.
        var template: ZoneTemplate? {
            guard let columns = ZoneTemplate.parseWidths(widths) else { return nil }
            switch (rows, heights) {
            case (let raw?, nil):
                guard let count = Int(raw) else { return nil }
                return try? ZoneTemplate(name: name, widths: columns, rows: count)
            case (nil, let raw?):
                guard let splits = ConfigurationProposal.parseHeights(raw, columns: columns.count) else { return nil }
                return try? ZoneTemplate(name: name, widths: columns, heights: splits)
            default:
                return nil
            }
        }
    }

    let proposal: Proposal
}

extension LayoutPreview {
    /// Recover a local proposal for review only. The caller supplies the approved
    /// context and must still check scope and permission before committing.
    package static func proposal(from data: Data, project: UUID, revision: Int64,
                                 width: CGFloat, height: CGFloat) -> Data? {
        // Count all bytes including the CLI newline. Only JSON whitespace can surround the envelope.
        func content(_ byte: UInt8) -> Bool {
            switch byte {
            case 9, 10, 13, 32: false
            default: true
            }
        }
        guard data.count <= ConfigurationSchema.maxBytes,
              width.rounded() == width, height.rounded() == height,
              let first = data.firstIndex(where: content),
              let last = data.lastIndex(where: content) else { return nil }

        let envelope = data[first...last]
        guard let candidate = try? JSONDecoder().decode(LayoutPreviewCandidate.self, from: envelope),
              candidate.proposal.changes.count == 1, let change = candidate.proposal.changes.first,
              (change.op == "zones" && (change.display == nil || change.display == "current"))
                || (change.op == "saveTemplate" && change.display == nil),
              let template = change.template,
              let preview = LayoutPreview(project: project, revision: revision, template: template,
                                          width: width, height: height, currentDisplay: change.display != nil,
                                          saveOnly: change.op == "saveTemplate"),
              let canonical = try? preview.encoded(),
              // Byte comparison rejects duplicate keys, changes to geometry or flags,
              // and spelling differences that a decoder would otherwise discard.
              canonical == envelope else { return nil }
        return try? preview.proposalData()
    }
}
