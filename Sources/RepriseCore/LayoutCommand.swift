import Foundation

/// Swedish grammar for saving a layout, e.g. "Spara layout 26/37/37 i två rader som Planering".
package enum LayoutCommand {
    private typealias Scalars = Substring.UnicodeScalarView

    private static let maximumBytes = 512
    private static let forbidden = CharacterSet.controlCharacters.union(.newlines)

    /// Claims anything that starts like a layout command, even when `parse` would reject it.
    package static func recognizes(_ text: String) -> Bool {
        payload(text, gap: { $0.properties.isWhitespace || forbidden.contains($0) }) != nil
    }

    /// Returns a template only when the whole text is a valid command.
    package static func parse(_ text: String) -> ZoneTemplate? {
        guard text.utf8.count <= maximumBytes,
              !text.unicodeScalars.contains(where: { forbidden.contains($0) }),
              var rest = payload(text, gap: { $0 == " " }), rest.first == " " else { return nil }

        let list = rest.prefix(while: { " 0123456789/,".unicodeScalars.contains($0) })
        rest = rest[list.endIndex...]
        // A space must separate the widths from whatever follows.
        guard rest.isEmpty || list.last == " ",
              let widths = ZoneTemplate.parseWidths(
                  String(list).trimmingCharacters(in: CharacterSet(charactersIn: " "))
              ) else { return nil }

        var rows = 1
        if take("i", from: &rest) {
            if take("två", "2", from: &rest) {
                guard take("rader", from: &rest) else { return nil }
                rows = 2
            } else {
                guard take("en", "1", from: &rest), take("rad", from: &rest) else { return nil }
            }
        }

        let name: String
        if take("som", from: &rest) {
            // Everything after "som" is data. ZoneTemplate trims and validates it.
            name = String(rest)
        } else {
            guard rest.allSatisfy({ $0 == " " }) else { return nil }
            let ratio = widths.map(String.init).joined(separator: "/")
            name = rows == 2 ? "\(ratio) · 2" : ratio
        }
        return try? ZoneTemplate(name: name, widths: widths, rows: rows)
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

    private static func payload(_ text: String, gap: (Unicode.Scalar) -> Bool) -> Scalars? {
        let start = text.unicodeScalars.drop(while: gap)
        guard let afterVerb = dropPrefix("spara", from: start) ?? dropPrefix("skapa", from: start),
              let separator = afterVerb.first, gap(separator) else { return nil }
        return dropPrefix("layout", from: afterVerb.drop(while: gap))
    }
}
