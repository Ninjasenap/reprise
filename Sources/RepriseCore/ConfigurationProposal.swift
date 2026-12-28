import Foundation

/// A local review of a whole catalog. This value cannot authorize or persist a change.
public struct ConfigurationProposal: Sendable {
    public let before: ProjectBook
    public let after: ProjectBook
    public let revision: Int64
    /// The display bound to the "current" alias, or nil when no change used it.
    package let boundDisplay: UUID?

    package enum Failure: Error { case invalid, stale, unchanged }

    /// Applies only to proposed removals. ProjectBook itself still accepts a single project.
    private static let minimumProjectsAfterRemoval = 2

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
            let learning: String
            let highContrast: String
            let previewDelay: String
            let dragModifier: String
            let hasResources: String
            let hasCustomZones: String
            let displayCount: String
            let savedCount: String

            /// Exposes flags and counts only, never private references, display IDs or template names.
            init(_ project: ProjectBook.Project) {
                let options = project.options
                id = project.id
                name = project.name
                layout = project.layout
                learning = String(options.learning)
                highContrast = String(options.highContrast)
                previewDelay = String(options.previewDelay)
                dragModifier = options.dragModifier.rawValue
                hasResources = String(options.resources.hasContent)
                hasCustomZones = String(options.custom != nil)
                displayCount = String(options.byDisplay.count)
                savedCount = String(options.saved.count)
            }
        }

        let version = ConfigurationSchema.version
        let revision: Int64
        let projects: [Item]
    }

    private init(before: ProjectBook, after: ProjectBook, revision: Int64, boundDisplay: UUID?) {
        self.before = before
        self.after = after
        self.revision = revision
        self.boundDisplay = boundDisplay
    }

    public static func snapshot(_ book: ProjectBook, revision: Int64) throws -> Data {
        try encode(book.projects, revision: revision)
    }

    /// Exposes only the selected project, in the same redacted format as the full snapshot.
    public static func snapshot(_ book: ProjectBook, revision: Int64, only project: UUID) throws -> Data {
        try encode([selected(project, in: book)], revision: revision)
    }

    /// The caller must review removals and recheck the revision before saving.
    public static func preview(_ data: Data, in book: ProjectBook, revision: Int64,
                               currentDisplay: UUID? = nil) throws -> ConfigurationProposal {
        try review(parse(data, revision: revision), in: book, revision: revision,
                   currentDisplay: currentDisplay)
    }

    /// Checks every operation against the selected project before applying any of them.
    /// The result still holds full books for local approval, so do not return it to the proposing agent.
    public static func preview(_ data: Data, in book: ProjectBook, revision: Int64,
                               only project: UUID,
                               currentDisplay: UUID? = nil) throws -> ConfigurationProposal {
        _ = try selected(project, in: book)
        let changes = try parse(data, revision: revision)
        for change in changes {
            guard ConfigurationSchema.acceptsFields(change),
                  let op = change["op"], ConfigurationSchema.supportsSingleProject(op),
                  let raw = change["id"], raw.utf8.count == 36, UUID(uuidString: raw) == project
            else { throw Failure.invalid }
        }
        return try review(changes, in: book, revision: revision, currentDisplay: currentDisplay)
    }

    private static func selected(_ id: UUID, in book: ProjectBook) throws -> ProjectBook.Project {
        guard let project = book.projects.first(where: { $0.id == id })
        else { throw ProjectBook.Failure.unknownProject }
        return project
    }

    private static func encode(_ projects: [ProjectBook.Project], revision: Int64) throws -> Data {
        guard revision > 0 else { throw Failure.invalid }
        let items = projects.map(Snapshot.Item.init)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Snapshot(revision: revision, projects: items))
    }

    private static func parse(_ data: Data, revision: Int64) throws -> [[String: String]] {
        guard data.count <= ConfigurationSchema.maxBytes, revision > 0,
              let request = try? JSONDecoder().decode(Request.self, from: data),
              request.version == ConfigurationSchema.version,
              (1...ConfigurationSchema.maxOperations).contains(request.changes.count),
              try fieldCount(data) == request.changes.reduce(3, { $0 + $1.count }) else {
            throw Failure.invalid
        }
        guard request.revision == revision else { throw Failure.stale }
        return request.changes
    }

    private static func review(_ changes: [[String: String]], in book: ProjectBook,
                               revision: Int64, currentDisplay: UUID?) throws -> ConfigurationProposal {
        var next = book
        var boundDisplay: UUID?
        for change in changes {
            try apply(change, to: &next, currentDisplay: currentDisplay, boundDisplay: &boundDisplay)
        }
        guard next != book else { throw Failure.unchanged }
        return ConfigurationProposal(before: book, after: next, revision: revision,
                                     boundDisplay: boundDisplay)
    }

    private static func apply(_ change: [String: String], to book: inout ProjectBook,
                              currentDisplay: UUID?, boundDisplay: inout UUID?) throws {
        guard ConfigurationSchema.acceptsFields(change) else { throw Failure.invalid }
        if change["op"] == "create" {
            guard let name = change["name"] else { throw Failure.invalid }
            let id = try book.create(name)
            if let raw = change["layout"] {
                try setLayout(raw, for: id, in: &book)
            }
            return
        }

        guard let id = change["id"].flatMap(UUID.init(uuidString:)) else { throw Failure.invalid }
        switch change["op"] {
        case "rename":
            guard let name = change["name"] else { throw Failure.invalid }
            try book.rename(id, to: name)
        case "layout":
            guard let raw = change["layout"] else { throw Failure.invalid }
            try setLayout(raw, for: id, in: &book)
        case "remove":
            try book.remove(id)
            // Checked per operation so a later create cannot justify replacing one of the last two projects.
            // Books that already hold one project stay readable and editable.
            guard book.projects.count >= minimumProjectsAfterRemoval else { throw Failure.invalid }
        case "zones", "saveTemplate":
            guard let name = change["name"], let raw = change["widths"],
                  let widths = ZoneTemplate.parseWidths(raw)
            else { throw Failure.invalid }
            let template = try grid(name: name, widths: widths, rows: change["rows"], heights: change["heights"])
            if change["op"] == "saveTemplate" {
                try updateOptions(of: id, in: &book) { try $0.saveTemplate(template) }
            } else {
                let display = try displayKey(change["display"], current: currentDisplay, bound: &boundDisplay)
                try updateOptions(of: id, in: &book) { try $0.setTemplate(template, display: display) }
            }
        case "forgetTemplate":
            guard let name = change["name"] else { throw Failure.invalid }
            try updateOptions(of: id, in: &book) { try $0.forgetTemplate(name) }
        case "clearZones":
            let display = try displayKey(change["display"], current: currentDisplay, bound: &boundDisplay)
            try updateOptions(of: id, in: &book) { options in
                if let display {
                    options.byDisplay.removeValue(forKey: display)
                } else {
                    options.custom = nil
                }
            }
        case "preferences":
            try updateOptions(of: id, in: &book) { options in
                if let learning = change["learning"] {
                    // A proposal may turn learning off, never on.
                    guard learning == "false" else { throw Failure.invalid }
                    options.learning = false
                }
                if let raw = change["highContrast"] {
                    guard let highContrast = Bool(raw) else { throw Failure.invalid }
                    options.highContrast = highContrast
                }
                if let raw = change["previewDelay"] {
                    options.previewDelay = try integer(raw)
                }
                if let raw = change["dragModifier"] {
                    guard let modifier = ZoneModifier(rawValue: raw) else { throw Failure.invalid }
                    options.dragModifier = modifier
                }
            }
        case "resources":
            guard let raw = change["tabs"] else { throw Failure.invalid }
            // Split scalars because Swift treats CRLF as a single Character.
            let tabs = raw.isEmpty ? [] : raw.unicodeScalars
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { String($0) }
            guard tabs.allSatisfy({ !$0.isEmpty }) else { throw Failure.invalid }
            try updateOptions(of: id, in: &book) { options in
                var chat = options.resources.chat
                if let replacement = change["chat"] {
                    chat = replacement.isEmpty ? nil : replacement
                }
                options.resources = try ProjectResources(
                    tabs: tabs, chat: chat, document: options.resources.document
                )
            }
        default:
            throw Failure.invalid
        }
    }

    /// Accepts either equal rows or explicit heights, never both and never neither.
    private static func grid(name: String, widths: [Int], rows: String?, heights: String?) throws -> ZoneTemplate {
        switch (rows, heights) {
        case (let rows?, nil):
            return try ZoneTemplate(name: name, widths: widths, rows: integer(rows))
        case (nil, let raw?):
            guard let heights = parseHeights(raw, columns: widths.count) else { throw Failure.invalid }
            let template = try ZoneTemplate(name: name, widths: widths, heights: heights)
            // Reject any normalization that would change the reviewed geometry.
            guard template.widths == widths, template.heights == heights else { throw Failure.invalid }
            return template
        default:
            throw Failure.invalid
        }
    }

    /// Parses "100|60/40|25/25/50". Pipes separate columns from left to right and slashes separate
    /// heights from the top down. Only canonical ASCII integers are accepted, without any spaces.
    /// ZoneTemplate's limits on cell size and count apply here too.
    package static func parseHeights(_ raw: String, columns: Int) -> [[Int]]? {
        // The shared parser is lenient, so require the canonical bytes. Comparing strings would
        // accept canonically equivalent Unicode.
        guard let heights = ZoneTemplate.parseHeights(raw, columns: columns),
              heightsText(heights).utf8.elementsEqual(raw.utf8) else { return nil }
        return heights
    }

    /// The canonical inverse of `parseHeights`.
    package static func heightsText(_ heights: [[Int]]) -> String {
        ZoneTemplate.heightsText(heights, separator: "|")
    }

    /// Accepts a preset name or width shorthand. Shorthand leaves the preset fallback untouched.
    private static func setLayout(_ raw: String, for id: UUID, in book: inout ProjectBook) throws {
        if let layout = ZoneLayout(rawValue: raw) {
            try book.setLayout(layout, for: id)
            return
        }
        guard let widths = ZoneTemplate.parseWidths(raw) else { throw Failure.invalid }
        let name = widths.map { String($0) }.joined(separator: "/")
        let template = try ZoneTemplate(name: name, widths: widths, rows: 1)
        try updateOptions(of: id, in: &book) { try $0.setTemplate(template) }
    }

    private static func updateOptions(of id: UUID, in book: inout ProjectBook,
                                      _ update: (inout ProjectOptions) throws -> Void) throws {
        guard var options = book.projects.first(where: { $0.id == id })?.options
        else { throw ProjectBook.Failure.unknownProject }
        try update(&options)
        // Book validation covers option limits and cross-project document conflicts.
        try book.setOptions(options, for: id)
    }

    /// Returns the canonical uppercase key, or nil when the project default is the target.
    /// The exact alias "current" resolves to the caller's display and records that binding.
    private static func displayKey(_ raw: String?, current: UUID?, bound: inout UUID?) throws -> String? {
        guard let raw else { return nil }
        if raw == "current" {
            guard let current else { throw Failure.invalid }
            bound = current
            return current.uuidString
        }
        guard raw.utf8.count == 36, let display = UUID(uuidString: raw) else { throw Failure.invalid }
        return display.uuidString
    }

    /// Accepts only canonical, unsigned ASCII decimal integers.
    private static func integer(_ raw: String) throws -> Int {
        guard let value = Int(raw), value >= 0, String(value) == raw else { throw Failure.invalid }
        return value
    }

    /// JSONDecoder discards unknown envelope keys and collapses duplicate keys.
    /// Count all separators outside strings so neither can pass as a reviewed field.
    static func fieldCount(_ data: Data) throws -> Int {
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
