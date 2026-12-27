import Foundation

/// A local command field request. A missing layout leaves the saved choice intact.
public struct LocalRecall: Equatable, Sendable {
    public let target: UUID
    public let layout: ZoneLayout?

    /// Match complete commands so a literal project name can contain a prefix or layout word.
    /// Two valid readings require clarification, regardless of project order.
    public static func parse(_ command: String, in book: ProjectBook) -> LocalRecall? {
        let input = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let phrase = "ta fram fönster för att jag ska kunna jobba med "
        let prefixes = ["", "projekt ", phrase, phrase + "projekt "]
        let suffixes: [(String, ZoneLayout?)] = [
            ("", nil), (" 30/40/30", .focus), (" halvor", .halves), (" tredjedelar", .thirds)
        ]

        var result: LocalRecall?
        for project in book.projects {
            let name = project.name.lowercased()
            for prefix in prefixes {
                for (suffix, layout) in suffixes where input == prefix + name + suffix {
                    guard result == nil else { return nil }
                    result = LocalRecall(target: project.id, layout: layout)
                }
            }
        }
        return result
    }
}
