import Foundation

/// A local recall request. A missing template leaves the saved choice intact.
public struct LocalRecall: Equatable, Sendable {
    public let target: UUID
    public let template: ZoneTemplate?

    /// The built-in preset, or nil when the request has no grid or a custom one.
    public var layout: ZoneLayout? { template?.presetLayout }

    /// A recall for an exact project in the current book, keeping its saved layout.
    /// Names are never interpreted, so text ambiguity cannot change the target.
    package static func forProject(_ id: UUID, in book: ProjectBook) -> LocalRecall? {
        guard book.projects.contains(where: { $0.id == id }) else { return nil }
        return LocalRecall(target: id, template: nil)
    }

    /// Match complete commands so a literal project name can contain a prefix or layout word.
    /// Two valid readings require clarification, regardless of project order.
    public static func parse(_ command: String, in book: ProjectBook) -> LocalRecall? {
        let requests = candidates(command, in: book)
        return requests.count == 1 ? requests[0] : nil
    }

    /// Every valid reading of a complete command, in source project order without duplicates.
    /// Unknown layouts do not create candidates.
    public static func candidates(_ command: String, in book: ProjectBook) -> [LocalRecall] {
        interpret(command, projects: book.projects).requests
    }

    /// Keep a command intact even when another project's name starts with it.
    /// Plain search prefixes are free to select the best matching row.
    package static func interpret(_ command: String, projects: [ProjectBook.Project])
        -> (requests: [LocalRecall], preserve: Bool) {
        let input = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let phrase = "ta fram fönster för att jag ska kunna jobba med "
        let prefixes = ["", "projekt ", phrase, phrase + "projekt "]

        var requests: [LocalRecall] = []
        var resemblesLayout = false
        for project in projects {
            let name = project.name.lowercased()
            for prefix in prefixes {
                let base = prefix + name
                let lead = base + " "
                let template: ZoneTemplate?
                if input == base {
                    template = nil
                } else if input.hasPrefix(lead) {
                    let suffix = String(input.dropFirst(lead.count))
                    guard let choice = explicitTemplate(suffix, saved: project.options.saved) else {
                        // An invalid ratio or missing named layout must not select a different project.
                        if suffix.hasPrefix("layout ") || suffix.contains("/") || suffix.contains(",") {
                            resemblesLayout = true
                        }
                        continue
                    }
                    template = choice
                } else {
                    continue
                }
                let request = LocalRecall(target: project.id, template: template)
                if !requests.contains(request) { requests.append(request) }
            }
        }
        return (requests, !requests.isEmpty || resemblesLayout)
    }

    /// Reads a layout word, one-time grid or complete saved name from the matched project.
    /// Require "layout" before saved names so "halvor" and explicit widths keep their meaning.
    private static func explicitTemplate(_ suffix: String, saved: [ZoneTemplate]) -> ZoneTemplate? {
        switch suffix {
        case "halvor": return .preset(.halves)
        case "tredjedelar": return .preset(.thirds)
        default:
            guard let grid = LayoutCommand.temporary(suffix) else {
                return saved.first { "layout " + $0.name.lowercased() == suffix }
            }
            let focus = ZoneTemplate.preset(.focus)
            return grid.rows == 1 && grid.widths == focus.widths ? focus : grid
        }
    }
}
