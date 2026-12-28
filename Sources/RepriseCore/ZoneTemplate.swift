import CoreGraphics
import Foundation

/// A named percentage grid. Display order starts at the top left in AppKit coordinates.
public struct ZoneTemplate: Codable, Equatable, Sendable {
    public enum Failure: Error, Equatable {
        case invalidName, invalidWidths, invalidRows, invalidPreset, invalidHeights
    }
    public static let columnRange = 2...6
    /// Row counts accepted by the uniform initializer. Independent splits may have more rows.
    public static let rowRange = 1...2
    public static let minimumWidth = 10
    public static let maximumNameLength = 32
    public static let maximumNameBytes = 128
    public static let maximumZones = 12
    /// The largest number of zones in one column.
    public static let maximumSplits = 6
    /// The smallest permitted zone height in percent.
    public static let minimumHeight = 10

    public let name: String
    public let widths: [Int]
    /// The largest number of zones in any column.
    public let rows: Int
    /// Percentages for each column, from top to bottom. An unsplit column is [100].
    public let heights: [[Int]]
    public let presetLayout: ZoneLayout?

    private enum CodingKeys: String, CodingKey {
        case name, widths, rows, presetLayout, heights
    }

    public init(name: String, widths: [Int], rows: Int) throws {
        let label = try Self.validatedName(name)
        guard Self.validWidths(widths) else { throw Failure.invalidWidths }
        guard Self.rowRange.contains(rows) else { throw Failure.invalidRows }
        self.name = label
        self.widths = widths
        self.rows = rows
        heights = Self.uniformHeights(rows: rows, columns: widths.count)
        presetLayout = nil
    }

    public init(name: String, widths: [Int], heights: [[Int]]) throws {
        let label = try Self.validatedName(name)
        guard Self.validWidths(widths) else { throw Failure.invalidWidths }
        guard Self.validHeights(heights, columns: widths.count) else { throw Failure.invalidHeights }
        self.name = label
        self.widths = widths
        self.heights = heights
        rows = heights.reduce(0) { max($0, $1.count) }
        presetLayout = nil
    }

    public var zoneCount: Int { heights.reduce(0) { $0 + $1.count } }

    /// The column of each zone, in the same order as `frames(in:)`.
    public var columnIndices: [Int] { (0..<rows).flatMap { columns(at: $0) } }

    /// False when one or two equal rows describe the whole grid.
    public var hasIndependentSplits: Bool {
        !Self.rowRange.contains(rows)
            || heights != Self.uniformHeights(rows: rows, columns: widths.count)
    }

    /// Heights in the config worker's strict format, such as "30/70|100|20/30/50".
    public var proposalHeights: String { Self.heightsText(heights, separator: "|") }

    /// Compact form such as "30/70;100;20/30/50".
    public var heightText: String { Self.heightsText(heights, separator: ";") }

    /// Joins heights with slashes and columns with `separator`.
    package static func heightsText(_ heights: [[Int]], separator: String) -> String {
        heights.map { column in column.map { String($0) }.joined(separator: "/") }
            .joined(separator: separator)
    }

    /// Parses "26/37/37" or "26,37,37". Only ASCII spaces next to a delimiter are ignored.
    public static func parseWidths(_ raw: String) -> [Int]? {
        // Bytes keep Unicode digits and combining marks from passing as ASCII.
        let bytes = raw.utf8
        let space = UInt8(ascii: " ")
        let slash = UInt8(ascii: "/")
        let comma = UInt8(ascii: ",")
        let zero = UInt8(ascii: "0")
        guard bytes.first != space, bytes.last != space,
              bytes.contains(slash) != bytes.contains(comma) else { return nil }
        let separator = bytes.contains(slash) ? slash : comma
        var widths: [Int] = []
        for part in bytes.split(separator: separator, maxSplits: columnRange.upperBound, omittingEmptySubsequences: false) {
            let body = part.drop(while: { $0 == space })
            let digits = body.prefix(while: { (zero...(zero + 9)).contains($0) })
            // Three digits cover every valid percentage and rule out overflow.
            guard (1...3).contains(digits.count), digits.first != zero,
                  body.dropFirst(digits.count).allSatisfy({ $0 == space }) else { return nil }
            widths.append(digits.reduce(0) { $0 * 10 + Int($1 - zero) })
        }
        return validWidths(widths) ? widths : nil
    }

