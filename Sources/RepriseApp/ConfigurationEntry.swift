import Foundation
import RepriseCore

/// Routes pasted text to the local layout grammar or, unchanged, to the strict proposal validator.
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
