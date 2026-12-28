import Foundation

/// A bare one-time grid typed in search, e.g. "26/37/37", "26, 37, 37 i två rader"
/// or "26 % / 37 % / 37 %".
package enum QuickLayout {
    /// Claims likely grids even when `parse` would reject them, so Return cannot recall
    /// a project that merely shares the prefix.
    ///
    /// The separator must follow the leading number. This reserves "26 / x".
    /// "2026 26/37/37" and "23 april 26/37/37" remain project names followed by a grid.
    package static func recognizes(_ text: String) -> Bool {
        let start = text.unicodeScalars.drop(while: {
            $0.properties.isWhitespace || CharacterSet.controlCharacters.contains($0)
        })
        guard let first = start.first, ("0"..."9").contains(first) else { return false }

        let head = start.prefix(while: {
            !$0.properties.isWhitespace && !$0.properties.isAlphabetic
        })
        if head.contains(where: isSeparator) { return true }

        // Allow space before the first separator, but not another word or number.
        guard let next = start[head.endIndex...].first(where: {
            !$0.properties.isWhitespace
        }) else { return false }
        return isSeparator(next)
    }

    /// Returns an unsaved template only when the whole text is a valid grid.
    /// Only outer ASCII spaces are ignored. Control characters stay and are rejected.
    package static func parse(_ text: String) -> ZoneTemplate? {
        guard text.utf8.count <= 512, recognizes(text) else { return nil }
        return LayoutCommand.temporary(
            text.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        )
    }

    private static func isSeparator(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "/" || scalar == "," || scalar == "%"
    }
}

extension ZoneTemplate {
    /// Accepts the `parseWidths` format, optionally with one "%" ending every component.
    package static func parseHumanWidths(_ raw: String) -> [Int]? {
        guard raw.utf8.count <= 512 else { return nil }
        // Scalars keep combining marks from merging with digits or "%".
        let parts = raw.unicodeScalars.split(omittingEmptySubsequences: false) { $0 == "%" }
        guard parts.count > 1 else { return parseWidths(raw) }
        guard parts.last?.isEmpty == true else { return nil }
        let spaces: Set<Unicode.Scalar> = [" ", "\u{A0}", "\u{202F}"]
        var plain: [String] = []
        for part in parts.dropLast() {
            guard let end = part.lastIndex(where: { !spaces.contains($0) }),
                  ("0"..."9").contains(part[end]) else { return nil }
            plain.append(String(part[...end]))
        }
        // The joining space makes digits directly after "%" fail in parseWidths.
        guard let widths = parseWidths(plain.joined(separator: " ")),
              widths.count == plain.count else { return nil }
        return widths
    }
}