    /// Parses "30/70;100;20/30/50" or "30/70|100|20/30/50" with exactly one entry per column.
    /// Column separators cannot be mixed. Only ASCII spaces next to a separator are ignored.
    public static func parseHeights(_ text: String, columns: Int) -> [[Int]]? {
        // Splitting bytes rejects characters that are canonically equivalent to ";".
        let bytes = text.utf8
        let space = UInt8(ascii: " ")
        let semicolon = UInt8(ascii: ";")
        let bar = UInt8(ascii: "|")
        let maximumBytes = 256
        guard columnRange.contains(columns), bytes.count <= maximumBytes,
              bytes.first != space, bytes.last != space,
              !(bytes.contains(semicolon) && bytes.contains(bar)) else { return nil }
        let separator = bytes.contains(bar) ? bar : semicolon
        let parts = bytes.split(separator: separator, maxSplits: columns,
                                omittingEmptySubsequences: false)
        guard parts.count == columns else { return nil }
        var heights: [[Int]] = []
        for var part in parts {
            // parseWidths rejects outer spaces, so trim those next to column separators here.
            while part.first == space { part.removeFirst() }
            while part.last == space { part.removeLast() }
            if part.elementsEqual("100".utf8) {
                heights.append([100])
            } else if let column = parseWidths(String(Substring(part))) {
                // A split column follows the same syntax and limits as a list of widths.
                heights.append(column)
            } else {
                return nil
            }
        }
        return validHeights(heights, columns: columns) ? heights : nil
    }

    private static func validatedName(_ name: String) throws -> String {
        let label = name.trimmingCharacters(in: .whitespaces.subtracting(.controlCharacters))
        guard label.utf8.count <= maximumNameBytes, label.count <= maximumNameLength,
              label.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              label.unicodeScalars.contains(where: {
                  !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint
                      && !CharacterSet.nonBaseCharacters.contains($0)
              }),
              label.unicodeScalars.allSatisfy({
                  !$0.properties.isDefaultIgnorableCodePoint || $0.properties.isVariationSelector
              }) else { throw Failure.invalidName }
        return label
    }

    private static func validWidths(_ widths: [Int]) -> Bool {
        columnRange.contains(widths.count)
            && widths.allSatisfy { (minimumWidth...100).contains($0) }
            && widths.reduce(0, +) == 100
    }

    private static func validHeights(_ heights: [[Int]], columns: Int) -> Bool {
        heights.count == columns
            && heights.allSatisfy { column in
                (1...maximumSplits).contains(column.count)
                    && column.allSatisfy { (minimumHeight...100).contains($0) }
                    && column.reduce(0, +) == 100
            }
            && heights.reduce(0) { $0 + $1.count } <= maximumZones
    }

    /// The caller must pass a row count within `rowRange`.
    private static func uniformHeights(rows: Int, columns: Int) -> [[Int]] {
        Array(repeating: rows == 1 ? [100] : [50, 50], count: columns)
    }

    private init(_ layout: ZoneLayout) {
        rows = 1
        presetLayout = layout
        switch layout {
        case .focus: (name, widths) = ("30 / 40 / 30", [30, 40, 30])
        case .halves: (name, widths) = ("Halvor", [50, 50])
        case .thirds: (name, widths) = ("Tredjedelar", [33, 34, 33])
        }
        heights = Self.uniformHeights(rows: 1, columns: widths.count)
    }

