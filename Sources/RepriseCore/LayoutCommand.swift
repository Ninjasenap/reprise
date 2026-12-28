import Foundation

/// Swedish grammar for saving a layout, e.g. "Spara layout 26/37/37 i två rader som Planering",
/// and for the bare grid of a one-time recall, e.g. "26/37/37 i två rader".
package enum LayoutCommand {
    private typealias Scalars = Substring.UnicodeScalarView

    private static let maximumBytes = 512
    private static let forbidden = CharacterSet.controlCharacters.union(.newlines)

    /// A valid save command and its display target.
    package struct Request: Equatable, Sendable {
        package let template: ZoneTemplate
        /// True only when "här" explicitly targets the current display.
        package let currentDisplay: Bool
    }

    /// Claims anything that starts like a layout command, even when `request` would reject it.
    package static func recognizes(_ text: String) -> Bool {
        payload(text, gap: { $0.properties.isWhitespace || forbidden.contains($0) }) != nil
    }

    /// Default layouts only. Reject explicit display targets to avoid silently discarding them.
    package static func parse(_ text: String) -> ZoneTemplate? {
        guard let request = Self.request(text), !request.currentDisplay else { return nil }
        return request.template
    }

    /// Returns the template and its target only when the whole text is a valid command.
    package static func request(_ text: String) -> Request? {
        guard isPlainAndBounded(text),
              var rest = payload(text, gap: { $0 == " " }), rest.first == " " else { return nil }
        // The target is only recognized immediately after "layout".
        let currentDisplay = take("här", from: &rest)
        _ = take("med", from: &rest)
        guard let (widths, rows) = takeGrid(from: &rest) else { return nil }

        let name: String
        if take("som", from: &rest) {
            // Everything after "som" is data. ZoneTemplate trims and validates it.
            name = String(rest)
        } else {
            guard rest.allSatisfy({ $0 == " " }) else { return nil }
            let label = ratio(widths)
            name = rows == 2 ? "\(label) · 2" : label
        }
        guard let template = try? ZoneTemplate(name: name, widths: widths, rows: rows) else { return nil }
        return Request(template: template, currentDisplay: currentDisplay)
    }

    /// Returns an unsaved template when the whole suffix is widths and optional rows.
    /// Keep the same strict outer spacing as ZoneTemplate.parseWidths.
    static func temporary(_ suffix: String) -> ZoneTemplate? {
        var rest = suffix[...].unicodeScalars
        guard isPlainAndBounded(suffix),
              rest.first != " ", rest.last != " ",
              let (widths, rows) = takeGrid(from: &rest),
              rest.isEmpty else { return nil }
        return try? ZoneTemplate(name: ratio(widths), widths: widths, rows: rows)
    }

    private static func isPlainAndBounded(_ text: String) -> Bool {
        text.utf8.count <= maximumBytes
            && !text.unicodeScalars.contains(where: { forbidden.contains($0) })
    }

    private static func ratio(_ widths: [Int]) -> String {
        widths.map(String.init).joined(separator: "/")
    }

    /// Consumes widths and an optional row count, leaving whatever follows for the caller to judge.
    private static func takeGrid(from rest: inout Scalars) -> (widths: [Int], rows: Int)? {
        let list = rest.prefix(while: { " 0123456789/,".unicodeScalars.contains($0) })
        rest = rest[list.endIndex...]
        // A space must separate the widths from whatever follows.
        guard rest.isEmpty || list.last == " ",
              let widths = ZoneTemplate.parseWidths(
                  String(list).trimmingCharacters(in: CharacterSet(charactersIn: " "))
              ) else { return nil }

        guard take("i", from: &rest) else { return (widths, 1) }
        if take("två", "2", from: &rest) {
            guard take("rader", from: &rest) else { return nil }
            return (widths, 2)
        }
        guard take("en", "1", from: &rest), take("rad", from: &rest) else { return nil }
        return (widths, 1)
    }

    /// Consumes the next space-delimited token if it equals one of the words, ignoring case.
    private static func take(_ words: String..., from rest: inout Scalars) -> Bool {
        let start = rest.drop(while: { $0 == " " })
        let token = start.prefix(while: { $0 != " " })
        guard words.contains(String(token).lowercased()) else { return false }
        rest = start[token.endIndex...]
        return true
    }

    /// Drops an ASCII word, ignoring case, when it ends at a word boundary.
    private static func dropPrefix(_ word: String, from scalars: Scalars) -> Scalars? {
        let expected = word.unicodeScalars
        let head = scalars.prefix(expected.count)
        guard head.elementsEqual(expected, by: {
            $0.isASCII && $0.properties.lowercaseMapping == String($1)
        }) else { return nil }
        let tail = scalars[head.endIndex...]
        if let next = tail.first, next == "_" || CharacterSet.alphanumerics.contains(next) { return nil }
        return tail
    }

    /// Reserve a layout command even when its grid is incomplete.
    private static func payload(_ text: String, gap: (Unicode.Scalar) -> Bool) -> Scalars? {
        func next(_ word: String, after rest: Scalars) -> Scalars? {
            guard let separator = rest.first, gap(separator) else { return nil }
            return dropPrefix(word, from: rest.drop(while: gap))
        }
        let start = text.unicodeScalars.drop(while: gap)
        guard let verb = dropPrefix("skapa", from: start) ?? dropPrefix("spara", from: start) else { return nil }
        let article = next("en", after: verb) ?? verb
        let adjective = next("ny", after: article) ?? article
        return next("layout", after: adjective)
    }
}
