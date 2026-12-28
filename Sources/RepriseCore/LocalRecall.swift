import Foundation

/// A local command field request. A missing template leaves the saved choice intact.
public struct LocalRecall: Equatable, Sendable {
    public let target: UUID
    public let template: ZoneTemplate?

    /// The built-in preset, or nil when the request has no grid or a custom one.
    public var layout: ZoneLayout? { template?.presetLayout }

    /// Match complete commands so a literal project name can contain a prefix or layout word.
    /// Two valid readings require clarification, regardless of project order.
    public static func parse(_ command: String, in book: ProjectBook) -> LocalRecall? {
        let input = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let phrase = "ta fram fönster för att jag ska kunna jobba med "
        let prefixes = ["", "projekt ", phrase, phrase + "projekt "]

        var result: LocalRecall?
        for project in book.projects {
            let name = project.name.lowercased()
            for prefix in prefixes {
                let base = prefix + name
                let lead = base + " "
                let template: ZoneTemplate?
                if input == base {
                    template = nil
                } else if input.hasPrefix(lead),
                          let choice = explicitTemplate(String(input.dropFirst(lead.count))) {
                    template = choice
                } else {
                    continue
                }
                guard result == nil else { return nil }
                result = LocalRecall(target: project.id, template: template)
            }
        }
        return result
    }

    /// Reads a lowercased layout word or percentage list. Only 30/40/30 maps to a numeric preset.
    private static func explicitTemplate(_ suffix: String) -> ZoneTemplate? {
        switch suffix {
        case "halvor": return .preset(.halves)
        case "tredjedelar": return .preset(.thirds)
        default:
            guard let widths = ZoneTemplate.parseWidths(suffix) else { return nil }
            let focus = ZoneTemplate.preset(.focus)
            if widths == focus.widths { return focus }
            let name = widths.map(String.init).joined(separator: "/")
            return try? ZoneTemplate(name: name, widths: widths, rows: 1)
        }
    }
}