    public static func preset(_ layout: ZoneLayout) -> ZoneTemplate { ZoneTemplate(layout) }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let name = try values.decode(String.self, forKey: .name)
        let widths = try values.decode([Int].self, forKey: .widths)
        let rows = try values.decode(Int.self, forKey: .rows)

        // Checking for the key, not the value, makes an explicit null fail to decode.
        if values.contains(.heights) {
            let heights = try values.decode([[Int]].self, forKey: .heights)
            guard !values.contains(.presetLayout) else { throw Failure.invalidPreset }
            let checked = try Self(name: name, widths: widths, heights: heights)
            guard checked.rows == rows else { throw Failure.invalidRows }
            self = checked
            return
        }

        let checked = try Self(name: name, widths: widths, rows: rows)
        if let source = try values.decodeIfPresent(ZoneLayout.self, forKey: .presetLayout) {
            let preset = Self.preset(source)
            guard checked.name == preset.name, checked.widths == preset.widths, checked.rows == preset.rows
            else { throw Failure.invalidPreset }
            self = preset
        } else {
            self = checked
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(widths, forKey: .widths)
        try values.encode(rows, forKey: .rows)
        try values.encodeIfPresent(presetLayout, forKey: .presetLayout)
        // Uniform templates keep their original stored form.
        if hasIndependentSplits {
            try values.encode(heights, forKey: .heights)
        }
    }

    /// Frames run level by level from the top, left to right, skipping columns without that level.
    public func frames(in frame: CGRect) -> [CGRect] {
        guard !frame.isInfinite, !frame.isEmpty, frame.size.width >= CGFloat(widths.count),
              frame.size.height > 0,
              [frame.minX, frame.maxX, frame.minY, frame.maxY].allSatisfy(\.isFinite) else { return [] }
        // Percentages are only a display approximation for the built-in thirds.
        // Round shared offsets once, before translating to the display origin.
        var edges = [frame.minX]
        var total = 0
        for (index, width) in widths.dropLast().enumerated() {
            total += width
            let fraction = presetLayout == .thirds ? CGFloat(index + 1) / 3 : CGFloat(total) / 100
            edges.append(frame.minX + (fraction * frame.width).rounded())
        }
        edges.append(frame.maxX)
        guard Self.isStrictlyIncreasing(edges) else { return [] }

        let levels = heights.map { Self.levels(for: $0, in: frame) }
        guard levels.allSatisfy({ Self.isStrictlyIncreasing($0.reversed()) }) else { return [] }

        return (0..<rows).flatMap { level in
            columns(at: level).map { column in
                let left = edges[column]
                let upper = levels[column][level]
                let lower = levels[column][level + 1]
                return CGRect(x: left, y: lower, width: edges[column + 1] - left, height: upper - lower)
            }
        }
    }

    /// The right and upper cells own a shared edge. The outer maximum edges are excluded.
    public func target(at point: CGPoint, in frame: CGRect) -> CGRect? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return frames(in: frame).first { $0.contains(point) }
    }

    /// Columns that have a zone at the given level, left to right.
    private func columns(at level: Int) -> [Int] {
        heights.indices.filter { heights[$0].count > level }
    }

    /// Horizontal boundaries for one column, from top to bottom.
    private static func levels(for column: [Int], in frame: CGRect) -> [CGFloat] {
        var levels = [frame.maxY]
        var total = 0
        for height in column.dropLast() {
            total += height
            // The exact midpoint preserves uniform halves and aligns halfway splits across columns.
            levels.append(total == 50
                ? frame.midY
                : frame.maxY - (CGFloat(total) / 100 * frame.height).rounded())
        }
        levels.append(frame.minY)
        return levels
    }

    private static func isStrictlyIncreasing(_ values: [CGFloat]) -> Bool {
        zip(values, values.dropFirst()).allSatisfy { $0 < $1 }
    }
}
