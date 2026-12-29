import AppKit
import SwiftUI

/// A name as it is drawn in the dial: whole if it fits in any way, on one or two lines.
struct DialLabel: Equatable {
    let lines: [String]
    let size: CGFloat
    /// False when letters are missing.
    let whole: Bool
    var hyphenated: Bool { lines.count > 1 && lines[0].hasSuffix("-") }
}

/// Fits names into the dial. A name is wrapped between words first, then made slightly smaller, then divided with a
/// hyphen. Only a name that no way can hold is shortened.
@MainActor
enum DialText {
    /// The dial's only typeface: the system's rounded design.
    static let design = Font.Design.rounded
    static let weight = NSFont.Weight.semibold
    /// How much smaller a name may be before a hyphen is better.
    static let near: CGFloat = 2.5

    private struct Key: Hashable {
        let name: String, short: String, widths: [CGFloat], size: CGFloat, least: CGFloat
    }
    private static var known: [Key: DialLabel] = [:]

    static func font(_ size: CGFloat) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func lineHeight(_ size: CGFloat) -> CGFloat { ceil(size * 1.2) }

    /// `widths` is the room for a name of one line and for one of two lines. `short` is the excerpt that tells the
    /// name from others like it.
    static func fit(_ name: String, short: String? = nil, widths: [CGFloat], size: CGFloat,
                    least: CGFloat) -> DialLabel {
        let key = Key(name: name, short: short ?? name, widths: widths, size: size, least: least)
        if let label = known[key] { return label }
        if known.count > 500 { known.removeAll() }
        let label = compute(key)
        known[key] = label
        return label
    }

    private static func compute(_ key: Key) -> DialLabel {
        let one = key.widths.first ?? 0, two = key.widths.dropFirst().first ?? 0
        let sizes = Array(stride(from: key.size, through: key.least, by: -0.5))
        let words = breaks(key.name, hyphens: false), hyphens = breaks(key.name, hyphens: true)
        // Slightly smaller, then a hyphen, then as small as it can be read.
        let near = sizes.filter { $0 >= key.size - Self.near }, far = Array(sizes.dropFirst(near.count))
        for (divisions, sizes) in [(words, near), (hyphens, near), (words, far), (hyphens, far)] {
            for size in sizes {
                let font = font(size)
                if width(key.name, font) <= one { return DialLabel(lines: [key.name], size: size, whole: true) }
                let fitting = divisions.filter { width($0.0, font) <= two && width($0.1, font) <= two }
                // The lines should be about as long.
                if let best = fitting.min(by: { spread($0, font) < spread($1, font) }) {
                    return DialLabel(lines: [best.0, best.1], size: size, whole: true)
                }
            }
        }
        let font = font(key.least)
        if key.short != key.name, width(key.short, font) <= one {
            let size = sizes.first { width(key.short, Self.font($0)) <= one } ?? key.least
            return DialLabel(lines: [key.short], size: size, whole: false)
        }
        return DialLabel(lines: ends(key.name, font, two), size: key.least, whole: false)
    }

    private static func spread(_ lines: (String, String), _ font: NSFont) -> CGFloat {
        max(width(lines.0, font), width(lines.1, font))
    }

    /// The beginning on the first line and the end on the second, at words where possible.
    private static func ends(_ name: String, _ font: NSFont, _ room: CGFloat) -> [String] {
        let letters = Array(name)
        var head = letters.count, tail = 0
        while head > 1, width(String(letters[..<head]).trimmed + "…", font) > room { head -= 1 }
        while tail < letters.count - 1, width("…" + String(letters[tail...]).trimmed, font) > room { tail += 1 }
        if let space = letters[..<head].lastIndex(where: \.isWhitespace), space * 2 >= head { head = space }
        if let space = letters[tail...].firstIndex(where: \.isWhitespace), space < letters.count - 3 { tail = space }
        return [String(letters[..<head]).trimmed + "…", "…" + String(letters[tail...]).trimmed]
    }

    /// The ways to divide a name in two.
    static func breaks(_ name: String, hyphens: Bool) -> [(String, String)] {
        let letters = Array(name)
        var result: [(String, String)] = letters.indices.compactMap { index in
            guard index > 0, index < letters.count - 1 else { return nil }
            if letters[index].isWhitespace {
                return (String(letters[..<index]).trimmed, String(letters[(index + 1)...]).trimmed)
            }
            if letters[index] == "-" { return (String(letters[...index]), String(letters[(index + 1)...])) }
            return nil
        }
        guard hyphens else { return result }
        var start = 0
        for word in name.split(whereSeparator: \.isWhitespace) {
            let count = word.count
            while start < letters.count, letters[start].isWhitespace { start += 1 }
            for offset in divisions(String(word)) {
                result.append((String(letters[..<(start + offset)]) + "-", String(letters[(start + offset)...])))
            }
            start += count
        }
        return result
    }

    /// The system's Swedish hyphenation does not see where a compound divides, so common parts come first.
    private static let parts = [
        "system", "skärm", "lösenords", "kund", "video", "foto", "bild", "ljud", "text", "projekt", "arbets",
        "program", "fil", "nät", "kalender", "möten", "mötes", "webb", "data", "säkerhets", "inställningar",
        "kommunikation", "hanterare", "hantering", "utveckling", "planering", "redigerare", "redigering",
        "visare", "övervakare", "konferens", "administration", "ekonomi", "analys", "program", "verktyg", "läsare",
        "inspelning", "förvaltning", "forskning", "utbildning", "granskning", "rapport", "rapportering"
    ]

    static func divisions(_ word: String) -> [Int] {
        let count = word.count, lower = word.lowercased()
        guard count >= 8, lower.count == count else { return [] }
        let compound = parts.flatMap { part -> [Int] in
            var found: [Int] = []
            if lower.hasPrefix(part) { found.append(part.count) }
            if lower.hasSuffix(part) { found.append(count - part.count) }
            return found
        }.filter { $0 >= 3 && $0 <= count - 3 }
        if !compound.isEmpty { return Array(Set(compound)).sorted() }
        let text = word as NSString, locale = Locale(identifier: "sv_SE") as CFLocale
        var result: [Int] = [], limit = text.length
        while true {
            let index = CFStringGetHyphenationLocationBeforeIndex(
                word as CFString, limit, CFRange(location: 0, length: text.length), 0, locale, nil)
            guard index > 0, index < limit else { break }
            let offset = text.substring(to: index).count
            if offset >= 3, offset <= count - 3 { result.append(offset) }
            limit = index
        }
        return result
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}

struct DialLabelText: View {
    let label: DialLabel

    var body: some View {
        VStack(spacing: 0) {
            ForEach(label.lines.indices, id: \.self) { index in
                Text(verbatim: label.lines[index]).fixedSize()
                    .frame(height: DialText.lineHeight(label.size))
            }
        }
        .font(.system(size: label.size, weight: .semibold, design: DialText.design))
    }
}
