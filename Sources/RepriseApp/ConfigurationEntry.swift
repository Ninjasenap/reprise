import Foundation
import RepriseCore

/// Distinguishes local layout commands from JSON input to the review editor.
enum ConfigurationEntry: Equatable {
    case proposal(Data)
    case layout(LayoutCommand.Request)
    case invalidLayout
    case invalidProposal

    static func classify(_ text: String, activeOnly: Bool) -> Self {
        guard text.utf8.count <= ConfigurationSchema.maxBytes else { return .invalidProposal }
        // Catalogue-wide review has no shortcuts.
        guard activeOnly, let command = layoutClaim(in: text) else {
            return .proposal(Data(text.utf8))
        }
        return LayoutCommand.request(command).map(Self.layout) ?? .invalidLayout
    }

    /// The full command to parse, or nil when the text does not claim to be a layout.
    private static func layoutClaim(in text: String) -> String? {
        if LayoutCommand.recognizes(text) { return text }
        // Only ordinary spaces may precede a bare ratio. The parser judges everything after them.
        guard let first = text.utf8.first(where: { $0 != UInt8(ascii: " ") }),
              (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(first) else { return nil }
        return "Spara layout " + text
    }
}

extension Desktop {
    /// Accept an entire offline preview only in the active workspace editor.
    /// The regenerated proposal still needs ordinary local validation and approval.
    func previewEditorInput(_ input: Data, only project: UUID?,
                            display: ConfigurationDisplay?) throws -> ConfigurationProposal {
        if let project, project == active.id, let display, display.matches([display]),
           let proposal = LayoutPreview.proposal(from: input, project: project, revision: revision,
                                                 width: display.area.size.width, height: display.area.size.height) {
            return try previewConfiguration(proposal, only: project, currentDisplay: display.id)
        }
        // Preserve the original bytes, including any duplicates, for the strict validator.
        return try previewConfiguration(input, only: project, currentDisplay: display?.id)
    }
}
